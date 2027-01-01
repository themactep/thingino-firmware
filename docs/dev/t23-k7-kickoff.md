# T23 -> kernel 7.x (k7) kickoff

Goal: bring the Ingenic **T23** SoC up on the mainline **7.3.11** kernel and port
the Jooan A2R-U camera (`jooan_a2r_t23n_sc1a4t_atbm6012bx`) as the first
validated board, without regressing T20/T31/T41.

## Worktree / environment

- Worktree: `/home/paul/thingino/firmware/feature-k7-feature-t23-k7`
- Branch: `feature/t23-k7`, based on `feature/kernel-7` @ `b0d962d34`
  (kernel 7.3.11 baseline). Sync with
  `scripts/worktree.sh sync feature/kernel-7` (never `make update`).
- Host env (already exported on this machine, keep them in every shell):
  - `BR2_DL_DIR=/home/paul/output/.cache/thingino/dl` (has `linux-7.3.11.tar.xz`)
  - `THINGINO_USER_DIR=/home/paul/.thingino/user`
- Always pass `CAMERA=` and `IP=`:
  `CAMERA=jooan_a2r_t23n_sc1a4t_atbm6012bx IP=192.168.88.33 ...`.
  The profile is still in `configs/cameras-notported/`; iterate with
  `GROUP=notported` and move it to `configs/cameras/` only after it works.

## Target hardware (camera at 192.168.88.33)

- Jooan A2R-U: **T23N**, **SmartSens SC1A4T** (1280x720, RAW10, 1-lane MIPI,
  clk 720 MHz, I2C 0x30, gain index table max_again 391733, total 0x640 x
  0xbb8), **ATBM6012BX** SDIO WiFi, 8 MB SFC NOR, **WiFi-only (no Ethernet)**.
- Board features: MMC0 4-bit SD (PB), motors (pan/tilt GPIO + switch, PWM),
  audio (amp GPIO 63), reset button (PB30), LEDs (PB25/26), IR-cut (50/49),
  IR850 (59), white (60), UART/reset as usual.
- Currently running ciao (`3.10.14`) with `sensor_sc1a4t_t23` +
  `tx_isp_t23` + `atbm6012bx`, 720p15. It is reachable over WiFi; there is no
  Ethernet recovery path — do not flash until the image is proven in QEMU and
  serial/WiFi recovery is understood.

## Current k7 (7.3.11) state — all gaps

The patch series on 7.3.11 has **placeholder** T23 support only:

- `package/all-patches/linux/7.3.11/0053-mips-ingenic-add-remaining-machines.patch`
  adds `MACH_T23`, `MACH_T23_PRIMARY` and `thingino-t23.dtb`, but
  `arch/mips/boot/dts/ingenic/t23.dtsi` is only `#include "t31.dtsi"`; the
  patch message says the per-SoC clock/pinctrl/timer drivers still have to
  follow.
- No T23 CGU clock driver: `drivers/clk/ingenic/Kconfig` has only
  `INGENIC_CGU_T31` (`default MACH_T31`). T23's vendor clocks live in the
  3.10 tree under `arch/mips/xburst/soc-t23/common/clk/` (`clk_cgu.c`,
  `clk_pll.c`, `clk_gate.c`, `clk_sources.c`, `clk_cpccr.c`, `cpm_pwc.c`).
- No T23 pin groups in `drivers/pinctrl/pinctrl-ingenic.c` (vendor board
  pinctrl/GPIO in `soc-t23/common/gpio.c`, `chip-t23/.../gpio_customized.c`).
- Timers: `soc-t23/common/timer_sys_ost.c`, `timer_tcu.c`, `tcu.c` are the
  vendor references; mainline has `ingenic-ost.c` / `ingenic-timer.c`.
- `open-tx-isp` declares T23 supported only on `KERNEL_VERSION_3`
  (`package/open-tx-isp/Config.in`); `BR2_THINGINO_ISP` resolves to `NONE` on
  T23 + k7. `open-tx-isp`'s `driver/t23/` is the unported vendor 3.10 source
  (49 files); there are T31/T20/T41 7.x compatibility patches (0042/0043/0044/
  0052) but none for T23.
