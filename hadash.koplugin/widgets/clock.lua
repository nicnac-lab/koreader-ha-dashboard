--[[ clock — big time with date underneath. Redraws every minute (tick).

    { type = "clock" }
    { type = "clock", format_24h = true, date_format = "%a %d %b", show_date = true, font = "serif_bold" }
]]
local lib = require("hadash_lib")

return {
    type = "clock",
    tick = true,
    default_title = false,

    render = function(cfg, state, ctx, w, h)
        local t = os.time()
        local use24 = cfg.format_24h
        if use24 == nil then use24 = ctx.config.clock_24h end
        local show_date = cfg.show_date ~= false
        local time_h = math.floor(h * (show_date and 0.68 or 0.95))
        local tw = lib.fitText(lib.formatTime(t, use24), w, time_h,
            { font = cfg.font or "sans_bold", max = cfg.max_size or 140, min = 20 })
        local group = lib.VerticalGroup:new{ align = "center", tw }
        if show_date then
            local date = os.date(cfg.date_format or "%A, %B %d", t):gsub(" 0(%d)", " %1")
            table.insert(group, lib.fitText(date, w, h - tw:getSize().h,
                { font = cfg.date_font or "sans", max = cfg.date_size or 36, min = 12 }))
        end
        return lib.box(group, w, h)
    end,
}
