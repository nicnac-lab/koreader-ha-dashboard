--[[ calendar — upcoming events from one or more HA calendar entities
     (Google Calendar, CalDAV, Local Calendar, Holidays…).

    { type = "calendar", entities = { "calendar.family", "calendar.holidays" }, days = 7, max = 6 }
]]
local lib = require("hadash_lib")

local function ids(cfg)
    if cfg.entity then return { cfg.entity } end
    return cfg.entities or {}
end

local function startOf(ev)
    local s = ev.start or {}
    local t = lib.parseISO(s.dateTime or s.date)
    return t, s.date ~= nil and s.dateTime == nil
end

return {
    type = "calendar",
    default_title = "Upcoming",

    update = function(cfg, state, ctx)
        local every = (cfg.fetch_minutes or 15) * 60
        if not ctx.online or (state.time and os.time() - state.time < every) then return end
        local all = {}
        for _, id in ipairs(ids(cfg)) do
            local evs = ctx.api:calendar(id, cfg.days or 7)
            if type(evs) == "table" then
                for _, ev in ipairs(evs) do
                    local t, allday = startOf(ev)
                    if t then all[#all + 1] = { t = t, allday = allday, summary = ev.summary or "(no title)" } end
                end
            end
        end
        table.sort(all, function(a, b) return a.t < b.t end)
        state.events = all
        state.time = os.time()
    end,

    render = function(cfg, state, ctx, w, h)
        local evs = state.events or {}
        if #evs == 0 then
            return lib.box(lib.text(state.time and "Nothing scheduled" or "…", { size = 18, color = lib.GRAY }), w, h)
        end
        local max = math.min(cfg.max or 6, #evs)
        local row_h = math.floor(h / max)
        local size = cfg.size or math.max(10, math.min(24, math.floor(row_h / lib.scale(1) * 0.45)))
        local when_w = math.floor(w * 0.34)
        local group = lib.VerticalGroup:new{ align = "left" }
        local use24 = ctx.config.clock_24h
        for i = 1, max do
            local ev = evs[i]
            local day = lib.dayKey(ev.t) == lib.dayKey() and "Today"
                     or lib.dayKey(ev.t) == lib.dayKey(os.time() + 86400) and "Tmrw"
                     or os.date("%a %d", ev.t):gsub(" 0", " ")
            local when = ev.allday and day or (day .. " " .. lib.formatTime(ev.t, use24))
            table.insert(group, lib.HorizontalGroup:new{
                lib.box(lib.text(when, { font = "sans_bold", size = size, max_width = when_w }), when_w, row_h, "left"),
                lib.box(lib.text(ev.summary, { size = size, max_width = w - when_w }), w - when_w, row_h, "left"),
            })
        end
        return lib.box(group, w, h, "left", "top")
    end,
}
