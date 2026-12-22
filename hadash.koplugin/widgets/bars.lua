--[[ bars — labelled percentage bars: server CPU/RAM/disk, batteries, humidity.

    { type = "bars", title = "ZimaBoard", bars = {
        { entity = "sensor.system_monitor_processor_use", name = "CPU" },
        { entity = "sensor.system_monitor_memory_usage",  name = "RAM" },
        { entity = "sensor.system_monitor_disk_usage",    name = "Disk", warn = 85 },
    } }
    { type = "bars", title = "Batteries", bars = { { entity = "sensor.front_door_battery", warn_below = 20 } } }
]]
local lib = require("hadash_lib")

return {
    type = "bars",
    default_title = "System",
    entities = function(cfg)
        local ids = {}
        for _, b in ipairs(cfg.bars or {}) do ids[#ids + 1] = b.entity end
        return ids
    end,

    render = function(cfg, state, ctx, w, h)
        local list = cfg.bars or {}
        if #list == 0 then return lib.box(lib.text("No bars configured", { size = 14 }), w, h) end
        local row_h = math.floor(h / #list)
        local size = math.max(9, math.min(cfg.size or 17, math.floor(row_h / lib.scale(1) * 0.42)))
        local name_w, val_w = math.floor(w * 0.34), math.floor(w * 0.2)
        local bar_w = w - name_w - val_w
        local fg = lib.fg()
        local g = lib.VerticalGroup:new{ align = "left" }
        for _, b in ipairs(list) do
            local st = ctx.states[b.entity]
            local v = st and tonumber(st.state)
            local lo, hi = b.min or 0, b.max or 100
            local warn = v and ((b.warn and v >= b.warn) or (b.warn_below and v <= b.warn_below))
            table.insert(g, lib.HorizontalGroup:new{ align = "center",
                lib.box(lib.text(b.name or lib.friendlyName(st, b.entity), { size = size, max_width = name_w - lib.scale(6) }),
                    name_w, row_h, "left"),
                lib.canvas(bar_w, row_h, function(bb, x, y, cw, ch)
                    local bh = math.min(math.floor(ch * 0.4), lib.scale(14))
                    local by = y + math.floor((ch - bh) / 2)
                    bb:paintBorder(x, by, cw, bh, 2, fg)
                    if v then
                        local f = math.max(0, math.min(1, (v - lo) / (hi - lo)))
                        bb:paintRect(x, by, math.floor(cw * f), bh, warn and fg or lib.GRAY)
                    end
                end),
                lib.box(lib.text((warn and "! " or "") .. lib.formatState(st, { decimals = 0, unit = b.unit }),
                    { font = "sans_bold", size = size, max_width = val_w }), val_w, row_h, "right"),
            })
        end
        return lib.box(g, w, h, "left", "top")
    end,
}
