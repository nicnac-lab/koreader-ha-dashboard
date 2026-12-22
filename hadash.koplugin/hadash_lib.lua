--[[--
Shared helpers for HA Dashboard widgets.

Widget modules get this table via `require("hadash_lib")`. Everything a
widget needs for drawing, fitting text, HTTP, JSON, dates and caching lives
here so individual widgets stay short.
--]]

local Blitbuffer = require("ffi/blitbuffer")
local DataStorage = require("datastorage")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local LuaSettings = require("luasettings")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Widget = require("ui/widget/widget")
local logger = require("logger")

local Screen = Device.screen

local lib = {}

lib.Blitbuffer = Blitbuffer
lib.Geom = Geom
lib.Screen = Screen
lib.VerticalGroup = VerticalGroup
lib.HorizontalGroup = HorizontalGroup
lib.TextWidget = TextWidget
lib.TextBoxWidget = TextBoxWidget
lib.BLACK = Blitbuffer.COLOR_BLACK
lib.WHITE = Blitbuffer.COLOR_WHITE
lib.GRAY = Blitbuffer.COLOR_DARK_GRAY
lib.LIGHT_GRAY = Blitbuffer.COLOR_LIGHT_GRAY

-- Set by the dashboard while rendering an inverted (white-on-black) card.
lib.inverted = false
function lib.fg() return lib.inverted and lib.WHITE or lib.BLACK end
function lib.bg() return lib.inverted and lib.BLACK or lib.WHITE end

function lib.scale(px) return Screen:scaleBySize(px) end

function lib.vspan(h) return VerticalSpan:new{ width = h } end
function lib.hspan(w) return HorizontalSpan:new{ width = w } end

-- ---------------------------------------------------------------------------
-- Fonts. Sizes are unscaled; Font:getFace scales them for the screen DPI.
-- ---------------------------------------------------------------------------
lib.fonts = {
    sans         = "NotoSans-Regular.ttf",
    sans_bold    = "NotoSans-Bold.ttf",
    serif        = "NotoSerif-Regular.ttf",
    serif_bold   = "NotoSerif-Bold.ttf",
    serif_italic = "NotoSerif-Italic.ttf",
    mono         = "DroidSansMono.ttf",
}

function lib.face(name, size)
    return Font:getFace(lib.fonts[name] or name or lib.fonts.sans, size or 20)
end

--- Single line of text, truncated to max_width.
function lib.text(str, opts)
    opts = opts or {}
    return TextWidget:new{
        text = tostring(str or ""),
        face = lib.face(opts.font or "sans", opts.size or 20),
        bold = opts.bold,
        fgcolor = opts.color or lib.fg(),
        max_width = opts.max_width,
        padding = 0,
    }
end

--- Wrapped text block of a fixed width.
function lib.textbox(str, width, opts)
    opts = opts or {}
    return TextBoxWidget:new{
        text = tostring(str or ""),
        face = lib.face(opts.font or "sans", opts.size or 20),
        bold = opts.bold,
        width = width,
        height = opts.height,
        height_overflow_show_ellipsis = opts.height ~= nil,
        alignment = opts.align or "left",
        fgcolor = opts.color or lib.fg(),
        bgcolor = lib.bg(),
        line_height = opts.line_height or 0.25,
    }
end

--- Largest font size (max..min) at which `str` fits in w x h. Falls back to
-- min size with ellipsis if it never fits.
function lib.fitTextBox(str, w, h, opts)
    opts = opts or {}
    local max, min = opts.max or 40, opts.min or 12
    local size = max
    while size >= min do
        local tb = lib.textbox(str, w, { font = opts.font, size = size, bold = opts.bold,
                                         align = opts.align, color = opts.color,
                                         line_height = opts.line_height })
        if tb:getSize().h <= h or size == min then
            if tb:getSize().h > h then
                tb:free()
                return lib.textbox(str, w, { font = opts.font, size = size, bold = opts.bold,
                                             align = opts.align, height = h, color = opts.color,
                                             line_height = opts.line_height })
            end
            return tb
        end
        tb:free()
        size = size - 2
    end
