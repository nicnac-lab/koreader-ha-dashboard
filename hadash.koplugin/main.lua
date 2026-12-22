--[[--
HA Dashboard for KOReader.

Dock (start charging)  -> full-screen Home Assistant dashboard, screen kept awake.
Undock (stop charging) -> dashboard closes, you're back in your book.

Config:   koreader/settings/hadash_config.lua   (created from the sample on first run)
Widgets:  <plugin>/widgets/*.lua  +  koreader/settings/hadash_widgets/*.lua (yours)

@module koplugin.hadash
--]]

local DataStorage = require("datastorage")
local Device = require("device")
local Dispatcher = require("dispatcher")
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local PluginShare = require("pluginshare")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local _ = require("gettext")

local config_path = DataStorage:getSettingsDir() .. "/hadash_config.lua"

local DEFAULTS = {
    ha = { url = "", token = "", timeout = 5 },
    refresh_seconds = 300,
    full_refresh_every = 6,
    auto_open_on_charge = true,
    close_on_unplug = true,
    open_delay = 3,
    unplug_debounce = 4,
    ignore_unplug_at_full = true,
    usb_online_file = nil,
    frontlight_when_docked = nil,
    auto_wifi = true,
    wifi_off_on_undock = true,
    clock_24h = false,
    bulk_threshold = 6,
    tap_refresh_delay = 1.5,
    style = {
        margin = 10, gap = 10, border = 2, radius = 10, padding = 12,
        title_size = 11, show_titles = true, footer = true,
    },
    pages = {},
}

local function merge(defaults, user)
    local out = {}
    for k, v in pairs(defaults) do
        if type(v) == "table" and k ~= "pages" and type(user[k]) == "table" then
            out[k] = merge(v, user[k])
        elseif user[k] ~= nil then
            out[k] = user[k]
        else
            out[k] = v
        end
    end
    for k, v in pairs(user) do if out[k] == nil then out[k] = v end end
    return out
end

-- State shared across plugin instances (FileManager and ReaderUI each get one).
local Session = {
    dashboard = nil,
    docked_mode = false,
    saved = nil,
}

local HADash = WidgetContainer:extend{
    name = "hadash",
    is_doc_only = false,
}

-- ---------------------------------------------------------------------------
-- Config
-- ---------------------------------------------------------------------------
function HADash:loadConfig()
    if lfs.attributes(config_path, "mode") ~= "file" then
        local err = ffiutil.copyFile(self.path .. "/hadash_config.sample.lua", config_path)
        if err then logger.warn("hadash: could not copy sample config", err) end
    end
    local ok, res = pcall(dofile, config_path)
    if ok and type(res) == "table" then
        self.config = merge(DEFAULTS, res)
        self.config_error = nil
    else
        logger.warn("hadash: config error", res)
        self.config = merge(DEFAULTS, {})
        self.config_error = tostring(res)
    end
    -- Menu toggles override the file.
    local o = G_reader_settings:readSetting("hadash_overrides") or {}
    for k, v in pairs(o) do self.config[k] = v end
    return self.config
end

function HADash:setOverride(key, value)
    local o = G_reader_settings:readSetting("hadash_overrides") or {}
    o[key] = value
    G_reader_settings:saveSetting("hadash_overrides", o)
    self.config[key] = value
end

-- ---------------------------------------------------------------------------
-- Init
-- ---------------------------------------------------------------------------
function HADash:init()
    self:loadConfig()
    self.registry = require("hadash_registry")
    self.registry.load(self.path)
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)

    -- If we crashed/exited with the Kindle screensaver disabled, undo it.
    if Device:isKindle() and not Session.dashboard and G_reader_settings:isTrue("hadash_ss_prevented") then
        os.execute("lipc-set-prop com.lab126.powerd preventScreenSaver 0")
        G_reader_settings:delSetting("hadash_ss_prevented")
    end

    -- Started (or restarted) while already sitting on the dock.
    if not Session.started then
        Session.started = true
        if self.config.auto_open_on_charge and self:isDocked() then
            UIManager:scheduleIn(self.config.open_delay, function() self:openDashboard() end)
        end
    end
end

function HADash:onDispatcherRegisterActions()
    Dispatcher:registerAction("hadash_toggle", {
        category = "none", event = "HADashToggle", title = _("Toggle HA dashboard"), general = true,
    })
    Dispatcher:registerAction("hadash_refresh", {
        category = "none", event = "HADashRefresh", title = _("Refresh HA dashboard"), general = true,
    })
end

-- ---------------------------------------------------------------------------
-- Dock detection
-- ---------------------------------------------------------------------------
function HADash:isDocked()
    local f = self.config.usb_online_file
    if f then
        local fh = io.open(f, "r")
        if fh then
            local v = fh:read("*l")
            fh:close()
            return v ~= nil and v:match("^%s*1") ~= nil
        end
    end
    return Device:getPowerDevice():isCharging()
end

function HADash:onCharging()
    if not self.config.auto_open_on_charge then return end
    UIManager:unschedule(self._pending_close)
    if Session.dashboard then return end
    self._pending_open = self._pending_open or function()
        if self:isDocked() then self:openDashboard() end
    end
    UIManager:unschedule(self._pending_open)
    UIManager:scheduleIn(self.config.open_delay, self._pending_open)
end

function HADash:onNotCharging()
    if self._pending_open then UIManager:unschedule(self._pending_open) end
    if not (Session.dashboard and self.config.close_on_unplug) then return end
    if self.config.ignore_unplug_at_full and not self.config.usb_online_file
       and Device:getPowerDevice():getCapacity() >= 100 then
        -- Some devices report "not charging" once the battery is full while still
        -- plugged in. Stay up; long-press -> Close if you actually unplugged.
        logger.info("hadash: NotCharging at 100%, ignoring")
        return
    end
    self._pending_close = self._pending_close or function()
        if not self:isDocked() then self:closeDashboard(true) end
    end
    UIManager:unschedule(self._pending_close)
    UIManager:scheduleIn(self.config.unplug_debounce, self._pending_close)
end

-- Woken up from sleep while sitting on the dock.
function HADash:onResume()
    if self.config.auto_open_on_charge and not Session.dashboard and self:isDocked() then
        UIManager:scheduleIn(self.config.open_delay, function()
            if not Session.dashboard and self:isDocked() then self:openDashboard() end
        end)
    end
end

-- If our owning UI goes away while the dashboard is up, tear down cleanly.
function HADash:onCloseWidget()
    if Session.dashboard and Session.owner == self then
        self:closeDashboard(false)
    end
end

-- ---------------------------------------------------------------------------
-- Docked mode: keep awake, frontlight, Wi-Fi
-- ---------------------------------------------------------------------------
function HADash:enterDockedMode()
    if Session.docked_mode then return end
    Session.docked_mode = true
    local powerd = Device:getPowerDevice()
    local saved = {
        keepalive = PluginShare.keepalive,
        pause_auto_suspend = PluginShare.pause_auto_suspend,
        wifi_was_on = NetworkMgr:isWifiOn(),
    }
    if Device:isKindle() then
        os.execute("lipc-set-prop com.lab126.powerd preventScreenSaver 1")
        G_reader_settings:makeTrue("hadash_ss_prevented")
        PluginShare.keepalive = true
    else
        PluginShare.pause_auto_suspend = true
    end
    UIManager:preventStandby()

    local fl = self.config.frontlight_when_docked
    if fl ~= nil and Device:hasFrontlight() then
        saved.fl_on = powerd:isFrontlightOn()
        saved.fl = powerd:frontlightIntensity()
        if fl <= 0 then powerd:turnOffFrontlight() else powerd:setIntensity(fl) end
    end
    Session.saved = saved
end

function HADash:exitDockedMode(undocked)
    if not Session.docked_mode then return end
    Session.docked_mode = false
    local saved = Session.saved or {}
    local powerd = Device:getPowerDevice()
    if Device:isKindle() then
        if not saved.keepalive then
            os.execute("lipc-set-prop com.lab126.powerd preventScreenSaver 0")
        end
        G_reader_settings:delSetting("hadash_ss_prevented")
        PluginShare.keepalive = saved.keepalive
    else
        PluginShare.pause_auto_suspend = saved.pause_auto_suspend
    end
    UIManager:allowStandby()

    if saved.fl ~= nil then
        if saved.fl_on then
            powerd:setIntensity(saved.fl)
            if not powerd:isFrontlightOn() then powerd:turnOnFrontlight() end
        else
            powerd:turnOffFrontlight()
        end
    end

    if undocked and self.config.wifi_off_on_undock and not saved.wifi_was_on
       and Device:hasWifiToggle() and NetworkMgr:isWifiOn() then
        NetworkMgr:disableWifi(nil, false)
    end
    Session.saved = nil
end

-- ---------------------------------------------------------------------------
-- Open / close
-- ---------------------------------------------------------------------------
function HADash:openDashboard()
    if Session.dashboard then return end
    self:loadConfig()
    self.registry.load(self.path)
    if self.config_error then
        UIManager:show(InfoMessage:new{
            text = _("HA Dashboard config error:\n") .. self.config_error, timeout = 10,
        })
    end
    local API = require("hadash_api")
    local Dashboard = require("hadash_dashboard")
    self:enterDockedMode()
    local dash
    dash = Dashboard:new{
        config = self.config,
        api = API.new(self.config.ha),
        registry = self.registry,
        on_menu_close = function() self:closeDashboard(false) end,
        on_close = function()
            if Session.dashboard == dash then
                Session.dashboard = nil
                Session.owner = nil
                self:exitDockedMode(false)
            end
        end,
    }
    Session.dashboard = dash
    Session.owner = self
    UIManager:show(dash, "full")
    dash:start()
end

function HADash:closeDashboard(undocked)
    local dash = Session.dashboard
    if not dash then return end
    Session.dashboard = nil
    Session.owner = nil
    dash.on_close = nil
    UIManager:close(dash, "full")
    self:exitDockedMode(undocked)
end

function HADash:onHADashToggle()
    if Session.dashboard then self:closeDashboard(false) else self:openDashboard() end
    return true
end

function HADash:onHADashRefresh()
    if Session.dashboard then Session.dashboard:refresh(true) end
    return true
end

-- ---------------------------------------------------------------------------
-- Menu
-- ---------------------------------------------------------------------------
function HADash:testConnection()
    local API = require("hadash_api")
    local api = API.new(self.config.ha)
    NetworkMgr:runWhenOnline(function()
        local res, err = api:ping()
        local msg
        if res and res.message then
            msg = _("Connected to Home Assistant:\n") .. res.message
        else
            msg = _("Could not reach Home Assistant:\n") .. tostring(err)
        end
        UIManager:show(InfoMessage:new{ text = msg })
    end)
end

function HADash:addToMainMenu(menu_items)
    menu_items.hadash = {
        text = _("HA Dashboard"),
        sorting_hint = "tools",
        sub_item_table = {
            {
                text = _("Open dashboard"),
                callback = function() self:openDashboard() end,
            },
            {
                text = _("Open automatically when charging"),
                checked_func = function() return self.config.auto_open_on_charge end,
                callback = function() self:setOverride("auto_open_on_charge", not self.config.auto_open_on_charge) end,
            },
            {
                text = _("Close when unplugged"),
                checked_func = function() return self.config.close_on_unplug end,
                callback = function() self:setOverride("close_on_unplug", not self.config.close_on_unplug) end,
            },
            {
                text = _("Test Home Assistant connection"),
                keep_menu_open = true,
                callback = function() self:testConnection() end,
                separator = true,
            },
            {
                text = _("Reload config and widgets"),
                keep_menu_open = true,
                callback = function()
                    self:loadConfig()
                    self.registry.load(self.path)
                    UIManager:show(InfoMessage:new{
                        text = self.config_error and (_("Config error:\n") .. self.config_error)
                            or (_("Loaded widgets:\n") .. table.concat(self.registry.list(), ", ")),
                    })
                end,
            },
            {
                text = _("Where are my files?"),
                keep_menu_open = true,
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = _("Config:\n") .. config_path .. "\n\n" ..
                               _("Your widgets:\n") .. self.registry.user_dir .. "/*.lua\n\n" ..
                               _("Charging now: ") .. tostring(self:isDocked()) .. "\n" ..
                               _("Battery: ") .. Device:getPowerDevice():getCapacity() .. "%",
                    })
                end,
            },
        },
    }
end

return HADash