- No mainline SC1A4T V4L2 driver in the 7.3.11 patch stack, no
  `configs/sensors/t23/` dir, and `SENSOR_DTSI_FILE` in `thingino.mk` only
  covers `t20 t31 t41`.
- `package/wifi-atbm6012b` is already 7.x-ready (atbm-wifi `kernel-7.x`
  branch + 7.3 mac80211 patch).
- `board/ingenic/xburst1/kernel/7.3.11/t23.generic.config` exists (copy of
  the 7.3.6 one; olddefconfig only adds `CONFIG_VDSO_UNALIGNED_PACKED=y`).
  It selects `MACH_T23` and `INGENIC_OST` but no CGU/pinctrl driver yet.

## Handoff update — milestone 0/1 complete (2026-12-15)

Implemented in the `feature-k7` worktree on branch `feature/kernel-7`:

- `0169-clk-ingenic-add-the-t23-cgu.patch`
  - Adds `drivers/clk/ingenic/t23-cgu.c`, the
    `include/dt-bindings/clock/ingenic,t23-cgu.h` binding header, and the
    Kconfig/Makefile entry.
  - T23 clock tree derived from vendor `soc-t23/common/clk`: APLL/MPLL (no
    VPLL), H/MSC selectors only reaching SCLKA/MPLL, MSC mux on bit 31, SSI
    divider at `0x60`, separate SFC divider at `0x74` with the SFC gate
    parented to `sfc_pll`, VPU divider at `0x30` with its gate on CLKGR1 bit
    0, I2C2/IVDC gates, and the fractional I2S dividers.
- `0170-mips-dts-ingenic-add-t23-peripherals.patch`
  - Replaces the `t23.dtsi` `#include "t31.dtsi"` placeholder with real T23
    peripherals using `ingenic,t23-cgu` and `T23_CLK_*` IDs.
  - Adds I2C2 at `0x10052000` (IRQ 58) and uses T23 compatibles with
    `ingenic,t31-*`/`jz*` fallbacks until the T23-specific pinctrl/driver
    entries land.

Validated:

- Kernel 7.3.11 built for `jooan_a2r_t23n_sc1a4t_atbm6012bx` with the patches
  applying cleanly; `t23-cgu.o` and `thingino-t23.dtb` were produced.
- QEMU boot on `ingenic-t23 t23n`: kernel reaches full userspace/init and a
  root shell. UART, TCU/OST, SFC/MTD, I2C, MMC and PDMA probe; `/proc/uptime`
  advances and `uname -a` reports Linux 7.3.11.

Notes for the next session:

- The default T23 build currently fails at `timps` because
  `BR2_THINGINO_ISP` resolves to `NONE` for T23 + k7; milestone 3
  (open-tx-isp) is the prerequisite. The QEMU test image above was built with
  a scratch user fragment setting `BR2_PACKAGE_THINGINO_STREAMER_NONE=y` (no
  repo config change).
- QEMU's guest clock runs slower than wall time on Ingenic T23/T31, so the
  image's rootfs watchdog can reset a long boot. The test disabled it in the
  QEMU flash env (`watchdog_enabled=false`) and set `debug=1` for the direct
  root shell; the image itself is unchanged.
- `t23.dtsi` still uses the T31 pinctrl fallback. Milestone 2 should add the
  real T23 pin groups/chip info, switch to T23 pinctrl compatibles, and verify
  GPIOs, I2C0, SFC, MMC0/SDIO and timers/OST on the T23 machine.

## ISP milestone update (2026-12-15)

Roadmap: `docs/dev/t23-k7-isp-roadmap.md`.

- `package/open-tx-isp`: enabled T23 + 7.3.11 (`Config.in`), T23 builds
  only `driver/t23` (`open-tx-isp.mk`), and two new patches:
  - `0056-t23-kernel-7x-compat.patch` — kernel 7.x compat shim,
    proc_ops translation, symbol/source fixes.
  - `0057-t23-clocks-irqs-ispmem.patch` — T23 CGU clock aliases, vendor
    IRQ -> mainline mapping, ispmem parser, clock-parent fix, modern
    `struct resource` conversion.
- `tx-isp-t23.ko` builds and loads in QEMU T23; `/proc/jz/isp/*` and
  `/proc/jz/sensor` appear, no oops/IRQ warnings. Next is M3.3 (T23
  V4L2 sensor bridge) and M4 (SC1A4T driver + DT/IQ/AE LUT).