end

--- Largest single-line size at which `str` fits in width w (and height h).
function lib.fitText(str, w, h, opts)
    opts = opts or {}
    local size = opts.max or 60
    local min = opts.min or 12
    while size > min do
        local tw = lib.text(str, { font = opts.font, size = size, bold = opts.bold, color = opts.color })
        local s = tw:getSize()
        if s.w <= w and (not h or s.h <= h) then return tw end
        tw:free()
        size = size - 2
    end
    return lib.text(str, { font = opts.font, size = min, bold = opts.bold, max_width = w, color = opts.color })
end

-- ---------------------------------------------------------------------------
-- Layout primitives
-- ---------------------------------------------------------------------------

--- Fixed-size box that positions one child. halign: left|center|right,
-- valign: top|center|bottom.
local Box = Widget:extend{
    w = 0, h = 0, halign = "center", valign = "center",
}
function Box:getSize() return Geom:new{ w = self.w, h = self.h } end
function Box:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    local child = self[1]
    if not child then return end
    local cs = child:getSize()
    local cx, cy = x, y
    if self.halign == "center" then cx = x + math.floor((self.w - cs.w) / 2)
    elseif self.halign == "right" then cx = x + self.w - cs.w end
    if self.valign == "center" then cy = y + math.floor((self.h - cs.h) / 2)
    elseif self.valign == "bottom" then cy = y + self.h - cs.h end
    child:paintTo(bb, cx, cy)
end
function Box:free()
    if self[1] and self[1].free then self[1]:free() end
end
lib.Box = Box

function lib.box(child, w, h, halign, valign)
    return Box:new{ w = w, h = h, halign = halign or "center", valign = valign or "center", child }
end

--- Horizontal rule.
local Rule = Widget:extend{ w = 0, thickness = 1, color = nil }
function Rule:getSize() return Geom:new{ w = self.w, h = self.thickness } end
function Rule:paintTo(bb, x, y)
    bb:paintRect(x, y, self.w, self.thickness, self.color or self._fg or lib.BLACK)
end
lib.Rule = Rule
function lib.rule(w, thickness, color) return Rule:new{ w = w, thickness = thickness or 1, color = color, _fg = lib.fg() } end

--- Arbitrary drawing: fn(bb, x, y, w, h) is called at paint time.
local Canvas = Widget:extend{ w = 0, h = 0, draw = nil }
function Canvas:getSize() return Geom:new{ w = self.w, h = self.h } end
function Canvas:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    if self.draw then self.draw(bb, x, y, self.w, self.h) end
end
lib.Canvas = Canvas
function lib.canvas(w, h, draw) return Canvas:new{ w = w, h = h, draw = draw } end

