-- Host unit tests for todo_store.lua. Run with: luajit tests/test_store.lua
package.path = "tests/?.lua;todo.koplugin/?.lua;" .. package.path
local Json = require("json")
local Store = require("todo_store")

local passed, failed = 0, 0
local function ok(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
    end
end
local function eq(actual, expected, msg)
    if actual == expected then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write(string.format("FAIL: %s\n  expected: %s\n  actual:   %s\n", tostring(msg), tostring(expected), tostring(actual)))
    end
end
local function deepEqual(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do
        if not deepEqual(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end
local function titles(list)
    local out = {}
    for i, t in ipairs(list or {}) do out[i] = t.title end
    return out
end
local function seq(list)
    return table.concat(list or {}, "|")
end
local function deepCopy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = deepCopy(x) end
    return out
end

-- Fake in-memory filesystem ------------------------------------------------
local function makeFs(files)
    files = files or {}
    local fs = {
        files = files,
        dirs = {},
        writes = {},
        fail_write = false,
        fail_rename = false,
        fail_write_filter = nil,
        corrupt_tmp_read = false,
    }
    function fs.makePath(path)
        fs.dirs[path] = true
        return true
    end
    function fs.read(path)
        local content = files[path]
        if fs.corrupt_tmp_read and path:match("%.tmp$") and content then
            return content .. " "
        end
        return content
    end
    function fs.write(path, data)
        fs.writes[#fs.writes + 1] = path
        if fs.fail_write then
            return nil, "disk full"
        end
        if fs.fail_write_filter and fs.fail_write_filter(path) then
            return nil, "filtered write failure"
        end
        files[path] = data
        return true
    end
    function fs.rename(from, to)
        if fs.fail_rename then
            return nil, "rename denied"
        end
        if not files[from] then
            return nil, "source missing"
        end
        files[to] = files[from]
        files[from] = nil
        return true
    end
    function fs.remove(path)
        files[path] = nil
        return true
    end
    return fs
end

local DIR = "/mnt/us/koreader/settings/todo"
local TARGET = DIR .. "/tasks.json"
local BAK = DIR .. "/tasks.json.bak"
local TMP = DIR .. "/tasks.json.tmp"

local function newHarness(opts)
    opts = opts or {}
    local files = opts.files or {}
    local fs = makeFs(files)
    local env = {
        fs = fs,
        files = files,
        now = opts.now or "2026-12-18",
        clock = opts.clock or "2026-12-18 09:00:00",
        logs = {},
    }
    local logger = {
        warn = function(_, ...) env.logs[#env.logs + 1] = table.concat({ ... }, " ") end,
        info = function() end,
        dbg = function() end,
        err = function(_, ...) env.logs[#env.logs + 1] = table.concat({ ... }, " ") end,
    }
    function env.newStore(extra)
        extra = extra or {}
        return Store.new({
            fs = extra.fs or fs,
            codec = extra.codec or Json,
            dir = extra.dir or DIR,
            now = extra.now or function() return env.now end,
            clock = extra.clock or function() return env.clock end,
            logger = extra.logger or logger,
        })
    end
    return env
end

-- ---------------------------------------------------------------------------
-- Date and formatting helpers
-- ---------------------------------------------------------------------------
do
    ok(Store.isValidDate("2026-12-18"), "valid date")
    ok(Store.isValidDate("2024-02-29"), "leap day valid")
    ok(not Store.isValidDate("2023-02-29"), "non-leap Feb 29 invalid")
    ok(not Store.isValidDate("2026-13-01"), "month 13 invalid")
    ok(not Store.isValidDate("2026-00-10"), "month 0 invalid")
    ok(not Store.isValidDate("2026-04-31"), "Apr 31 invalid")
    ok(not Store.isValidDate("2026-1-2"), "short format invalid")
    ok(not Store.isValidDate(nil), "nil date invalid")
    ok(not Store.isValidDate(20261218), "number date invalid")

    eq(Store.addDays("2026-12-31", 1), "2027-01-01", "year rollover")
    eq(Store.addDays("2026-01-01", -1), "2025-12-31", "year backwards")
    eq(Store.addDays("2024-02-28", 1), "2024-02-29", "leap forward")
    eq(Store.addDays("2024-02-29", 1), "2024-03-01", "leap to March")
    eq(Store.addDays("2023-02-28", 1), "2023-03-01", "non-leap to March")
    eq(Store.addDays("2026-03-01", -1), "2026-02-28", "back into Feb")
    eq(Store.addDays("2026-12-18", -29), "2026-11-19", "cutoff offset")
    eq(Store.addDays("2026-12-18", 0), "2026-12-18", "zero offset")
    eq(Store.addDays("2000-02-28", 1), "2000-02-29", "century leap")
    eq(Store.addDays("1900-02-28", 1), "1900-03-01", "century non-leap")
    eq(Store.dateToDays("1970-01-01"), 0, "epoch days")
    eq(Store.dateToDays("1970-01-02"), 1, "epoch +1")
    eq(Store.dateToDays("1969-12-31"), -1, "epoch -1")
    eq(Store.daysToDate(0), "1970-01-01", "epoch back")
    eq(Store.daysToDate(-1), "1969-12-31", "epoch -1 back")
    for _, d in ipairs({ "1970-01-01", "1999-12-31", "2000-02-29", "2024-02-29", "2026-12-18", "2038-01-19", "2100-03-01" }) do
        eq(Store.daysToDate(Store.dateToDays(d)), d, "roundtrip " .. d)
    end
    eq(Store.daysBetween("2026-12-18", "2026-12-17"), 1, "daysBetween")
    eq(Store.daysBetween("2026-03-01", "2026-02-28"), 1, "daysBetween leap-less")

    eq(Store.formatEstimate(0), "0m", "fmt 0")
    eq(Store.formatEstimate(5), "5m", "fmt 5")
    eq(Store.formatEstimate(25), "25m", "fmt 25")
    eq(Store.formatEstimate(59), "59m", "fmt 59")
    eq(Store.formatEstimate(60), "1h", "fmt 60")
    eq(Store.formatEstimate(61), "1h 1m", "fmt 61")
    eq(Store.formatEstimate(90), "1h 30m", "fmt 90")
    eq(Store.formatEstimate(120), "2h", "fmt 120")
    eq(Store.formatEstimate(1440), "24h", "fmt max")
    eq(Store.formatEstimate(-5), "0m", "fmt negative")

    eq(Store.normalizeTitle("  Finish   the\tmockups \n today  "), "Finish the mockups today", "normalize title")
    eq(Store.normalizeTitle("\t\n  "), "", "normalize blank")
    eq(Store.normalizeTitle(nil), "", "normalize nil")
    eq(Store.normalizeTitle(123), "", "normalize non-string")
    eq(seq(Store.PRESETS), "25|30|60", "presets")

    eq(Store.sumEstimates({ { estimate = 25 }, { estimate = 30 }, { estimate = 0 }, {} }), 55, "sum estimates")
    eq(Store.sumEstimates(nil), 0, "sum nil")
end

-- ---------------------------------------------------------------------------
-- Fresh store
-- ---------------------------------------------------------------------------
do
    local h = newHarness()
    local store = h.newStore()
    eq(store.load_status, "fresh", "fresh status")
    eq(store.data.version, 1, "fresh version")
    eq(store.data.date, "2026-12-18", "fresh date")
    eq(store.data.next_id, 1, "fresh next_id")
    ok(h.fs.dirs[DIR], "makePath called")
    ok(type(h.files[TARGET]) == "string", "target file written")
    local disk = Json.decode(h.files[TARGET])
    ok(disk and disk.version == 1 and disk.date == "2026-12-18", "fresh disk JSON")
    eq(h.files[BAK], nil, "no backup on fresh create")
    eq(h.files[TMP], nil, "no tmp leftover")
    eq(store:findTask(1), nil, "no task in fresh")
end

-- ---------------------------------------------------------------------------
-- Add / update / query / stats
-- ---------------------------------------------------------------------------
do
    local h = newHarness()
    local store = h.newStore()

    local r = store:addTask("  Finish   mockups \n today ", 60, { position = 1 })
    ok(r and r.save_ok, "add A ok")
    eq(r.task.id, 1, "A id")
    eq(r.task.title, "Finish mockups today", "A title normalized")
    eq(r.task.estimate, 60, "A estimate")

    local r2 = store:addTask("Reply to Sam", nil)
    ok(r2.save_ok, "add B ok")
    eq(r2.task.id, 2, "B id")
    eq(r2.task.estimate, 25, "default estimate 25")

    local r3 = store:addTask("Review PR", 30, { position = 1 })
    eq(r3.task.id, 3, "C id")
    eq(seq(titles(store.data.open)), "Review PR|Finish mockups today|Reply to Sam", "position insert")

    local r4 = store:addTask("Already done", 30, { done = true })
    eq(r4.task.id, 4, "done task id")
    eq(r4.task.done_at, "2026-12-18 09:00:00", "done_at clock")
    eq(#store.data.open, 3, "open count")
    eq(#store.data.completed, 1, "completed count")
    eq(store.data.completed[1].id, 4, "completed id")

    local bad, err = store:addTask("   ", 25)
    eq(bad, nil, "empty title rejected")
    ok(type(err) == "string" and err:match("empty"), "empty title error")
    local bad2 = store:addTask("Bad estimate", "30")
    eq(bad2, nil, "non-number estimate rejected")
    local rpos = store:addTask("Very first", 25, { position = -10 })
    eq(store.data.open[1].title, "Very first", "position clamped to 1")
    local rpos2 = store:addTask("Very last", 25, { position = 999 })
    eq(store.data.open[#store.data.open].title, "Very last", "position clamped to end")

    local u = store:updateTask(1, { title = "  Finish  mockups  now ", estimate = 90 })
    ok(u and u.save_ok, "update ok")
    eq(u.task.title, "Finish mockups now", "updated title")
    eq(u.task.estimate, 90, "updated estimate")
    local badu = store:updateTask(1, { title = "   " })
    eq(badu, nil, "update empty rejected")
    eq(store.data.open[3].title, "Finish mockups now", "title unchanged after rejected update")
    local miss, miss_err = store:updateTask(999, { title = "x" })
    eq(miss, nil, "update missing nil")
    eq(miss_err, "Task not found", "update missing error")

    local found, list_name, idx = store:findTask(3)
    eq(found.title, "Review PR", "find task")
    eq(list_name, "open", "find list open")
    eq(idx, 2, "find index")
    local cf, cl, ci = store:findTask(4)
    eq(cl, "completed", "find completed list")
    eq(ci, 1, "find completed index")

    local st = store:stats()
    eq(st.open_count, 5, "stats open count")
    eq(st.completed_count, 1, "stats completed count")
    eq(st.total_count, 6, "stats total")
    eq(st.completed_minutes, 30, "stats completed minutes")
    eq(st.open_minutes, 25 + 30 + 90 + 25 + 25, "stats open minutes")
    eq(st.total_minutes, st.open_minutes + 30, "stats total minutes")
    ok(math.abs(st.percent - 100 / 6) < 0.0001, "stats percent")

    local disk = Json.decode(h.files[TARGET])
    eq(disk.open[3].title, "Finish mockups now", "disk updated title")
    eq(disk.open[3].estimate, 90, "disk updated estimate")
    eq(disk.next_id, 7, "disk next_id")

    -- Estimate clamping through add
    local low = store:addTask("Low", -5)
    eq(low.task.estimate, 0, "estimate clamped low")
    local high = store:addTask("High", 5000)
    eq(high.task.estimate, 1440, "estimate clamped high")
    local rounded = store:addTask("Rounded", 30.6)
    eq(rounded.task.estimate, 31, "estimate rounded")
end

-- ---------------------------------------------------------------------------
-- Complete / undo / uncomplete / delete
-- ---------------------------------------------------------------------------
do
    local h = newHarness()
    local store = h.newStore()
    local A = store:addTask("A", 25).task
    local B = store:addTask("B", 30).task
    local C = store:addTask("C", 60).task

    local res = store:completeTask(B.id)
    ok(res.save_ok, "complete save ok")
    eq(res.index, 2, "complete former index")
    eq(res.task.id, B.id, "complete task id")
    eq(res.task.done_at, "2026-12-18 09:00:00", "complete done_at")
    eq(seq(titles(store.data.open)), "A|C", "open after complete")
    eq(seq(titles(store.data.completed)), "B", "completed after complete")
    local again, err = store:completeTask(B.id)
    eq(again, nil, "complete already done nil")
    eq(err, "Task not found", "complete already done err")
    local ghost = store:completeTask(999)
    eq(ghost, nil, "complete missing nil")

    local undo = store:restoreTask({ task = res.task, index = res.index })
    ok(undo and undo.save_ok, "undo ok")
    eq(undo.index, 2, "undo restores index")
    eq(seq(titles(store.data.open)), "A|B|C", "open order after undo")
    eq(#store.data.completed, 0, "completed empty after undo")
    eq(store.data.open[2].done_at, nil, "done_at cleared on undo")
    local undo2, uerr = store:restoreTask({ task = res.task, index = 2 })
    eq(undo2, nil, "second undo nil")
    eq(uerr, "Task is no longer completed", "second undo error")
    eq(store:restoreTask(nil), nil, "nil undo")
    eq(store:restoreTask({}), nil, "empty undo")

    -- Undo at clamped index
    store:completeTask(A.id)
    local u2 = store:restoreTask({ task = A, index = 99 })
    eq(u2.index, 3, "undo index clamped to end")
    eq(seq(titles(store.data.open)), "B|C|A", "open after clamped undo")

    -- Uncomplete appends to open
    store:completeTask(C.id)
    eq(seq(titles(store.data.open)), "B|A", "open before uncomplete")
    local uc = store:uncompleteTask(C.id)
    ok(uc and uc.save_ok, "uncomplete ok")
    eq(seq(titles(store.data.open)), "B|A|C", "uncomplete appends to open")
    eq(store.data.open[3].done_at, nil, "uncomplete clears done_at")
    eq(store:uncompleteTask(C.id), nil, "uncomplete open task nil")

    -- Delete open and completed
    local d = store:deleteTask(A.id)
    ok(d and d.save_ok, "delete open ok")
    eq(d.list_name, "open", "delete open list")
    eq(seq(titles(store.data.open)), "B|C", "open after delete")
    store:completeTask(B.id)
    local dc = store:deleteTask(B.id)
    eq(dc.list_name, "completed", "delete completed list")
    eq(#store.data.completed, 0, "completed empty after delete")
    eq(store.data.archive and #store.data.archive, 0, "delete does not archive")
    eq(store:deleteTask(999), nil, "delete missing nil")
    local disk = Json.decode(h.files[TARGET])
    eq(seq(titles(disk.open)), "C", "disk reflects deletes")
end

-- ---------------------------------------------------------------------------
-- Reorder / setOpenPosition
-- ---------------------------------------------------------------------------
do
    local h = newHarness()
    local store = h.newStore()
    local A = store:addTask("A", 25).task
    local B = store:addTask("B", 25).task
    local C = store:addTask("C", 25).task
    local D = store:addTask("D", 25).task

    local m = store:moveTask(A.id, 1)
    ok(m.moved and m.save_ok, "move A down")
    eq(m.index, 2, "move A index")
    eq(seq(titles(store.data.open)), "B|A|C|D", "order after A down")

    m = store:moveTask(A.id, -5)
    ok(m.moved, "move A up clamped")
    eq(m.index, 1, "move clamp top index")
    eq(seq(titles(store.data.open)), "A|B|C|D", "order after clamp top")

    m = store:moveTask(A.id, -1)
    eq(m.moved, false, "move top no-op")
    eq(m.index, 1, "no-op index")
    eq(seq(titles(store.data.open)), "A|B|C|D", "no-op order")

    m = store:moveTask(D.id, 5)
    eq(m.moved, false, "move bottom no-op")
    eq(seq(titles(store.data.open)), "A|B|C|D", "bottom no-op order")

    m = store:moveTask(C.id, 1)
    eq(seq(titles(store.data.open)), "A|B|D|C", "move C down")
    eq(store:moveTask(999, 1), nil, "move missing nil")
    store:completeTask(B.id)
    eq(store:moveTask(B.id, 1), nil, "move completed nil")

    local p = store:setOpenPosition(D.id, 1)
    ok(p.moved and p.index == 1, "setOpenPosition D to 1")
    eq(seq(titles(store.data.open)), "D|A|C", "order after D to 1")
    p = store:setOpenPosition(A.id, 99)
    eq(p.index, 3, "setOpenPosition clamp end")
    eq(seq(titles(store.data.open)), "D|C|A", "order after A to end")
    p = store:setOpenPosition(A.id, 3)
    eq(p.moved, false, "setOpenPosition same no-op")
    eq(store:setOpenPosition(999, 1), nil, "setOpenPosition missing nil")

    local disk = Json.decode(h.files[TARGET])
    eq(seq(titles(disk.open)), "D|C|A", "disk order")
    eq(disk.open[1].id, D.id, "disk D id")
end

-- ---------------------------------------------------------------------------
-- clearCompleted archive + merge
-- ---------------------------------------------------------------------------
do
    local h = newHarness()
    local store = h.newStore()
    store:addTask("Open", 25)
    store:addTask("Done1", 30, { done = true })
    store:addTask("Done2", 60, { done = true })

    local c = store:clearCompleted()
    ok(c.save_ok, "clearCompleted save ok")
    eq(c.count, 2, "clearCompleted count")
    eq(#store.data.completed, 0, "completed cleared")
    eq(seq(titles(store.data.open)), "Open", "open untouched by clearCompleted")
    eq(#store.data.archive, 1, "archive entry created")
    eq(store.data.archive[1].date, "2026-12-18", "archive date")
    eq(seq(titles(store.data.archive[1].tasks)), "Done1|Done2", "archive tasks copied")
    eq(store.data.archive[1].tasks[1].done_at, "2026-12-18 09:00:00", "archive preserves done_at")

    -- Copies are independent from live tasks
    store:addTask("Done3", 25, { done = true })
    h.clock = "2026-12-18 10:00:00"
    local c2 = store:clearCompleted()
    eq(c2.count, 1, "second clear count")
    eq(#store.data.archive, 1, "same-date archive merged")
    eq(seq(titles(store.data.archive[1].tasks)), "Done1|Done2|Done3", "archive merged tasks")

    -- Empty clear is a no-op
    local c3 = store:clearCompleted()
    eq(c3.count, 0, "empty clear count")
    eq(c3.save_ok, true, "empty clear save_ok")

    -- next_id is not rewound by clearing
    local n = store:addTask("After clear", 25)
    eq(n.task.id, 5, "next id continues after clear")

    local disk = Json.decode(h.files[TARGET])
    eq(#disk.archive, 1, "disk archive size")
    eq(seq(titles(disk.archive[1].tasks)), "Done1|Done2|Done3", "disk archive tasks")
end

-- ---------------------------------------------------------------------------
-- Rollover, archive pruning, merge, new-day behavior
-- ---------------------------------------------------------------------------
do
    local h = newHarness({ now = "2026-11-17" })
    local store = h.newStore()
    store:addTask("old17", 25, { done = true })
    store:clearCompleted()

    h.now = "2026-11-18"
    local rolled, saved = store:checkRollover()
    ok(rolled and saved, "rollover to 11-18")
    eq(store.data.date, "2026-11-18", "date 11-18")
    store:addTask("old18", 25, { done = true })
    store:clearCompleted()

    h.now = "2026-11-19"
    ok(store:checkRollover(), "rollover to 11-19")
    store:addTask("keep19", 25, { done = true })
    store:clearCompleted()

    h.now = "2026-12-18"
    ok(store:checkRollover(), "rollover to 12-18")
    eq(store.data.date, "2026-12-18", "date 12-18")
    local dates = {}
    for _, entry in ipairs(store.data.archive) do dates[#dates + 1] = entry.date end
    eq(seq(dates), "2026-11-19", "archive keeps cutoff day (today-29), prunes older")

    -- Same-day rollover is a no-op
    local r2, s2 = store:checkRollover()
    eq(r2, false, "same-day rollover false")
    eq(s2, true, "same-day rollover save_ok")
end

do
    local h = newHarness({ now = "2026-12-17", clock = "2026-12-17 20:00:00" })
    local store = h.newStore()
    store:addTask("Open1", 25)
    store:addTask("Open2", 30)
    -- complete Open2, so it moves to completed on 12-17
    local open2 = store.data.open[2]
    store:completeTask(open2.id)
    store:addTask("doneOn17", 15, { done = true })
    -- existing archive same date should merge on rollover
    store:clearCompleted()

    h.now = "2026-12-18"
    h.clock = "2026-12-18 08:00:00"
    store:addTask("doneOn18", 45, { done = true })
    local rolled, saved = store:checkRollover()
    ok(rolled, "rollover triggered on new day")
    ok(saved, "rollover saved")
    eq(store.data.date, "2026-12-18", "rollover updates date")
    eq(#store.data.completed, 0, "rollover clears completed")
    eq(seq(titles(store.data.open)), "Open1", "unfinished open tasks carry over in order")
    eq(#store.data.archive, 1, "archive merged into same date")
    eq(store.data.archive[1].date, "2026-12-17", "archive entry old date")
    eq(seq(titles(store.data.archive[1].tasks)), "Open2|doneOn17|doneOn18", "archive old-date tasks")

    -- Completed on 12-18 stay until next day; archive copy should not
    store:addTask("newDayDone", 10, { done = true })
    eq(#store.data.completed, 1, "new day completed stays")
    eq(store.data.completed[1].done_at, "2026-12-18 08:00:00", "new day done_at")

    -- Restart from disk: persisted rollover
    local store2 = h.newStore()
    eq(store2.load_status, "primary", "reload after rollover primary")
    eq(store2.data.date, "2026-12-18", "disk date after rollover")
    eq(seq(titles(store2.data.archive[1].tasks)), "Open2|doneOn17|doneOn18", "disk archive after rollover")

    h.now = "2026-12-19"
    store2:checkRollover()
    eq(seq(titles(store2.data.archive[1].tasks)), "Open2|doneOn17|doneOn18", "12-17 archive kept next day")
    eq(store2.data.archive[2].date, "2026-12-18", "12-18 archive added")
    eq(seq(titles(store2.data.archive[2].tasks)), "newDayDone", "12-18 archive contents")
end

-- Rollover with no completed still updates date and prunes archive
do
    local h = newHarness({ now = "2026-01-01" })
    local store = h.newStore()
    store:addTask("old", 25, { done = true })
    store:clearCompleted()
    h.now = "2026-02-15"
    local r, s = store:checkRollover()
    ok(r and s, "empty-completed rollover")
    eq(store.data.date, "2026-02-15", "empty-completed date updated")
    eq(#store.data.archive, 0, "old archive pruned on rollover")
end

-- ---------------------------------------------------------------------------
-- Atomic save, backup, recovery
-- ---------------------------------------------------------------------------
do
    local h = newHarness()
    local store = h.newStore()
    local initial = h.files[TARGET]
    store:addTask("A", 25)
    eq(h.files[BAK], initial, "first mutation backs up the initial store file")
    local json1 = h.files[TARGET]

    store:addTask("B", 30)
    eq(h.files[BAK], json1, "backup holds previous valid file")
    local json2 = h.files[TARGET]
    ok(json2 ~= json1, "target changed")
    eq(h.files[TMP], nil, "no tmp after save")
    eq(Json.decode(h.files[TARGET]).open[2].title, "B", "target has B")

    -- Corrupt primary must never overwrite a good backup
    h.files[TARGET] = "{not valid json"
    store:addTask("C", 45)
    eq(h.files[BAK], json1, "corrupt primary does not overwrite backup")
    local disk = Json.decode(h.files[TARGET])
    ok(disk ~= nil, "primary rewritten valid after save")
    eq(seq(titles(disk.open)), "A|B|C", "primary has all tasks")
    eq(seq(titles(Json.decode(h.files[BAK]).open)), "A", "backup still holds A")

    -- Recovery: corrupt primary + valid backup
    h.files[TARGET] = "garbage"
    local store2 = h.newStore()
    eq(store2.load_status, "recovered", "recovered from backup")
    eq(seq(titles(store2.data.open)), "A", "recovered data from backup")
    ok(Json.decode(h.files[TARGET]) ~= nil, "primary repaired")
    eq(seq(titles(Json.decode(h.files[TARGET]).open)), "A", "repaired primary contents")
    eq(h.files[BAK], json1, "backup unchanged by repair")

    -- Subsequent normal save after recovery
    store2:addTask("D", 25)
    eq(seq(titles(Json.decode(h.files[TARGET]).open)), "A|D", "save after recovery")
    eq(h.files[BAK], json1, "backup updated from repaired primary on next save")
    eq(seq(titles(Json.decode(h.files[BAK]).open)), "A", "backup previous repaired content")

    -- Both corrupt: fresh store
    h.files[TARGET] = "nope"
    h.files[BAK] = "also nope"
    local store3 = h.newStore()
    eq(store3.load_status, "fresh", "both corrupt -> fresh")
    eq(seq(titles(store3.data.open)), "", "fresh empty open")
    ok(Json.decode(h.files[TARGET]) ~= nil, "fresh primary written")
    -- Stale invalid backup does not break later reload
    local store4 = h.newStore()
    eq(store4.load_status, "primary", "reload after fresh primary")

    -- Primary valid takes precedence over backup
    h.files[TARGET] = Json.encode({ version = 1, date = "2026-12-18", open = { { id = 7, title = "Primary", estimate = 25 } }, completed = {}, archive = {} })
    h.files[BAK] = Json.encode({ version = 1, date = "2026-12-18", open = { { id = 8, title = "Backup", estimate = 25 } }, completed = {}, archive = {} })
    local store5 = h.newStore()
    eq(store5.load_status, "primary", "primary precedence status")
    eq(seq(titles(store5.data.open)), "Primary", "primary precedence data")
    eq(store5.data.next_id, 8, "primary next_id recomputed")
end

-- Save failures leave target untouched and temp cleaned
do
    local h = newHarness()
    local store = h.newStore()
    store:addTask("A", 25)
    store:addTask("B", 30)
    local good_target = h.files[TARGET]
    local good_bak = h.files[BAK]

    h.fs.fail_write = true
    local r = store:addTask("C", 45)
    eq(r.save_ok, false, "write failure reported")
    eq(r.save_err, "disk full", "write failure message")
    eq(r.task.title, "C", "mutation kept in memory on failure")
    eq(h.files[TARGET], good_target, "target untouched on write failure")
    eq(h.files[TMP], nil, "tmp removed on write failure")
    eq(h.files[BAK], good_bak, "backup untouched on write failure")

    h.fs.fail_write = false
    local r2 = store:addTask("D", 10)
    eq(r2.save_ok, true, "save works again")
    eq(seq(titles(Json.decode(h.files[TARGET]).open)), "A|B|C|D", "memory changes persisted on next successful save")

    local before_rename = h.files[TARGET]
    h.fs.fail_rename = true
    local r3 = store:deleteTask(1)
    eq(r3.save_ok, false, "rename failure reported")
    eq(r3.save_err, "rename denied", "rename failure message")
    eq(h.files[TARGET], before_rename, "target untouched on rename failure")
    eq(h.files[TMP], nil, "tmp removed on rename failure")
    h.fs.fail_rename = false

    -- Backup write failure should not prevent primary save
    local before_backup = h.files[BAK]
    h.fs.fail_write_filter = function(path) return path:match("%.bak%.tmp$") end
    local r4 = store:addTask("E", 20)
    eq(r4.save_ok, true, "primary save succeeds despite backup failure")
    ok(h.files[TARGET] ~= before_rename, "primary updated despite backup failure")
    eq(h.files[BAK], before_backup, "old backup retained on backup failure")
    eq(h.files[DIR .. "/tasks.json.bak.tmp"], nil, "bak tmp cleaned")
    h.fs.fail_write_filter = nil

    -- Readback verification failure
    local before_verify = h.files[TARGET]
    h.fs.corrupt_tmp_read = true
    local r5 = store:addTask("F", 20)
    eq(r5.save_ok, false, "readback mismatch reported")
    ok(r5.save_err:match("verify"), "readback mismatch message")
    eq(h.files[TARGET], before_verify, "target untouched on verification failure")
    eq(h.files[TMP], nil, "tmp removed on verification failure")
    h.fs.corrupt_tmp_read = false

    -- Encode errors are caught
    local bad_codec = {
        encode = function() error("boom encode") end,
        decode = Json.decode,
    }
    local store_bad = h.newStore({ codec = bad_codec })
    local r6 = store_bad:addTask("G", 20)
    eq(r6.save_ok, false, "encode error reported")
    ok(tostring(r6.save_err):match("boom encode"), "encode error propagated")

    -- fs.write returning false
    local orig_write = h.fs.write
    h.fs.write = function() return false, "read-only fs" end
    local r7 = h.newStore():addTask("H", 20)
    eq(r7.save_ok, false, "write false reported")
    eq(r7.save_err, "read-only fs", "write false message")
    h.fs.write = orig_write
end

-- ---------------------------------------------------------------------------
-- Normalisation tolerance
-- ---------------------------------------------------------------------------
do
    local h = newHarness({ now = "2026-12-18" })
    local raw = {
        version = 99,
        date = "not-a-date",
        next_id = 999,
        ignored = true,
        open = {
            "junk",
            { title = "   " },
            { id = 5, title = "  Alpha   one ", estimate = -4 },
            { id = 5, title = "Beta", estimate = 99999 },
            { id = 2, title = "Gamma", estimate = "30" },
            { title = "Delta" },
            { id = 2, title = "Epsilon", estimate = 2.6 },
            { id = "7", title = "Zeta", estimate = 12.2 },
        },
        completed = {
            { id = 5, title = "Done A", estimate = 30, done_at = "2026-12-17 10:00:00" },
            { title = "Done B" },
            { id = -1, title = "Done C", estimate = 60, done_at = 12345 },
            { id = 3, title = "" },
        },
        archive = {
            { date = "2026-12-17", tasks = { { id = 1, title = "Arch A", estimate = 25, done_at = "x" } } },
            { date = "2026-12-17", tasks = { { id = 1, title = "Arch B", estimate = 30 } } },
            { date = "2026-11-19", tasks = { { id = 1, title = "Cutoff", estimate = 10 } } },
            { date = "2026-11-18", tasks = { { id = 1, title = "TooOld", estimate = 10 } } },
            { date = "bad-date", tasks = { { id = 1, title = "BadDate", estimate = 10 } } },
            { date = "2026-12-16", tasks = { { title = "   " } } },
            { date = "2026-12-15", tasks = "nope" },
            "junk",
            { date = "2026-12-10", tasks = { { id = 4, title = " Arch C ", estimate = -9 }, "junk", { title = "Arch D" } } },
        },
    }
    h.files[TARGET] = Json.encode(raw)
    local store = h.newStore()
    eq(store.load_status, "primary", "normalize primary")
    local d = store.data
    eq(d.version, 1, "normalize version")
    eq(d.date, "2026-12-18", "invalid date falls back to today")
    eq(d.next_id, 10, "next_id recomputed from max open id + assigned")

    local names, ids, ests = {}, {}, {}
    for i, t in ipairs(d.open) do
        names[i], ids[i], ests[i] = t.title, t.id, t.estimate
    end
    eq(seq(names), "Alpha one|Beta|Gamma|Delta|Epsilon|Zeta", "normalized open titles")
    eq(seq(ids), "5|6|2|7|8|9", "normalized open ids unique and deterministic")
    eq(seq(ests), "0|1440|25|25|3|12", "normalized estimates clamped/default/rounded")
    for _, t in ipairs(d.open) do ok(t.done_at == nil, "open has no done_at") end

    eq(seq(titles(d.completed)), "Done A|Done B|Done C", "normalized completed titles")
    eq(seq({ d.completed[1].id, d.completed[2].id, d.completed[3].id }), "5|6|7", "completed ids assigned uniquely within completed")
    -- Completed sanitisation is independent of open; max numeric id inside completed is 5 -> next 6,7 etc, then remap? verify uniqueness only
    local seen = {}
    for _, t in ipairs(d.completed) do
        ok(not seen[t.id], "completed id unique " .. tostring(t.id))
        seen[t.id] = true
    end
    eq(d.completed[1].done_at, "2026-12-17 10:00:00", "done_at preserved string")
    eq(d.completed[2].done_at, nil, "missing done_at")
    eq(d.completed[3].done_at, nil, "numeric done_at dropped")
    eq(d.completed[1].estimate, 30, "completed estimate kept")
    eq(d.completed[2].estimate, 25, "completed default estimate")
    eq(d.completed[3].estimate, 60, "completed estimate C")
    eq(d.completed[3].title, "Done C", "completed C kept")

    local adates = {}
    for _, e in ipairs(d.archive) do adates[#adates + 1] = e.date end
    eq(seq(adates), "2026-11-19|2026-12-10|2026-12-17", "archive sorted, merged dates, pruned, empty skipped")
    eq(seq(titles(d.archive[1].tasks)), "Cutoff", "cutoff entry kept")
    eq(seq(titles(d.archive[2].tasks)), "Arch C|Arch D", "archive entry normalized titles")
    eq(seq(titles(d.archive[3].tasks)), "Arch A|Arch B", "duplicate-date archive entries merged")
    eq(d.archive[2].tasks[1].estimate, 0, "archive estimate clamped")
    eq(d.archive[2].tasks[2].estimate, 25, "archive default estimate")

    -- Bad root objects are rejected
    h.files[TARGET] = "{}"
    h.files[BAK] = Json.encode({ hello = "world" })
    local store_reject = h.newStore()
    eq(store_reject.load_status, "fresh", "unrecognised object rejected -> fresh")
    eq(#store_reject.data.open, 0, "fresh empty after rejection")

    h.files[TARGET] = "[]"
    h.files[BAK] = nil
    eq(h.newStore().load_status, "fresh", "JSON array root rejected")

    -- Version-only object is accepted tolerantly
    h.files[TARGET] = Json.encode({ version = 1 })
    local store_v = h.newStore()
    eq(store_v.load_status, "primary", "version-only accepted")
    eq(store_v.data.date, "2026-12-18", "version-only gets today")
    eq(store_v.data.next_id, 1, "version-only next_id 1")

    -- A fresh file created for the first time with codec failure should not crash construction
    local bad_codec = { encode = function() error("no encode") end, decode = Json.decode }
    h.files[TARGET] = nil
    h.files[BAK] = nil
    local store_fail = nil
    local ok_construct, err_construct = pcall(function() store_fail = h.newStore({ codec = bad_codec }) end)
    ok(ok_construct, "construction survives save failure: " .. tostring(err_construct))
    if store_fail then eq(store_fail.load_status, "fresh", "failed save still fresh in memory") end
end

-- ---------------------------------------------------------------------------
-- Unicode / escaping round trip
-- ---------------------------------------------------------------------------
do
    local h = newHarness()
    local store = h.newStore()
    local title = 'Café "review" \\ path\t— 日本語'
    local r = store:addTask(title, 25)
    eq(r.task.title, 'Café "review" \\ path — 日本語', "unicode/escape title saved normalized")
    local store2 = h.newStore()
    eq(store2.data.open[1].title, 'Café "review" \\ path — 日本語', "unicode/escape title round-trips through JSON")
end

print(string.format("todo_store tests: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
