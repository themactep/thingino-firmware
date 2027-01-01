# V4L2 sensor timing and exposure roadmap

Status: all milestones done ·
Branch: `feature/kernel-7` · Kernel: 7.3.11 mainline

On the kernel-7 path the sensor is a normal in-tree V4L2 subdev
(`drivers/media/i2c/<sensor>.c`, carried as
`package/all-patches/linux/7.3.11/00xx-media-i2c-add-*.patch`). The vendor
sensor modules in the external SDK are not used. The open-tx-isp bridge
(`driver/t31/tx_isp_v4l2_sensor.c`, pinned in `package/open-tx-isp/`)
implements the Ingenic sensor ABI on top of the subdev and owns the
translation between V4L2 controls and the ISP's line-based exposure model.

That translation is where this work sits. The general model is the same one
HDMI and every raster video signal uses: a frame is made of whole lines,
each line of whole pixel clocks, and only part of the frame is picture. See
"Video timing", Near Field Notes note 61,
<https://nearfieldnotes.com/notes/video-timing/>.

The step-by-step process for applying this to a sensor port is in
[sensor-timing-porting-guide.md](sensor-timing-porting-guide.md).

## Model

For a sensor mode with `width` x `height`, horizontal blanking `hblank`,
vertical blanking `vblank` and pixel rate `pclk`:

```text
HTS          = width + hblank
VTS          = height + vblank
line time    = HTS / pclk
frame period = HTS * VTS / pclk
frame rate   = pclk / (HTS * VTS)
exposure max = VTS - sensor_exposure_offset      (in lines)
```

The exposure offset is sensor-specific: it is the number of lines the
sensor needs between the end of integration and the start of the next
frame. Every in-tree driver already declares its own value as
`<SENSOR>_EXPOSURE_OFFSET` and uses it to clamp the `V4L2_CID_EXPOSURE`
range whenever VBLANK changes.

## Problem

The bridge re-derives the same numbers instead of taking them from the
driver:

- `tx_isp_v4l2_sensor_update()` computed
  `max_integration_time = vts - TX_V4L2_EXPOSURE_OFFSET` with one
  bridge-wide constant, `4`. Fixed for T31 in M2/M3; the T41 bridge still
  does this with its own constant, `8`.
- `tx_v4l2_sensor_set_fps()` computes the VTS for a requested frame rate
  with truncating division, writes it to `V4L2_CID_VBLANK`, then stores the
  value it asked for as if the driver had accepted it.
- The T41 bridge (`driver/t41/tx_isp_t41_v4l2_sensor.c`) repeats the same
  pattern with its own constant, `8`.

The result is a disagreement between the AE and the hardware. The AE is
told how many lines it may integrate; the driver clamps the exposure
control to a different number and never reports the clamp. The request is
then silently short, so the AE makes up the missing exposure with gain, or
the clamp holds the loop at the wrong operating point. It is the same
class of fault as the SC2336 gain-index bug documented in
[t31-mainline-sensor-drivers.md](../media/t31-mainline-sensor-drivers.md):
a value the AE trusts that does not match the register programming.

Current in-tree drivers and their offsets:

| Offset | Sensors |
| ---: | --- |
| 1 | `imx327` |
| 2 | `imx307`, `sc2332` |
| 4 | `sc2336`, `sc2336p`, `gc4653`, `jxf23`, `jxf37`, `jxq03`, `jxq03p`, `sc3235`, `sc401ai`, `sc4236`, `sc4336`, `sc4336p`, `sc5235` |
| 5 | `sc223a`, `sc301iot`, `sc3335` |
| 8 | `gc2053`, `gc2083`, `gc4023`, `sc231hai`, `sc3336`, `sc3338`, `gc8613`, `sc5336` |
| 9 | `os03b10` |

Fifteen of the twenty-eight ports disagree with the bridge's `4` today.
The set will keep changing as sensors are added, which is why the fix is
to stop having a second copy of the number.

## Plan

1. **Take the exposure limit from the driver.** Remove
   `TX_V4L2_EXPOSURE_OFFSET` from the T31 bridge and set
   `max_integration_time*` from `V4L2_CID_EXPOSURE.maximum`, which the
   driver maintains from its own offset and the current VTS. Refresh it
   after every blanking change.
2. **Believe the applied blanking.** In `set_fps()`, round instead of
   truncating, bounds-check against the VBLANK control range, and read the
   control back after the write. Derive `vts` and the integration limits
   from the applied value, and return `-ERANGE` when the requested frame
   rate cannot be reached rather than advertising an unachievable one.
3. **Verify the timing math.** Add a host-side check that extracts each
   port's `PIXEL_RATE`, `HTS_MIN`, mode geometry and `EXPOSURE_OFFSET` and
   asserts `pclk == HTS * VTS * fps` and `exposure_max == VTS - offset`.
