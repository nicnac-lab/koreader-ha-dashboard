--[[ media — now playing + previous / play-pause / next / volume for any HA
     media_player: a HomePod or Apple TV (HA's "Apple TV" integration), Sonos…

    { type = "media", entity = "media_player.homepod" }
    { type = "media", entity = "media_player.homepod", name = "Kitchen HomePod", volume_step = 0.05 }
    { type = "media", entity = "media_player.homepod", art = true }     -- show album art
]]
local lib = require("hadash_lib")

local LABEL = { off = "Off", idle = "Nothing playing", standby = "Nothing playing", paused = "Paused",
                on = "Nothing playing", unavailable = "Not reachable", unknown = "Nothing playing", buffering = "Loading" }
local function has(v) return not lib.isNull(v) and v ~= "" end

return {
    type = "media",
    entities = function(cfg) return { cfg.entity } end,
    default_title = function(cfg, state, ctx)
        return cfg.name or lib.friendlyName(ctx.states[cfg.entity], cfg.entity)
    end,

    update = function(cfg, state, ctx)
        if not cfg.art or not ctx.online then return end
        local st = ctx.states[cfg.entity]
        local pic = st and st.attributes and st.attributes.entity_picture
        if not has(pic) then state.art, state.art_key = nil, nil return end
        if pic ~= state.art_key then
            local url = pic:match("^https?://") and pic or nil
            state.art = url and lib.http{ url = url } or ctx.api:request("GET", pic, nil, true)
            state.art_key = state.art and pic or nil
        end
    end,

    render = function(cfg, state, ctx, w, h)
        local st = ctx.states[cfg.entity]
        if not st then
            return lib.box(lib.text("No data for " .. tostring(cfg.entity), { size = 14, max_width = w }), w, h)
        end
        local a = st.attributes or {}
        local btn_h = math.max(lib.scale(38), math.floor(h * 0.42))
        local gap = lib.scale(6)
        local top_h = h - btn_h - gap
        local art_w = 0
        local top = lib.HorizontalGroup:new{ align = "center" }
        if cfg.art and state.art then
            local img = lib.image(state.art, top_h, top_h)
            if img then
                art_w = top_h + lib.scale(10)
                table.insert(top, lib.box(img, art_w, top_h, "left"))
            end
        end
        local tw = w - art_w
        local title = has(a.media_title) and a.media_title or LABEL[st.state] or st.state
        local by = {}
        if has(a.media_artist) then by[#by + 1] = a.media_artist
        elseif has(a.app_name) then by[#by + 1] = a.app_name end
        if st.state == "paused" and has(a.media_title) then by[#by + 1] = "paused" end
        local vol = tonumber(a.volume_level)
        if vol then by[#by + 1] = string.format("vol %d%%", math.floor(vol * 100 + 0.5)) end
        if state.error then by = { state.error } end
        table.insert(top, lib.box(lib.VerticalGroup:new{ align = "left",
            lib.fitText(title, tw, math.floor(top_h * 0.6), { font = "sans_bold", max = 30, min = 13 }),
            lib.fitText(table.concat(by, " · "), tw, math.floor(top_h * 0.4), { max = 18, min = 10, color = lib.GRAY }),
        }, tw, top_h, "left"))

        local playing = st.state == "playing"
        local row = lib.buttonRow(ctx, {
            { id = "voldown", icon = "minus", label = "Vol −" },
            { id = "prev", icon = "prev" },
            { id = "play", icon = playing and "pause" or "play", inverted = true },
            { id = "next", icon = "next" },
            { id = "volup", icon = "plus", label = "Vol +" },
        }, w, btn_h, gap)
        return lib.VerticalGroup:new{ align = "left", top, lib.vspan(gap), row }
    end,

    on_tap = function(cfg, state, ctx, zone)
        local st = ctx.states[cfg.entity]
        if not st or not zone then return end
        state.error = nil
        local a = st.attributes or {}
        local data, service = { entity_id = cfg.entity }, nil
        if zone == "play" then service = "media_play_pause"
        elseif zone == "prev" then service = "media_previous_track"
        elseif zone == "next" then service = "media_next_track"
        else
            local vol = tonumber(a.volume_level)
            local up = zone == "volup"
            if vol then
                service = "volume_set"
                vol = math.max(0, math.min(cfg.max_volume or 1, vol + (up and 1 or -1) * (cfg.volume_step or 0.05)))
                data.volume_level = math.floor(vol * 100 + 0.5) / 100
            else
                service = up and "volume_up" or "volume_down"
            end
        end
        local ok, err = ctx.api:callService("media_player." .. service, data)
        if not ok then state.error = "Failed: " .. tostring(err) return end
        if data.volume_level then a.volume_level = data.volume_level end
        if zone == "play" then st.state = st.state == "playing" and "paused" or "playing" end
        return true
    end,
}
