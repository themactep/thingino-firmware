# Sensor timing: conversion guide

How to derive, verify and port the timing numbers of an image sensor on the
mainline kernel path. This is the sensor version of the raster video timing
model: a frame is a fixed number of lines, a line a fixed number of pixel
clocks, and only part of either is the picture.

Read this with [v4l2-sensor-timing-roadmap.md](v4l2-sensor-timing-roadmap.md),
which records why the bridge and the drivers were changed to follow these
rules, and [t31-mainline-sensor-drivers.md](../media/t31-mainline-sensor-drivers.md)
for the rest of a port (DT fragment, camera config, gain model).

The general model is described in "Video timing", Near Field Notes note 61:
<https://nearfieldnotes.com/notes/video-timing/>.

## The model

For a mode with active size `width` x `height`, horizontal blanking `hblank`,
vertical blanking `vblank` and pixel rate `pclk`:

```text
HTS          = width + hblank            pixel clocks per line
VTS          = height + vblank           lines per frame
line time    = HTS / pclk                seconds
frame period = HTS * VTS / pclk          seconds
frame rate   = pclk / (HTS * VTS)
exposure max = VTS - sensor_exposure_offset      lines
```

Every number is an integer. That is the whole difficulty: a frame rate can
only be reached if `pclk` is an integer multiple of `HTS * VTS * fps`, and
exposure is quantised to whole lines. A request that does not divide lands a
line or two away, which is why the bridge rounds and then reads back what
the hardware actually accepted.

Worked examples from the current ports:

| Sensor | Mode | HTS | VTS | pclk | fps | offset | max integration |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| JXF23 | 1920x1080 | 2560 | 1350 | 86.4 MHz | 25 | 4 | 1346 |
| GC8613 | 2560x1440 | 3934 | 2250 | 221.2875 MHz | 25 | 8 | 2242 |
| SC2336 | 1920x1080 | 2250 | 1200 | 81 MHz | 30 | 4 | 1196 |
| OS03B10 | 2304x1296 | 2716 px (1358 clocks) | 1590 | 107.961 MHz | 25 | 9 | 1581 |

## The contract

The sensor driver owns the timing. The bridge consumes it and must not keep
a second copy.

Driver responsibilities:

- expose `V4L2_CID_HBLANK`, `V4L2_CID_VBLANK`, `V4L2_CID_PIXEL_RATE`;
- expose `V4L2_CID_EXPOSURE` in lines, with a maximum of
  `VTS - <SENSOR>_EXPOSURE_OFFSET`;
- refresh the exposure range inside the VBLANK control handler, because the
  limit depends on the current frame length;
- switch HTS/VTS registers in the mode setter and on blanking changes.

Bridge responsibilities (open-tx-isp `driver/t{20,31,41}/*_v4l2_sensor.c`):

- read `hblank`, `vblank`, `pixel_rate` and derive `HTS`, `VTS`,
  `one_line_expr_in_us` and `max_integration_time`;
- set the limits from `V4L2_CID_EXPOSURE.maximum`, not from a local
  constant;
- round `vts = pclk * den / (HTS * num)`, bounds-check it against the VBLANK
  control range, write it, then read it back and recompute from the applied
  value;
- log the requested and applied timing at debug level.

The firmware patches that implement this contract are
`package/open-tx-isp/0046` through `0049`, with the per-camera history in the
roadmap.

## Step-by-step conversion

### 1. Get the vendor truth

Open the vendor driver (the SDK `sensor-src/<soc>/<sensor>.c`, or the vendor
register table the port was made from) and write down:

- `SENSOR_SUPPORT_SCLK` / `<sensor>_PIXEL_RATE`, and the PLL or MIPI link it
  comes from (link frequency, lanes, bit depth);
- `total_width` and `total_height` (the vendor names them differently:
  HTS/VTS, `width/height`, `hts/vts`);
- the default register table's VTS, and whether the table is the default
  frame rate or the maximum frame rate;
