# HA Dashboard for KOReader (`hadash.koplugin`)

![Thermostat, HomePod, doorbell and doorbell pop-up](../docs/preview-smart-home.png)

![Home page and entity widgets](../docs/preview.png)

Your e-reader acts as a Home Assistant dashboard while it's docked. Pick it up
and it goes straight back to the book you were reading.

* **Plug in:** after 3 s a full-screen dashboard opens. The screen stays on,
  the frontlight is optional, and Wi-Fi turns on as needed.
* **Unplug:** the dashboard closes. You're back on the same page, and Wi-Fi and
  the frontlight go back to how they were.
* **Cards** are small Lua modules. Add your own by dropping a `.lua` file in
  `koreader/settings/hadash_widgets/`. You don't need to touch the plugin.

* **Doorbell pop-up:** while docked, someone ringing brings up the camera
  picture full screen with buttons you choose.

Tested in the KOReader v2026.07 emulator at Kindle Voyage resolution
(1072×1448, 300 dpi) against a real Home Assistant 2026.12.3 with simulated
devices. Not yet tested on a physical Kindle.

**Connecting the rest of the house** (HomePod, Apple Home, thermostat, Ring,
remote access): see [homeassistant/README.md](../homeassistant/README.md).

---

## Install (Kindle, jailbroken, KOReader already installed)

1. Download this repo and copy the `hadash.koplugin` folder to `koreader/plugins/` on the Kindle over USB.
2. Start KOReader once. This creates `koreader/settings/hadash_config.lua`.
3. Edit that file. At the top, flip pages from `false` to `true` as you add devices
   and fill in your entity IDs. At the bottom, set:
   * `url`: use an IP address, e.g. `http://192.168.1.50:8123`. `.local`
     names often don't resolve on Kindle.
   * `token`: in Home Assistant, open your profile → **Security** →
     **Long-lived access tokens** → **Create token**.
4. In KOReader, go to **Tools → HA Dashboard → Test Home Assistant connection**.
5. Recommended: **Settings → Network → Action when Wi-Fi is off → Turn on**.
6. Dock it.

Use a wall charger, not a computer. When a Kindle is plugged into a PC it
switches to USB-drive mode.

## Using it

| Action | Result |
|---|---|
| Tap a card | Interact. Toggles switch, scripts run. |
| Swipe left/right, or press the page-turn buttons | Change page |
| Swipe up/down | Refresh now, with a full e-ink refresh |
| Long-press anywhere | Menu: Refresh / Next page / Close dashboard |
| Tools → HA Dashboard | Open manually, toggle auto-open/close, test, reload |
| Gesture manager | "Toggle HA dashboard" and "Refresh HA dashboard" can be assigned to any gesture |

## Layout

`pages → rows → cards`. Rows take `height` weights and cards take `width`
weights, so there's no pixel math. For example:

```lua
pages = {
  { name = "Home", rows = {
      { height = 1,   { type = "clock", width = 2 }, { type = "entity", entity = "sensor.outdoor_temperature" } },
      { height = 1.3, { type = "weather" } },
      { height = 1,   { type = "word_of_day" }, { type = "quote_of_day" } },
  } },
  { name = "Climate", rows = { ... } },
}
```

Any card also accepts `title = "..."`, `title = false` to hide the title, and
`inverted = true` for white text on black.

## Built-in widgets

| type | What it shows | Key options |
|---|---|---|
| `clock` | Big time + date (updates every minute) | `format_24h`, `date_format`, `show_date`, `font` |
| `weather` | Current conditions + daily forecast with drawn icons | `entity` (default `weather.forecast_home`), `days` |
| `word_of_day` | Merriam-Webster Word of the Day, with an offline fallback list | `source = "online" \| "offline" \| "file"` |
| `quote_of_day` | ZenQuotes quote of the day, with an offline fallback list | `source`, `align`, `show_credit` |
| `entity` | One big value with an optional second value | `entity`, `secondary`, `decimals`, `unit`, `map` |
| `entities` | List of name/value rows | `entities = { "id", { entity=, name=, decimals= } }` |
| `toggle` | Tap to toggle, run a script/scene, or call any service | `entity`, `service`, `data`, `name` |
| `history` | 24 h (or N h) step graph of a numeric sensor | `entity`, `hours`, `decimals` |
| `calendar` | Upcoming events from HA calendar entities | `entities`, `days`, `max` |
| `thermostat` | Current and target temperature, − / +, mode | `entity`, `min`, `max`, `step`, `modes` |
| `rooms` | One tile per thermometer; black when out of range | `rooms`, `columns`, `low`, `high` |
| `media` | Now playing, play/pause, skip, volume (HomePod, Apple TV, Sonos…) | `entity`, `max_volume`, `volume_step`, `art` |
| `camera` | Latest still picture, last ring/motion, battery. Tap for a new one | `entity`, `ding`, `motion`, `battery`, `snapshot_button`, `fit` |
| `buttons` | Grid of scenes, scripts, switches, locks, any service | `buttons`, `columns`; per button `confirm` |
| `bars` | Percentage bars: server load, batteries | `bars` with `entity`, `name`, `warn`, `warn_below` |
| `template` | Any Jinja template rendered by HA | `template`, `font`, `max_size`, `align` |

