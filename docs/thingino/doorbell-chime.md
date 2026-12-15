Wyze Doorbell V1 Chime
======================

The Wyze Doorbell V1 includes a CC1310 sub-GHz radio that communicates
wirelessly with a plug-in chime module. Thingino provides a command-line
tool, `doorbell_ctrl`, to pair the chime and trigger sounds.

Multiple chimes are supported. Paired chimes are stored by name in
`/etc/thingino.json`, grouped for selective playback, and dispatched by
day/night-aware events.

Only the Video Doorbell v1 has this chime. What the doorbell button does on
every doorbell (speaker sound, LED, Home Assistant) is described in
[doorbell.md](doorbell.md); the wireless chime is a hook of that.

Hardware
--------

- The chime is a small white plug-in module with a single button and a blue
  status LED.
- The doorbell communicates with the chime over a proprietary sub-GHz
  protocol (CC1310 radio, serial interface on `/dev/ttyS0` inside the camera).
- No additional wiring is required — pairing is performed over the air.

### Hardware limitations

**Volume granularity.** The protocol sends volume as a single byte
(0–255), and the software exposes a 1–8 range in the UI
(1–32 via the CLI for backward compatibility). However, the chime
hardware uses a simple PWM-driven speaker with limited DAC resolution.
Only about 4–8 perceptibly distinct volume levels exist; values beyond
that are quantised by the hardware and produce no meaningful difference.
The default volume of 5 is a good middle ground for most environments.

The `doorbell_ctrl` command
---------------------------

Built from `package/wyze-accessory/files/doorbell_chime.c` and installed to
`/usr/sbin/doorbell_ctrl`. It talks to the on-board CC1310 radio at 115200
baud, 8N1, over `/dev/ttyS0`.

```
doorbell_ctrl [-d] [-D] <command> [arguments...]
```

### Options

| Flag            | Description                                          |
|-----------------|------------------------------------------------------|
| `-d`, `--debug` | Show TX/RX hex dumps and protocol step-by-step       |
| `-D`, `--delete`| Delete existing chime pairings before pairing        |
| `-h`, `--help`  | Print usage                                          |

### Commands

| Command                                    | Description                                         |
|--------------------------------------------|-----------------------------------------------------|
| `pair [<NAME>] [<MAC>]`                    | Full 8-step pairing sequence (see below)            |
| `list`                                     | List all stored chimes and groups                   |
| `unpair <NAME\|MAC>`                       | Remove a chime from the config                      |
| `play <NAME\|MAC> <SOUND> [VOL] [REP]`     | Trigger a sound on one chime by name or MAC         |
| `<NAME\|MAC> <SOUND> [VOL] [REP]`          | Same, positional syntax                             |
| `play-all <SOUND> [VOL] [REP]`             | Play on every stored chime                          |
| `play-group <GROUP> <SOUND> [VOL] [REP]`   | Play on all chimes in a named group                 |
| `init`                                     | Initialise the sub-GHz radio (low-level)            |
| `delete`                                   | Remove all stored pairings from the radio (low-level)|
| `start`                                    | Enter pairing mode on the radio (low-level)         |
| `stop`                                     | Exit pairing mode on the radio (low-level)          |
| `challenge <MAC>`                          | Send challenge to a chime (low-level)               |
| `verify <MAC>`                             | Send verify-result to a chime (low-level)           |

Chime identifiers can be given in any of three forms:

| Form         | Example        | Description                              |
|--------------|----------------|------------------------------------------|
| Name         | `living_room`  | Friendly label stored in `thingino.json` |
| MAC ID       | `77DA39F9`     | 8 hex chars, no colons                   |
| MAC (colon)  | `77:DA:39:F9`  | Traditional colon-separated format       |

All three are interchangeable — `doorbell_ctrl` normalises them
internally to the canonical MAC ID.  The colon form can appear
anywhere in the arguments; 8-char hex strings and names are
detected by context.

