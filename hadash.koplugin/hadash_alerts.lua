--[[--
Doorbell-style alerts: while docked, watch a few HA entities closely and pop up
a full-screen picture with action buttons when one fires.

    alerts = {
        poll_seconds = 5,
        { trigger = "event.front_door_ding", title = "Someone's at the front door",
          camera = "camera.front_door_snapshot",
          snapshot_button = "button.front_door_take_snapshot",   -- optional
          show_seconds = 60, frontlight = 12,                    -- optional
          buttons = { { name = "Porch light", service = "light.turn_on",
                        data = { entity_id = "light.porch" } } } },
    }

trigger can be an event.* entity (fires when its timestamp changes) or anything
with a state (fires when it becomes `to`, default "on"). ring-mqtt's ding sensor
stays "on" for 3 minutes, so for it the lastDing attribute is used instead and a
second ring inside that time still counts.
--]]

local API = require("hadash_api")
local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local lib = require("hadash_lib")
local logger = require("logger")

local Screen = Device.screen

-- ---------------------------------------------------------------------------
-- Popup
-- ---------------------------------------------------------------------------
local Popup = InputContainer:extend{
    name = "hadash_alert",
    covers_fullscreen = true,
    alert = nil, api = nil, fired_at = nil, on_done = nil,
}

function Popup:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    if Device:isTouchDevice() then
        self.ges_events = { Tap = { GestureRange:new{ ges = "tap", range = self.dimen } } }
    end
    if Device:hasKeys() then
        local g = Device.input.group
        self.key_events = { Dismiss = { { g.PgFwd } }, DismissB = { { g.PgBack } } }
    end
    self.zones = {}
    self:build()
    self._close = function() UIManager:close(self, "full") end
    self._fetch = function() self:fetch() end
    UIManager:scheduleIn(self.alert.show_seconds or 60, self._close)
    if self.alert.camera then
        if self.alert.snapshot_button then
            self.api:callService("button.press", { entity_id = self.alert.snapshot_button })
        end
        -- The camera's still often lands a few seconds after the ring itself.
        for _, s in ipairs(self.alert.picture_at or { 0.1, 4, 10, 20 }) do UIManager:scheduleIn(s, self._fetch) end
    end
end

