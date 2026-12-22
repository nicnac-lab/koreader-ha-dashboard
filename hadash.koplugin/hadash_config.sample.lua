--[[
HA Dashboard config. On first run this is copied to
    koreader/settings/hadash_config.lua
Edit THAT copy (USB or SSH), then Tools → HA Dashboard → Reload config.

Three things to do:
  1. Fill in url and token.
  2. Put your real entity IDs in the `id` table
     (HA → Settings → Devices & services → Entities).
  3. Flip pages to true in `show` once their devices exist in HA.
]]

local show = {
    home    = true,    -- works on a fresh Home Assistant install
    climate = false,   -- thermostat + room sensors
    media   = false,   -- HomePod / Apple TV + scenes
    door    = false,   -- Ring doorbell / camera, and the pop-up when someone rings
    server  = false,   -- ZimaBoard health + batteries
}

local id = {
    weather    = "weather.forecast_home",
    thermostat = "climate.hallway",
    speaker    = "media_player.homepod",

    -- Ring through ring-mqtt. With Home Assistant's own Ring integration use
    -- event.front_door_ding / event.front_door_motion and
    -- camera.front_door_last_recording (needs a Ring plan), and no snap button.
    door_camera  = "camera.front_door_snapshot",
    door_ding    = "binary_sensor.front_door_ding",
    door_motion  = "binary_sensor.front_door_motion",
    door_battery = "sensor.front_door_battery",
    door_snap    = "button.front_door_take_snapshot",
    second_camera = nil,                       -- e.g. "camera.driveway_snapshot"
}

-- One line per thermometer.
local rooms = {
    { name = "Living room", temperature = "sensor.living_room_temperature", humidity = "sensor.living_room_humidity" },
    { name = "Bedroom",     temperature = "sensor.bedroom_temperature",     humidity = "sensor.bedroom_humidity" },
    { name = "Kids' room",  temperature = "sensor.kids_room_temperature",   humidity = "sensor.kids_room_humidity" },
    { name = "Office",      temperature = "sensor.office_temperature",      humidity = "sensor.office_humidity" },
    { name = "Garage",      temperature = "sensor.garage_temperature",      humidity = "sensor.garage_humidity", low = 35, high = 100 },
    { name = "Outside",     temperature = "sensor.outdoor_temperature",     humidity = "sensor.outdoor_humidity", low = 32, high = 100 },
}

--[[ Layout: pages -> rows -> cards.
       row.height  : relative height weight (default 1)
       card.width  : relative width weight within the row (default 1)
       card.type   : file name in widgets/ (or your settings/hadash_widgets/)
       card.title  : override the title, or false to hide it
     Swipe left/right or use the page-turn buttons to change pages.
     Long-press anywhere for the menu. ]]
local pages = {}

if show.home then
    table.insert(pages, { name = "Home", rows = {
        { height = 1.0, { type = "clock" } },
        { height = 1.3, { type = "weather", entity = id.weather, days = 5 } },
        { height = 1.2, { type = "word_of_day" } },
        { height = 1.1, { type = "quote_of_day" } },
        { height = 0.8,
            { type = "template", title = "Sun", max_size = 26, template = [[
Sunrise {{ as_timestamp(state_attr('sun.sun','next_rising')) | timestamp_custom('%-I:%M %p') }}
Sunset  {{ as_timestamp(state_attr('sun.sun','next_setting')) | timestamp_custom('%-I:%M %p') }}]] },
            { type = "template", title = "Home", max_size = 26, template = [[
{{ states.light | selectattr('state','eq','on') | list | count }} lights on
{{ states.sensor | count }} sensors]] },
        },
    } })
end

if show.climate then
    table.insert(pages, { name = "Climate", rows = {
        -- min/max limit what the Kindle can set, not the thermostat itself.
        { height = 1.0, { type = "thermostat", entity = id.thermostat, name = "Thermostat",
                          min = 60, max = 78, modes = { "heat", "cool", "off" } } },
        { height = 1.7, { type = "rooms", columns = 3, low = 62, high = 80, rooms = rooms } },
        { height = 1.2, { type = "history", entity = rooms[1].temperature, name = rooms[1].name, hours = 24 } },
    } })
