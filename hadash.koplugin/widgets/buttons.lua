--[[ buttons — a grid of tap targets: scenes, scripts, switches, locks, covers,
     or any HA service. Things that have an on/off state turn black when on.

    { type = "buttons", title = "Scenes", columns = 3, buttons = {
        { name = "Good night",  entity = "script.good_night" },
        { name = "Lamp",        entity = "light.desk_lamp" },
        { name = "Front door",  entity = "lock.front_door", confirm = true },   -- asks first
        { name = "Dinner!",     service = "script.announce", data = { message = "Dinner is ready" } },
    } }

  Reaching Apple Home: make an input_boolean in HA, share it through the HomeKit
  Bridge, and let an Apple Home automation run when it turns on. See the guide.
]]
local ConfirmBox = require("ui/widget/confirmbox")
local UIManager = require("ui/uimanager")
local lib = require("hadash_lib")

local SERVICE = {
    script = "script.turn_on", scene = "scene.turn_on", button = "button.press",
    input_button = "input_button.press", automation = "automation.trigger",
    media_player = "media_player.media_play_pause",
}
local ON = { on = true, open = true, playing = true, unlocked = true }
local MOMENTARY = { script = true, scene = true, button = true, input_button = true, automation = true }

local function domain(b) return b.entity and b.entity:match("^([^.]+)") end

return {
    type = "buttons",
    default_title = false,

    entities = function(cfg)
        local ids = {}
        for _, b in ipairs(cfg.buttons or {}) do if b.entity then ids[#ids + 1] = b.entity end end
        return ids
    end,

    render = function(cfg, state, ctx, w, h)
        local list = cfg.buttons or {}
        if #list == 0 then return lib.box(lib.text("No buttons configured", { size = 14 }), w, h) end
        return lib.grid(#list, cfg.columns or math.min(4, #list), w, h, lib.scale(8), function(i, bw, bh)
            local b = list[i]
            local st = b.entity and ctx.states[b.entity]
            local on = st and not MOMENTARY[domain(b)] and ON[st.state] or false
            local label = b.name or lib.friendlyName(st, b.entity)
            local flash = state.flash and state.flash.i == i and os.time() - state.flash.t < 4 and state.flash.text
            if flash then label = flash end
            return lib.button(ctx, tostring(i), label, bw, bh, { max = cfg.size or 20, inverted = on,
                disabled = st and st.state == "unavailable" })
        end)
    end,

    on_tap = function(cfg, state, ctx, zone)
        local i = tonumber(zone or "")
        local b = i and cfg.buttons[i]
        if not b then return end
        local d = domain(b)
        local st = b.entity and ctx.states[b.entity]
        local service = b.service
        if not service and d == "lock" then
            service = (st and st.state == "locked") and "lock.unlock" or "lock.lock"
        end
        service = service or SERVICE[d] or "homeassistant.toggle"
        local data = {}
        if b.entity then data.entity_id = b.entity end
        for k, v in pairs(b.data or {}) do data[k] = v end
        local function go()
            local ok, err = ctx.api:callService(service, data)
            state.flash = { i = i, t = os.time(), text = ok and "Sent" or ("Failed: " .. tostring(err)) }
            if ok and st and (st.state == "on" or st.state == "off") and not MOMENTARY[d] then
                st.state = st.state == "on" and "off" or "on"
                state.flash = nil
            end
            return ok
        end
        -- Unlocking always asks, whether or not confirm is set.
        if b.confirm or service == "lock.unlock" then
            UIManager:show(ConfirmBox:new{
                text = (b.name or b.entity or service) .. "\n" .. service:gsub("[._]", " ") .. "?",
                ok_text = "Yes",
                ok_callback = function() go(); ctx.dashboard:afterAction(ctx.card) end,
            })
            return
        end
        return go()
    end,
}
