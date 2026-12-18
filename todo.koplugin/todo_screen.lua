--[[
todo_screen.lua - Todo screens.

TodoScreen     Editable list: tap the box to complete (with Undo), tap a row to
               edit, collapsible Completed section, paging by swipe.
TodoEditor     Full-screen add / edit form (title, estimate, priority, status).
TodoReorder    Priority editor with explicit up/down arrows (autosaves).
TodoDashboard  Read-only open-task dashboard painted on the sleep screen.

All layout is in design pixels for a 1236px-wide Paperwhite, scaled by
Theme.scale(w, h), and is recomputed on every paint so rotation just works.
]]

local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local Event = require("ui/event")
local InfoMessage = require("ui/widget/infomessage")
local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local SpinWidget = require("ui/widget/spinwidget")
local UIManager = require("ui/uimanager")
local Store = require("todo_store")
local Theme = require("todo_theme")
local Toast = require("todo_undo")
local logger = require("logger")

local Screen = Device.screen
local C = Theme.C
local INK, PAPER, GRAY = C.ink, C.paper, C.gray

local TodoEditor, TodoReorder -- forward declarations (used by TodoScreen)

local function P(px, s) return math.max(10, math.floor(px * s + 0.5)) end
local function ceil(v) return math.ceil(v) end

local function reportSaveError(res)
    local msg = tostring(res.save_err or "unknown error")
    logger.warn("todo: save failed:", msg)
    Theme.notify("Could not save tasks: " .. msg)
end

local function checkSave(res)
    if res and res.save_ok == false then reportSaveError(res) end
    return res
end

--------------------------------------------------------------------------------
-- Base widget: hit regions, tap dispatch, rotation handling
--------------------------------------------------------------------------------

local Base = InputContainer:extend{
    is_todo = true,
    covers_fullscreen = true,
    modal = false,
}

function Base:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = self.dimen } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    if Device:hasKeys() then
        self.key_events = { Back = { { "Back" } } }
    end
    self.hits = {}
    if self.setup then self:setup() end
end

function Base:onSetDimensions()
    self.dimen.w, self.dimen.h = Screen:getWidth(), Screen:getHeight()
    UIManager:setDirty(self, "full")
end

-- Another widget (FileManager / ReaderUI) performs the actual rotation; resync
-- our size once it has settled.
function Base:onSetRotationMode()
    UIManager:nextTick(function() self:onSetDimensions() end)
end

function Base:onBack() return self:onClose() end

function Base:onClose()
    UIManager:close(self)
    if self.on_done then self.on_done() end
    return true
end

function Base:refresh(mode)
    UIManager:setDirty(self, mode or "ui")
end

