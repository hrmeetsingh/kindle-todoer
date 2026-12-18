--[[
todo_store.lua - Local JSON task store for the Todo KOReader plugin.

Pure Lua (no KOReader dependencies). File-system, JSON codec, and clock access
are injected so the store can be unit-tested on the host.

Store API (high level):
  local store = Store:new{ fs=..., codec=..., dir=..., now=..., clock=... }
  store:reload()
  store:checkRollover()
  store:addTask(title, estimate, opts)
  store:updateTask(id, fields)
  store:completeTask(id)
  store:restoreTask(undo)
  store:uncompleteTask(id)
  store:deleteTask(id)
  store:moveTask(id, delta)
  store:setOpenPosition(id, pos)
  store:clearCompleted()
  store:findTask(id)
  store:save()
  store:stats()
  Store.formatEstimate(minutes), Store.sumEstimates(tasks), Store.normalizeTitle(text)
  Store.dateToDays(date), Store.daysToDate(days), Store.addDays(date, delta), Store.isValidDate(date)

Mutators update memory, save immediately, and return a result table containing
save_ok / save_err (or nil, error for invalid input / missing task).
]]

local Store = {}
Store.__index = Store

Store.VERSION = 1
Store.PRESETS = { 25, 30, 60 }
Store.DEFAULT_ESTIMATE = 25
Store.MAX_ESTIMATE = 1440
Store.ARCHIVE_KEEP_DAYS = 30

local TARGET_NAME = "tasks.json"
local BACKUP_NAME = "tasks.json.bak"
local TEMP_SUFFIX = ".tmp"

