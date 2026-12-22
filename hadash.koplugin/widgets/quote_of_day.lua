--[[ quote_of_day — ZenQuotes "quote of the day", with an offline list fallback.
     Fetched once per day and cached.

    { type = "quote_of_day" }
    { type = "quote_of_day", source = "offline" }   -- built-in list only
    { type = "quote_of_day", source = "file" }      -- your list: settings/hadash_quotes.lua
                                                    --   return { { q = "...", a = "..." }, ... }
]]
local DataStorage = require("datastorage")
local lib = require("hadash_lib")

local API = "https://zenquotes.io/api/today"
local plugin_dir = debug.getinfo(1, "S").source:match("^@(.*)/widgets/[^/]+$") or "."

local function fetchZen()
    local data = lib.getJSON(API)
    local item = type(data) == "table" and data[1]
    if not item or not item.q or item.q == "" then return nil end
    -- ZenQuotes returns a "Too many requests" pseudo-quote when rate limited.
    if tostring(item.a):lower() == "zenquotes.io" then return nil end
    return { q = item.q, a = item.a, credit = "ZenQuotes.io" }
end

local function offlineList(source)
    if source ~= "offline" then
        local ok, list = pcall(dofile, DataStorage:getSettingsDir() .. "/hadash_quotes.lua")
        if ok and type(list) == "table" and #list > 0 then return list end
    end
    local ok, list = pcall(dofile, plugin_dir .. "/data/quotes.lua")
    return ok and list or {}
end

local function current(cfg, online)
    local source = cfg.source or "online"
    if source == "online" then
        if online then lib.daily("qotd_zen", fetchZen) end
        local c = lib.cacheGet("qotd_zen")
        if c and c.day == lib.dayKey() and c.value then return c.value end
    end
    return lib.pickDaily(offlineList(source), 7) or { q = "No quotes available", a = "" }
end

return {
    type = "quote_of_day",
    default_title = "Quote of the day",

    update = function(cfg, state, ctx)
        state.entry = current(cfg, ctx.online)
    end,

    render = function(cfg, state, ctx, w, h)
        local e = state.entry or current(cfg, false)
        local footer = "— " .. (e.a or "Unknown")
        local foot_w = lib.text(footer, { font = "sans", size = cfg.author_size or 18, max_width = w })
        local credit_w
        if e.credit and cfg.show_credit ~= false then
            credit_w = lib.text("via " .. e.credit, { size = 10, color = lib.GRAY, max_width = w })
        end
        local reserved = foot_w:getSize().h + lib.scale(6) + (credit_w and credit_w:getSize().h or 0)
        local quote = lib.fitTextBox("“" .. e.q .. "”", w, math.max(1, h - reserved),
            { font = cfg.font or "serif_italic", max = cfg.max_size or 34, min = 12,
              align = cfg.align or "left" })
        local group = lib.VerticalGroup:new{
            align = "right",
            lib.box(quote, w, quote:getSize().h, cfg.align or "left"),
            lib.vspan(lib.scale(6)),
            foot_w,
        }
        if credit_w then table.insert(group, credit_w) end
        return lib.box(group, w, h, "center", "center")
    end,
}
