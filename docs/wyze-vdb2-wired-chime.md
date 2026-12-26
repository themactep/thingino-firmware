# Wyze Video Doorbell v2 wired chime

The Wyze Video Doorbell v2 (VDB2) replaces a wired doorbell button and runs
from the house's doorbell transformer. The existing chime stays in the circuit.
To ring it, the doorbell closes a switch across the chime line for a moment.
While that switch is closed the doorbell loses its own supply, so it first
moves onto an internal backup supply and moves back afterwards.

This page covers how the stock firmware does it, what thingino ships, and how
to test it.

The VDB2 has no wireless chime support. We reverse engineered its stock
firmware: nothing in it refers to the SoC's serial ports, the CC1310 or a
sub-GHz radio (the Video Doorbell v1's wireless chime), and its only chime
setting, `dingdong_type`, chooses between no chime, a mechanical wired
chime and a digital wired chime. What the button does on every doorbell
(speaker sound, LED, Home Assistant) is in
[thingino/doorbell.md](thingino/doorbell.md); the wired chime is a hook
of it.

## Pins

| GPIO | Direction | Profile key | Role |
|------|-----------|-------------|------|
| 59 | out, idle low | `gpio.wired_chime_power` (first) | power path to backup, stage 1 |
| 52 | out, idle low | `gpio.wired_chime_power` (second) | power path to backup, stage 2 |
| 53 | out, idle low | `gpio.wired_chime_switch` | chime switch |
| 51 | in | `gpio.wired_chime_power_ok` | backup supply ready (1 = ok) |
| 7 | in | `gpio.chime` | doorbell button (KEY_1) |

The profile used to list GPIO 59 as `sub1g`. Nothing read that key, and on the
VDB2 the pin is the first stage of the power path.

U-Boot holds 59, 52 and 53 low from power-on (gpio-hogs from
`inject-uboot-gpio-dt.sh`). `S15wired-chime` drives them low again in Linux.

The profile does not enable UART0. Its pins are PB19 to PB22 (GPIO 51 to 54),
and the kernel's UART0 setup turns 51, 52 and 53 into RxD, CTS and RTS. An
idle RTS line is likely high, which would close the chime switch from early
boot until the init script ran. The stock firmware never enables UART0; its
console is UART1.

## Ring sequence

The sequence is the one the stock firmware uses, with the stock defaults:

| t (ms) | Action |
|--------|--------|
| | read GPIO 51; if 0, read again after 100 ms; still 0: log and do not ring |
| 0 | GPIO 59 high |
| 30 | GPIO 52 high |
| 60 | GPIO 53 high (chime switch closed) |
| 60 + hold | GPIO 53 low |
| + 1000 | GPIO 52 low |
| + 30 | GPIO 59 low |

The hold is 200 ms for a mechanical (ding-dong) chime. A digital chime holds
the switch for `dingdong_response_time` seconds in stock (default 1 s). The
stock app's third type, "no chime", skips the sequence.

Stock rings on button press, after playing its own greeting on the doorbell
speaker, so the chime sounds about 1.5 s after the press. thingino rings at
once (`delay_ms` 0).

### Where this comes from

Static analysis of `/system/bin/iCamera` from a stock VDB2 image (rootfs built
2025-04-29). The function names below come from the binary's own error
messages:

- `local_sdk_doorbell_dingdong_power_on` (0x444878): 59 high, 30 ms, 52 high,
  30 ms, 53 high.
- `local_sdk_doorbell_dingdong_power_off` (0x444924): 53 low, `sleep(1)`,
  52 low, 30 ms, 59 low.
- The battery-OK check (0x444848) reads GPIO 51 and expects 1. The caller
  retries once after 100 ms and logs `battery low!!!!!` otherwise.
- `doorbell_key_worker_handler` (0x434b94) picks the hold time from the
  `dingdong_type` config key (157): 1 none, 2 `usleep(200000)`, 3
  `sleep(dingdong_response_time)`.
- The pin table of `gpio_all_init` (0x7c76c0) exports 59, 52 and 53 as outputs
  and 7 and 51 as inputs.

The stock image was then booted unmodified under QEMU, and the pin trace
matched: one press gave 59 up, +38 ms 52 up, +31 ms 53 up, +201 ms 53 down,
+1002 ms 52 down, +33 ms 59 down. With GPIO 51 held low the outputs did not
move.

The sequence has not yet been measured on hardware. The labels for 52 and 59
(power path) and 51 (backup ready) come from the stock log strings and have
not been checked against the board.

## Enabling

`BR2_PACKAGE_WYZE_ACCESSORY_WIRED_CHIME=y` (on in the VDB2 defconfig) installs:

| File | Purpose |
|------|---------|
| `/usr/sbin/wired_chime_ctl` | CLI: `ring`, `test`, `status`, `safe`, `watch` |
| `/etc/init.d/S15wired-chime` | Outputs low at boot; starts the monitor when enabled |
| `/usr/share/doorbell/press.d/50-wired-chime` | `doorbell_event` press hook: `wired_chime_ctl ring button` |
| `/var/www/config-wired-chime.html` | Settings > Wired Chime |
| `/var/www/x/json-wired-chime.cgi` | JSON API behind the page |

The hook runs on every press of the doorbell button (thingino-doorbell's
`KEY_1 PRESS` rule), alongside any other press hook. Until `wired_chime.enabled` is true,
`ring` returns at once. `test` rings whether or not the feature is enabled,
so the wiring can be checked first.

### Config (`/etc/thingino.json`)

```json
"wired_chime": {
  "enabled": false,
  "type": "mechanical",
  "pulse_ms": 200,
  "digital_ms": 1000,
  "require_ok": true,
  "delay_ms": 0,
  "cooldown_ms": 2000,
  "step_ms": 30,
  "recover_ms": 1000
}
```

| Key | Meaning | Limit |
|-----|---------|-------|
| `type` | `mechanical` holds `pulse_ms`; `digital` holds `digital_ms` | |
| `pulse_ms` | chime switch hold for a mechanical chime | 2000 |
| `digital_ms` | chime switch hold for a digital chime | 10000 |
| `require_ok` | skip the ring while GPIO 51 reads 0 | |
| `delay_ms` | wait after the press before ringing | 5000 |
| `cooldown_ms` | ignore presses this soon after the last ring | 60000 |
| `step_ms` | gap between the power path steps | 500 |
| `recover_ms` | wait after the chime switch opens before line power returns | 5000 |

Missing or invalid values fall back to the defaults above. Values over the
limit are clamped, so the switch cannot be held closed for long.

## Safety

- A ring holds a lock, so presses that come in during a ring are dropped.
- `ring` and `test` raise the chime switch only after both power path pins
  read back high.
- If `wired_chime_ctl` is stopped during a ring (SIGINT or SIGTERM), it still
  releases the pins in the stock order.
- `watch` checks once a second. If an output is high and no ring holds the
  lock (say a ring was killed with SIGKILL), it releases the pins. It also
  logs every change of GPIO 51.
- `safe` drives every output low. The init script runs it at start and at
  stop, and the Wired Chime page has an **All outputs off** button.

## Monitoring

Everything is logged under the tag `wired-chime` (`logread | grep wired-chime`).

```
# wired_chime_ctl status
{"enabled":true,"configured":true,"type":"mechanical","hold_ms":200,
 "power_pins":"59 52","switch_pin":"53","power_ok_pin":"51","power_ok":true,
 "busy":false,"levels":{"59":0,"52":0,"53":0,"51":1},
 "last":{"result":"rang","source":"button","hold_ms":200,"time":1765600000,"count":3}}
```

`last.result` is one of `rang`, `power_low`, `cooldown` or `error`. The
The Settings > Wired Chime page shows the same data with the last 20 log lines.

## Testing

Host test (no device needed). It checks the sequence and its timing, the
GPIO 51 gate, the caps, the cooldown and lock, release on SIGTERM, `watch`,
the CGI validation and the U-Boot hogs:

```sh
sh scripts/tests/test-wired-chime.sh
```

QEMU test on a built image (`docs/dev/qemu.md`). It reads the pin trace
from `qemu-dev gpio --log` and checks the U-Boot hold, the sequence and
timing of a test ring and a button press, the backup power gate, the
cooldown and the monitor:

```sh
scripts/qemu-dev up wyze_vdb2_t31x_sc301iot_atbm6031 --sensor sc301iot
sh scripts/tests/qemu-wired-chime.sh
```

One run in QEMU: 59 up, +39 ms 52 up, +43 ms 53 up, +205 ms 53 down,
+1004 ms 52 down, +40 ms 59 down. The stock image traced +38, +31, +201,
+1002 and +33 ms. The chime started 974 ms after the emulated press,
while the press also started the speaker chime and the other button rules.
The script reads its settings with two `jct` calls, because each call
costs about 0.2 s on the camera.

On the doorbell:

1. Before enabling, run `wired_chime_ctl -v test` from SSH and listen for
   the chime.
2. If GPIO 51 reads 0 when the supply is fine, set `require_ok` to false
   and report it.
3. Try `test 100` through `test 500` to find the shortest hold that rings
   reliably.
4. Then enable it under Settings > Wired Chime.