Chime names are alphanumeric labels stored in `/etc/thingino.json`. Once a
chime is paired with a name, you can use that name instead of the MAC in
all commands.

Pairing
-------

Pairing uses an 8-step handshake reverse-engineered from the Wyze protocol.
The old tool only sent the final verify step, making pairing unreliable.
The current implementation runs the full sequence and optionally stores the
chime under a friendly name in `/etc/thingino.json`.

### Step-by-step

1. **Put the chime in pairing mode:** Unplug the chime for at least 10
   seconds, plug it back in, then hold the button until the LED starts
   **slowly flashing blue** (~3–4 seconds).

2. **Run the pair command:**

   ```
   doorbell_ctrl pair living_room
   ```

   This pairs the chime and stores it as `"living_room"` in
   `/etc/thingino.json`. When no name is given, an auto-generated
   name is derived from the MAC address (e.g. `chime_39F9` for
   MAC `77:DA:39:F9`):

   ```
   doorbell_ctrl pair
   ```

   If you know the chime's MAC address (printed on the label), provide it
   as a fallback (any form works):

   ```
   doorbell_ctrl pair kitchen 77AB6277
   doorbell_ctrl pair kitchen 77:AB:62:77
   ```

   With `-D` to clear old pairings first:

   ```
   doorbell_ctrl -D pair basement 77AB6277
   ```

3. **Press Enter** when prompted. The tool then:

   1. Initialises the sub-GHz radio (`SUB1G_INIT`)
   2. Optionally clears existing pairings (`DELETE_ALL`)
   3. Starts pairing mode (`START_PAIRING`)
   4. Waits up to **45 seconds** for the chime to broadcast its MAC
      (`NOTIFY_SCAN`) — the LED must be slowly flashing blue during this
      period
   5. Sends a 16-byte challenge (`CHALLENGE`)
   6. Waits for the challenge response (`CHALLENGE_RESP`)
   7. Sends the verify command (`VERIFY_RESULT`)
   8. Stops pairing mode (`STOP_PAIRING`)

4. **Success:** The chime plays a confirmation tone and is stored in
   `thingino.json`. It is automatically added to the `"all"` group.

### Troubleshooting pairing

| Symptom                            | Likely cause / fix                                    |
|------------------------------------|-------------------------------------------------------|
| "no chime announcement" after 45 s | Chime not in pairing mode. Re-check: unplug 10+ s, plug in, hold button until slow blue flash. Try again. |
| No sound after "Done!"             | Chime may already be paired. Try `doorbell_ctrl play <NAME> DOORBELL_1 5` to test. |
| Pairing works but chime is silent  | Chime volume may be too low. Test with `DOORBELL_1` at volume 8 (maximum). |
| LED flashes **fast** blue          | Chime is in factory-reset mode, not pairing mode. Wait for it to settle, then start over. |

### Re-adding a previously paired chime

If the chime was paired with the original Wyze firmware (or a previous
Thingino installation), the radio already knows about it.  Run `pair`
**without** `-D` to register it in `thingino.json` without disturbing
the existing radio pairing:

```
doorbell_ctrl pair living_room
```

The full pairing sequence runs, but since the chime is already in the
radio's pairing table, the handshake succeeds without altering anything.
The chime exits pairing mode cleanly.

### Re-pairing a factory-reset chime

If the chime has been factory-reset (hold its button 10+ seconds until
the LED flashes **fast** blue), the radio still holds the old pairing
but the chime has lost its key.  You have two options:

**Single chime (or don't mind re-pairing others):**

```
doorbell_ctrl -D pair <name>
```

This clears all radio pairings and runs a fresh pairing.  Any other
paired chimes must be re-paired afterward with `pair <name>` (without `-D`).

**Preserve other pairings:** If you have multiple chimes and only want
to replace one, run `pair` **without** `-D`.  The radio will negotiate
a new key with the factory-reset chime while keeping existing pairings
intact.  The tool prints a reminder about the `-D` option when the
chime name is already in the config.

Playing sounds
--------------

Once paired, trigger sounds from the command line using either the chime
name or MAC:

```
doorbell_ctrl living_room DOORBELL_1 5 2
doorbell_ctrl 77AB6277 DOORBELL_1 5 2
doorbell_ctrl 77:AB:62:77 DOORBELL_1 5 2
```

Play on all stored chimes:

```
doorbell_ctrl play-all DOORBELL_1 5
```

Play on a specific group of chimes:

```
doorbell_ctrl play-group daytime DOORBELL_1 5 2
```

### Sound reference

| ID  | Name          | ID  | Name          |
|-----|---------------|-----|---------------|
| 1   | `SPACE_WAVE`  | 11  | `DOG_BARK_1`  |
| 2   | `WIND_CHIME`  | 12  | `DOG_BARK_2`  |
| 3   | `CURIOSITY`   | 13  | `DOOR_CLOSE`  |
| 4   | `SURPRISE`    | 14  | `DOOR_OPEN`   |
| 5   | `CHEERFUL`    | 15  | `SIMPLE_1`    |
| 6   | `DOORBELL_1`  | 16  | `SIMPLE_2`    |
| 7   | `DOORBELL_2`  | 17  | `SIMPLE_3`    |
| 8   | `DOORBELL_3`  | 18  | `SIMPLE_4`    |
| 9   | `DOORBELL_4`  | 19  | `INTRUDER`    |
| 10  | `BIRD_CHIRP`  |     |               |

### Parameters

| Parameter  | Range        | Default | Description                           |
|------------|--------------|---------|---------------------------------------|
| `SOUND`    | name or 1–19 | —       | Sound to play (see table above)       |
| `VOLUME`   | 1–32         | 5       | Playback volume                       |
| `REPEAT`   | 1–255        | 1       | Number of times to repeat the sound   |

Managing multiple chimes
------------------------

### Listing chimes and groups

```
doorbell_ctrl list
```

Example output:

```
Chimes (3):
  living_room      77:AB:62:77  [77AB6277]
  kitchen          11:22:33:44  [11223344]
  basement         55:66:77:88  [55667788]

Groups:
  all              living_room, kitchen, basement
  daytime          living_room, kitchen
  nighttime        living_room
```

### Removing a chime

```
doorbell_ctrl unpair kitchen
doorbell_ctrl unpair 11223344
doorbell_ctrl unpair 11:22:33:44
```

This removes the chime from `/etc/thingino.json` and from all groups.
The radio's pairing table cannot remove individual entries — to fully
clear the radio, use `doorbell_ctrl -D pair` to delete all pairings and
re-pair the remaining chimes.

### thingino.json schema

All chime configuration lives under a single `"chime"` key in
`/etc/thingino.json`.  Each chime is stored by its MAC ID (8-char hex
without colons) in the `units` object.  Groups reference these IDs, so
renaming a chime never breaks group membership:

```json
{
  "chime": {
    "units": {
      "77DA39F9": { "name": "living_room" },
      "11223344": { "name": "kitchen" },
      "55667788": { "name": "basement" }
    },
    "groups": {
      "all":       ["77DA39F9", "11223344", "55667788"],
      "daytime":   ["77DA39F9", "11223344"],
      "nighttime": ["77DA39F9"]
    }
  }
}
```

The MAC address is derived from the ID (insert colons every two
characters: `77DA39F9` → `77:DA:39:F9`).  You only need to store the
human-readable name.

```
# Rename a chime (groups are unaffected — they reference the ID)
jct /etc/thingino.json set chime.units.77DA39F9.name "office"

# Add a group (write as JSON via import or direct edit)
```

When a chime is paired with a name, it is automatically added to the
`"all"` group.  You must manually add it to any other groups you want.

Event-driven dispatch
---------------------

`doorbell_event` (`/usr/sbin/doorbell_event`, from thingino-doorbell; see
[doorbell.md](doorbell.md)) runs the wireless chime's hook,
`/usr/share/doorbell/event.d/50-wireless-chime`, which reads the event's
configuration from `thingino.json` and routes it to the correct chime group
based on the time of day.

### doorbell_event

```
doorbell_event <event_name>
```

Blinks the LED and notifies Home Assistant, then the hook looks up
`chime.events.<event_name>` in `/etc/thingino.json`, determines whether it
is currently day or night (from `/tmp/nightmode.txt`; see the note under
Day/night state), applies mode-specific overrides, and calls
`doorbell_ctrl play-group` or `play-all`.

### chime.events schema

The `events` object lives inside the `chime` key. Each event has `day`
and `night` objects, each containing the parameters — sound, volume,
repeat, and group. A field missing from the period is taken from the event
itself, so the layout the v1 camera profiles ship (`sound`, `volume` and
`repeat` on the event, only `group` and overrides per period) works too:

```json
{
  "chime": {
    "units": {},
    "groups": {},
    "events": {
      "button_press": {
        "day": {
          "sound": "DOORBELL_1",
          "volume": "5",
          "repeat": "2",
          "group": "daytime"
        },
        "night": {
          "sound": "DOORBELL_1",
          "volume": "2",
          "repeat": "1",
          "group": "nighttime"
        }
      },
      "motion_alert": {
        "day": {
          "sound": "DOORBELL_2",
          "volume": "3",
          "repeat": "1",
          "group": "all"
        },
        "night": {
          "sound": "DOORBELL_2",
          "volume": "1",
          "repeat": "1",
          "group": "nighttime"
        }
      }
    }
  }
}
```

### How it works

1. **Per-period configuration:** Each event has separate `day` and
   `night` sections with the same fields (sound, volume, repeat, group).
   A field a period leaves out comes from the event, if it has it.
2. **Group selection:** If a `group` is set for the current period,
   `doorbell_ctrl play-group <group>` is called. If no group is set,
   `play-all` is used (every chime rings).
3. **Day/night state:** Read from `/tmp/nightmode.txt`. If the file
   doesn't exist or is empty, "day" is assumed. No package in this tree
   writes the file any more (the dusk2dawn service that did is gone), so
   the day settings are always used for now.

### Example: daytime vs nighttime button press

With the config above, when the doorbell button is pressed:

- **Daytime** → `doorbell_ctrl play-group daytime DOORBELL_1 5 2`
  (rings living_room and kitchen, twice)
- **Nighttime** → `doorbell_ctrl play-group nighttime DOORBELL_1 2 1`
  (rings only living_room, quieter and once)

### Adding your own events

Any key under `chime.events` can be used as an event name. For example,
to trigger chimes from a motion detection script:

```sh
doorbell_event motion_alert
```

Or to add a chime to an existing MQTT or webhook action, call
`doorbell_event` from your automation script.

Doorbell button integration
---------------------------

The doorbell button's rules come from thingino-doorbell (see
[doorbell.md](doorbell.md)). On release it runs
`doorbell_event button_press`, which applies day/night routing from
`thingino.json` and plays the appropriate sound on the configured group of
chimes; it also plays a local doorbell sound through the camera's speaker.

