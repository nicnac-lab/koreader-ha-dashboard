--[[ toggle — tap to switch something in Home Assistant. Card goes black when on.

    { type = "toggle", entity = "light.desk_lamp", name = "Desk lamp" }
    { type = "toggle", entity = "script.good_night", name = "Good night" }  -- runs the script
    { type = "toggle", entity = "cover.garage", service = "cover.toggle" }   -- any service
    { type = "toggle", entity = "fan.office", service = "fan.toggle", data = { percentage = 50 } }
]]
local lib = require("hadash_lib")

local DEFAULT_SERVICE = {
    light = "light.toggle", switch = "switch.toggle", fan = "fan.toggle",
    input_boolean = "input_boolean.toggle", automation = "automation.toggle",
    media_player = "media_player.media_play_pause", cover = "cover.toggle", lock = nil,
    script = "script.turn_on", scene = "scene.turn_on", button = "button.press",
    input_button = "input_button.press",
}
local ON_STATES = { on = true, open = true, playing = true, unlocked = true, home = true }

local function isOn(st) return st and ON_STATES[st.state] or false end

return {
    type = "toggle",
    default_title = false,

    entities = function(cfg) return { cfg.entity } end,

    card_style = function(cfg, state, ctx)
        if cfg.invert_when_on ~= false and isOn(ctx.states[cfg.entity]) then
            return { inverted = true }
        end
    end,

    render = function(cfg, state, ctx, w, h)
        local st = ctx.states[cfg.entity]
        local name = cfg.name or lib.friendlyName(st, cfg.entity)
        local domain = tostring(cfg.entity):match("^([^.]+)")
        local label
        if state.pending then
            label = "…"
        elseif domain == "script" or domain == "scene" or domain == "button" or domain == "input_button" then
            label = cfg.label or "Run"
        else
            label = lib.formatState(st, { map = cfg.map or { on = "ON", off = "OFF" } })
        end
        local group = lib.VerticalGroup:new{
            align = "center",
            lib.fitText(name, w, math.floor(h * 0.4), { font = "sans", max = cfg.name_size or 28, min = 10 }),
            lib.fitText(label, w, math.floor(h * 0.55), { font = "sans_bold", max = cfg.max_size or 60, min = 12 }),
        }
        return lib.box(group, w, h)
    end,

    on_tap = function(cfg, state, ctx)
        local domain = tostring(cfg.entity):match("^([^.]+)")
        local service = cfg.service or DEFAULT_SERVICE[domain] or "homeassistant.toggle"
        local data = { entity_id = cfg.entity }
        for k, v in pairs(cfg.data or {}) do data[k] = v end
        local ok, err = ctx.api:callService(service, data)
        if not ok then
            state.error = err
            return false
        end
        -- Optimistic flip so the card responds instantly; the refresh corrects it.
        local st = ctx.states[cfg.entity]
        if st and (st.state == "on" or st.state == "off") then
            st.state = st.state == "on" and "off" or "on"
        end
        return true
    end,
}