The word and quote widgets fetch once per day and cache the result. When
you're offline, they pick a deterministic daily entry from `data/words.lua` and
`data/quotes.lua`. To use your own lists instead, put them at
`settings/hadash_words.lua` and `settings/hadash_quotes.lua`.

The `template` card is the easiest way to show something new, because no code
is needed. Anything you can write in HA's **Developer tools → Template** works
in it.

## Doorbell pop-up

```lua
alerts = {
  poll_seconds = 5,
  { trigger = "binary_sensor.front_door_ding",      -- or an event.* entity
    title = "Someone's at the front door",
    camera = "camera.front_door_snapshot",
    show_seconds = 60, frontlight = 12,
    buttons = { { name = "Porch light", service = "light.turn_on", data = { entity_id = "light.porch" } } } },
}
```

It works for anything, not only doorbells: a water sensor, the garage door, the
dryer finishing. Alerts only run while docked. If Home Assistant stops
answering, checks slow down to once a minute until it's back. E-ink can't show
video, so you get still pictures. Use a phone for live view.

## Writing your own widget

Create `koreader/settings/hadash_widgets/<name>.lua`, then use **Tools → HA
Dashboard → Reload config and widgets**. If your file has the same name as a
built-in widget, yours replaces it.

```lua
local lib = require("hadash_lib")

return {
    type = "countdown",                         -- what you put in card.type
    default_title = function(cfg) return cfg.label end,   -- or a string, or false
    tick = true,                                -- optional: re-render every minute

    -- optional: HA entity ids this card needs; they're fetched for you into ctx.states
    entities = function(cfg) return { cfg.entity } end,

    -- optional: slow/network work, once per refresh cycle. Keep results in `state`.
    update = function(cfg, state, ctx)
        -- ctx.api:getState(id) / callService("light.toggle", {...}) / template(tpl)
        -- ctx.api:history({ids}, hours) / calendar(id, days) / forecast(id, "daily")
        -- lib.getJSON(url) for any other web API; lib.daily(key, fn) caches per day
    end,

    -- required: return a KOReader widget sized w x h
    render = function(cfg, state, ctx, w, h)
        local y, m, d = cfg.date:match("(%d+)-(%d+)-(%d+)")
        local days = math.ceil((os.time{ year = y, month = m, day = d, hour = 0 } - os.time()) / 86400)
        return lib.box(lib.fitText(days .. " days", w, h, { font = "sans_bold", max = 80 }), w, h)
    end,

    -- optional: tap handler. Return true to trigger a data refresh shortly after.
    -- `zone` is the id of the lib.button() that was tapped, or nil.
    on_tap = function(cfg, state, ctx, zone) end,

    -- optional: per-card style tweaks, e.g. invert when something is on
    card_style = function(cfg, state, ctx) return nil end,
}
```

Useful `lib` helpers:

* **Text:** `text`, `textbox`, `fitText`, `fitTextBox` (auto-sizes text to fit the box)
* **Layout:** `box`, `canvas` (draw with Blitbuffer), `rule`, `vspan`/`hspan`,
  `VerticalGroup`/`HorizontalGroup`
* **Interactive:** `button(ctx, id, label, w, h, opts)`, `buttonRow`, `grid`, `tile`,
  `image(bytes, w, h, fit)`
* **Data:** `formatState`, `friendlyName`, `parseISO`, `formatTime`, `ago`
* **Network and storage:** `http`, `getJSON`, `cacheGet`/`cacheSet`, `daily`

## Config reference (`hadash_config.lua`)

| key | default | notes |
|---|---|---|
| `refresh_seconds` | 300 | How often HA is polled while docked |
| `full_refresh_every` | 6 | Do a flashing e-ink refresh every N updates to clear ghosting |
| `auto_open_on_charge` / `close_on_unplug` | true | Can also be toggled from the menu |
| `open_delay` / `unplug_debounce` | 3 / 4 s | Prevents flapping on a loose dock contact |
| `ignore_unplug_at_full` | true | Some Kindles report "not charging" at 100% while still docked. If you unplug at exactly 100%, long-press → Close. |
| `usb_online_file` | nil | Set this to a sysfs file that reads `1` while plugged in, if your device has one. It replaces the charging-based detection and the 100% caveat. |
| `frontlight_when_docked` | 0 | `nil` leaves the frontlight alone; a number sets that level |
| `auto_wifi` / `wifi_off_on_undock` | true | Wi-Fi is only turned off if it was off before docking |
| `bulk_threshold` | 6 | With more entities than this, one `/api/states` call is used instead of one call per entity |
| `alerts` | nil | Full-screen pop-ups; see *Doorbell pop-up* |
| `style` | | margins, gap, border, radius, padding, titles, footer |

## Troubleshooting

* **Footer says "! HTTP 401" or "rejected the token":** the token is wrong or
  has been revoked.
* **Footer says "! connection refused" or "timeout":** check the URL and port,
  and use an IP instead of `homeassistant.local`.
* **A card says "No data for …":** the entity id doesn't exist. Copy the exact
  id from HA → Settings → Entities.
* **The Kindle still goes to sleep while docked:** look in KOReader's crash.log
  for `lipc-set-prop`. The plugin sets
  `com.lab126.powerd preventScreenSaver 1` while docked and resets it on undock
  or on the next start.
* **Debug log:** `koreader/crash.log`. Search for `hadash`.
