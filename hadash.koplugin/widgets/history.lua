--[[ history — line graph of a numeric sensor over the last N hours.

    { type = "history", entity = "sensor.bedroom_temperature", hours = 24 }
    { type = "history", entity = "sensor.office_humidity", hours = 48, name = "Office RH",
      decimals = 0, fetch_minutes = 15 }
]]
local lib = require("hadash_lib")

return {
    type = "history",

    entities = function(cfg) return { cfg.entity } end,

    default_title = function(cfg, state, ctx)
        local n = cfg.name or lib.friendlyName(ctx.states[cfg.entity], cfg.entity)
        return string.format("%s · %dh", n, cfg.hours or 24)
    end,

    update = function(cfg, state, ctx)
        local every = (cfg.fetch_minutes or 15) * 60
        if ctx.online and cfg.entity and (not state.time or os.time() - state.time >= every) then
            local data = ctx.api:history({ cfg.entity }, cfg.hours or 24)
            if data then
                state.points = data[cfg.entity] or {}
                state.time = os.time()
            end
        end
    end,

    render = function(cfg, state, ctx, w, h)
        local pts = state.points or {}
        local st = ctx.states[cfg.entity]
        local now_str = lib.formatState(st, cfg)
        local label = lib.text(now_str, { font = "sans_bold", size = cfg.value_size or 26 })
        local lab_h = label:getSize().h
        local gh = h - lab_h - lib.scale(4)
        if #pts < 2 then
            return lib.VerticalGroup:new{ align = "left", label,
                lib.box(lib.text("Collecting history…", { size = 14, color = lib.GRAY }), w, gh) }
        end
        local lo, hi = math.huge, -math.huge
        for _, p in ipairs(pts) do lo = math.min(lo, p.v); hi = math.max(hi, p.v) end
        if hi - lo < 1e-6 then hi = lo + 1 end
        local t1 = os.time()
        local t0 = t1 - (cfg.hours or 24) * 3600
        local dec = cfg.decimals or 1
        local fmt = "%." .. dec .. "f"
        local axis_w = lib.scale(44)
        local graph = lib.canvas(w, gh, function(bb, x, y, cw, ch)
            local gx, gw = x + axis_w, cw - axis_w
            local fg = lib.BLACK
            -- axis labels
            local top = lib.text(string.format(fmt, hi), { size = 11, color = lib.GRAY })
            local bot = lib.text(string.format(fmt, lo), { size = 11, color = lib.GRAY })
            top:paintTo(bb, x, y)
            bot:paintTo(bb, x, y + ch - bot:getSize().h)
            top:free(); bot:free()
            bb:paintRect(gx, y + ch - 1, gw, 1, lib.LIGHT_GRAY)
            bb:paintRect(gx, y, 1, ch, lib.LIGHT_GRAY)
            -- step line (HA history is state changes, so hold each value until the next)
            local lw = math.max(2, lib.scale(2))
            local function px(t) return gx + math.floor((math.max(t, t0) - t0) / (t1 - t0) * (gw - 1)) end
            local function py(v) return y + math.floor((hi - v) / (hi - lo) * (ch - lw)) end
            for i = 1, #pts do
                local a = pts[i]
                local b = pts[i + 1] or { t = t1, v = a.v }
                local x0, x1 = px(a.t), px(b.t)
                local y0, y1 = py(a.v), py(b.v)
                bb:paintRect(x0, y0, math.max(1, x1 - x0), lw, fg)
                if pts[i + 1] then
                    bb:paintRect(x1, math.min(y0, y1), lw, math.abs(y1 - y0) + lw, fg)
                end
            end
        end)
        return lib.VerticalGroup:new{ align = "left", label, lib.vspan(lib.scale(4)), graph }
    end,
}