local function isFiniteNumber(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function isPositiveInteger(v)
    return isFiniteNumber(v) and v >= 1 and v == math.floor(v)
end

-- ---------------------------------------------------------------------------
-- Text helpers
-- ---------------------------------------------------------------------------

function Store.normalizeTitle(text)
    if type(text) ~= "string" then
        return ""
    end
    -- Trim, then collapse any run of ASCII whitespace into a single space.
    text = text:gsub("^%s+", "")
    text = text:gsub("%s+$", "")
    text = text:gsub("%s+", " ")
    return text
end

-- ---------------------------------------------------------------------------
-- Calendar helpers (proleptic Gregorian, days since 1970-01-01)
-- ---------------------------------------------------------------------------

local function floorDiv(a, b)
    return math.floor(a / b)
end

local function daysInMonth(year, month)
    if month == 2 then
        local leap = (year % 4 == 0 and year % 100 ~= 0) or (year % 400 == 0)
        return leap and 29 or 28
    elseif month == 4 or month == 6 or month == 9 or month == 11 then
        return 30
    end
    return 31
end

function Store.isValidDate(date)
    if type(date) ~= "string" then
        return false
    end
    local y, m, d = date:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if not y then
        return false
    end
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    if m < 1 or m > 12 or d < 1 or d > daysInMonth(y, m) then
        return false
    end
    return true
end

-- Days from 1970-01-01 for a civil date (Howard Hinnant's algorithm).
function Store.dateToDays(date)
    if not Store.isValidDate(date) then
        return nil
    end
    local y, m, d = date:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    y = y - (m <= 2 and 1 or 0)
    local era = floorDiv(y, 400)
    local yoe = y - era * 400
    local mp = m + (m > 2 and -3 or 9)
    local doy = floorDiv(153 * mp + 2, 5) + d - 1
    local doe = yoe * 365 + floorDiv(yoe, 4) - floorDiv(yoe, 100) + doy
    return era * 146097 + doe - 719468
end

function Store.daysToDate(days)
    if not isFiniteNumber(days) then
        return nil
    end
    local z = math.floor(days) + 719468
    local era = floorDiv(z, 146097)
    local doe = z - era * 146097
    local yoe = floorDiv(doe - floorDiv(doe, 1460) + floorDiv(doe, 36524) - floorDiv(doe, 146096), 365)
    local y = yoe + era * 400
    local doy = doe - (365 * yoe + floorDiv(yoe, 4) - floorDiv(yoe, 100))
    local mp = floorDiv(5 * doy + 2, 153)
    local d = doy - floorDiv(153 * mp + 2, 5) + 1
    local m = mp + (mp < 10 and 3 or -9)
    y = y + (m <= 2 and 1 or 0)
    return string.format("%04d-%02d-%02d", y, m, d)
end

function Store.addDays(date, delta)
    local days = Store.dateToDays(date)
    if not days or not isFiniteNumber(delta) then
        return nil
    end
    return Store.daysToDate(days + math.floor(delta))
end

-- Difference in days (a - b).
function Store.daysBetween(a, b)
    local da, db = Store.dateToDays(a), Store.dateToDays(b)
    if not da or not db then
        return nil
    end
    return da - db
end

-- ---------------------------------------------------------------------------
-- Estimates
-- ---------------------------------------------------------------------------

local function clampEstimate(v)
    if not isFiniteNumber(v) then
        return Store.DEFAULT_ESTIMATE
    end
    if v < 0 then
        return 0
    elseif v > Store.MAX_ESTIMATE then
        return Store.MAX_ESTIMATE
    end
    return math.floor(v + 0.5)
end

function Store.formatEstimate(minutes)
    local m = 0
    if isFiniteNumber(minutes) and minutes > 0 then
        m = math.floor(minutes + 0.5)
    end
    if m < 60 then
        return string.format("%dm", m)
    elseif m % 60 == 0 then
        return string.format("%dh", m / 60)
    else
        return string.format("%dh %dm", math.floor(m / 60), m % 60)
    end
end

function Store.sumEstimates(tasks)
    local total = 0
    if type(tasks) ~= "table" then
        return 0
    end
    for _, task in ipairs(tasks) do
        if type(task) == "table" and isFiniteNumber(task.estimate) then
            local est = task.estimate
            if est > 0 then
                total = total + math.floor(est + 0.5)
            end
        end
    end
    return total
end

-- ---------------------------------------------------------------------------
-- Internal sanitising / normalising
-- ---------------------------------------------------------------------------

-- Clean a list of task tables. Returns array and highest id used.
local function sanitizeTasks(raw_list, completed)
    local tasks = {}
    if type(raw_list) ~= "table" then
        return tasks, 0
    end

    local parsed = {}
    local max_numeric_id = 0
    for _, raw in ipairs(raw_list) do
        if type(raw) == "table" then
            local title = Store.normalizeTitle(raw.title)
            if title ~= "" then
                local raw_id = nil
                if isPositiveInteger(raw.id) then
                    raw_id = math.floor(raw.id)
                    if raw_id > max_numeric_id then
                        max_numeric_id = raw_id
                    end
                end
                parsed[#parsed + 1] = {
                    raw_id = raw_id,
                    title = title,
                    estimate = clampEstimate(raw.estimate),
                    done_at = completed and type(raw.done_at) == "string" and raw.done_at or nil,
                }
            end
        end
    end

    local used = {}
    local next_id = max_numeric_id + 1
    local highest = 0
    for _, p in ipairs(parsed) do
        local id
        if p.raw_id and not used[p.raw_id] then
            id = p.raw_id
        else
            id = next_id
            next_id = next_id + 1
        end
        used[id] = true
        if id > highest then
            highest = id
        end
        local task = {
            id = id,
            title = p.title,
            estimate = p.estimate,
        }
        if p.done_at then
            task.done_at = p.done_at
        end
        tasks[#tasks + 1] = task
    end
    return tasks, highest
end

local function copyTask(task, include_done_at)
    local c = {
        id = task.id,
        title = task.title,
        estimate = task.estimate,
    }
    if include_done_at and task.done_at then
        c.done_at = task.done_at
    end
    return c
end

local function sanitizeArchive(raw_archive, today, keep_days)
    local entries_by_date = {}
    local order = {}
    if type(raw_archive) == "table" then
        for _, raw in ipairs(raw_archive) do
            if type(raw) == "table" and Store.isValidDate(raw.date) then
                local tasks = sanitizeTasks(raw.tasks, true)
                if #tasks > 0 then
                    local entry = entries_by_date[raw.date]
                    if not entry then
                        entry = { date = raw.date, tasks = {} }
                        entries_by_date[raw.date] = entry
                        order[#order + 1] = raw.date
                    end
                    for _, task in ipairs(tasks) do
                        entry.tasks[#entry.tasks + 1] = task
                    end
                end
            end
        end
    end

    local cutoff = Store.addDays(today, -(keep_days - 1))
    local archive = {}
    table.sort(order)
    for _, date in ipairs(order) do
        local keep = true
        if cutoff then
            keep = date >= cutoff
        end
        if keep then
            archive[#archive + 1] = entries_by_date[date]
        end
    end
    return archive
end

local function freshData(today)
    return {
        version = Store.VERSION,
        date = today,
        next_id = 1,
        open = {},
        completed = {},
        archive = {},
    }
end

-- ---------------------------------------------------------------------------
-- Construction / loading / saving
-- ---------------------------------------------------------------------------

function Store.new(opts)
    opts = opts or {}
    if type(opts.fs) ~= "table" then
        error("todo_store: fs adapter is required")
    end
    if type(opts.codec) ~= "table" then
        error("todo_store: codec is required")
    end
    if type(opts.dir) ~= "string" or opts.dir == "" then
        error("todo_store: dir is required")
    end
    if type(opts.now) ~= "function" then
        error("todo_store: now function is required")
    end

    local self = setmetatable({}, Store)
    self.fs = opts.fs
    self.codec = opts.codec
    self.dir = opts.dir
    self.now = opts.now
    self.clock = opts.clock
    self.logger = opts.logger

    local dir = self.dir:gsub("/+$", "")
    self.dir = dir == "" and "/" or dir
    self.target_path = self.dir .. "/" .. TARGET_NAME
    self.backup_path = self.dir .. "/" .. BACKUP_NAME
    self.temp_path = self.dir .. "/" .. TARGET_NAME .. TEMP_SUFFIX
    self.backup_temp_path = self.dir .. "/" .. BACKUP_NAME .. TEMP_SUFFIX

    self.data = nil
    self.load_status = nil
    self:reload()
    return self
end

function Store:_log(level, ...)
    local logger = self.logger
    if logger and type(logger[level]) == "function" then
        pcall(logger[level], logger, ...)
    end
end

function Store:today()
    local ok, value = pcall(self.now)
    if ok and Store.isValidDate(value) then
        return value
    end
    return os.date("%Y-%m-%d")
end

function Store:timestamp()
    if self.clock then
        local ok, value = pcall(self.clock)
        if ok and value ~= nil then
            return tostring(value)
        end
    end
    return os.date("%Y-%m-%d %H:%M:%S")
end

function Store:_readFile(path)
    local ok, content = pcall(self.fs.read, path)
    if not ok then
        self:_log("warn", "todo_store: read failed", path, content)
        return nil
    end
    if type(content) ~= "string" then
        return nil
    end
    return content
end

function Store:_writeFile(path, content)
    local ok, res, err = pcall(self.fs.write, path, content)
    if not ok then
        return nil, res
    end
    if res == nil or res == false then
        return nil, err or "write failed"
    end
    return true
end

function Store:_rename(from, to)
    local ok, res, err = pcall(self.fs.rename, from, to)
    if not ok then
        return nil, res
    end
    if res == nil or res == false then
        return nil, err or "rename failed"
    end
    return true
end

function Store:_remove(path)
    pcall(self.fs.remove, path)
end

function Store:_ensureDir()
    local ok, res, err = pcall(self.fs.makePath, self.dir)
    if not ok then
        return nil, res
    end
    if res == false then
        return nil, err or "could not create tasks directory"
    end
    return true
end

-- Normalise an arbitrary decoded table into a valid store table.
-- Returns nil, error when the table does not look like a store at all.
function Store:_normalize(raw)
    if type(raw) ~= "table" then
        return nil, "tasks file does not contain an object"
    end
    if raw.open == nil and raw.completed == nil and raw.archive == nil and raw.date == nil and raw.version == nil then
        return nil, "unrecognised tasks file"
    end

    local today = self:today()
    local open, max_open = sanitizeTasks(raw.open, false)
    local completed, max_completed = sanitizeTasks(raw.completed, true)
    local highest = math.max(max_open, max_completed)

    local data = {
        version = Store.VERSION,
        date = Store.isValidDate(raw.date) and raw.date or today,
        next_id = highest + 1,
        open = open,
        completed = completed,
        archive = sanitizeArchive(raw.archive, today, Store.ARCHIVE_KEEP_DAYS),
    }
    return data
end

function Store:_decode(text)
    if type(text) ~= "string" or text == "" then
        return nil, "empty file"
    end
    local ok, decoded, err = pcall(self.codec.decode, text)
    if not ok then
        return nil, decoded
    end
    if type(decoded) ~= "table" then
        return nil, err or "invalid JSON"
    end
    return self:_normalize(decoded)
end

-- Encode + atomically write tasks.json, keeping the previous valid copy as .bak.
function Store:save()
    local ok, encoded, enc_err = pcall(self.codec.encode, self.data, { pretty = true })
    if not ok then
        return nil, encoded
    end
    if type(encoded) ~= "string" then
        return nil, enc_err or "failed to encode tasks"
    end

    local dir_ok, dir_err = self:_ensureDir()
    if not dir_ok then
        return nil, dir_err
    end

    local tmp = self.temp_path
    local wrote, write_err = self:_writeFile(tmp, encoded)
    if not wrote then
        self:_remove(tmp)
        return nil, write_err or "failed to write tasks"
    end

    local readback = self:_readFile(tmp)
    if readback ~= encoded then
        self:_remove(tmp)
        return nil, "temporary tasks file did not verify"
    end

    -- Keep the previous valid file as a backup. A corrupt primary is never
    -- allowed to overwrite a good backup.
    local current = self:_readFile(self.target_path)
    if current then
        local previous = self:_decode(current)
        if previous then
            local bak_tmp = self.backup_temp_path
            local bak_ok = self:_writeFile(bak_tmp, current)
            if bak_ok then
                local moved_bak, bak_err = self:_rename(bak_tmp, self.backup_path)
                if not moved_bak then
                    self:_remove(bak_tmp)
                    self:_log("warn", "todo_store: could not update backup", bak_err)
                end
            else
                self:_remove(bak_tmp)
                self:_log("warn", "todo_store: could not write backup")
            end
        else
            self:_log("warn", "todo_store: current tasks file is invalid; keeping existing backup")
        end
    end

    local renamed, rename_err = self:_rename(tmp, self.target_path)
    if not renamed then
        self:_remove(tmp)
        return nil, rename_err or "failed to replace tasks file"
    end
    return true
end

-- Re-read tasks from disk. Falls back to .bak (and repairs primary), then to
-- a fresh store. Returns data, status ("primary"|"recovered"|"fresh").
function Store:reload()
    local today = self:today()

    local primary_text = self:_readFile(self.target_path)
    if primary_text then
        local data, err = self:_decode(primary_text)
        if data then
            self.data = data
            self.load_status = "primary"
            return self.data, "primary"
        end
        self:_log("warn", "todo_store: tasks.json is corrupt", err)
    end

    local backup_text = self:_readFile(self.backup_path)
    if backup_text then
        local data, err = self:_decode(backup_text)
        if data then
            self.data = data
            self.load_status = "recovered"
            self:_log("warn", "todo_store: recovered tasks from backup")
            local saved, save_err = self:save()
            if not saved then
                self:_log("warn", "todo_store: could not repair tasks.json from backup", save_err)
            end
            return self.data, "recovered"
        end
        self:_log("warn", "todo_store: tasks.json.bak is corrupt", err)
    end

    -- No usable file: start fresh, preserving any previous valid backup (save()
    -- only rewrites the backup from a valid primary).
    self.data = freshData(today)
    self.load_status = "fresh"
    local saved, save_err = self:save()
    if not saved then
        self:_log("warn", "todo_store: could not create tasks.json", save_err)
    end
    return self.data, "fresh"
end

-- ---------------------------------------------------------------------------
-- Daily rollover and archive
-- ---------------------------------------------------------------------------

local function pruneArchive(data, today)
    local cutoff = Store.addDays(today, -(Store.ARCHIVE_KEEP_DAYS - 1))
    if not cutoff then
        return
    end
    local kept = {}
    for _, entry in ipairs(data.archive) do
        if type(entry) == "table" and Store.isValidDate(entry.date) and entry.date >= cutoff then
            kept[#kept + 1] = entry
        end
    end
    data.archive = kept
    table.sort(data.archive, function(a, b)
        return a.date < b.date
    end)
end

local function archiveTasks(data, date, tasks)
    if #tasks == 0 then
        return
    end
    local entry
    for _, candidate in ipairs(data.archive) do
        if candidate.date == date then
            entry = candidate
            break
        end
    end
    if not entry then
        entry = { date = date, tasks = {} }
        data.archive[#data.archive + 1] = entry
        table.sort(data.archive, function(a, b)
            return a.date < b.date
        end)
    end
    for _, task in ipairs(tasks) do
        entry.tasks[#entry.tasks + 1] = copyTask(task, true)
    end
end

-- Archive completed tasks and advance the store's date when the calendar day
-- has changed. Returns rolled, save_ok, save_err.
function Store:checkRollover()
    local today = self:today()
    if self.data.date == today then
        return false, true, nil
    end

    local old_date = self.data.date
    if #self.data.completed > 0 then
        archiveTasks(self.data, old_date, self.data.completed)
        self.data.completed = {}
    end
    self.data.date = today
    pruneArchive(self.data, today)

    local saved, err = self:save()
    return true, saved ~= nil, err
end

-- ---------------------------------------------------------------------------
-- Queries
-- ---------------------------------------------------------------------------

-- Returns task, list_name ("open"|"completed"), index. Archive tasks are
-- historical copies and not addressable here.
function Store:findTask(id)
    if id == nil then
        return nil
    end
    for i, task in ipairs(self.data.open) do
        if task.id == id then
            return task, "open", i
        end
    end
    for i, task in ipairs(self.data.completed) do
        if task.id == id then
            return task, "completed", i
        end
    end
    return nil
end

function Store:stats()
    local open_count = #self.data.open
    local completed_count = #self.data.completed
    local total_count = open_count + completed_count
    local open_minutes = Store.sumEstimates(self.data.open)
    local completed_minutes = Store.sumEstimates(self.data.completed)
    return {
        open_count = open_count,
        completed_count = completed_count,
        total_count = total_count,
        open_minutes = open_minutes,
        completed_minutes = completed_minutes,
        total_minutes = open_minutes + completed_minutes,
        percent = total_count > 0 and (completed_count * 100 / total_count) or 0,
    }
end

-- ---------------------------------------------------------------------------
-- Mutators
-- ---------------------------------------------------------------------------

local function makeResult(fields, saved, err)
    fields.save_ok = saved ~= nil
    fields.save_err = err
    return fields
end

function Store:addTask(title, estimate, opts)
    opts = opts or {}
    local normalized = Store.normalizeTitle(title)
    if normalized == "" then
        return nil, "Task title cannot be empty"
    end

    local est = estimate
    if est == nil then
        est = Store.DEFAULT_ESTIMATE
    end
    if not isFiniteNumber(est) then
        return nil, "Invalid time estimate"
    end
    est = clampEstimate(est)

    local id = self.data.next_id
    if not isPositiveInteger(id) then
        local highest = 0
        for _, task in ipairs(self.data.open) do
            if isPositiveInteger(task.id) and task.id > highest then highest = task.id end
        end
        for _, task in ipairs(self.data.completed) do
            if isPositiveInteger(task.id) and task.id > highest then highest = task.id end
        end
        id = highest + 1
    end
    self.data.next_id = id + 1

    local task = { id = id, title = normalized, estimate = est }
    if opts.done then
        task.done_at = self:timestamp()
        self.data.completed[#self.data.completed + 1] = task
    else
        local list = self.data.open
        local pos = opts.position
        if isFiniteNumber(pos) then
            pos = math.floor(pos + 0.5)
            if pos < 1 then pos = 1 end
            if pos > #list + 1 then pos = #list + 1 end
        else
            pos = #list + 1
        end
        table.insert(list, pos, task)
    end

    local saved, err = self:save()
    return makeResult({ task = task }, saved, err)
end

function Store:updateTask(id, fields)
    local task = self:findTask(id)
    if not task then
        return nil, "Task not found"
    end
    fields = fields or {}

    local new_title
    if fields.title ~= nil then
        new_title = Store.normalizeTitle(fields.title)
        if new_title == "" then
            return nil, "Task title cannot be empty"
        end
    end
    local new_estimate
    if fields.estimate ~= nil then
        if not isFiniteNumber(fields.estimate) then
            return nil, "Invalid time estimate"
        end
        new_estimate = clampEstimate(fields.estimate)
    end

    if new_title ~= nil then
        task.title = new_title
    end
    if new_estimate ~= nil then
        task.estimate = new_estimate
    end

    local saved, err = self:save()
    return makeResult({ task = task }, saved, err)
end

-- Move an open task to completed. Returns {task, index, save_ok, save_err}
-- where index is its former position in open (used for undo).
function Store:completeTask(id)
    local task, list_name, index = self:findTask(id)
    if not task or list_name ~= "open" then
        return nil, "Task not found"
    end

    table.remove(self.data.open, index)
    task.done_at = self:timestamp()
    self.data.completed[#self.data.completed + 1] = task

    local saved, err = self:save()
    return makeResult({ task = task, index = index }, saved, err)
end

-- Undo a completion: put the task back at its previous open position.
function Store:restoreTask(undo)
    if type(undo) ~= "table" or type(undo.task) ~= "table" then
        return nil, "Nothing to undo"
    end
    local id = undo.task.id
    local task, list_name, index = self:findTask(id)
    if not task or list_name ~= "completed" then
        return nil, "Task is no longer completed"
    end

    table.remove(self.data.completed, index)
    task.done_at = nil

    local pos = undo.index
    if isFiniteNumber(pos) then
        pos = math.floor(pos + 0.5)
    else
        pos = #self.data.open + 1
    end
    if pos < 1 then pos = 1 end
    if pos > #self.data.open + 1 then pos = #self.data.open + 1 end
    table.insert(self.data.open, pos, task)

    local saved, err = self:save()
    return makeResult({ task = task, index = pos }, saved, err)
end

function Store:uncompleteTask(id)
    local task, list_name, index = self:findTask(id)
    if not task or list_name ~= "completed" then
        return nil, "Task not found"
    end

    table.remove(self.data.completed, index)
    task.done_at = nil
    self.data.open[#self.data.open + 1] = task

    local saved, err = self:save()
    return makeResult({ task = task, index = #self.data.open }, saved, err)
end

function Store:deleteTask(id)
    local task, list_name, index = self:findTask(id)
    if not task then
        return nil, "Task not found"
    end

    table.remove(self.data[list_name], index)

    local saved, err = self:save()
    return makeResult({ task = task, list_name = list_name, index = index }, saved, err)
end

function Store:moveTask(id, delta)
    local task, list_name, index = self:findTask(id)
    if not task or list_name ~= "open" then
        return nil, "Task not found"
    end
    local d = isFiniteNumber(delta) and math.floor(delta) or 0
    local new_index = index + d
    if new_index < 1 then new_index = 1 end
    if new_index > #self.data.open then new_index = #self.data.open end
    if new_index == index or d == 0 then
        return makeResult({ task = task, index = index, moved = false }, true, nil)
    end

    table.remove(self.data.open, index)
    table.insert(self.data.open, new_index, task)

    local saved, err = self:save()
    return makeResult({ task = task, index = new_index, moved = true }, saved, err)
end

function Store:setOpenPosition(id, pos)
    local task, list_name, index = self:findTask(id)
    if not task or list_name ~= "open" then
        return nil, "Task not found"
    end
    if not isFiniteNumber(pos) then
        pos = index
    end
    pos = math.floor(pos + 0.5)
    if pos < 1 then pos = 1 end
    if pos > #self.data.open then pos = #self.data.open end
    if pos == index then
        return makeResult({ task = task, index = pos, moved = false }, true, nil)
    end

    table.remove(self.data.open, index)
    table.insert(self.data.open, pos, task)

    local saved, err = self:save()
    return makeResult({ task = task, index = pos, moved = true }, saved, err)
end

-- Archive and clear all completed tasks. Returns {count, tasks, save_ok, save_err}.
function Store:clearCompleted()
    local count = #self.data.completed
    if count == 0 then
        return makeResult({ count = 0, tasks = {} }, true, nil)
    end

    local copies = {}
    for i, task in ipairs(self.data.completed) do
        copies[i] = copyTask(task, true)
    end
    archiveTasks(self.data, self.data.date, copies)
    pruneArchive(self.data, self:today())
    self.data.completed = {}

    local saved, err = self:save()
    return makeResult({ count = count, tasks = copies }, saved, err)
end

return Store