- every frame-rate-dependent constant: VTS for each fps, exposure offset,
  minimum and maximum exposure;
- register units. Check the write path for a divide or multiply by two, and
  for page/segment switching before the HTS/VTS/exposure registers.

Do not trust the port's comments. Read the vendor numbers and the register
table together.

### 2. Check the arithmetic before writing code

Compute from the vendor numbers:

```text
pclk_expected = HTS * VTS * fps
line_us       = HTS * 1e6 / pclk
```

Then check the link: for MIPI, `pclk <= link_freq * 2 * lanes / bpp`
(2 for DDR). A pixel rate below `width * height * fps` is impossible, which
is how the OS03B10 error was visible: 53.98 MHz cannot carry 2304x1296 at
25 fps.

If `total_width` is smaller than the active width, the bus is sending more
than one pixel per clock. OS03B10 is the example: the vendor's `total_width`
is 1358 *clocks*, the panel is 2304 pixels wide, and the vendor SCLK
multiplies by two. The V4L2 side must use pixels and 107.961 MHz; the
register write must divide by two.

If the default register table's VTS gives a frame rate different from the
name in the table, the table is the default and the name is the maximum.
SC3335, SC3336 and SC3338 ship a 25 fps table (VTS 1632 at 102 MHz) named
`..._30fps`; 30 fps is reached later by lowering VBLANK.

### 3. Map to V4L2 controls

```text
V4L2_CID_HBLANK     =  HTS - width       (pixels)
V4L2_CID_VBLANK     =  VTS - height      (lines)
V4L2_CID_PIXEL_RATE =  HTS * VTS * fps   (pixels/s)
V4L2_CID_EXPOSURE   =  lines, max = VTS - offset
```

Control ranges must be real:

- HBLANK minimum = `HTS_MIN - width`, maximum = `HTS_MAX - width`;
- VBLANK minimum = `VTS_MIN - height`, maximum = `VTS_MAX - height`;
- a negative or wrapped minimum means the units are wrong (OS03B10's
  `1358 - 2304` wrapped and the driver could not create its control range);
- the default value is the value from the mode table.

### 4. Write the driver timing

- Keep `<SENSOR>_EXPOSURE_OFFSET` next to the other timing defines and use
  it in the exposure clamp. Values in the current tree range from 1 to 9;
  never copy a number from another sensor.
- In the VBLANK control handler, set the register and then recompute the
  exposure range:
  `max = vblank + height - offset`, and update the exposure control's
  range. The bridge reads that maximum.
- In the HBLANK control handler, write the register in the register's unit
  (divide by two when the sensor sends two pixels per clock).
- Keep the mode table and the defines in the same unit system. If the
  driver's HTS is in pixels, the mode's `.hblank` is in pixels and the
  register write converts; do not mix.
- Use `DIV_ROUND_CLOSEST_ULL` for any fps/VTS arithmetic.
- Multi-mode drivers share one `*_PIXEL_RATE` constant today. If a driver
  grows a second mode at a different pixel rate, derive the rate per mode
  or from the link; do not reuse the first mode's constant.

### 5. Wire the port

Follow [t31-mainline-sensor-drivers.md](../media/t31-mainline-sensor-drivers.md):

- DT fragment with the I2C address, supplies, clock, reset GPIO and MIPI
  endpoint (link frequency and lane count must match the pixel rate math);
- camera defconfig with `BR2_SENSOR_1_NAME`;
- Kconfig/Makefile entry in the kernel patch series.

### 6. Check the bridge

The bridge must be free of per-sensor numbers. For a new sensor:

- confirm the subdev exposes all five controls (HBLANK, VBLANK, PIXEL_RATE,
  EXPOSURE, ANALOGUE_GAIN);
- confirm `max_integration_time` in the bridge equals the driver's exposure
  maximum at init, after stream-on and after a blanking change;
- if the bridge logs a warning that the exposure maximum is not below VTS,
  fix the driver, not the warning.

