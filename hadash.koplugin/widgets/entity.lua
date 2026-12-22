--[[ entity — one big value (temperature, humidity, power, door state…).

    { type = "entity", entity = "sensor.living_room_temperature" }
    { type = "entity", entity = "sensor.garage_humidity", name = "Garage", decimals = 0,
      unit = "%", map = { on = "Open", off = "Closed" },
      secondary = "sensor.garage_temperature" }   -- optional smaller second value
]]
local lib = require("hadash_lib")

return {
    type = "entity",

    entities = function(cfg) return { cfg.entity, cfg.secondary } end,

    default_title = function(cfg, state, ctx)
        return cfg.name or lib.friendlyName(ctx.states[cfg.entity], cfg.entity)
    end,

    render = function(cfg, state, ctx, w, h)
        local st = ctx.states[cfg.entity]
        local value = lib.formatState(st, cfg)
        local group = lib.VerticalGroup:new{ align = "center" }
        local main_h = cfg.secondary and math.floor(h * 0.7) or h
        table.insert(group, lib.fitText(value, w, main_h,
            { font = cfg.font or "sans_bold", max = cfg.max_size or 90, min = 14 }))
        if cfg.secondary then
            local s2 = lib.formatState(ctx.states[cfg.secondary], { decimals = cfg.secondary_decimals })
            table.insert(group, lib.fitText(s2, w, h - main_h, { max = 28, min = 10 }))
        end
        return lib.box(group, w, h)
    end,
}