--- Card frame used around every dashboard cell. Draws border + optional title,
-- then paints `content` (built by a widget's render()) inside.
local Card = Widget:extend{
    w = 0, h = 0, title = nil, style = nil, content = nil,
}
function Card:getSize() return Geom:new{ w = self.w, h = self.h } end
function Card:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    local st = self.style
    local bg = st.inverted and lib.BLACK or lib.WHITE
    if st.radius and st.radius > 0 then
        bb:paintRoundedRect(x, y, self.w, self.h, bg, st.radius)
    else
        bb:paintRect(x, y, self.w, self.h, bg)
    end
    if st.border > 0 then
        bb:paintBorder(x, y, self.w, self.h, st.border, st.inverted and lib.WHITE or lib.BLACK, st.radius)
    end
    if self._title_w then
        self._title_w:paintTo(bb, x + st.padding, y + st.padding)
    end
    if self.content then
        self.content:paintTo(bb, x + self.cx, y + self.cy)
    end
end
function Card:free()
    if self._title_w then self._title_w:free() end
    if self.content and self.content.free then self.content:free() end
end
lib.Card = Card

--- Returns a Card shell plus the inner content area size. The caller sets
-- card.content after rendering into (inner_w, inner_h).
function lib.makeCard(w, h, title, style)
    local card = Card:new{ w = w, h = h, title = title, style = style }
    local pad = style.padding
    local top = pad
    if title and title ~= "" and style.show_titles then
        card._title_w = lib.text(title:upper(), {
            font = "sans_bold", size = style.title_size,
            color = style.inverted and lib.WHITE or lib.GRAY,
            max_width = w - 2 * pad,
        })
        top = top + card._title_w:getSize().h + math.floor(pad / 2)
    end
    card.cx, card.cy = pad, top
    return card, math.max(1, w - 2 * pad), math.max(1, h - top - pad)
end

-- ---------------------------------------------------------------------------
-- Interactive pieces: buttons with their own tap zone, icons, grids, images
-- ---------------------------------------------------------------------------

--- Simple vector icons: play, pause, prev, next, plus, minus.
function lib.drawIcon(name, bb, x, y, w, h, color)
    local s = math.floor(math.min(w, h))
    if s < 4 then return end
    local cx, cy = x + math.floor(w / 2), y + math.floor(h / 2)
    local half = math.floor(s / 2)
    local bar = math.max(2, math.floor(s / 5))
    -- Triangle with its flat side at x0; dir 1 points right, -1 points left.
    local function tri(x0, width, dir)
        for i = 0, width - 1 do
            local hh = math.floor(half * (1 - i / width))
            local px = dir == 1 and x0 + i or x0 - i
            bb:paintRect(px, cy - hh, 1, 2 * hh + 1, color)
        end
    end
    if name == "play" then
        tri(cx - math.floor(s * 0.35), math.floor(s * 0.8), 1)
    elseif name == "pause" then
        bb:paintRect(cx - math.floor(s * 0.32), cy - half, bar, s, color)
        bb:paintRect(cx + math.floor(s * 0.32) - bar, cy - half, bar, s, color)
    elseif name == "next" then
        tri(cx - math.floor(s * 0.4), math.floor(s * 0.6), 1)
        bb:paintRect(cx + math.floor(s * 0.25), cy - half, bar, s, color)
    elseif name == "prev" then
        tri(cx + math.floor(s * 0.4), math.floor(s * 0.6), -1)
        bb:paintRect(cx - math.floor(s * 0.25) - bar, cy - half, bar, s, color)
    elseif name == "plus" or name == "minus" then
        bb:paintRect(cx - half, cy - math.floor(bar / 2), s, bar, color)
        if name == "plus" then bb:paintRect(cx - math.floor(bar / 2), cy - half, bar, s, color) end
    end
end

--- Rounded button with a tap zone. When tapped, the widget's
-- on_tap(cfg, state, ctx, zone) receives `id` as `zone`.
-- opts: max/min font size, inverted (filled), disabled, icon (instead of label).
local Button = Widget:extend{ w = 0, h = 0 }
function Button:getSize() return Geom:new{ w = self.w, h = self.h } end
function Button:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    if self.zone then self.zone.rect = self.dimen end
    local r = lib.scale(8)
    bb:paintRoundedRect(x, y, self.w, self.h, self.bg, r)
    bb:paintBorder(x, y, self.w, self.h, 2, self.line, r)
    if self.icon then
        local ih = math.floor(math.min(self.h * 0.42, self.w * 0.42))
        lib.drawIcon(self.icon, bb, x + math.floor((self.w - ih) / 2), y + math.floor((self.h - ih) / 2), ih, ih, self.fg)
    elseif self.child then
        local cs = self.child:getSize()
        self.child:paintTo(bb, x + math.floor((self.w - cs.w) / 2), y + math.floor((self.h - cs.h) / 2))
    end
end
function Button:free() if self.child then self.child:free() end end

function lib.button(ctx, id, label, w, h, opts)
    opts = opts or {}
    local outer = lib.inverted
    lib.inverted = (opts.inverted and true or false) ~= outer
    local fg, bg = lib.fg(), lib.bg()
    if opts.disabled then fg = lib.GRAY end
    local pad = lib.scale(8)
    local child
    if not opts.icon then
        child = lib.fitTextBox(label, math.max(1, w - 2 * pad), math.max(1, h - lib.scale(6)),
            { font = opts.font or "sans_bold", max = opts.max or 22, min = opts.min or 10,
              align = "center", color = fg, line_height = 0.1 })
    end
    lib.inverted = outer
    local b = Button:new{ w = w, h = h, child = child, icon = opts.icon, fg = fg, bg = bg,
                          line = opts.disabled and lib.GRAY or lib.fg() }
    if ctx and ctx.card and not opts.disabled then
        b.zone = { id = id }
        table.insert(ctx.card.zones, b.zone)
    end
    return b
end

--- Row of equal-width buttons. items: { { id=, label=, icon=, inverted= }, ... }
function lib.buttonRow(ctx, items, w, h, gap)
    gap = gap or lib.scale(6)
    local bw = math.floor((w - gap * (#items - 1)) / #items)
    local row = HorizontalGroup:new{ align = "center" }
    for i, it in ipairs(items) do
        if i > 1 then table.insert(row, lib.hspan(gap)) end
        table.insert(row, lib.button(ctx, it.id, it.label, bw, h,
            { icon = it.icon, inverted = it.inverted, disabled = it.disabled, max = it.max }))
    end
    return row
end

--- Grid of n cells; make(i, cell_w, cell_h) returns the widget for cell i.
function lib.grid(n, columns, w, h, gap, make)
    local rows = math.ceil(n / columns)
    local cw = math.floor((w - gap * (columns - 1)) / columns)
    local ch = math.floor((h - gap * (rows - 1)) / rows)
    local g = VerticalGroup:new{ align = "left" }
    for r = 1, rows do
        if r > 1 then table.insert(g, lib.vspan(gap)) end
        local row = HorizontalGroup:new{ align = "top" }
        for c = 1, columns do
            local i = (r - 1) * columns + c
            if i <= n then
                if c > 1 then table.insert(row, lib.hspan(gap)) end
                table.insert(row, make(i, cw, ch))
            end
        end
        table.insert(g, row)
    end
    return g
end

--- Small bordered tile. fill(inner_w, inner_h) returns its content.
function lib.tile(w, h, inverted, fill)
    local pad = lib.scale(4)
    local outer = lib.inverted
    lib.inverted = (inverted and true or false) ~= outer
    local ok, content = pcall(fill, w - 2 * pad, h - 2 * pad)
    local bg = lib.bg()
    lib.inverted = outer
    if not ok then error(content, 0) end
    return Button:new{ w = w, h = h, child = content, bg = bg, line = lib.fg() }
end

--- Decoded picture (JPEG/PNG/WebP bytes) scaled into w x h, dithered for e-ink.
-- fit: "contain" (default, letterbox), "cover" (fill and crop), or "auto"
-- (cover when at most a fifth of the picture would be lost).
local Picture = Widget:extend{ w = 0, h = 0 }
function Picture:getSize() return Geom:new{ w = self.w, h = self.h } end
function Picture:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    if not self.bb then return end
    local blit = Screen:isColorEnabled() and "blitFrom" or "ditherblitFrom"
    bb[blit](bb, self.bb, x, y, self.ox, self.oy, self.w, self.h)
end
function Picture:free()
    if self.bb then self.bb:free(); self.bb = nil end
end
function lib.image(data, w, h, fit)
    if not data or w < 1 or h < 1 then return nil end
    local RenderImage = require("ui/renderimage")
    local ok, src = pcall(RenderImage.renderImageData, RenderImage, data, #data)
    if not ok or not src then
        logger.warn("hadash: could not decode image", ok or src)
        return nil
    end
    local iw, ih = src:getWidth(), src:getHeight()
    if fit == "auto" then
        local shape = (iw / ih) / (w / h)
        fit = (shape >= 0.8 and shape <= 1.25) and "cover" or "contain"
    end
    local scale = fit == "cover" and math.max(w / iw, h / ih) or math.min(w / iw, h / ih)
    local sw, sh = math.max(1, math.floor(iw * scale + 0.5)), math.max(1, math.floor(ih * scale + 0.5))
    local scaled = RenderImage:scaleBlitBuffer(src, sw, sh)
    return Picture:new{ bb = scaled, w = math.min(w, sw), h = math.min(h, sh),
                        ox = math.max(0, math.floor((sw - w) / 2)), oy = math.max(0, math.floor((sh - h) / 2)) }
end

-- ---------------------------------------------------------------------------
-- Networking / JSON
-- ---------------------------------------------------------------------------
local ok_json, rapidjson = pcall(require, "rapidjson")
lib.json = {
    decode = function(s)
        if not ok_json then return nil, "rapidjson unavailable" end
        local ok, res = pcall(rapidjson.decode, s)
        if ok then return res end
        return nil, res
    end,
    encode = function(t)
        if next(t) == nil then return "{}" end -- HA wants an object, not []
        return rapidjson.encode(t)
    end,
    null = ok_json and rapidjson.null or nil,
}

--- Treat rapidjson.null and nil the same.
function lib.isNull(v) return v == nil or (ok_json and v == rapidjson.null) end

--- Blocking HTTP(S) request. Returns body, status_code or nil, error_string.
function lib.http(opts)
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local socketutil = require("socketutil")
    local sink = {}
    socketutil:set_timeout(opts.timeout or 5, opts.total_timeout or 15)
    local headers = opts.headers or {}
    local source
    if opts.body then
        source = ltn12.source.string(opts.body)
        headers["Content-Length"] = tostring(#opts.body)
    end
    local ok, res, code = pcall(http.request, {
        url = opts.url,
        method = opts.method or "GET",
        headers = headers,
        source = source,
        sink = socketutil.table_sink(sink),
    })
    socketutil:reset_timeout()
    if not ok then return nil, tostring(res) end
    if res == nil then return nil, tostring(code) end
    local body = table.concat(sink)
    if type(code) ~= "number" or code < 200 or code >= 300 then
        return nil, "HTTP " .. tostring(code), body
    end
    return body, code
end

function lib.getJSON(url, headers)
    local body, err = lib.http{ url = url, headers = headers }
    if not body then return nil, err end
    return lib.json.decode(body)
end

function lib.urlencode(s)
    return (tostring(s):gsub("[^%w%-_%.~]", function(c) return string.format("%%%02X", c:byte()) end))
end

--- Decode the handful of HTML entities RSS feeds and APIs tend to use.
function lib.unescape(s)
    if not s then return s end
    s = s:gsub("<!%[CDATA%[(.-)%]%]>", "%1")
    s = s:gsub("&#(%d+);", function(n)
        n = tonumber(n)
        if n == 149 then return "•" end
        if n < 128 then return string.char(n) end
        return require("util").unicodeCodepointToUtf8(n)
    end)
    s = s:gsub("&quot;", '"'):gsub("&apos;", "'"):gsub("&#39;", "'")
         :gsub("&nbsp;", " "):gsub("&lt;", "<"):gsub("&gt;", ">")
         :gsub("&ldquo;", "“"):gsub("&rdquo;", "”"):gsub("&mdash;", "—")
         :gsub("&amp;", "&")
    return s
end

function lib.stripTags(s)
    return (s or ""):gsub("<[^>]->", ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
end

-- ---------------------------------------------------------------------------
-- Time helpers
-- ---------------------------------------------------------------------------
function lib.dayKey(t) return os.date("%Y-%m-%d", t or os.time()) end

--- Day number since epoch in local time; stable index for "of the day" picks.
function lib.dayNumber(t)
    local d = os.date("*t", t or os.time())
    return math.floor(os.time{ year = d.year, month = d.month, day = d.day, hour = 12 } / 86400)
end

function lib.pickDaily(list, salt)
    if not list or #list == 0 then return nil end
    local n = lib.dayNumber() + (salt or 0)
    return list[(n % #list) + 1]
end

-- UTC offset of local time in seconds.
function lib.utcOffset(t)
    t = t or os.time()
    local l, u = os.date("*t", t), os.date("!*t", t)
    l.isdst = false
    return os.difftime(os.time(l), os.time(u))
end

--- Parse ISO-8601 ("2026-11-19T20:00:00-06:00", "...Z", "2026-11-19") to epoch.
function lib.parseISO(s)
    if type(s) ~= "string" then return nil end
    local y, mo, d = s:match("^(%d+)-(%d+)-(%d+)")
    if not y then return nil end
    local h, mi, sec = s:match("T(%d+):(%d+):?(%d*)")
    local t = { year = tonumber(y), month = tonumber(mo), day = tonumber(d),
                hour = tonumber(h) or 0, min = tonumber(mi) or 0, sec = tonumber(sec) or 0,
                isdst = false }
    local tz = s:match("T[%d:%.]+(.*)$")
    if not h or not tz or tz == "" then
        -- date only or no zone: local time
        t.isdst = nil
        return os.time(t)
    end
    local base = os.time(t) + lib.utcOffset() -- treat fields as UTC
    if tz == "Z" then return base end
    local sign, oh, om = tz:match("([%+%-])(%d%d):?(%d%d)")
    if not sign then return base end
    local off = tonumber(oh) * 3600 + tonumber(om) * 60
    if sign == "+" then return base - off else return base + off end
end

function lib.isoUTC(t) return os.date("!%Y-%m-%dT%H:%M:%SZ", t or os.time()) end

function lib.formatTime(t, fmt24)
    if fmt24 then return os.date("%H:%M", t) end
    local s = os.date("%I:%M %p", t)
    return (s:gsub("^0", ""))
end

function lib.ago(t)
    local d = os.time() - t
    if d < 90 then return "just now" end
    if d < 3600 then return string.format("%d min ago", math.floor(d / 60)) end
    if d < 86400 then return string.format("%d h ago", math.floor(d / 3600)) end
    return string.format("%d d ago", math.floor(d / 86400))
end

-- ---------------------------------------------------------------------------
-- Persistent cache (survives restarts) for daily content etc.
-- ---------------------------------------------------------------------------
local cache_file = DataStorage:getSettingsDir() .. "/hadash_cache.lua"
local cache
function lib.cache()
    if not cache then cache = LuaSettings:open(cache_file) end
    return cache
end
function lib.cacheGet(key) return lib.cache():readSetting(key) end
function lib.cacheSet(key, value)
    lib.cache():saveSetting(key, value)
    lib.cache():flush()
end

--- Returns cached value for today, or calls fetch() and caches its result.
-- On fetch failure returns the most recent cached value (any day), if any.
function lib.daily(key, fetch)
    local entry = lib.cacheGet(key)
    local today = lib.dayKey()
    if entry and entry.day == today then return entry.value end
    local ok, value = pcall(fetch)
    if ok and value then
        lib.cacheSet(key, { day = today, value = value })
        return value
    end
    if not ok then logger.warn("hadash: daily fetch failed for", key, value) end
    return entry and entry.value or nil
end

-- ---------------------------------------------------------------------------
-- Home Assistant state helpers
-- ---------------------------------------------------------------------------
function lib.friendlyName(st, fallback)
    return (st and st.attributes and st.attributes.friendly_name) or fallback or (st and st.entity_id) or "?"
end

--- "21.4 °F" style value string for an entity state.
function lib.formatState(st, opts)
    opts = opts or {}
    if not st then return "—" end
    local s = st.state
    if s == "unavailable" or s == "unknown" then return "—" end
    local n = tonumber(s)
    if n then
        local dec = opts.decimals
        if dec == nil then dec = #(tostring(s):match("%.(%d+)$") or "") end
        s = string.format("%." .. dec .. "f", n)
    elseif opts.map and opts.map[s] then
        s = opts.map[s]
    else
        s = s:gsub("_", " ")
        s = s:sub(1, 1):upper() .. s:sub(2)
    end
    local unit = opts.unit
    if unit == nil and st.attributes then unit = st.attributes.unit_of_measurement end
    if unit and unit ~= "" and tonumber(st.state) then
        if unit == "%" then s = s .. "%" else s = s .. " " .. unit end
    end
    return s
end

return lib