4. **Carry the pattern to T41 and T20.** Their bridges have the same
   hardcoded offset; fix them once the T31 change is proven on hardware.
5. **Revisit pixel rate.** Each driver has one `PIXEL_RATE` constant. Check
   it against the mode and, where a driver grows more than one mode, derive
   it from the link frequency, lane count and bit depth.

## Roadmap

- [x] **M1 — Roadmap and plan** (this document).
- [x] **M2 — T31: exposure limit from the driver.** New patch in
      `package/open-tx-isp/`. Acceptance: no `TX_V4L2_EXPOSURE_OFFSET` left
      in the T31 bridge; `max_integration_time` equals the driver's
      `V4L2_CID_EXPOSURE` maximum at init, stream-on and after a blanking
      change.
- [x] **M3 — T31: applied blanking and rounding.** New patch. Acceptance:
      `set_fps()` reads VBLANK back, derives `vts` from it, rounds the
      division, rejects out-of-range rates, and logs requested vs applied.
- [x] **M4 — Timing check.** `scripts/check-sensor-timing.py` (or an
      equivalent check) covers every port and runs in the lint workflow.
- [x] **M5a — T20 parity.** `0048-t20-derive-the-sensor-timing.patch` reads
      HTS, VTS, the exposure maximum and the frame rate from the jxf23
      driver instead of the bridge's own copy. The JXF23 numbers are
      unchanged, so this is the bring-up that removes the duplicate.
      Verified on a Wyze Cam v2 (T20X, JXF23) on 7.3.11: the attach message
      reports `hts 2560 vts 1350 fps 25 max it 1346`, and `isp-m0` reports
      `Max Integration Time : 1346 lines` with the sensor streaming.
- [x] **M5b — T41 parity.** `0049-t41-exposure-limit-from-the-driver.patch`
      removes `T41_V4L2_EXPOSURE_OFFSET 8` and reads the exposure maximum
      from the driver, with the same rounding and blanking read-back as T31.
      The two current T41 ports use offset 8, so the applied numbers do not
      change. Compiled into the noorio T120 (T41NQ/GC8613) 7.3.11 image;
      not device-tested.
- [x] **M6 — Pixel-rate audit.** Resolved against the vendor drivers in the
      SDK tree:
      - `os03b10` emits two pixels per pixel clock: 1358 clocks * 1590 lines
        * 25 fps * 2 = 107.961 Mpixel/s. `PIXEL_RATE` and `HTS_MIN` now use
        pixels (107961000, 2716) and the HTS register write divides by two.
        The old 53.98 MHz / 1358 left HBLANK negative, so the driver could
        not create its control range.
      - `sc3335`, `sc3336` and `sc3338` ship the 25 fps register table
        (VTS 1632 at 102 MHz) under a 30 fps name; 30 fps is the maximum,
        reached by lowering VBLANK. The tables are renamed to 25 fps.
      - The `os03b10` patch's C hunk header declared 917 lines for a 923-line
        file, so the driver was applied truncated at `.remove` and had never
        compiled. The header is corrected; all four drivers now compile.
      The checker's known-findings list is empty; all 28 ports pass.

## Validation

Host side:

```bash
python3 scripts/check-sensor-timing.py
```

It reads the in-tree driver patches, so it needs no cross toolchain and no
camera. A failure names the driver and the line that does not add up.

On a camera, after a build that includes the bridge patches:

```sh
cat /proc/jz/isp/isp-m0
```

- `SENSOR Integration Time` and `SENSOR Max Integration Time` must differ by
  the sensor's own offset, not by 4.
- `open-tx-isp attr ...` values must match the sensor driver's control
  range.

AE stability check (stable scene, 20 s): luma must stay within a few levels.
The `signalstats` recipe is in
[t31-mainline-sensor-drivers.md](../media/t31-mainline-sensor-drivers.md).

## Risks and open questions

- **Driver clamp timing.** The driver recomputes the exposure range inside
  its `VBLANK` control handler. The bridge must read the maximum *after*
  the blanking write has been applied. Confirm on hardware that a control
  whose value does not change still refreshes the range, or force a
  re-read.
- **Multi-mode drivers.** A driver that switches resolution must keep
  HBLANK/VBLANK and the exposure range consistent; the bridge reads them
  at stream-on, not on every frame.
- **T41 defaults.** The T41 bridge's constant `8` matches GC8613 and
  SC5336 today, so it is not visibly wrong yet. Treat M5 as cleanup and
  future-proofing, not a bug fix.
- **Units.** Exposure is in lines at the V4L2 boundary. Any driver that
  used a fractional-line unit would need its own conversion; none of the
  current ports do.