end

if show.media then
    table.insert(pages, { name = "Media", rows = {
        { height = 1.0, { type = "media", entity = id.speaker, name = "HomePod", max_volume = 0.6 } },
        { height = 1.4, { type = "buttons", title = "Scenes", columns = 2, buttons = {
            -- These come from homeassistant/packages/kindle.yaml in the repo.
            { name = "Good night",   entity = "input_boolean.kindle_good_night" },
            { name = "Movie time",   entity = "input_boolean.kindle_movie_time" },
            { name = "Everyone out", entity = "input_boolean.kindle_away" },
            { name = "Dinner!",      service = "script.announce", data = { message = "Dinner is ready" } },
        } } },
        { height = 1.0, { type = "calendar", entities = { "calendar.family" }, days = 7, max = 4 } },
    } })
end

if show.door then
    local rows = {
        { height = 1, { type = "camera", entity = id.door_camera, name = "Front door", ding = id.door_ding,
                        motion = id.door_motion, battery = id.door_battery, snapshot_button = id.door_snap } },
    }
    if id.second_camera then
        table.insert(rows, { height = 1, { type = "camera", entity = id.second_camera } })
    end
    table.insert(pages, { name = "Door", rows = rows })
end

if show.server then
    table.insert(pages, { name = "Server", rows = {
        -- From HA's "System Monitor" integration.
        { height = 1, { type = "bars", title = "ZimaBoard", bars = {
            { entity = "sensor.system_monitor_processor_use", name = "CPU",  warn = 90 },
            { entity = "sensor.system_monitor_memory_usage",  name = "RAM",  warn = 90 },
            { entity = "sensor.system_monitor_disk_usage",    name = "Disk", warn = 85 },
        } } },
        { height = 1, { type = "bars", title = "Batteries", bars = {
            { entity = id.door_battery, name = "Doorbell", warn_below = 20 },
        } } },
    } })
end

return {
    ha = {
        url   = "http://homeassistant.local:8123",   -- an IP is more reliable on Kindle, e.g. http://192.168.1.50:8123
        token = "PASTE_LONG_LIVED_TOKEN_HERE",
        timeout = 5,
    },

    -- Full-screen pop-up with the camera picture. Only while docked.
    alerts = show.door and {
        poll_seconds = 5,       -- how often the trigger is checked
        { trigger = id.door_ding, title = "Someone's at the front door",
          camera = id.door_camera, show_seconds = 60, frontlight = 12,
          -- buttons = { { name = "Porch light", service = "light.turn_on", data = { entity_id = "light.porch" } } },
        },
    } or nil,

    -- Behaviour ---------------------------------------------------------------
    refresh_seconds        = 300,   -- HA poll interval while docked
    full_refresh_every     = 6,     -- full (flashing) e-ink refresh every N updates to clear ghosting
    auto_open_on_charge    = true,  -- dock -> dashboard
    close_on_unplug        = true,  -- undock -> back to your book
    open_delay             = 3,     -- seconds after plug-in before opening
    unplug_debounce        = 4,     -- seconds to confirm unplug (ignores flaky contacts)
    ignore_unplug_at_full  = true,  -- some Kindles say "not charging" at 100% while still docked
    -- usb_online_file     = "/sys/class/power_supply/usb/online",  -- optional: exact "is plugged" file if your device has one
    frontlight_when_docked = 0,     -- 0 = off while docked, nil = leave alone, or a level (Voyage: 0-24)
    auto_wifi              = true,  -- turn Wi-Fi on when the dashboard needs it
    wifi_off_on_undock     = true,  -- turn it back off on undock if it was off before
    clock_24h              = false,

    style = {
        margin = 10, gap = 10, border = 2, radius = 10, padding = 12,
        title_size = 11, show_titles = true, footer = true,
    },

    pages = pages,
}