function Popup:build()
    if self.content then self.content:free() end
    self.zones = {}
    local ctx = { card = self }  -- lib.button adds its zones to ctx.card.zones
    local m = lib.scale(16)
    local w, h = self.dimen.w - 2 * m, self.dimen.h - 2 * m
    local a = self.alert
    local btn_h = lib.scale(64)
    local items = {}
    for i, b in ipairs(a.buttons or {}) do
        items[#items + 1] = { id = i, label = (self.sent == i and "Sent") or b.name or b.service }
    end
    items[#items + 1] = { id = "dismiss", label = "Dismiss", inverted = true }
    local title = lib.fitText(a.title or "Alert", w, lib.scale(50), { font = "sans_bold", max = 34, min = 16 })
    local sub = lib.text(self.error or lib.formatTime(self.fired_at), { size = 16, color = lib.GRAY, max_width = w })
    local gap = lib.scale(12)
    local pic_h = h - btn_h - title:getSize().h - sub:getSize().h - 2 * gap
    local pic = self.picture and lib.image(self.picture, w, pic_h)
    self.content = lib.VerticalGroup:new{ align = "center",
        title, sub, lib.vspan(gap),
        lib.box(pic or lib.text(a.camera and "Getting the picture…" or "", { size = 20, color = lib.GRAY }), w, pic_h),
        lib.vspan(gap),
        lib.buttonRow(ctx, items, w, btn_h, lib.scale(8)),
    }
    self.margin = m
end

function Popup:paintTo(bb, x, y)
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, lib.WHITE)
    self.content:paintTo(bb, x + self.margin, y + self.margin)
end

function Popup:fetch()
    if self.closed then return end
    local img, err = self.api:cameraImage(self.alert.camera)
    if img and img ~= self.picture then
        self.picture = img
        self:build()
        UIManager:setDirty(self, "full")
    elseif err then
        logger.warn("hadash: alert picture failed", err)
    end
end

function Popup:onTap(_, ges)
    for _, z in ipairs(self.zones) do
        if z.rect and ges.pos:intersectWith(z.rect) then
            local b = self.alert.buttons and self.alert.buttons[z.id]
            if b then
                local ok, err = self.api:callService(b.service, b.data)
                self.sent = ok and z.id or nil
                self.error = not ok and ("Failed: " .. tostring(err)) or nil
                self:build()
                UIManager:setDirty(self, "ui")
                return true
            end
        end
    end
    UIManager:close(self, "full")
    return true
end
function Popup:onDismiss() UIManager:close(self, "full"); return true end
Popup.onDismissB = Popup.onDismiss

function Popup:onCloseWidget()
    self.closed = true
    UIManager:unschedule(self._close)
    UIManager:unschedule(self._fetch)
    if self.content then self.content:free() end
    if self.on_done then self.on_done() end
end

-- ---------------------------------------------------------------------------
-- Watcher
-- ---------------------------------------------------------------------------
local Alerts = {}
Alerts.__index = Alerts

function Alerts.new(config)
    local self = setmetatable({}, Alerts)
    self.list = config.alerts or {}
    self.every = math.max(2, self.list.poll_seconds or 5)
    self.wait = self.every
    self.last = {}
    -- Own client with a short timeout: a slow HA must not freeze the screen.
    self.api = API.new{ url = config.ha.url, token = config.ha.token, timeout = 2 }
    self._poll = function() self:poll() end
    return self
end

function Alerts:start()
    if #self.list == 0 or not self.api:configured() then return end
    self.running = true
    UIManager:scheduleIn(self.every, self._poll)
end

function Alerts:stop()
    self.running = false
    UIManager:unschedule(self._poll)
    if self.popup then UIManager:close(self.popup, "full") end
end

-- What to compare between polls: ring-mqtt's last-ring time, else the state.
local function marker(a, st)
    local ring = st.attributes and tonumber(st.attributes.lastDing)
    if ring and not a.to then return ring end
    return st.state
end

local function fired(a, old, st)
    local ring = marker(a, st)
    if type(ring) == "number" then
        return old ~= ring and os.time() - ring < (a.max_age or 120)
    end
    if a.trigger:match("^event%.") then
        if st.state == "unknown" or st.state == "unavailable" then return false end
        -- Ignore the entity merely coming back, or an old event re-appearing.
        local t = lib.parseISO(st.state)
        return old ~= st.state and t ~= nil and os.time() - t < (a.max_age or 120)
    end
    local to = a.to or "on"
    return st.state == to and old ~= to
end

function Alerts:poll()
    if not self.running then return end
    local reached = true
    if NetworkMgr:isOnline() then
        for i, a in ipairs(self.list) do
            local st, err = self.api:getState(a.trigger)
            if st then
                local old = self.last[i]
                self.last[i] = marker(a, st)
                if old and fired(a, old, st) then self:show(a) end
            elseif not tostring(err):match("^HTTP") then
                reached = false
                break
            end
        end
    end
    -- Back off while HA is unreachable so the reader stays responsive.
    self.wait = reached and self.every or math.min(60, self.wait * 2)
    UIManager:scheduleIn(self.wait, self._poll)
end

function Alerts:show(a)
    if self.popup then UIManager:close(self.popup) end
    local powerd = Device:getPowerDevice()
    local restore
    if a.frontlight and Device:hasFrontlight() then
        local was_on, level = powerd:isFrontlightOn(), powerd:frontlightIntensity()
        powerd:setIntensity(a.frontlight)
        if not powerd:isFrontlightOn() then powerd:turnOnFrontlight() end
        restore = function()
            if was_on then powerd:setIntensity(level) else powerd:turnOffFrontlight() end
        end
    end
    self.popup = Popup:new{ alert = a, api = self.api, fired_at = os.time(),
        on_done = function()
            self.popup = nil
            if restore then restore() end
        end,
    }
    UIManager:show(self.popup, "full")
end

return Alerts
