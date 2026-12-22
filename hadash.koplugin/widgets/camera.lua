--[[ camera — latest still from any HA camera, with optional doorbell info.
     E-ink can't do video: this is a snapshot, refreshed every so often.

    { type = "camera", entity = "camera.front_door_snapshot" }
    { type = "camera", entity = "camera.front_door_snapshot", name = "Front door",
      ding    = "event.front_door_ding",       -- "last ring" time   (event.* or binary_sensor.*)
      motion  = "event.front_door_motion",     -- "last motion" time
      battery = "sensor.front_door_battery",
      snapshot_button = "button.front_door_take_snapshot",   -- pressed when you tap the card
      fetch_seconds = 300, fit = "auto" }
        -- fit: "cover" crops to fill, "contain" shows everything,
        --      "auto" (default) fills only if little gets cropped
]]
local UIManager = require("ui/uimanager")
local lib = require("hadash_lib")

local function when(st)
    if not st or st.state == "unavailable" or st.state == "unknown" then return nil end
    local at = st.attributes or {}
    local exact = lib.parseISO(at.lastDingTime) or lib.parseISO(at.lastMotionTime) -- ring-mqtt
    if exact then return lib.ago(exact) end
    if at.lastDing or at.lastMotion then return nil end
    if st.state == "on" then return "now" end
    local t = lib.parseISO(st.state) or lib.parseISO(st.last_changed)
    return t and lib.ago(t)
end

return {
    type = "camera",
    entities = function(cfg) return { cfg.ding, cfg.motion, cfg.battery } end,
    default_title = function(cfg)
        return cfg.name or (tostring(cfg.entity):gsub("^camera%.", ""):gsub("_", " "))
    end,

    update = function(cfg, state, ctx)
        if not ctx.online or not cfg.entity then return end
        if state.time and not state.force and os.time() - state.time < (cfg.fetch_seconds or 300) then return end
        state.force = nil
        local img, err = ctx.api:cameraImage(cfg.entity)
        if img then
            state.img, state.time, state.err = img, os.time(), nil
        else
            state.err = err
        end
    end,

    render = function(cfg, state, ctx, w, h)
        local info = {}
        if cfg.ding then info[#info + 1] = "Rang " .. (when(ctx.states[cfg.ding]) or "–") end
        if cfg.motion then info[#info + 1] = "Motion " .. (when(ctx.states[cfg.motion]) or "–") end
        if cfg.battery and ctx.states[cfg.battery] then
            info[#info + 1] = "Battery " .. lib.formatState(ctx.states[cfg.battery], { decimals = 0 })
        end
        if state.waiting then info = { "Asking the camera for a new picture…" }
        elseif state.err then info[#info + 1] = "picture failed: " .. tostring(state.err)
        elseif #info == 0 and state.time then info[1] = "Fetched " .. lib.formatTime(state.time, ctx.config.clock_24h) end
        local cap = lib.fitText(table.concat(info, "  ·  "), w, nil, { max = 14, min = 9 })
        local ih = h - cap:getSize().h - lib.scale(4)
        local pic = state.img and lib.image(state.img, w, ih, cfg.fit or "auto")
        pic = lib.box(pic or lib.text(state.err and "No picture yet" or "Loading picture…",
            { size = 16, color = lib.GRAY }), w, ih)
        return lib.VerticalGroup:new{ align = "center", pic, lib.vspan(lib.scale(4)), lib.box(cap, w, cap:getSize().h) }
    end,

    on_tap = function(cfg, state, ctx)
        state.force = true
        if not cfg.snapshot_button then return true end
        local ok, err = ctx.api:callService("button.press", { entity_id = cfg.snapshot_button })
        if not ok then state.err = err return end
        -- Battery cameras need a few seconds to wake up and upload.
        state.waiting = true
        local card, dash = ctx.card, ctx.dashboard
        UIManager:scheduleIn(cfg.snapshot_wait or 6, function()
            state.waiting = nil
            dash:refresh()
        end)
        return false, card
    end,
}
