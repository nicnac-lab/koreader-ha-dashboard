--[[--
Full-screen dashboard widget.

Lays out pages of rows of cards from the config, asks each widget module to
render itself into its cell, refreshes on a timer, and handles taps, holds,
swipes and page-turn buttons.
--]]

local Alerts = require("hadash_alerts")
local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local lib = require("hadash_lib")
local logger = require("logger")

local Screen = Device.screen

local Dashboard = InputContainer:extend{
    name = "hadash_dashboard",
    covers_fullscreen = true,
    config = nil,
    api = nil,
    registry = nil,
    on_close = nil,       -- callback when the widget closes
    on_menu_close = nil,  -- callback for "Close dashboard" (lets main.lua restore state)
}

function Dashboard:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.page_idx = 1
    self.refresh_count = 0
    self.states = {}
    self.card_state = {}
    self.key_events = self.key_events or {}
    if Device:isTouchDevice() then
        self.ges_events = {
            Tap   = { GestureRange:new{ ges = "tap",   range = self.dimen } },
            Hold  = { GestureRange:new{ ges = "hold",  range = self.dimen } },
            Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
        }
    end
    if Device:hasKeys() then
        local group = Device.input.group
        self.key_events.NextPage = { { group.PgFwd } }
        self.key_events.PrevPage = { { group.PgBack } }
        if group.Back then self.key_events.MenuKey = { { group.Back } } end
    end
    self._refresh_cb = function() self:refresh() end
    self._tick_cb = function() self:tick() end
    self:buildPage()
    self:renderAll()
end

-- ---------------------------------------------------------------------------
-- Layout
-- ---------------------------------------------------------------------------
function Dashboard:style()
    local s = self.config.style
    return {
        margin = lib.scale(s.margin), gap = lib.scale(s.gap), border = s.border,
        radius = lib.scale(s.radius), padding = lib.scale(s.padding),
        title_size = s.title_size, show_titles = s.show_titles, inverted = false,
    }
end

function Dashboard:footerHeight()
    return self.config.style.footer and lib.scale(30) or 0
end

