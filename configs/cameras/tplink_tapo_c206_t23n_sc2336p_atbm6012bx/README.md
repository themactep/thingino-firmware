# TP-Link Tapo C206 1.0 (T23N, SC2336P, ATBM6012BX)

Pan/tilt Wi-Fi camera: Ingenic T23N, SmartSens SC2336P (1080p), AltoBeam
ATBM6012B-Y Wi-Fi, 8 MB SPI NOR. Based on the Tapo C500 profile. The GPIOs
were read on a unit running stock firmware 1.0.4.

The Wi-Fi chip is marked "6012B"; it is the B-Y variant (USB 007a:888b), which
the `wifi-atbm6012bx` package drives, as the stock driver does with the same
chip type and the same "lite" firmware.

## GPIO map

| Function | GPIO | Source |
|---|---|---|
| Status LED red / green | 43 / 42 | stock module parameters `LED_1_GPIO`, `LED_2_GPIO` |
| IR LED 850 nm | 49 | high when stock night mode is forced |
| White lamp | 50 | as on the C500; low in day mode |
| Wi-Fi power | 51 | high while the ATBM6012B-Y is up |
| Motor and IR-cut supply | 38 | high on the running stock system |
| Reset button | 40 | stock reset-button monitor |
| SD card detect / power | 41 / 47 (active low) | stock kernel and board file |
| Speaker enable | 63 | stock board file |
| Sensor reset | PA18 | stock sensor module parameter |

The IR-cut is driven through the motor chip (`/dev/tmi8152_ir_cut`), not a GPIO.

## Motors

Two steppers and the IR-cut on a TMI8150B over SPI (`spi-tmi8152`).

- `steps_pan` 8320, `steps_tilt` 2560: the travel between the end stops in
  driver steps (half a motor step; about 366 and 113 degrees). Homing counts
  steps, so smaller values stop short of the stops.
- `x_channel=0 y_channel=1` in `overlay/etc/modprobe.d/motor.conf`: pan is the
  chip's channel 0 on this board, the opposite of the driver's default.
- `invert_y`: raw +y tilts down.
- `move_timeout_ms=30000`: a full pan sweep at speed 430 takes about 12 s.
- Preset 0 (4106, 884): head level, facing forward.
- `BR2_THINGINO_GPIO_LIST="38O"`: raises the motor and IR-cut supply in
  S05gpio, before the first IR-cut command at boot (as on the C200/C210).
  Without it the day picture can come up pink.

Known issue: with `invert_y`, relative moves (hold-to-move in the web UI) stop
short on tilt with thingino-motors main; the websocket fork has the fix.
