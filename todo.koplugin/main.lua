--[[
Todo plugin entry point.

Adds Tools -> Todo. While the Todo screen is the top widget and the device goes
to sleep, a read-only dashboard replaces KOReader's sleep screen. Sleeping from
anywhere else is untouched.
]]

local DataStorage = require("datastorage")
local Device = require("device")
local Dispatcher = require("dispatcher")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local _ = require("gettext")

local Store = require("todo_store")
local Screens = require("todo_screen")

local Screensaver = require("ui/screensaver")
local ScreenSaverWidget = require("ui/widget/screensaverwidget")
local Screen = Device.screen

local Todo = WidgetContainer:extend{
    name = "todo",
    is_doc_only = false,
}

-- Process-wide state shared with the Screensaver patch (installed once).
local state = { screen = nil, store = nil }

local function makeFs()
    local fs = {}
    function fs.makePath(path)
        -- Keep absolute paths absolute and relative ones relative.
        local cur = path:sub(1, 1) == "/" and "" or nil
        for part in path:gmatch("[^/]+") do
            cur = cur and (cur .. "/" .. part) or part
            if lfs.attributes(cur, "mode") ~= "directory" then
                local ok, err = lfs.mkdir(cur)
                if not ok then return false, err end
            end
        end
        return true
    end
    function fs.read(path)
        local f = io.open(path, "rb")
        if not f then return nil end
        local data = f:read("*a")
        f:close()
        return data
    end
    function fs.write(path, data)
        local f, err = io.open(path, "wb")
        if not f then return nil, err end
        local ok, werr = f:write(data)
        if ok then ok, werr = f:flush() end
        f:close()
        if not ok then return nil, werr end
        return true
    end
    function fs.rename(from, to) return os.rename(from, to) end
    function fs.remove(path) return os.remove(path) end
    return fs
end

local function newStore()
    local json = require("json")
    return Store.new{
        fs = makeFs(),
        codec = {
            encode = function(t) return json.encode(t) end,
            decode = function(s) return json.decode(s) end,
        },
        dir = (DataStorage:getFullDataDir() or DataStorage:getDataDir()) .. "/todo",
        now = function() return os.date("%Y-%m-%d") end,
        logger = logger,
    }
end

local function todoIsTop()
    if not state.screen then return false end
    -- Ignore transient toasts (e.g. the Undo toast) stacked above the list.
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if not (w.invisible or w.toast) then
            return w.is_todo == true -- list, editor or reorder screen
        end
    end
    return false
end

-- Replace the sleep screen only when the Todo list is what is on screen.
local function installScreensaverPatch()
    if Screensaver._todo_patched then return end
    Screensaver._todo_patched = true
    local orig_show = Screensaver.show

    function Screensaver:show()
        if not (state.store and todoIsTop()) then
            return orig_show(self)
        end
        Device.screen_saver_mode = true

        -- Dashboard is always portrait; remember orientation so the stock
        -- ScreenSaverWidget restores it when it closes.
        local mode = Screen:getRotationMode()
        if bit.band(mode, 1) == 1 then
            Device.orig_rotation_mode = mode
            Screen:setRotationMode(Screen.DEVICE_ROTATED_UPRIGHT)
        else
            Device.orig_rotation_mode = nil
        end

        state.store:checkRollover()
        local dash = Screens.TodoDashboard:new{ store = state.store }
        self.screensaver_widget = ScreenSaverWidget:new{
            widget = dash,
            background = require("ffi/blitbuffer").COLOR_WHITE,
            covers_fullscreen = true,
        }
        self.screensaver_widget.modal = true
        self.screensaver_widget.dithered = true
        UIManager:show(self.screensaver_widget, "full")
    end
end

function Todo:init()
    installScreensaverPatch()
    Dispatcher:registerAction("todo_open", {
        category = "none", event = "ShowTodo", title = _("Todo"), general = true,
    })
    self.ui.menu:registerToMainMenu(self)
end

function Todo:addToMainMenu(menu_items)
    menu_items.todo = {
        text = _("Todo"),
        sorting_hint = "tools",
        callback = function() self:onShowTodo() end,
    }
end

function Todo:onShowTodo()
    if not state.store then state.store = newStore() end
    state.store:checkRollover()
    state.screen = Screens.TodoScreen:new{ store = state.store }
    local close = state.screen.onCloseWidget
    state.screen.onCloseWidget = function(this, ...)
        state.screen = nil
        if close then return close(this, ...) end
    end
    UIManager:show(state.screen)
    return true
end

return Todo
