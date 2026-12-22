--[[ weather — current conditions + daily forecast from any HA weather entity.
     A fresh HA install already has weather.forecast_home (Met.no).

    { type = "weather" }
    { type = "weather", entity = "weather.forecast_home", days = 5, forecast_minutes = 30 }
]]
local lib = require("hadash_lib")

local LABEL = {
    ["clear-night"] = "Clear", cloudy = "Cloudy", exceptional = "Severe", fog = "Fog",
    hail = "Hail", lightning = "Storms", ["lightning-rainy"] = "Storms", partlycloudy = "Partly cloudy",
    pouring = "Heavy rain", rainy = "Rain", snowy = "Snow", ["snowy-rainy"] = "Sleet",
    sunny = "Sunny", windy = "Windy", ["windy-variant"] = "Windy",
}

-- Tiny vector icons drawn with Blitbuffer primitives.
local function drawIcon(cond, bb, x, y, w, h)
    local s = math.min(w, h)
    local cx, cy = x + math.floor(w / 2), y + math.floor(h / 2)
    local black, white = lib.fg(), lib.bg()
    local lw = math.max(2, math.floor(s / 18))

    local function sun(ox, oy, r)
        bb:paintCircle(ox, oy, r, black, lw)
        for i = 0, 7 do
            local a = i * math.pi / 4
            for d = r + lw * 2, r + lw * 4 do
                local px, py = math.floor(ox + math.cos(a) * d), math.floor(oy + math.sin(a) * d)
                bb:paintRect(px - math.floor(lw / 2), py - math.floor(lw / 2), lw, lw, black)
            end
        end
    end
    local function cloud(ox, oy, r)
        -- filled silhouette then hollow it out for an outlined cloud
        local parts = { { -r, 0, r * 0.7 }, { 0, -r * 0.45, r }, { r, 0, r * 0.75 } }
        for _, p in ipairs(parts) do bb:paintCircle(math.floor(ox + p[1]), math.floor(oy + p[2]), math.floor(p[3]), black) end
        bb:paintRect(math.floor(ox - r), math.floor(oy), math.floor(2 * r), math.floor(r * 0.75), black)
        local i = lw
        for _, p in ipairs(parts) do bb:paintCircle(math.floor(ox + p[1]), math.floor(oy + p[2]), math.floor(p[3] - i), white) end
        bb:paintRect(math.floor(ox - r), math.floor(oy), math.floor(2 * r), math.floor(r * 0.75 - i), white)
    end
    local function drops(ox, oy, r, n, snow)
        for k = 1, n do
            local px = math.floor(ox - r + (k - 0.5) * (2 * r / n))
            if snow then
                bb:paintCircle(px, math.floor(oy + r * 0.35), math.max(2, lw), black)
            else
                bb:paintRect(px, math.floor(oy), lw, math.floor(r * 0.6), black)
            end
        end
    end

    local r = math.floor(s * 0.22)
    if cond == "sunny" then
        sun(cx, cy, math.floor(s * 0.2))
    elseif cond == "clear-night" then
        bb:paintCircle(cx, cy, math.floor(s * 0.28), black)
        bb:paintCircle(cx + math.floor(s * 0.14), cy - math.floor(s * 0.1), math.floor(s * 0.25), white)
    elseif cond == "partlycloudy" then
        sun(cx - math.floor(s * 0.12), cy - math.floor(s * 0.12), math.floor(s * 0.14))
        cloud(cx + math.floor(s * 0.05), cy + math.floor(s * 0.08), math.floor(r * 0.9))
    elseif cond == "rainy" or cond == "pouring" or cond == "lightning-rainy" or cond == "hail" then
        cloud(cx, cy - math.floor(s * 0.1), r)
        drops(cx, cy + math.floor(r * 0.75), r, cond == "pouring" and 5 or 3, cond == "hail")
    elseif cond == "snowy" or cond == "snowy-rainy" then
        cloud(cx, cy - math.floor(s * 0.1), r)
        drops(cx, cy + math.floor(r * 0.75), r, 3, true)
    elseif cond == "lightning" then
        cloud(cx, cy - math.floor(s * 0.1), r)
        for k = 0, math.floor(r * 0.8) do
            bb:paintRect(cx + math.floor(k / 2) - (k > r * 0.4 and math.floor(r * 0.4) or 0), cy + math.floor(r * 0.7) + k, lw, 1, black)
        end
    elseif cond == "fog" or cond == "windy" or cond == "windy-variant" then
        for k = -1, 1 do
            bb:paintRect(cx - math.floor(s * 0.3) + (k == 0 and math.floor(s * 0.08) or 0), cy + k * math.floor(s * 0.15),
                         math.floor(s * 0.55), lw, black)
        end
    else
        cloud(cx, cy, r)
    end
