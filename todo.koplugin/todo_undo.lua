--[[
todo_undo.lua - Transient "Task completed  ...  Undo" toast.

A toast window on KOReader's UIManager stack:
  * non-focus-stealing: gestures that miss the Undo target close the toast and
    return false so the tap/scroll continues to the Todo list underneath;
  * tapping the Undo hit area closes the toast first, then runs on_action;
  * auto-dismisses after 6 seconds;
  * on_dismiss lets the host clear its toast reference.
]]

local Device = require("device")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local Theme = require("todo_theme")

local Screen = Device.screen

local TodoUndoToast = InputContainer:extend{
    name = "todo_undo_toast",
    toast = true,
    covers_fullscreen = false,
    duration = 6,
    text = "Task completed",
    action_label = "Undo",
}

local function round(v)
    return math.floor(v + 0.5)
end

function TodoUndoToast:init()
    self.dimen = Geom:new{
        x = 0,
        y = 0,
        w = Screen:getWidth(),
        h = Screen:getHeight(),
    }
    self._closed = false
    self._dismiss_notified = false
    self.undo_hit = nil

    self._dismiss_cb = function()
        if not self._closed then
            self:dismiss()
        end
    end
    UIManager:scheduleIn(self.duration or 6, self._dismiss_cb)
end

function TodoUndoToast:_notifyDismiss()
    if self._dismiss_notified then
        return
    end
    self._dismiss_notified = true
    local cb = self.on_dismiss
    self.on_dismiss = nil
    if cb then
        cb(self)
    end
end

-- Called by UIManager:close() via the CloseWidget event, whether dismissal came
-- from the timer, an outside tap, or the host widget.
function TodoUndoToast:onCloseWidget()
    self._closed = true
    UIManager:unschedule(self._dismiss_cb)
    self:_notifyDismiss()
    return true
end

function TodoUndoToast:dismiss()
    if self._closed then
        return
    end
    self._closed = true
    UIManager:unschedule(self._dismiss_cb)
    UIManager:close(self, "ui")
end

function TodoUndoToast:paintTo(bb, x, y)
    x, y = x or 0, y or 0
    local W, H = Screen:getWidth(), Screen:getHeight()
    local s = Theme.scale(W, H)
    local landscape = W > H

    -- Sit just above the list's footer divider.
    local footer_y = landscape and (H - 156 * s) or (H - 208 * s)
    local bar_h = 96 * s
    local bar_x = 64 * s
    local bar_w = W - 2 * bar_x
    local bar_bottom = footer_y - 16 * s
    local bar_top = bar_bottom - bar_h

    local left = x + bar_x
    local top = y + bar_top

    Theme.paintRoundedRect(bb, left, top, bar_w, bar_h, Theme.C.ink, 18 * s)

    local px = round(28 * s)
    local pad = 32 * s
    local action = self.action_label or "Undo"
    local action_w = Theme.textWidth(action, px, true)
    local action_right = left + bar_w - pad
    local hit_x0 = action_right - action_w - 28 * s
    local hit_x1 = left + bar_w
    local mid_y = top + bar_h / 2

    local label = self.text or "Task completed"
    local label_max = math.max(0, (hit_x0 - 16 * s) - (left + pad))
    Theme.textLeft(bb, label, px, left + pad, mid_y, Theme.C.white, false, label_max)
    Theme.textRight(bb, action, px, action_right, mid_y, Theme.C.white, true)

    self.undo_hit = {
        x0 = hit_x0,
        y0 = top,
        x1 = hit_x1,
        y1 = top + bar_h,
    }
    self.bar = {
        x0 = left,
        y0 = top,
        x1 = left + bar_w,
        y1 = top + bar_h,
    }
end

function TodoUndoToast:onGesture(ges)
    if self._closed or type(ges) ~= "table" then
        return false
    end
    local ev_type = ges.ges
    local pos = ges.pos
    local hit = self.undo_hit

    if ev_type == "tap" and pos and hit
        and pos.x >= hit.x0 and pos.x <= hit.x1
        and pos.y >= hit.y0 and pos.y <= hit.y1 then
        local action = self.on_action
        -- Close first (this also runs on_dismiss and refreshes the host), then undo.
        self:dismiss()
        if action then
            action(ges)
        end
        return true
    end

    -- Any other gesture closes the toast and passes through to the list.
    self:dismiss()
    return false
end

return TodoUndoToast