To change the button behaviour, edit the `chime.events.button_press`
section in `/etc/thingino.json`. Changes take effect on the next button
press — no reboot needed.

No-chime alarm
--------------

When the doorbell boots with no chimes paired, the indicator LEDs flash
in an alternating blue/yellow pattern to signal that the doorbell is
not yet usable.  This alarm runs from `S14doorbell-alarm` and stops
automatically within two seconds of a successful pairing.

You can stop the alarm manually at any time:

```
/etc/init.d/S14doorbell-alarm stop
```

The alarm can be disabled permanently by removing the init script:

```
rm /etc/init.d/S14doorbell-alarm
```

Chime-free mode (bypass)
------------------------

If you use the doorbell only for Home Assistant button events and don't
want a physical chime, enable **chime bypass** from the Web UI
(**Settings → Doorbell Chime**) or from the command line:

```
jct /etc/thingino.json set chime.bypass true
/etc/init.d/S14doorbell-alarm restart
```

When bypass is active:

- The alternating blue/yellow no-chime alarm is suppressed.
- The warning banner on the web UI is hidden.
- No attempt is made to contact a physical chime — the
  `doorbell_ctrl` call is skipped entirely.

Button presses fire Home Assistant MQTT notifications (`doorbell` entity)
and the LED blink either way; that is `doorbell_event`'s, not the chime's.

