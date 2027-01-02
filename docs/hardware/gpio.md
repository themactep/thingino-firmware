GPIO
====

### GPIO Map in Stock Firmware

Dump stock firmware.
Use `hijacker.sh` to repack the firmware without root password.
Flash the repacked binary back to the camera.
Connect via UART, login as `root` with empty password and run:

```
mount -t debugfs none /sys/kernel/debug; cat /sys/kernel/debug/gpio
```

Save the output for future reference.

### GPIO scanning

`gpio scan` sets every pin to input and prints the pins whose state changes,
which helps identify buttons and sensors. Pins used by the system are skipped:
55, 56, any pin configured in `/etc/web.conf`, and any pin passed as an
argument.

```
gpio scan          # scan all available pins
gpio scan 12 13    # additionally exclude pins 12 and 13
```

Sweeping a range of pins can be done using the following simple
one-liner, where 0 and 35 are the range of pins to toggle:

```
for i in $(seq 0 35); do echo $i; gpio set $i 1; sleep 1; gpio set $i 0; done
```

### Declarative GPIO power control

Wiring for SD/eMMC power switches and wireless modules is now described in
`/etc/thingino.json` under the `gpio.mmc_power` and `gpio.wlan` keys. Both
use the same flexible schema, so you can mix legacy strings, single objects,
or ordered arrays depending on the SoC/board needs.

Supported shapes:

- **Legacy string**
  e.g. `"47O 47o"` means: set GPIO 47 high, then low.
  Suffixes `O` / `o` represent logic high / low.
  The optional `t`, `T`, or `~` suffix flips the pin (`"60~"`).
  These strings remain backwards compatible, but prefer the structured
  formats below for clarity.
- **Single object**
  `{ "pin": 60, "active_low": true }` resolves to a single `gpio set 60 0`.
  Omitting `active_low` defaults to active high.
- **Array of objects/strings** –
  `[ { "pin": 60 }, "62o", { "pin": 63, "action": "toggle" } ]` executes each
  entry in order, allowing complex multi-pin sequences without shell scripting.

Additional object fields:

| Field        | Type      | Purpose                                           |
|--------------|-----------|---------------------------------------------------|
| `pin`        | number    | GPIO number to drive (required).                  |
| `active_low` | bool      | Inverts the default level when no explicit state  |
|              |           |   is supplied.                                    |
| `state` /    | bool /    | Explicitly request `0` or `1`                     |
| `value`      | number /  |   (aliases like `"on"`, `"off"`, `"high"`,        |
|              | string    |   `"low"` are accepted).                          |
| `action`     | string    | `"set"` (default) or `"toggle"`. `toggle` flips   |
|              |           |   the current pin state.                          |
| `toggle`     | bool      | When true and `action` is `set`, the pin is first |
|              |           | driven to the opposite level, then to the desired |
|              |           | level. Useful for active-low reset lines that     |
|              |           | require a rising edge without writing two objects.|
| `boot_state` | bool /    | `gpio.wlan` only: the level the U-Boot boot-window |
|              | number /  |   hog holds while `state` remains the level S36   |
|              | string    |   drives later. Keeps a USB module off until S36  |
|              |           |   powers it on, instead of pre-powering it before |
|              |           |   the kernel USB scan.                            |

Examples:

```json
"gpio": {
  "mmc_power": {
    "pin": 48,
    "active_low": true,
    "toggle": true
  },
  "wlan": [
    { "pin": 47, "state": 1 },
    { "pin": 47, "action": "toggle" },
    "65o"
  ]
}
```

Processing rules:

- Arrays are executed strictly in order; nothing is reordered.
- When `action` is `toggle`, the pin flips exactly once; `toggle` on its own
  does not imply setting a specific high/low level.
- When `toggle: true` appears with `action: set`, the system first writes the
  inverse of the requested state (or the inverse of the `active_low` default)
  and then writes the requested state, creating a deterministic edge (e.g.
  high→low for active-low resets).
- Multiple pins can be listed, and Wi-Fi bring-up tracks every pin involved
  so drivers like `bcmdhd` can unexport all of them afterwards.
- `boot_state` is consumed at build time by the U-Boot GPIO injector, not by
  `S36wireless`. On a USB Wi-Fi board whose module must not be powered before
  S36, use `{"pin": 51, "state": 1, "boot_state": 0}`: U-Boot holds the pin
  low, S36 drives it high and loads the driver.
- On 4.4 kernels `S36wireless` applies `gpio.wlan` on every boot, before it
  loads the driver. A board whose SDIO radio enumerates on its own does not
  need the key: driving a power or reset line ahead of probe can wedge the
  driver. The Wyze Pan v4 and Cam v4 profiles dropped it for this reason.
  Add `gpio.wlan` only when the hardware actually needs the pulse.

Update `gpio.wlan` with `jct` (which writes the user delta), then restart the
corresponding init script (`S09mmc` for storage power or `S36wireless` for
Wi-Fi) to apply the new sequence. On MTD, editing `/etc/thingino.json` directly
is not persistent: the image file in `/rom` is the base and
`/etc/thingino.user.json` holds the differences.

### Soldered eMMC instead of a card slot (7.x)

A top-level `emmc` object (`"emmc": {}`) in the camera's `thingino.json` says
that MSC0 carries a soldered eMMC. The 7.x device tree then marks the host
non-removable and MMC only, without card detect; `gpio.mmc_cd` is ignored.
The 3.10 and 4.4 builds do not read the key.

### Speaker amplifier enable

Cameras with an external audio amplifier gate it with a GPIO. That pin is
`gpio.speaker`, written in the same short notation as the rest of the
section - a bare number for an active-high line:

```json
"gpio": {
  "speaker": 63
}
```

and the object form when the line is active low:

```json
"gpio": {
  "speaker": { "pin": 64, "active_low": true }
}
```

Leave the key out entirely on boards that have no such pin.

Unlike `gpio.mmc_power` and `gpio.wlan` above, which init scripts read at
runtime, this one is consumed at **build time** by three places, so changing
it means rebuilding the camera rather than editing `/etc/thingino.json` on a
running device:

- the codec kernel module's `spk_gpio` and `spk_level` parameters, written
  into `/etc/modules.d/40-audio`;
- `ingenic,spk-gpio` on the U-Boot codec node, which U-Boot's `sound`
  command drives around playback. Boards with no `gpio.speaker` get the
  per-SoC reference default (PB31) deleted from their device tree instead,
  so U-Boot never drives a pin the board uses for something else;
- a boot-window `gpio-hog` holding the amp at its muted level, so it is not
  left floating between power-on and the first playback.

### Wired doorbell chime

Doorbells that ring an existing wired chime (the Wyze Video Doorbell v2) list
their chime pins under three keys:

```json
"gpio": {
  "wired_chime_power": "59 52",
  "wired_chime_switch": 53,
  "wired_chime_power_ok": 51
}
```

- `wired_chime_power`: the pins that move the doorbell onto its backup supply.
  They are raised in the listed order and dropped in reverse.
- `wired_chime_switch`: the switch across the chime line.
- `wired_chime_power_ok`: an optional input that reads 1 when the backup supply
  can carry the doorbell.

All the outputs are active high. U-Boot holds them low through the boot
window, as gpio-hogs from `inject-uboot-gpio-dt.sh`. The keys are read at
runtime by `wired_chime_ctl`, which documents the sequence in
[wyze-vdb2-wired-chime.md](../wyze-vdb2-wired-chime.md).
