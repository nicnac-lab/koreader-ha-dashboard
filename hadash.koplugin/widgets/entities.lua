--[[ entities — a list of name / value rows.

    { type = "entities", title = "Climate", entities = {
        "sensor.bedroom_temperature",
        { entity = "sensor.bedroom_humidity", name = "Bedroom RH", decimals = 0 },
        { entity = "binary_sensor.front_door", name = "Front door", map = { on = "Open", off = "Closed" } },
    } }
]]
local lib = require("hadash_lib")

local function rows(cfg)
    local out = {}
    for _, e in ipairs(cfg.entities or {}) do
        out[#out + 1] = type(e) == "string" and { entity = e } or e
    end
    return out
end

return {
    type = "entities",
    default_title = "Sensors",

    entities = function(cfg)
        local ids = {}
        for _, r in ipairs(rows(cfg)) do ids[#ids + 1] = r.entity end
        return ids
    end,

    render = function(cfg, state, ctx, w, h)
        local list = rows(cfg)
        if #list == 0 then
            return lib.box(lib.text("No entities configured", { size = 14 }), w, h)
        end
        local row_h = math.floor(h / #list)
        local name_w = math.floor(w * (cfg.name_ratio or 0.6))
        local val_w = w - name_w
        -- One font size for the whole list so it looks tidy.
        local size = cfg.size
        if not size then
            size = math.max(10, math.min(cfg.max_size or 30, math.floor(row_h / lib.scale(1) * 0.5)))
        end
        local group = lib.VerticalGroup:new{ align = "left" }
        for _, r in ipairs(list) do
            local st = ctx.states[r.entity]
            local name = r.name or lib.friendlyName(st, r.entity)
            table.insert(group, lib.HorizontalGroup:new{
                lib.box(lib.text(name, { size = size, max_width = name_w }), name_w, row_h, "left"),
                lib.box(lib.text(lib.formatState(st, r), { font = "sans_bold", size = size, max_width = val_w }),
                        val_w, row_h, "right"),
            })
        end
        return lib.box(group, w, h, "left", "top")
    end,
}
