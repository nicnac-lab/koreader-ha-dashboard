# Making it all work together

Home Assistant (HA) on the home server is the middle of everything. Each device
connects to HA **once**, and HA shares it out to Apple Home and to the Kindle.

```mermaid
flowchart LR
  SB[SwitchBot room sensors] --> HA
  TH[Thermostat] -->|HomeKit Device, local| HA
  RING[Ring doorbell / camera] -->|ring-mqtt| HA
  HP[HomePod] <-->|Apple TV integration| HA
  HA((Home Assistant\non the ZimaBoard)) -->|HomeKit Bridge| AH[Apple Home + Siri\nHomePod is the home hub]
  HA -->|REST API| K[Kindle dashboard]
  HA -->|Tailscale + HA app| P[iPhone, anywhere]
```

**The one rule:** don't also add a device straight to Apple Home if HA already
has it. You'd get duplicates, and a HomeKit thermostat can only pair with one
controller anyway.

The Kindle never talks to Apple Home directly. Apple has no API for that. It
goes through HA in both directions, which is what the "Kindle ..." switches in
`packages/kindle.yaml` are for.

## 1. HomePod

1. Set it up with an iPhone. It becomes the home hub automatically.
2. Home app → **⋯ → Home Settings → Speakers & TV** → allow **Anyone on the Same Network**.
3. HA → Settings → Devices & services → **Add integration → Apple TV**, and pick the HomePod.
4. Put its `media_player.…` id in the Kindle config and set `media = true`.

Good to know: HA's documentation covers Apple TV and barely mentions HomePod.
HomePods do work through it, but AirPlay limits what HA can see and change when
something else (an iPhone, Siri) started the music. If a button does nothing in
that case, use an Apple Home scene that plays or pauses audio, triggered by one
of the Kindle switches below.

## 2. Kindle buttons that run Apple Home scenes

1. Install `packages/kindle.yaml` (instructions at the top of the file).
2. HA → **HomeKit Bridge → Configure**: add the `input_boolean` domain and pick
   the three **Kindle …** switches. Add `climate` too once the thermostat is in.
3. Apple Home → **Automation → + → An Accessory is Controlled** → *Kindle Good
   Night* turns on → choose the scene.

The switches turn themselves off after 10 seconds.

## 3. Thermostat

For an ecobee (or any HomeKit thermostat), pair it with **HA, not the Home app**:

1. Finish the thermostat's own setup and Wi-Fi.
2. On the thermostat: Settings → HomeKit → enable pairing. It shows a code.
3. HA discovers it under **HomeKit Device**. Enter the code. If it doesn't
   appear, restart HA with the code still on screen.
4. Share the `climate.…` entity to Apple Home through the HomeKit Bridge.

The wall unit keeps working by itself if HA, the server or the internet is down.
The Kindle's `min` / `max` only limit what the Kindle can set.

## 4. Ring doorbell and camera

| | HA's own Ring integration | ring-mqtt (this folder) |
|---|---|---|
| Setup | Add integration, sign in | Two small containers |
| Live video in HA | Yes | Yes |
| Ring / motion events | Yes | Yes |
| Picture for the Kindle | Only the last recording: needs a Ring plan, and the entity is off by default | Regular snapshots |

For the Kindle, use ring-mqtt. Setting it up on the ZimaBoard:

1. Copy `ring/files/mosquitto.conf` to `/DATA/AppData/mosquitto/config/` and
   `ring/files/config.json` to `/DATA/AppData/ring-mqtt/`. Choose the two
   passwords in `config.json`.
2. Create the MQTT login, using the same password as `mqtt_pass`:
   ```
   docker run --rm -v /DATA/AppData/mosquitto/config:/mosquitto/config \
     eclipse-mosquitto:2 mosquitto_passwd -b -c /mosquitto/config/passwords ring YOUR_PASSWORD
   ```
3. Start `ring/docker-compose.yaml`.
4. Open `http://<server-ip>:55123`, and sign in to Ring with the 2FA code.
5. HA → Add integration → **MQTT**: server's IP, port 1883, user `ring`.
   The doorbell and cameras appear on their own.
6. Put the names in the Kindle config and set `door = true`.

Pictures: wired cameras refresh about every 30 seconds. Battery ones update on
motion, but that needs a paid Ring plan with rich notifications on. Without a
plan, set the camera's **Snapshot Mode** to *Interval*, which costs some battery.

Do not forward ports 1883, 8554, 55123 or 8123 on the router. Use Tailscale.
`/DATA/AppData/ring-mqtt/ring-state.json` holds a key to the whole Ring account.

## 5. Away from home

* **Tailscale** on the server and the iPhone. In the HA app, set the external
  URL to `http://<server's tailscale ip>:8123`. Doorbell alerts with pictures,
  live video, thermostat and room graphs then work from anywhere.
* **Apple Home** also works remotely through the HomePod.
* **The Ring app** keeps working as before, and is the fallback if the server is down.

## 6. Server page

HA → Add integration → **System Monitor**. Its sensors are switched off by
default: open the integration's entity list and enable *Processor use*,
*Memory usage* and the *Disk usage* entry for the data drive.

## What has been tested

`packages/kindle.yaml` was loaded in Home Assistant 2026.12.3 and its switches
and doorbell automation ran. The Ring containers, a real HomePod and a real
thermostat have **not** been tested yet; those steps follow each project's
documentation and source code.
