--[[ word_of_day — Merriam-Webster's Word of the Day (RSS), with a built-in
     offline list as fallback. Fetched once per day and cached.

    { type = "word_of_day" }
    { type = "word_of_day", source = "offline" }      -- never touch the network
    { type = "word_of_day", source = "file" }         -- your own list: settings/hadash_words.lua
]]
local DataStorage = require("datastorage")
local lib = require("hadash_lib")

local FEED = "https://www.merriam-webster.com/wotd/feed/rss2"

local function tag(xml, name)
    local v = xml:match("<" .. name .. "[^>]*>(.-)</" .. name .. ">")
    return v and lib.unescape(v)
end

local function fetchMW()
    local body = lib.http{ url = FEED, timeout = 8 }
    if not body then return nil end
    local item = body:match("<item>(.-)</item>")
    if not item then return nil end
    local word = tag(item, "title")
    local def = tag(item, "merriam:shortdef")
    local summary = tag(item, "itunes:summary") or ""
    -- "...is: upbraid \up-BRAYD\ verb"
    local pron, pos = summary:match("is:%s*[^\\]-\\([^\\]+)\\%s*([%a%-]+)")
    if not word or not def then return nil end
    return { word = word, pron = pron, pos = pos, def = lib.stripTags(def), source = "Merriam-Webster" }
end

local plugin_dir = debug.getinfo(1, "S").source:match("^@(.*)/widgets/[^/]+$") or "."

local function offlineList(source)
    if source ~= "offline" then
        local ok, list = pcall(dofile, DataStorage:getSettingsDir() .. "/hadash_words.lua")
        if ok and type(list) == "table" and #list > 0 then return list end
    end
    local ok, list = pcall(dofile, plugin_dir .. "/data/words.lua")
    return ok and list or {}
end

local function current(cfg, online)
    local source = cfg.source or "online"
    if source == "online" then
        if online then lib.daily("wotd_mw", fetchMW) end
        local c = lib.cacheGet("wotd_mw")
        if c and c.day == lib.dayKey() and c.value then return c.value end
    end
    return lib.pickDaily(offlineList(source), 0) or { word = "—", def = "No words available" }
end

return {
    type = "word_of_day",
    default_title = "Word of the day",

    update = function(cfg, state, ctx)
        state.entry = current(cfg, ctx.online)
    end,

    render = function(cfg, state, ctx, w, h)
        local e = state.entry or current(cfg, false)
        local word_w = lib.fitText(e.word, w, math.floor(h * 0.38),
            { font = cfg.font or "serif_bold", max = cfg.max_size or 64, min = 18 })
        local meta = {}
        if e.pron then meta[#meta + 1] = "\\" .. e.pron .. "\\" end
        if e.pos then meta[#meta + 1] = e.pos end
        local group = lib.VerticalGroup:new{ align = "left", word_w }
        local used = word_w:getSize().h
        if #meta > 0 then
            local m = lib.text(table.concat(meta, "  "), { font = "serif_italic", size = 18, color = lib.GRAY, max_width = w })
            table.insert(group, m)
            used = used + m:getSize().h
        end
        table.insert(group, lib.vspan(lib.scale(6)))
        used = used + lib.scale(6)
        local def = lib.fitTextBox(e.def or "", w, math.max(1, h - used),
            { font = "serif", max = cfg.def_size or 26, min = 12 })
        table.insert(group, def)
        return lib.box(group, w, h, "left", "top")
    end,
}
