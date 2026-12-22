--[[ thermostat — current temperature, target, and −/+ and mode buttons for any
     HA climate entity (ecobee, Nest, Honeywell, a mini split…).

    { type = "thermostat", entity = "climate.hallway" }
    { type = "thermostat", entity = "climate.hallway", name = "Upstairs",
      step = 1, min = 60, max = 78,             -- your own safety limits
      modes = { "heat", "cool", "off" } }       -- what the mode button cycles through

  Taps on − / + are collected and sent as ONE change shortly after you stop
  tapping, so stepping by 5 degrees doesn't send five commands.
]]
local UIManager = require("ui/uimanager")
local lib = require("hadash_lib")

local MODE = { heat = "Heat", cool = "Cool", heat_cool = "Auto", auto = "Auto",
               off = "Off", dry = "Dry", fan_only = "Fan" }
local ACTION = { heating = "Heating now", cooling = "Cooling now", idle = "Idle", off = "Off",
                 preheating = "Preheating", fan = "Fan running", drying = "Drying", defrosting = "Defrosting" }

local function num(v) return (not lib.isNull(v)) and tonumber(v) or nil end
local function fmt(v)
    if not v then return "–" end
    return (string.format(v == math.floor(v) and "%d°" or "%.1f°", v))
end

-- Which attribute(s) hold the target. Auto mode has a low/high pair.
local function targets(st)
    local a = st.attributes or {}
    local lo, hi = num(a.target_temp_low), num(a.target_temp_high)
    if num(a.temperature) then return { temperature = num(a.temperature) } end
    if lo and hi then return { target_temp_low = lo, target_temp_high = hi } end
    return nil
end

return {
    type = "thermostat",
    entities = function(cfg) return { cfg.entity } end,
    default_title = function(cfg, state, ctx)
        return cfg.name or lib.friendlyName(ctx.states[cfg.entity], cfg.entity)
    end,

    render = function(cfg, state, ctx, w, h)
        local st = ctx.states[cfg.entity]
        if not st or st.state == "unavailable" then
            return lib.box(lib.text(st and "Thermostat unavailable" or ("No data for " .. tostring(cfg.entity)),
                { size = 14, max_width = w }), w, h)
        end
        local a = st.attributes or {}
        local t = state.pending or targets(st)
        local target
        if not t then target = "Off"
        elseif t.temperature then target = fmt(t.temperature)
        else target = fmt(t.target_temp_low) .. "–" .. fmt(t.target_temp_high) end

        local left_w = math.floor(w * 0.36)
        local btn_h = math.min(h, math.max(lib.scale(44), math.floor(h * 0.5)))
        local right_w = w - left_w
        local btn_w = math.floor(right_w * 0.27)
        local mid_w = right_w - 2 * btn_w

        local action = a.hvac_action
        local sub = {}
        if not lib.isNull(action) then sub[#sub + 1] = ACTION[action] or action end
        if num(a.current_humidity) then sub[#sub + 1] = string.format("%d%% RH", num(a.current_humidity)) end
        local left = lib.VerticalGroup:new{ align = "center",
            lib.fitText(fmt(num(a.current_temperature)), left_w - lib.scale(8), math.floor(h * 0.68),
                { font = "sans_bold", max = 80, min = 16 }),
            lib.fitText(table.concat(sub, " · "), left_w - lib.scale(8), math.floor(h * 0.22),
                { max = 16, min = 9, color = lib.GRAY }),
        }
        local controls = lib.HorizontalGroup:new{ align = "center",
            lib.button(ctx, "down", "−", btn_w, btn_h, { max = 40, disabled = not t }),
            lib.box(lib.VerticalGroup:new{ align = "center",
                lib.text(state.pending and "setting…" or "Set to", { size = 12, color = lib.GRAY }),
                lib.fitText(target, mid_w - lib.scale(10), btn_h - lib.scale(18), { font = "sans_bold", max = 44, min = 12 }),
            }, mid_w, btn_h),
            lib.button(ctx, "up", "+", btn_w, btn_h, { max = 40, disabled = not t }),
        }
        local right = lib.VerticalGroup:new{ align = "center", controls }
        local rest = h - btn_h - lib.scale(8)
        if rest > lib.scale(26) then
            table.insert(right, lib.vspan(lib.scale(8)))
            table.insert(right, lib.button(ctx, "mode", state.error or ("Mode: " .. (MODE[st.state] or st.state)),
                right_w, math.min(rest, lib.scale(44)), { max = 18, inverted = action == "heating" or action == "cooling" }))
        end
        return lib.HorizontalGroup:new{ align = "center",
            lib.box(left, left_w, h), lib.box(right, right_w, h) }
    end,

    on_tap = function(cfg, state, ctx, zone)
        local st = ctx.states[cfg.entity]
        if not st or not zone then return end
        state.error = nil
        local a = st.attributes or {}
        if zone == "mode" then
            local allowed = {}
            for _, m in ipairs(a.hvac_modes or {}) do allowed[m] = true end
            local cycle = {}
            for _, m in ipairs(cfg.modes or a.hvac_modes or {}) do
                if allowed[m] then cycle[#cycle + 1] = m end
            end
            if #cycle == 0 then return end
            local nxt = cycle[1]
            for i, m in ipairs(cycle) do if m == st.state then nxt = cycle[i % #cycle + 1] end end
            local ok, err = ctx.api:callService("climate.set_hvac_mode", { entity_id = cfg.entity, hvac_mode = nxt })
            if not ok then state.error = "Failed: " .. tostring(err) return end
            st.state = nxt
            return true
        end
        local t = state.pending or targets(st)
        if not t then return end
        local step = cfg.step or num(a.target_temp_step) or 1
        local d = zone == "up" and step or -step
        local lo = math.max(cfg.min or -math.huge, num(a.min_temp) or -math.huge)
        local hi = math.min(cfg.max or math.huge, num(a.max_temp) or math.huge)
        local new = {}
        for k, v in pairs(t) do new[k] = math.max(lo, math.min(hi, v + d)) end
        -- In auto mode don't let the band collapse against a limit.
        if new.target_temp_low and new.target_temp_high - new.target_temp_low < t.target_temp_high - t.target_temp_low then
            return
        end
        state.pending = new
        if state.send then UIManager:unschedule(state.send) end
        state.send = function()
            local data = { entity_id = cfg.entity }
            for k, v in pairs(state.pending or {}) do data[k] = v end
            local ok, err = ctx.api:callService("climate.set_temperature", data)
            if ok then
                for k, v in pairs(state.pending or {}) do a[k] = v end
            else
                state.error = "Failed: " .. tostring(err)
            end
            state.pending, state.send = nil, nil
            ctx.dashboard:afterAction(ctx.card)
        end
        UIManager:scheduleIn(cfg.send_delay or 1.5, state.send)
    end,
}
