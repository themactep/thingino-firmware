Doorbell button
===============

On a doorbell (`BR2_THINGINO_DEV_DOORBELL`), the `thingino-doorbell`
package decides what the doorbell button does. Everything that should
happen on a press, on any doorbell, lives there; a chime plugs in as a
hook. The package is on by default on doorbells.

Doorbells
---------

| Profile | Chime |
|---|---|
| `wyze_vdb1_t31x_sc4236_rtl8189ftv`, `wyze_vdb1_t30x_sc4236_rtl8189ftv` (and the `_k7` ones in `cameras-exp`) | Wyze plug-in wireless chime over the on-board CC1310 radio: [doorbell-chime.md](doorbell-chime.md) |
| `wyze_vdb2_t31x_sc301iot_atbm6031` | The house's wired chime, wired to the doorbell's terminals: [wyze-vdb2-wired-chime.md](../wyze-vdb2-wired-chime.md) |

The Video Doorbell v2 has no wireless chime support to carry over. We
reverse engineered its stock firmware (iCamera and the rest of the
rootfs): nothing in it refers to the SoC's serial ports (`/dev/ttyS*`,
where the v1 talks to its CC1310), the CC1310, a sub-GHz radio or a chime,
and its only chime setting, `dingdong_type`,
chooses between no chime, a mechanical wired chime and a digital wired
chime. Its profile therefore no longer installs the v1 wireless chime
package, which it carried only to get `doorbell_event`'s Home Assistant
publish (with `chime.bypass` set so the missing chime was skipped).

The button
----------

The profile's `gpio.chime` is the doorbell button; the kernel reports it as
`KEY_1`. `thingino-doorbell` adds the button's rules to
`/etc/thingino-button.conf`, and no other package adds rules for `KEY_1`:

```
## Doorbell (thingino-doorbell)
KEY_1 PRESS 0 doorbell_event --press button_press
KEY_1 TIMED 0.1 play /usr/share/sounds/doorbell_3.opus
KEY_1 RELEASE 0 doorbell_event button_press
```

- **PRESS** runs the `press.d` hooks, for what should not wait for the
  button to come back up.
- **TIMED 0.1** plays the doorbell sound on the camera's speaker.
- **RELEASE** runs `doorbell_event button_press`.

`doorbell_event`
----------------

```
doorbell_event <event>
doorbell_event --press <event>
```

On release (`doorbell_event <event>`), on every doorbell:

1. The indicator LED blinks: blue by day, yellow by night
   (`/tmp/nightmode.txt`; no file means day; see the note below).
2. If `ha.enable_doorbell` is true and thingino-ha is installed, the press
   is published to Home Assistant (`doorbell` binary sensor), and
   `/tmp/doorbell_pressed` is touched so `ha-state` clears it afterwards.
   `ha.enable_doorbell` defaults to true on doorbells.
3. The hooks in `/usr/share/doorbell/event.d` run.

With `--press`, only the hooks in `/usr/share/doorbell/press.d` run.

Note: no package in this tree writes `/tmp/nightmode.txt` any more (the
dusk2dawn service that did is gone), so every press is treated as day:
the blink is blue, hooks get `day`, and the v1 chime uses its day
settings. Reading the current day/night state another way is left for a
follow-up.

Any event name works; `button_press` is the button's. Scripts can call
`doorbell_event motion_alert`, for example, to ring the chimes for a
`motion_alert` event.

### Hooks

A hook is an executable in `press.d` or `event.d`, called as

```
<hook> <event> <day|night>
```

`press.d` hooks all start at once, so a slow one (a chime that holds its
relay for a second) does not hold back another (a HomeKit ring).
`event.d` hooks run one after another, in name order. One that fails does
not stop the others; the exit status of `doorbell_event` is that of the
first hook (by name) that failed, or 0.

| Hook | Package | Does |
|---|---|---|
| `press.d/50-wired-chime` | wyze-accessory (`BR2_PACKAGE_WYZE_ACCESSORY_WIRED_CHIME`) | Rings the VDB2's wired chime (`wired_chime_ctl ring button`) |
| `event.d/50-wireless-chime` | wyze-accessory (`BR2_PACKAGE_WYZE_ACCESSORY_DOORBELL_CTRL`) | Rings the v1 wireless chimes for `chime.events.<event>` |

Testing
-------

```
sh scripts/tests/test-doorbell.sh
```

runs `doorbell_event` and the v1 wireless chime hook against stand-ins for
`jct`, `led`, `doorbell_ctrl` and Home Assistant: the LED, Home Assistant and
chime calls for day, night, both event layouts, bypass, Home Assistant off,
a failing chime and the hook order, and that only `thingino-doorbell` writes
`KEY_1` rules.