### 7. Validate on the host

```bash
python3 scripts/check-sensor-timing.py          # all ports
python3 scripts/check-sensor-timing.py --verbose
```

The script reads the patch series, evaluates the defines and the first mode,
and asserts `pclk == HTS * VTS * fps` and that the exposure offset fits
below VTS. It needs no toolchain and no camera.

Compile the object before flashing. A camera config only enables its own
sensor, so a port that no camera selects is never compiled otherwise:

```bash
# in the prepared kernel tree
./scripts/config --enable VIDEO_<SENSOR>
make ARCH=mips CROSS_COMPILE=<...> drivers/media/i2c/<sensor>.o
```

Remember to restore the kernel `.config` afterwards.

### 8. Validate on the camera

```sh
cat /proc/jz/isp/isp-m0
```

Check, in order:

- `SENSOR OUTPUT WIDTH/HEIGHT` and `ISP OUTPUT FPS` match the mode;
- `SENSOR Max Integration Time` equals `VTS - offset` for the sensor, not a
  rounded value from another sensor;
- `SENSOR Integration Time` moves under AE and stays at or below the max;
- the stream runs and `dmesg` has no I2C or CSI errors.

Then check AE stability on a static scene (luma within a few levels over
20 s) and, for a network camera, ping/RTSP latency. A timing error often
shows up as AE breathing or a sensor that streams at the wrong frame rate,
not as an outright failure.

### 9. Record what you found

- Add a `KNOWN` entry in `scripts/check-sensor-timing.py` only for a finding
  that cannot be resolved without a datasheet, with the reason in the entry.
  Remove it when the finding is fixed; the empty list is the goal.
- Update the roadmap's milestone table and note the hardware used.
- Put the reasoning in the commit message, not in the shipped driver.

## Pitfalls

| Symptom | Cause | Fix |
| --- | --- | --- |
| `HBLANK` control creation fails, probe fails | HTS smaller than the active width, usually register clocks treated as pixels | Convert to pixels for V4L2, convert back for the register write |
| Advertised fps does not match the clock | Table name says maximum, table contents are the default | Name the table for what it contains; reach the maximum through VBLANK |
| AE told it can integrate more lines than the sensor accepts | Bridge keeps its own exposure offset | Read `V4L2_CID_EXPOSURE.maximum` |
| Frame period differs from the requested one | VTS stored as requested instead of applied | Read the VBLANK control back after writing |
| A 30 fps request lands one line short | Truncating division | `DIV_ROUND_CLOSEST_ULL` |
| Driver compiles but is truncated | Patch hunk header line count wrong (OS03B10: 917 vs 923 lines) | Recount the added lines |
| Second mode runs at the wrong rate | One `PIXEL_RATE` constant reused | Per-mode or link-derived rate |
| Exposure moves in steps and flickers under mains light | Exposure is in lines and the line time was assumed | Compute line time from HTS/pclk; choose whole mains cycles |

## Units and constants to keep straight

- HTS, VTS and exposure are integers.
- V4L2 blanking is in pixels and lines; exposure is in lines.
- The bridge's `one_line_expr_in_us` is integer microseconds.
- The vendor SCLK is in pixel clocks per second, but some sensors count
  two pixels per clock. Check the link or the `* 2` in the vendor formula.
- `total_height` in the vendor ABI is VTS, not the active height.
- `total_width` in the vendor ABI may be clocks, not pixels.

## References

- [v4l2-sensor-timing-roadmap.md](v4l2-sensor-timing-roadmap.md) - why the
  bridge and drivers work this way, with the audit findings.
- [t31-mainline-sensor-drivers.md](../media/t31-mainline-sensor-drivers.md) -
  the rest of a sensor port.
- `scripts/check-sensor-timing.py` - the host-side check.
- `package/open-tx-isp/0046`..`0049` - the bridge changes.
- <https://nearfieldnotes.com/notes/video-timing/> - the display-format
  version of the model.
