--[[ rooms — a grid with one tile per room: big temperature, small humidity.
     A tile turns black when it's outside its low/high limits.

    { type = "rooms", columns = 3, low = 62, high = 80, rooms = {
        { name = "Living room", temperature = "sensor.living_room_temperature",
                                humidity    = "sensor.living_room_humidity" },
        { name = "Outside",     temperature = "sensor.outdoor_temperature", low = 32, high = 100,
                                battery     = "sensor.outdoor_battery" },   -- shown only when low
    } }
]]
local lib = require("hadash_lib")

local function value(ctx, id)
    local st = id and ctx.states[id]
    return st and tonumber(st.state)
end

return {
    type = "rooms",
    default_title = "Rooms",

    entities = function(cfg)
        local ids = {}
        for _, r in ipairs(cfg.rooms or {}) do
            for _, k in ipairs({ "temperature", "humidity", "battery" }) do
                if r[k] then ids[#ids + 1] = r[k] end
            end
        end
        return ids
    end,

    render = function(cfg, state, ctx, w, h)
        local rooms = cfg.rooms or {}
        if #rooms == 0 then return lib.box(lib.text("No rooms configured", { size = 14 }), w, h) end
        return lib.grid(#rooms, cfg.columns or math.min(3, #rooms), w, h, lib.scale(8), function(i, tw, th)
            local r = rooms[i]
            local t, rh, bat = value(ctx, r.temperature), value(ctx, r.humidity), value(ctx, r.battery)
            local low, high = r.low or cfg.low, r.high or cfg.high
            local alert = t and ((low and t < low) or (high and t > high)) or false
            return lib.tile(tw, th, alert, function(iw, ih)
                local sub = {}
                if rh then sub[#sub + 1] = string.format("%d%% RH", math.floor(rh + 0.5)) end
                if bat and bat <= (cfg.battery_low or 20) then sub[#sub + 1] = string.format("battery %d%%", bat) end
                local g = lib.VerticalGroup:new{ align = "center",
                    lib.fitText(r.name or r.temperature, iw, math.floor(ih * 0.27), { max = 18, min = 9 }),
                    lib.fitText(t and string.format(cfg.decimals == 1 and "%.1f°" or "%d°",
                        cfg.decimals == 1 and t or math.floor(t + 0.5)) or "—",
                        iw, math.floor(ih * 0.46), { font = "sans_bold", max = 46, min = 12 }),
                }
                if #sub > 0 then
                    table.insert(g, lib.fitText(table.concat(sub, " · "), iw, math.floor(ih * 0.25), { max = 14, min = 8 }))
                end
                return g
            end)
        end)
    end,
}