## ISP milestone update 2 (2026-12-15)

- `0058-t23-v4l2-sensor-bridge.patch`: mainline V4L2 sensor bridge for
  T23 (ABI offsets, attach/detach in core, T23 ops signatures, sinfo
  publish, SC1A4T 191-entry Q16 log2 gain table) behind
  `CONFIG_TX_ISP_T23_V4L2`.
- `0171-media-i2c-add-sc1a4t.patch`: mainline SC1A4T driver (1280x720,
  1-lane MIPI 360 MHz link, 0xda4d chip ID, exposure/gain/flip/HTS/VTS
  controls, vendor register table).
- `configs/sensors/t23/sc1a4t.dtsi`, `t23` added to the `SENSOR_DTSI_FILE`
  gate in `thingino.mk`, `sc1a4t` in `OPEN_TX_ISP_MAINLINE_SENSORS`,
  and `CONFIG_REGULATOR`/`CONFIG_REGULATOR_FIXED_VOLTAGE` enabled in the
  open-tx-isp fixups (fixed sensor regulators create fw_devlink
  suppliers and otherwise block probe).
- Camera defconfig sets `KERNEL_PARTITION_SIZE_KB=2560` for the k7
  kernel + media build (data partition becomes 1024 KB, no overflow).
- Validated in QEMU: SC1A4T probes to the lane check (fixed to allow the
  SC1A4T 1-lane port), bridge loads and `/proc/jz/isp/{vin,isp-m0,isp-w02}`
  appear; no hardware sensor is present in QEMU, so chip-ID/MIPI/AE
  validation moves to M6 on the real board.

## ISP milestone update 3 (2026-12-15)

- M4 IQ selection works automatically: `open-tx-isp` installs
  `sensor-iq/t23/sc1a4t.bin` as `/usr/share/sensor/sc1a4t-t23.bin`.
- Added the Jooan A2R SC1A4T reset (PA16) and powerdown (PA18) GPIOs to
  the camera DTSI with `GPIO_ACTIVE_LOW`, matching the vendor T23 sensor
  defaults. The mainline power sequence asserts powerdown, pulses reset,
  then releases powerdown before reading the chip ID.
- Rebuilt image with the 1-lane check fix. In QEMU the SC1A4T probe now
  passes the lane check and blocks in the I2C ID read (QEMU's T23 I2C
  controller has no sensor to NAK); this is expected without hardware.

## ISP milestone update 4 (2026-12-17)

- Hardware validation on Jooan A2R T23N + SC1A4T + ATBM6012BX passes:
  SC1A4T chip ID 0xda4d, 1280x720@15 ISP streaming and AE active.
- T23 V4L2 bridge is wired into `IMP_ISP_AddSensor`; sinfo exposes the
  sensor name without an `i2c_driver`, reports the real I2C address and
  adapter, and the bridge takes the media-bus code from the sensor format.
- ATBM6012BX firmware name is now a basename (`atbm6012bx_fw.bin`), so
  `wlan0` associates and obtains DHCP on kernel 7.3.11.
- T23 VPU/Helix support: `thingino-soc-vpu` builds the Helix backend with
  `VPU_HELIX_ID` and the T23 88-byte `channel_node` ioctl ABI; open
  `t31_ipu` provides `/dev/ipu` with the ahb1 gate optional.
- Verified on hardware: JPEG snapshot HTTP 200 1280x720 and H.264 RTSP
  1280x720 decode.

## Reference material

- Ciao worktree (3.10.14): `/home/paul/thingino/firmware/feature-k7-ciao`
  (branch `ciao`); profile sources:
  `configs/cameras/jooan_a2r_t23n_sc1a4t_atbm6012bx/` (same files as k7's
  `cameras-notported`, plus `KERNEL_VERSION_3=y`).
- Ciao build tree:
  `/home/paul/output/ciao/jooan_a2r_t23n_sc1a4t_atbm6012bx-3.10.14-uclibc-192.168.88.33/`
  - vendor kernel: `build/linux-3.10.14/arch/mips/xburst/soc-t23/` (clocks,
    timers, GPIO/pinctrl, board configs under `chip-t23/isvp/`)
  - vendor sensor: `build/ingenic-sdk-*/common/sensor/t23/sc1a4t.c` (init
    regs, gain LUT, MIPI geometry, timing)
  - vendor IQ: `build/ingenic-sdk-*/sensor-iq/t23/sc1a4t.bin` (also
    `sc1a4t-jooan_a6m.bin`)