end

local function dayName(fc)
    local t = lib.parseISO(fc.datetime)
    if not t then return "" end
    if lib.dayKey(t) == lib.dayKey() then return "Today" end
    return os.date("%a", t)
end

local function round(v) return v and tonumber(v) and string.format("%d", math.floor(tonumber(v) + 0.5)) or "–" end

return {
    type = "weather",
    default_title = false,

    entities = function(cfg) return { cfg.entity or "weather.forecast_home" } end,

    update = function(cfg, state, ctx)
        local id = cfg.entity or "weather.forecast_home"
        local every = (cfg.forecast_minutes or 30) * 60
        if ctx.online and (not state.fc_time or os.time() - state.fc_time >= every) then
            local fc = ctx.api:forecast(id, "daily")
            if fc then
                state.forecast = fc
                state.fc_time = os.time()
            end
        end
    end,

    render = function(cfg, state, ctx, w, h)
        local id = cfg.entity or "weather.forecast_home"
        local st = ctx.states[id]
        if not st then
            return lib.box(lib.text("No data for " .. id, { size = 14 }), w, h)
        end
        local a = st.attributes or {}
        local unit = a.temperature_unit or "°"
        local cond = st.state
        local fc = state.forecast or {}
        local days = math.min(cfg.days or 4, #fc)

        local top_h = days > 0 and math.floor(h * 0.58) or h
        local icon_w = math.min(top_h, math.floor(w * 0.3))
        local text_w = w - icon_w
        local temp = round(a.temperature) .. unit
        local line2 = LABEL[cond] or cond
        local details = {}
        if fc[1] then details[#details + 1] = "H " .. round(fc[1].temperature) .. "  L " .. round(fc[1].templow) end
        if a.humidity then details[#details + 1] = round(a.humidity) .. "% RH" end
        if a.wind_speed then details[#details + 1] = round(a.wind_speed) .. " " .. (a.wind_speed_unit or "") end

        local temp_w = lib.fitText(temp, text_w, math.floor(top_h * 0.5), { font = "sans_bold", max = 90, min = 18 })
        local cond_w = lib.fitText(line2, text_w, math.floor(top_h * 0.26), { max = 24, min = 10 })
        local det_w = lib.fitText(table.concat(details, " · "), text_w, math.floor(top_h * 0.2),
            { max = 15, min = 9, color = lib.GRAY })
        local right = lib.VerticalGroup:new{ align = "left", temp_w, cond_w, det_w }
        local top = lib.HorizontalGroup:new{
            align = "center",
            lib.canvas(icon_w, top_h, function(bb, x, y, cw, ch) drawIcon(cond, bb, x, y, cw, ch) end),
            lib.box(right, text_w, top_h, "left"),
        }
        if days == 0 then return top end

        local strip_h = h - top_h
        local col_w = math.floor(w / days)
        local strip = lib.HorizontalGroup:new{ align = "top" }
        for i = 1, days do
            local f = fc[i]
            local ic = math.floor(strip_h * 0.42)
            local col = lib.VerticalGroup:new{
                align = "center",
                lib.text(dayName(f), { font = "sans_bold", size = 14 }),
                lib.canvas(ic, ic, function(bb, x, y, cw, ch) drawIcon(f.condition, bb, x, y, cw, ch) end),
                lib.text(round(f.temperature) .. "° / " .. round(f.templow) .. "°", { size = 14 }),
            }
            table.insert(strip, lib.box(col, col_w, strip_h))
        end
        return lib.VerticalGroup:new{ align = "left", top, lib.rule(w, 1, lib.LIGHT_GRAY), strip }
    end,
}