function Dashboard:buildPage()
    self:freeCards()
    local pages = self.config.pages or {}
    if #pages == 0 then pages = { { rows = { { { type = "_message", text = "No pages in hadash_config.lua" } } } } } end
    if self.page_idx > #pages then self.page_idx = 1 end
    local page = pages[self.page_idx]
    local st = self:style()
    local W, H = self.dimen.w, self.dimen.h
    local rows = page.rows or {}
    local avail_h = H - 2 * st.margin - self:footerHeight() - st.gap * math.max(0, #rows - 1)
    local total = 0
    for _, row in ipairs(rows) do total = total + (row.height or 1) end
    local y = st.margin
    self.cards = {}
    for r, row in ipairs(rows) do
        local rh = (r == #rows) and (H - self:footerHeight() - st.margin - y)
                   or math.floor(avail_h * (row.height or 1) / total)
        local avail_w = W - 2 * st.margin - st.gap * math.max(0, #row - 1)
        local wtotal = 0
        for _, cell in ipairs(row) do wtotal = wtotal + (cell.width or 1) end
        local x = st.margin
        for c, cell in ipairs(row) do
            local cw = (c == #row) and (W - st.margin - x) or math.floor(avail_w * (cell.width or 1) / wtotal)
            local key = cell.id or string.format("%d:%d:%d", self.page_idx, r, c)
            self.card_state[key] = self.card_state[key] or {}
            table.insert(self.cards, {
                cfg = cell,
                mod = self.registry.get(cell.type),
                key = key,
                state = self.card_state[key],
                rect = Geom:new{ x = x, y = y, w = cw, h = rh },
            })
            x = x + cw + st.gap
        end
        y = y + rh + st.gap
    end
end

-- ---------------------------------------------------------------------------
-- Rendering
-- ---------------------------------------------------------------------------
function Dashboard:ctx()
    return {
        api = self.api,
        states = self.states,
        lib = lib,
        config = self.config,
        dashboard = self,
        online = self.online,
        now = os.time(),
    }
end

local function errorContent(msg, w, h)
    return lib.box(lib.fitTextBox(msg, w, h, { max = 16, min = 10, align = "center" }), w, h)
end

function Dashboard:renderCard(card, ctx)
    if card.widget then card.widget:free() end
    card.zones = {}      -- filled by lib.button() while the widget renders
    ctx.card = card
    local cfg, mod = card.cfg, card.mod
    local st = self:style()
    if cfg.inverted then st.inverted = true end
    if mod and mod.card_style then
        local ok, extra = pcall(mod.card_style, cfg, card.state, ctx)
        if ok and type(extra) == "table" then
            for k, v in pairs(extra) do st[k] = v end
        end
    end
    local title = cfg.title
    if title == nil and mod and mod.default_title then
        title = type(mod.default_title) == "function" and mod.default_title(cfg, card.state, ctx) or mod.default_title
    end
    if title == false then title = nil end
    local w, iw, ih = nil, nil, nil
    w, iw, ih = lib.makeCard(card.rect.w, card.rect.h, title, st)
    local content
    if cfg.type == "_message" then
        content = errorContent(cfg.text, iw, ih)
    elseif not mod then
        content = errorContent("Unknown widget type: " .. tostring(cfg.type), iw, ih)
    elseif mod._load_error then
        content = errorContent("Widget failed to load:\n" .. mod._load_error, iw, ih)
    else
        lib.inverted = st.inverted and true or false
        local ok, res = pcall(mod.render, cfg, card.state, ctx, iw, ih)
        lib.inverted = false
        if ok and res then
            content = res
        else
            logger.warn("hadash: render failed", cfg.type, res)
            content = errorContent(cfg.type .. ": " .. tostring(res), iw, ih)
        end
    end
    w.content = content
    card.widget = w
end

function Dashboard:renderAll()
    local ctx = self:ctx()
    for _, card in ipairs(self.cards) do self:renderCard(card, ctx) end
    self:renderFooter()
end

function Dashboard:renderFooter()
    if self.footer then self.footer:free(); self.footer = nil end
    if not self.config.style.footer then return end
    local st = self:style()
    local W = self.dimen.w - 2 * st.margin
    local h = self:footerHeight()
    local left
    if self.last_err then
        left = "! " .. tostring(self.last_err)
        if self.last_ok then left = left .. " · data from " .. lib.formatTime(self.last_ok, self.config.clock_24h) end
    elseif self.last_ok then
        left = "Updated " .. lib.formatTime(self.last_ok, self.config.clock_24h)
    else
        left = "Loading…"
    end
    local pages = #(self.config.pages or {})
    local mid = ""
    if pages > 1 then
        local name = self.config.pages[self.page_idx].name
        mid = string.format("%s%d / %d", name and (name .. "  ") or "", self.page_idx, pages)
    end
    local powerd = Device:getPowerDevice()
    local right = ""
    if Device:hasBattery() then
        right = string.format("%s%d%%", powerd:isCharging() and "⚡ " or "", powerd:getCapacity())
    end
    local third = math.floor(W / 3)
    local size = 13
    local row = lib.HorizontalGroup:new{
        align = "center",
        lib.box(lib.text(left, { size = size, color = lib.GRAY, max_width = third }), third, h, "left"),
        lib.box(lib.text(mid, { size = size, color = lib.GRAY }), W - 2 * third, h, "center"),
        lib.box(lib.text(right, { size = size, color = lib.GRAY, max_width = third }), third, h, "right"),
    }
    self.footer = row
end

function Dashboard:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, lib.WHITE)
    for _, card in ipairs(self.cards or {}) do
        if card.widget then
            card.widget:paintTo(bb, x + card.rect.x, y + card.rect.y)
        end
    end
    if self.footer then
        local st = self:style()
        self.footer:paintTo(bb, x + st.margin, y + self.dimen.h - self:footerHeight() - math.floor(st.margin / 2))
    end
end

-- ---------------------------------------------------------------------------
-- Data refresh
-- ---------------------------------------------------------------------------
function Dashboard:neededEntities()
    local ids = {}
    for _, card in ipairs(self.cards) do
        local mod = card.mod
        if mod and mod.entities then
            local ok, list = pcall(mod.entities, card.cfg)
            if ok and type(list) == "table" then
                for _, id in ipairs(list) do if id then ids[id] = true end end
            end
        end
    end
    return ids
end

function Dashboard:doUpdate()
    self.online = NetworkMgr:isOnline()
    local ctx = self:ctx()
    self.api.down = nil
    if self.online then
        local ids = self:neededEntities()
        local states, err
        if next(ids) == nil then
            states, err = self.api:ping()
            if states then states = {} end
        else
            states, err = self.api:getStates(ids, self.config.bulk_threshold)
        end
        if states then
            for id, s in pairs(states) do self.states[id] = s end
            if err then
                self.last_err = err  -- partial: e.g. one entity id is wrong
            else
                self.last_err = nil
            end
            self.last_ok = os.time()
        else
            self.last_err = err or "HA request failed"
            if self.last_err == "HTTP 401" then self.last_err = "HA rejected the token (401)" end
            self.api.down = self.last_err
        end
        if not self.api:configured() then self.last_err = "Set url/token in hadash_config.lua" end
    else
        self.last_err = "Offline"
    end
    ctx.online = self.online
    for _, card in ipairs(self.cards) do
        local mod = card.mod
        if mod and mod.update and not mod._load_error then
            ctx.card = card
            local ok, e = pcall(mod.update, card.cfg, card.state, ctx)
            if not ok then
                logger.warn("hadash: update failed", card.cfg.type, e)
                card.state.error = tostring(e)
            end
        end
    end
end

function Dashboard:refresh(force_full)
    UIManager:unschedule(self._refresh_cb)
    if self.closed then return end
    -- Always queue the next cycle first so a failed Wi-Fi attempt can't stall us.
    UIManager:scheduleIn(self.config.refresh_seconds, self._refresh_cb)

    local function work()
        if self.closed then return end
        self:doUpdate()
        self:renderAll()
        self.refresh_count = self.refresh_count + 1
        local every = self.config.full_refresh_every or 0
        local full = force_full or (every > 0 and self.refresh_count % every == 0)
        UIManager:setDirty(self, full and "full" or "ui")
    end

    if Device:hasWifiToggle() and not NetworkMgr:isOnline() and self.config.auto_wifi then
        if self._connecting and os.time() - self._connecting > 120 then
            self._connecting = nil -- previous attempt never called back; retry
        end
        if not self._connecting then
            self._connecting = os.time()
            local res = NetworkMgr:turnOnWifiAndWaitForConnection(function()
                self._connecting = nil
                work()
            end)
            if res == false or res == nil then self._connecting = nil end
            if res == false then work() end
        end
        return
    end
    work()
end

--- Lightweight per-minute redraw of cards whose module sets tick = true.
function Dashboard:tick()
    UIManager:unschedule(self._tick_cb)
    if self.closed then return end
    local ctx = self:ctx()
    for _, card in ipairs(self.cards) do
        if card.mod and card.mod.tick then
            self:renderCard(card, ctx)
            local rect = Geom:new{ x = card.rect.x, y = card.rect.y, w = card.rect.w, h = card.rect.h }
            UIManager:setDirty(self, function() return "ui", rect end)
        end
    end
    UIManager:scheduleIn(60 - tonumber(os.date("%S")), self._tick_cb)
end

function Dashboard:start()
    self.closed = false
    -- Paint once with cached/offline content, then fetch.
    UIManager:nextTick(function() self:refresh(true) end)
    UIManager:scheduleIn(60 - tonumber(os.date("%S")), self._tick_cb)
    self.alerts = Alerts.new(self.config)
    self.alerts:start()
end

-- ---------------------------------------------------------------------------
-- Input
-- ---------------------------------------------------------------------------
function Dashboard:cardAt(pos)
    if not pos then return end
    for _, card in ipairs(self.cards) do
        local r = card.rect
        if pos.x >= r.x and pos.x < r.x + r.w and pos.y >= r.y and pos.y < r.y + r.h then
            return card
        end
    end
end

function Dashboard:onTap(_, ges)
    local card = self:cardAt(ges.pos)
    if card and card.mod and card.mod.on_tap then
        local ctx, zone = self:ctx(), nil
        ctx.card = card
        for _, z in ipairs(card.zones or {}) do
            local r = z.rect
            if r and ges.pos.x >= r.x and ges.pos.x < r.x + r.w and ges.pos.y >= r.y and ges.pos.y < r.y + r.h then
                zone = z.id
            end
        end
        self.api.down = nil -- a tap always gets a real attempt
        local ok, res = pcall(card.mod.on_tap, card.cfg, card.state, ctx, zone)
        if not ok then logger.warn("hadash: on_tap failed", res) end
        self:renderCard(card, self:ctx())
        local rect = card.rect
        UIManager:setDirty(self, function() return "ui", rect end)
        if ok and res then
            -- HA needs a moment to report the new state.
            UIManager:scheduleIn(self.config.tap_refresh_delay or 1.5, function() self:refresh() end)
        end
    end
    return true
end

--- Redraw one card now and re-read HA shortly after. For widgets whose action
-- finishes later than on_tap (confirm dialogs, collected taps).
function Dashboard:afterAction(card)
    if self.closed then return end
    if card and card.widget then
        self:renderCard(card, self:ctx())
        local rect = card.rect
        UIManager:setDirty(self, function() return "ui", rect end)
    end
    UIManager:scheduleIn(self.config.tap_refresh_delay or 1.5, function() self:refresh() end)
end

function Dashboard:onSwipe(_, ges)
    local dir = ges.direction
    if dir == "west" then return self:onNextPage()
    elseif dir == "east" then return self:onPrevPage()
    elseif dir == "south" or dir == "north" then
        self:refresh(true)
    end
    return true
end

function Dashboard:goToPage(i)
    local n = #(self.config.pages or {})
    if n <= 1 then return true end
    self.page_idx = ((i - 1) % n) + 1
    self:buildPage()
    self:renderAll()
    UIManager:setDirty(self, "full")
    self:refresh()
    return true
end

function Dashboard:onNextPage() return self:goToPage(self.page_idx + 1) end
function Dashboard:onPrevPage() return self:goToPage(self.page_idx - 1) end

function Dashboard:onHold() self:showMenu(); return true end
function Dashboard:onMenuKey() self:showMenu(); return true end

function Dashboard:showMenu()
    local dialog
    dialog = ButtonDialog:new{
        title = "HA Dashboard",
        buttons = {
            {{ text = "Refresh now", callback = function()
                UIManager:close(dialog); self:refresh(true) end }},
            {{ text = "Next page", enabled = #(self.config.pages or {}) > 1, callback = function()
                UIManager:close(dialog); self:onNextPage() end }},
            {{ text = "Close dashboard (read)", callback = function()
                UIManager:close(dialog)
                if self.on_menu_close then self.on_menu_close() else UIManager:close(self) end
            end }},
        },
    }
    UIManager:show(dialog)
end

-- ---------------------------------------------------------------------------
-- Lifecycle
-- ---------------------------------------------------------------------------
function Dashboard:freeCards()
    for _, card in ipairs(self.cards or {}) do
        if card.widget then card.widget:free(); card.widget = nil end
    end
end

function Dashboard:onCloseWidget()
    self.closed = true
    UIManager:unschedule(self._refresh_cb)
    UIManager:unschedule(self._tick_cb)
    if self.alerts then self.alerts:stop() end
    self:freeCards()
    if self.footer then self.footer:free() end
    if self.on_close then self.on_close() end
end

-- Don't let our own widget react to power events; main.lua owns that logic.
function Dashboard:onCharging() end
function Dashboard:onNotCharging() end

return Dashboard