To disable bypass and restore normal chime operation:

```
jct /etc/thingino.json set chime.bypass false
/etc/init.d/S14doorbell-alarm restart
```

Or toggle the switch on the **Doorbell Chime** settings page.

Build-time configuration
------------------------

In `make menuconfig`:

```
Target packages  --->
  Wyze Accessories  --->
    [*] Wyze Accessories
    [*] Wyze Doorbell Chime
```

Chime MAC addresses are no longer configured at build time. Instead,
pair chimes at runtime with `doorbell_ctrl pair <name>` — they are stored
in `/etc/thingino.json` and persist across reboots.

The `doorbell_ctrl` binary and the chime's `doorbell_event` hook are
installed when the option is enabled. It selects thingino-doorbell, which
provides `doorbell_event` and the button rules.

Web UI and CGI API
-----------------

The Doorbell Chime page (`/config-doorbell.html`) provides a full
management interface for chimes, groups, and events. It communicates
with the camera via the following CGI endpoints:

### `/x/json-config-doorbell.cgi`

| Action        | Method | Description                                   |
|---------------|--------|-----------------------------------------------|
| (none / GET)  | GET    | Return full chime config and sound list        |
| `pair`        | POST   | Pair a new chime (`name`)                     |
| `rename`      | POST   | Rename a chime (`id`, `name`)                 |
| `unpair`      | POST   | Remove a chime (`id`)                         |
| `play`        | POST   | Play sound on one chime (`id`, `sound`, `volume`, `repeat`) |
| `play-all`    | POST   | Play sound on all chimes (`sound`, `volume`, `repeat`)      |
| `play-group`  | POST   | Play sound on a group (`group`, `sound`, `volume`, `repeat`)|
| `save-group`  | POST   | Create/update a group (`group`, `members`)    |
| `save-event`  | POST   | Save per-period event config (each field prefixed with `day_` or `night_`) |

### `/x/json-chime-status.cgi`

Returns `{"configured": true}` or `{"configured": false}` to indicate
whether any chimes have been paired. Used by the navigation to show a
warning banner on doorbell-equipped cameras.

Debugging
---------

The `-d` / `--debug` flag prints every TX and RX frame in hex with an ASCII
sidebar, plus step-by-step protocol messages:

```
doorbell_ctrl -d pair living_room
```

Example output during pairing:

```
[+] /dev/ttyS0: 115200 8N1 raw
→ SUB1G_INIT (0x14) [7]: AA 55 53 04 14 FF 01 12  | .US.....
[.] Waiting 0x14 [INIT ACK] (2s)
  ← RX [7]: 55 AA 53 14 01 12 01
[+] Got 0x14 [INIT ACK]
── [3] START_PAIRING ──
→ START_PAIRING (0x1C 01) [7]: AA 55 53 04 1C 01 01 24  | .US.....$
...
```

For low-level protocol exploration, use the individual step commands:

```
doorbell_ctrl init       # initialise radio
doorbell_ctrl start      # enter pairing mode
doorbell_ctrl challenge 77AB6277   # send challenge
doorbell_ctrl verify 77:AB:62:77    # send verify-result
doorbell_ctrl stop       # exit pairing mode
doorbell_ctrl delete     # clear all pairings
```

### Debugging events

To see what `doorbell_event` resolves to at the current time of day:

```
# Check current day/night state
cat /tmp/nightmode.txt

# Run the event manually (verbose by default)
doorbell_event button_press
```

This prints the resolved `doorbell_ctrl` command before executing it,
showing which group, sound, volume, and repeat were selected.