-- Register a tap region; first registered match wins.
function Base:hit(x, y, w, h, fn)
    self.hits[#self.hits + 1] = { x = x, y = y, w = w, h = h, fn = fn }
end

function Base:onTap(_, ges)
    -- The Undo toast never stops event propagation, so the tap that triggered
    -- Undo also arrives here; swallow it.
    if self.skip_ges and self.skip_ges == ges then
        self.skip_ges = nil
        return true
    end
    local px, py = ges.pos.x, ges.pos.y
    for _, hit in ipairs(self.hits) do
        if px >= hit.x and px < hit.x + hit.w and py >= hit.y and py < hit.y + hit.h then
            hit.fn()
            return true
        end
    end
    return true
end

function Base:onSwipe(_, ges)
    if self.onSwipeGesture then return self:onSwipeGesture(ges) end
    return true
end

-- Shared painting --------------------------------------------------------------

local function estimatePill(bb, task, x_right, cy, s)
    local text = Store.formatEstimate(task.estimate)
    local pw, ph = Theme.textWidth(text, P(26, s), false) + 44 * s, 52 * s
    Theme.pill(bb, x_right - pw, cy - ph / 2, pw, ph, text, s, { font_px = 26 })
    return pw
end

local function drawProgress(bb, x, y, w, h, frac)
    Theme.paintRoundedRect(bb, x, y, w, h, C.line, h / 2)
    if frac > 0 then
        Theme.paintRoundedRect(bb, x, y, math.max(h, w * frac), h, INK, h / 2)
    end
end

local function drawLabel(bb, text, x, y, s)
    Theme.textLeft(bb, text, P(24, s), x, y, C.muted, true)
end

--------------------------------------------------------------------------------
-- List screen
--------------------------------------------------------------------------------

local TodoScreen = Base:extend{
    name = "TodoScreen",
    store = nil,
    page = 1,
    show_completed = false,
}

local ROW_H = 112
local LIST_TOP = 330
local VERSION = "0.1.0"
local BTN_H = 108

function TodoScreen:items()
    local data = self.store.data
    local items = {}
    for _, t in ipairs(data.open) do items[#items + 1] = { kind = "open", task = t } end
    if #data.completed > 0 then
        items[#items + 1] = { kind = "completed_header", count = #data.completed }
        if self.show_completed then
            for _, t in ipairs(data.completed) do items[#items + 1] = { kind = "done", task = t } end
        end
    end
    return items
end

function TodoScreen:paintTo(bb, x, y)
    local w, h = Screen:getWidth(), Screen:getHeight()
    local s = Theme.scale(w, h)
    bb:paintRect(x, y, w, h, PAPER)
    self.hits = {}
    local data = self.store.data
    local pad = 60 * s

    -- Status row: clock left, battery right
    Theme.textLeft(bb, Theme.getTimeString(), P(26, s), pad, 46 * s, GRAY, false)
    local pct = Theme.getBatteryPercent()
    if pct then
        local bx = w - pad - 44 * s
        Theme.drawBattery(bb, bx, 36 * s, s, pct)
        Theme.textRight(bb, pct .. "%", P(24, s), bx - 12 * s, 46 * s, GRAY, false)
    end

    -- Header
    Theme.textLeft(bb, "Today", P(66, s), pad, 125 * s, INK, true)
    Theme.textLeft(bb, Theme.formatDateLong(), P(30, s), pad, 190 * s, GRAY, false)
    Theme.drawKebab(bb, w - 84 * s, 125 * s, s, GRAY)
    self:hit(w - 150 * s, 70 * s, 150 * s, 120 * s, function() self:openMenu() end)
    local cx, cy, cr = w - 190 * s, 125 * s, 18 * s
    local sw = math.max(3, 4 * s)
    Theme.drawSegment(bb, cx - cr, cy - cr, cx + cr, cy + cr, sw, INK)
    Theme.drawSegment(bb, cx - cr, cy + cr, cx + cr, cy - cr, sw, INK)
    self:hit(w - 250 * s, 70 * s, 100 * s, 120 * s, function() self:onClose() end)

    local open_n, done_n = #data.open, #data.completed
    local total = open_n + done_n
    Theme.textLeft(bb, string.format("%d open  ·  %s", open_n, Store.formatEstimate(Store.sumEstimates(data.open))),
        P(28, s), pad, 250 * s, INK, false)
    Theme.textRight(bb, string.format("%d of %d done", done_n, total), P(28, s), w - pad, 250 * s, GRAY, false)
    drawProgress(bb, pad, 282 * s, w - 2 * pad, 7 * s, total > 0 and done_n / total or 0)

    -- Buttons + hint
    local by = h - (BTN_H + 40) * s
    local gap = 20 * s
    local avail = w - 2 * pad - 2 * gap
    local w_add, w_other = avail * 0.4, avail * 0.3
    Theme.drawButton(bb, pad, by, w_add, BTN_H * s, { label = "Add task", primary = true, icon = "plus", s = s })
    Theme.drawButton(bb, pad + w_add + gap, by, w_other, BTN_H * s, { label = "Reorder", icon = "reorder", s = s })
    Theme.drawButton(bb, pad + w_add + w_other + 2 * gap, by, w_other, BTN_H * s, { label = "Sleep", icon = "moon", s = s })
    self:hit(pad, by, w_add, BTN_H * s, function() self:addTask() end)
    self:hit(pad + w_add + gap, by, w_other, BTN_H * s, function() self:reorder() end)
    self:hit(pad + w_add + w_other + 2 * gap, by, w_other, BTN_H * s, function()
        UIManager:nextTick(function() Device:onPowerEvent("Suspend") end)
    end)

    -- Rows (paged)
    local list_top = LIST_TOP * s
    local hint_y = by - 36 * s
    local area = hint_y - 28 * s - list_top
    local per = math.max(1, math.floor(area / (ROW_H * s)))
    local items = self:items()
    local pages = math.max(1, ceil(#items / per))
    if self.page > pages then self.page = pages end
    self.pages = pages

    local rh = ROW_H * s
    local ry = list_top
    for i = (self.page - 1) * per + 1, math.min(#items, self.page * per) do
        local it = items[i]
        local cy = ry + rh / 2
        if it.kind == "open" or it.kind == "done" then
            local done = it.kind == "done"
            Theme.drawCheckbox(bb, pad, cy - 22 * s, 44 * s, done)
            local pw = estimatePill(bb, it.task, w - pad, cy, s)
            Theme.textLeft(bb, it.task.title, P(36, s), pad + 78 * s, cy, done and C.muted or INK, false,
                w - 2 * pad - 78 * s - pw - 24 * s)
            local id = it.task.id
            if done then
                self:hit(0, ry, pad + 110 * s, rh, function() self:uncomplete(id) end)
            else
                self:hit(0, ry, pad + 110 * s, rh, function() self:complete(id) end)
                self:hit(pad + 110 * s, ry, w - pad - 110 * s, rh, function() self:editTask(id) end)
            end
        else
            Theme.drawCheckbox(bb, pad + 6 * s, cy - 16 * s, 32 * s, true)
            Theme.textLeft(bb, string.format("Completed (%d)", it.count), P(30, s), pad + 78 * s, cy, GRAY, false)
            Theme.drawChevron(bb, w - pad - 14 * s, cy, self.show_completed and "up" or "down", 12 * s, GRAY, math.max(2, 3 * s))
            self:hit(0, ry, w, rh, function()
                self.show_completed = not self.show_completed
                self:refresh()
            end)
        end
        bb:paintRect(pad, ry + rh - 1, w - 2 * pad, math.max(1, s), C.line)
        ry = ry + rh
    end
    if #items == 0 then
        Theme.textLeft(bb, "Nothing here yet. Tap Add task.", P(34, s), pad, list_top + 60 * s, GRAY, false)
    end

    local hint = "Tap a task to edit  ·  tap the box to complete"
    if pages > 1 then hint = string.format("Page %d of %d  ·  swipe to turn", self.page, pages) end
    Theme.textLeft(bb, hint, P(24, s), pad, hint_y, C.muted, false, w - 2 * pad)
end

function TodoScreen:onSwipeGesture(ges)
    local h = Screen:getHeight()
    if ges.direction == "south" and ges.pos.y < h * 0.15 then
        return self:onClose()
    elseif ges.direction == "west" and self.page < (self.pages or 1) then
        self.page = self.page + 1
        self:refresh()
    elseif ges.direction == "east" and self.page > 1 then
        self.page = self.page - 1
        self:refresh()
    end
    return true
end

function TodoScreen:showToast(res)
    if self.toast then self.toast:dismiss() end
    self.toast = Toast:new{
        on_action = function(ges)
            self.skip_ges = ges
            checkSave(self.store:restoreTask(res))
            self:refresh()
        end,
        on_dismiss = function() self.toast = nil end,
    }
    UIManager:show(self.toast)
end

function TodoScreen:complete(id)
    local res = self.store:completeTask(id)
    if not res then return end
    checkSave(res)
    self:refresh()
    self:showToast(res)
end

function TodoScreen:uncomplete(id)
    checkSave(self.store:uncompleteTask(id))
    self:refresh()
end

function TodoScreen:openMenu()
    local dialog
    local function item(text, fn)
        return { { text = text, callback = function() UIManager:close(dialog); fn() end } }
    end
    local buttons = {
        item("Rotate screen", function() self:rotate() end),
    }
    local n = #self.store.data.completed
    if n > 0 then
        buttons[#buttons + 1] = item(string.format("Clear completed (%d)", n), function() self:clearCompleted() end)
    end
    buttons[#buttons + 1] = item("About Todo", function()
        UIManager:show(InfoMessage:new{
            text = "Todo " .. VERSION .. "\nA daily to-do list with a sleep-screen dashboard.\nLicense: AGPL-3.0",
        })
    end)
    buttons[#buttons + 1] = item("Close Todo", function() self:onClose() end)
    dialog = ButtonDialog:new{ buttons = buttons }
    UIManager:show(dialog)
end

function TodoScreen:rotate()
    local mode = Screen:getRotationMode()
    local target = (mode % 2 == 1) and Screen.DEVICE_ROTATED_UPRIGHT or Screen.DEVICE_ROTATED_COUNTER_CLOCKWISE
    UIManager:broadcastEvent(Event:new("SetRotationMode", target))
end

function TodoScreen:clearCompleted()
    UIManager:show(ConfirmBox:new{
        text = "Archive all completed tasks?\nThey are removed from this list.",
        ok_text = "Clear",
        ok_callback = function()
            checkSave(self.store:clearCompleted())
            self.show_completed = false
            self:refresh()
        end,
    })
end

function TodoScreen:addTask()
    UIManager:show(TodoEditor:new{ store = self.store, on_done = function() self:refresh() end })
end

function TodoScreen:editTask(id)
    UIManager:show(TodoEditor:new{ store = self.store, task_id = id, on_done = function() self:refresh() end })
end

function TodoScreen:reorder()
    UIManager:show(TodoReorder:new{ store = self.store, on_done = function() self:refresh() end })
end

--------------------------------------------------------------------------------
-- Editor
--------------------------------------------------------------------------------

TodoEditor = Base:extend{
    name = "TodoEditor",
    store = nil,
    task_id = nil, -- nil = add mode
}

function TodoEditor:setup()
    local store = self.store
    self.title, self.estimate = "", Store.DEFAULT_ESTIMATE
    self.n_open = #store.data.open
    if self.task_id then
        local task, list_name, index = store:findTask(self.task_id)
        if not task then
            UIManager:nextTick(function() self:onClose() end)
            return
        end
        self.title = task.title
        self.estimate = task.estimate
        self.was_done = list_name == "completed"
        self.done = self.was_done
        self.pos = (not self.was_done) and index or nil
        self.orig_pos = self.pos
    else
        UIManager:nextTick(function() self:editTitle() end)
    end
end

function TodoEditor:editTitle()
    local dialog
    dialog = InputDialog:new{
        title = "Task",
        input = self.title,
        buttons = {{
            { text = "Cancel", callback = function() UIManager:close(dialog) end },
            { text = "OK", is_enter_default = true, callback = function()
                self.title = dialog:getInputText()
                UIManager:close(dialog)
                self:refresh()
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function TodoEditor:customEstimate()
    UIManager:show(SpinWidget:new{
        title_text = "Custom estimate",
        value = self.estimate,
        value_min = 1,
        value_max = Store.MAX_ESTIMATE,
        value_step = 5,
        value_hold_step = 30,
        unit = "min",
        ok_text = "Set",
        callback = function(spin)
            self.estimate = math.floor(spin.value + 0.5)
            self:refresh()
        end,
    })
end

function TodoEditor:save()
    local store = self.store
    if self.task_id then
        local res, err = store:updateTask(self.task_id, { title = self.title, estimate = self.estimate })
        if not res then return Theme.notify(err or "Could not save") end
        checkSave(res)
        if not self.was_done and not self.done and self.pos and self.pos ~= self.orig_pos then
            checkSave(store:setOpenPosition(self.task_id, self.pos))
        end
        if self.done and not self.was_done then
            checkSave(store:completeTask(self.task_id))
        elseif self.was_done and not self.done then
            checkSave(store:uncompleteTask(self.task_id))
        end
    else
        local res, err = store:addTask(self.title, self.estimate)
        if not res then return Theme.notify(err or "Could not add task") end
        checkSave(res)
    end
    self:onClose()
end

function TodoEditor:delete()
    UIManager:show(ConfirmBox:new{
        text = "Delete this task?",
        ok_text = "Delete",
        ok_callback = function()
            checkSave(self.store:deleteTask(self.task_id))
            self:onClose()
        end,
    })
end

function TodoEditor:paintTo(bb, x, y)
    local w, h = Screen:getWidth(), Screen:getHeight()
    local s = Theme.scale(w, h)
    bb:paintRect(x, y, w, h, PAPER)
    self.hits = {}
    local pad = 60 * s
    local editing = self.task_id ~= nil

    -- Top bar
    Theme.textLeft(bb, "Cancel", P(30, s), pad, 90 * s, GRAY, false)
    self:hit(0, 0, 300 * s, 170 * s, function() self:onClose() end)
    Theme.textCenter(bb, editing and "Edit task" or "New task", P(34, s), w / 2, 90 * s, INK, true)
    bb:paintRect(pad, 150 * s, w - 2 * pad, math.max(1, s), C.line)

    -- Title field
    local fy = 190
    drawLabel(bb, "TASK", pad, fy * s, s)
    local box_y, box_h = (fy + 30) * s, 104 * s
    Theme.paintRoundedRect(bb, pad, box_y, w - 2 * pad, box_h, C.white, 12 * s)
    Theme.paintBorder(bb, pad, box_y, w - 2 * pad, box_h, math.max(2, 3 * s), INK, 12 * s)
    local shown = self.title ~= "" and self.title or "Tap to enter a title"
    Theme.textLeft(bb, shown, P(36, s), pad + 28 * s, box_y + box_h / 2, self.title ~= "" and INK or C.muted, false,
        w - 2 * pad - 56 * s)
    self:hit(pad, box_y, w - 2 * pad, box_h, function() self:editTitle() end)
    Theme.textLeft(bb, "Tap the title to open KOReader's keyboard", P(22, s), pad, box_y + box_h + 34 * s, C.muted, false)

    -- Estimate pills
    local ey = box_y + box_h + 100 * s
    drawLabel(bb, "TIME ESTIMATE", pad, ey, s)
    local py_, ph = ey + 30 * s, 76 * s
    local px_ = pad
    local is_preset = false
    local function pill(label, selected, fn)
        local pw = Theme.textWidth(label, P(28, s), selected) + 70 * s
        if selected then
            Theme.paintRoundedRect(bb, px_, py_, pw, ph, INK, ph / 2)
            Theme.textCenter(bb, label, P(28, s), px_ + pw / 2, py_ + ph / 2, C.white, true)
        else
            Theme.paintRoundedRect(bb, px_, py_, pw, ph, C.white, ph / 2)
            Theme.paintBorder(bb, px_, py_, pw, ph, math.max(2, 2 * s), INK, ph / 2)
            Theme.textCenter(bb, label, P(28, s), px_ + pw / 2, py_ + ph / 2, INK, false)
        end
        self:hit(px_, py_, pw, ph, fn)
        px_ = px_ + pw + 16 * s
    end
    for _, m in ipairs(Store.PRESETS) do
        local sel = self.estimate == m
        if sel then is_preset = true end
        pill(Store.formatEstimate(m), sel, function() self.estimate = m; self:refresh() end)
    end
    pill(is_preset and "Custom…" or Store.formatEstimate(self.estimate), not is_preset, function() self:customEstimate() end)

    local cy = py_ + ph + 70 * s

    -- Priority
    if editing and self.pos then
        drawLabel(bb, "PRIORITY", pad, cy, s)
        local by_, bh = cy + 30 * s, 96 * s
        Theme.paintRoundedRect(bb, pad, by_, w - 2 * pad, bh, C.white, 12 * s)
        Theme.paintBorder(bb, pad, by_, w - 2 * pad, bh, math.max(2, 2 * s), C.line, 12 * s)
        Theme.textLeft(bb, string.format("Position %d of %d", self.pos, self.n_open), P(30, s), pad + 28 * s, by_ + bh / 2, INK, false)
        local bx = w - pad - 90 * s
        local can_up, can_down = self.pos > 1, self.pos < self.n_open
        Theme.drawArrow(bb, bx - 70 * s, by_ + bh / 2, "up", 14 * s, can_up and INK or C.disabled_arrow, math.max(2, 3 * s))
        Theme.drawArrow(bb, bx + 10 * s, by_ + bh / 2, "down", 14 * s, can_down and INK or C.disabled_arrow, math.max(2, 3 * s))
        self:hit(bx - 120 * s, by_, 100 * s, bh, function()
            if can_up then self.pos = self.pos - 1; self:refresh() end
        end)
        self:hit(bx - 20 * s, by_, 100 * s, bh, function()
            if can_down then self.pos = self.pos + 1; self:refresh() end
        end)
        cy = by_ + bh + 70 * s
    end

    -- Status
    if editing then
        drawLabel(bb, "STATUS", pad, cy, s)
        local sy = cy + 40 * s
        Theme.drawCheckbox(bb, pad, sy, 44 * s, self.done)
        Theme.textLeft(bb, "Mark as done", P(32, s), pad + 66 * s, sy + 22 * s, INK, false)
        self:hit(pad, sy - 20 * s, w - 2 * pad, 84 * s, function() self.done = not self.done; self:refresh() end)
    end

    -- Footer: delete + save
    local save_h = 108 * s
    local save_y = h - save_h - 40 * s
    if editing then
        local dy = save_y - 70 * s
        local label = "Delete task"
        local tw = Theme.textWidth(label, P(28, s), false)
        Theme.drawTrash(bb, w / 2 - tw / 2 - 30 * s, dy, 13 * s, GRAY, s)
        Theme.textCenter(bb, label, P(28, s), w / 2 + 14 * s, dy, GRAY, false)
        self:hit(w / 2 - 200 * s, dy - 40 * s, 400 * s, 80 * s, function() self:delete() end)
    end
    Theme.drawButton(bb, pad, save_y, w - 2 * pad, save_h, { label = editing and "Save changes" or "Add task", primary = true, s = s })
    self:hit(pad, save_y, w - 2 * pad, save_h, function() self:save() end)
end

--------------------------------------------------------------------------------
-- Reorder
--------------------------------------------------------------------------------

TodoReorder = Base:extend{
    name = "TodoReorder",
    store = nil,
    page = 1,
}

function TodoReorder:paintTo(bb, x, y)
    local w, h = Screen:getWidth(), Screen:getHeight()
    local s = Theme.scale(w, h)
    bb:paintRect(x, y, w, h, PAPER)
    self.hits = {}
    local pad = 60 * s
    local open = self.store.data.open

    Theme.textLeft(bb, "Reorder tasks", P(44, s), pad, 95 * s, INK, true)
    bb:paintRect(pad, 150 * s, w - 2 * pad, math.max(1, s), C.line)
    Theme.textLeft(bb, "Top = highest priority. Use the arrows to move tasks.", P(24, s), pad, 190 * s, C.muted, false, w - 2 * pad)

    local done_h = 108 * s
    local done_y = h - done_h - 40 * s
    Theme.textCenter(bb, "Changes save automatically", P(22, s), w / 2, done_y - 36 * s, C.muted, false)
    Theme.drawButton(bb, pad, done_y, w - 2 * pad, done_h, { label = "Done", primary = true, s = s })
    self:hit(pad, done_y, w - 2 * pad, done_h, function() self:onClose() end)

    local top = 230 * s
    local row_h, gap = 104 * s, 12 * s
    local area = done_y - 80 * s - top
    local per = math.max(1, math.floor(area / (row_h + gap)))
    local pages = math.max(1, ceil(#open / per))
    if self.page > pages then self.page = pages end
    self.pages = pages

    local ry = top
    for i = (self.page - 1) * per + 1, math.min(#open, self.page * per) do
        local task = open[i]
        Theme.paintRoundedRect(bb, pad, ry, w - 2 * pad, row_h, C.white, 12 * s)
        Theme.paintBorder(bb, pad, ry, w - 2 * pad, row_h, math.max(1, 2 * s), C.line, 12 * s)
        local cy = ry + row_h / 2
        Theme.textLeft(bb, tostring(i), P(26, s), pad + 24 * s, cy, C.muted, false)

        local bsz = 76 * s
        local bx_down = w - pad - 24 * s - bsz
        local bx_up = bx_down - 16 * s - bsz
        local by_ = cy - bsz / 2
        Theme.textRight(bb, Store.formatEstimate(task.estimate), P(24, s), bx_up - 24 * s, cy, GRAY, false)
        Theme.textLeft(bb, task.title, P(34, s), pad + 80 * s, cy, INK, false, bx_up - 24 * s - 90 * s - (pad + 80 * s))

        local id = task.id
        local function arrowBtn(bx, dir, enabled)
            Theme.paintRoundedRect(bb, bx, by_, bsz, bsz, enabled and C.white or C.disabled_fill, 10 * s)
            Theme.paintBorder(bb, bx, by_, bsz, bsz, math.max(2, 2 * s), enabled and INK or C.line, 10 * s)
            Theme.drawArrow(bb, bx + bsz / 2, cy, dir, 13 * s, enabled and INK or C.disabled_arrow, math.max(2, 3 * s))
            if enabled then
                self:hit(bx - 6 * s, ry, bsz + 12 * s, row_h, function()
                    checkSave(self.store:moveTask(id, dir == "up" and -1 or 1))
                    self:refresh()
                end)
            end
        end
        arrowBtn(bx_up, "up", i > 1)
        arrowBtn(bx_down, "down", i < #open)
        ry = ry + row_h + gap
    end
    if #open == 0 then
        Theme.textLeft(bb, "No open tasks to reorder.", P(34, s), pad, top + 50 * s, GRAY, false)
    end
    if pages > 1 then
        Theme.textCenter(bb, string.format("Page %d of %d  ·  swipe to turn", self.page, pages), P(22, s), w / 2, done_y - 70 * s, C.muted, false)
    end
end

function TodoReorder:onSwipeGesture(ges)
    if ges.direction == "west" and self.page < (self.pages or 1) then
        self.page = self.page + 1
        self:refresh()
    elseif ges.direction == "east" and self.page > 1 then
        self.page = self.page - 1
        self:refresh()
    end
    return true
end

--------------------------------------------------------------------------------
-- Read-only sleep dashboard
--------------------------------------------------------------------------------

local TodoDashboard = InputContainer:extend{
    name = "TodoDashboard",
    store = nil,
}

function TodoDashboard:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
end

function TodoDashboard:getSize() return self.dimen end

function TodoDashboard:paintTo(bb, x, y)
    local w, h = self.dimen.w, self.dimen.h
    local s = Theme.scale(w, h)
    bb:paintRect(x, y, w, h, PAPER)
    local data = self.store.data
    local pad = 60 * s

    Theme.textLeft(bb, "Today", P(66, s), pad, 110 * s, INK, true)
    Theme.textLeft(bb, Theme.formatDateLong(), P(30, s), pad, 175 * s, GRAY, false)
    local open_n = #data.open
    Theme.textLeft(bb, string.format("%d task%s  ·  %s", open_n, open_n == 1 and "" or "s",
        Store.formatEstimate(Store.sumEstimates(data.open))), P(28, s), pad, 225 * s, GRAY, false)
    bb:paintRect(pad, 262 * s, w - 2 * pad, math.max(1, s), C.line)

    local row_h = ROW_H * s
    local top = 280 * s
    local footer_h = 170 * s
    local max_rows = math.max(1, math.floor((h - footer_h - top) / row_h))
    local ry = top
    for i, task in ipairs(data.open) do
        if i > max_rows then
            Theme.textLeft(bb, string.format("+ %d more", open_n - max_rows + 1), P(28, s), pad, ry + row_h / 2, GRAY, false)
            break
        end
        local cy = ry + row_h / 2
        Theme.drawCheckbox(bb, pad, cy - 22 * s, 44 * s, false)
        Theme.drawClock(bb, w - pad - 150 * s, cy, 10 * s, C.muted, s)
        Theme.textRight(bb, Store.formatEstimate(task.estimate), P(26, s), w - pad, cy, GRAY, false)
        Theme.textLeft(bb, task.title, P(36, s), pad + 78 * s, cy, INK, false, w - 2 * pad - 78 * s - 190 * s)
        ry = ry + row_h
    end
    if open_n == 0 then
        Theme.textLeft(bb, "All done for today.", P(36, s), pad, top + 60 * s, GRAY, false)
    end

    local done_n = #data.completed
    bb:paintRect(pad, h - footer_h, w - 2 * pad, math.max(1, s), C.line)
    Theme.textLeft(bb, string.format("%d of %d done", done_n, done_n + open_n), P(30, s), pad, h - footer_h + 50 * s, INK, true)
    Theme.textLeft(bb, Store.formatEstimate(Store.sumEstimates(data.open)) .. " remaining", P(26, s), pad, h - footer_h + 95 * s, GRAY, false)
    Theme.drawMoon(bb, w - pad - 250 * s, h - footer_h + 50 * s, 10 * s, GRAY, PAPER)
    Theme.textRight(bb, "Press power to wake", P(24, s), w - pad, h - footer_h + 50 * s, GRAY, false)
end

return { TodoScreen = TodoScreen, TodoEditor = TodoEditor, TodoReorder = TodoReorder, TodoDashboard = TodoDashboard }