- open-tx-isp source: `.../build/open-tx-isp-*/driver/t23/` (in any 7.3.11
  build tree; e.g. the s37i 7.3.11 output) and `sensor-src/` layout.
- Skills/docs worth reading first: `open-sensor-drivers`, `sensor-timing`,
  `docs/dev/sensor-timing-porting-guide.md`,
  `docs/dev/t31-mainline-sensor-drivers.md`,
  `docs/media/open-isp-stack.md`, `docs/dev/worktrees.md`.

## Suggested milestones

0. **Recon** [done] — verify the T23 machine/DTB even builds on 7.3.11; compare
   the vendor `soc-t23/common/clk` register layout with `t31-cgu.c` to decide
   whether T23 is a T31 derivative with different dividers/gates or a new CGU.
   Collect the clock tree, reset/gate bits, PLL rates and pin mux from the
   vendor sources.
1. **T23 clock** [done] — `drivers/clk/ingenic/t23-cgu.c` + binding header,
   Kconfig/Makefile entry; bring up UART/OST/SFC early; real `t23.dtsi`
   peripherals (replace the `#include "t31.dtsi"` placeholder). Checkpoint:
   kernel boots to a shell on the real board or QEMU with the T23 machine.
2. **T23 pinctrl + timers** — pin groups in `pinctrl-ingenic.c`, timer/OST
   setup; verify GPIOs, I2C0, SFC, MMC0/SDIO.
3. **open-tx-isp T23 on 7.x** — enable `t23 && KERNEL_VERSION_7` in
   `open-tx-isp/Config.in`, add the 7.x compat/next-delta patch(es) for
   `driver/t23`, wire `open-tx-isp.mk` module subdirs and sensor path;
   verify the T23 ISP initialises and produces frames.
4. **SC1A4T mainline driver** — new `drivers/media/i2c/sc1a4t.c` patch,
   `configs/sensors/t23/sc1a4t.dtsi`, add `t23` to the `SENSOR_DTSI_FILE`
   gate in `thingino.mk`, AE gain model in the V4L2 bridge (vendor formula /
   `sensor_again_lut`), MIPI/link/RAW10 model if needed, IQ bin selection
   (`sc1a4t-t23.bin`), check `BR2_SENSOR_1_IQ_FILE` usage as with
   `vanhua_s37i`.
5. **Board profile** — move the profile to `configs/cameras/`, wire MMC0 SD,
   PWM/motors, audio GPIO 63, buttons/LEDs/IR-cut, WiFi (ATBM6012BX), sort
   defconfig. Check the DT pin conflicts (IR-cut 50/49 vs the reference T31
   tree's i2c1 on PB25/26 as seen on the Vanhua boards).
6. **Validation** — clean build, QEMU boot, then hardware on 192.168.88.33
   (WiFi). Validate sensor probe, color/AE stability, RTSP, SD, motors,
   audio, IR day/night. Then commit the stack and move the profile.

## Build / test commands (from the worktree)

```bash
export BR2_DL_DIR=/home/paul/output/.cache/thingino/dl
export THINGINO_USER_DIR=/home/paul/.thingino/user
cd /home/paul/thingino/firmware/feature-k7-feature-t23-k7

# resolve
GROUP=notported CAMERA=jooan_a2r_t23n_sc1a4t_atbm6012bx IP=192.168.88.33 make show-vars
# build
GROUP=notported CAMERA=jooan_a2r_t23n_sc1a4t_atbm6012bx IP=192.168.88.33 make
# kernel-only rebuild after patch changes
make br-linux-dirclean br-linux-headers-dirclean && make
# QEMU boot check
python3 scripts/qemu-dev up <image> --no-wait --net none --name t23
```

Keep changes surgical and in new numbered patches (`package/all-patches/linux/
7.3.11/0169+`, `package/open-tx-isp/0056+`); do not edit existing patches
unless a kernel-7.3.11 backport requires it. Do not commit or push until the
user asks.
