# T23 kernel-7 ISP roadmap

Companion to `docs/dev/t23-k7-kickoff.md`. Milestones 0 and 1 (T23 CGU
and real `t23.dtsi`) are complete on `feature/kernel-7`.

## Status summary

| Stage | State |
|-------|-------|
| M0 Recon | done |
| M1 T23 CGU + real `t23.dtsi` | done |
| M2 T23 pinctrl + timers + GPIO/SD | pending |
| M3 open-tx-isp T23 on Linux 7.3.11 | in progress (M3.1/M3.2 done) |
| M4 SC1A4T mainline sensor driver | pending |
| M5 Board profile + WiFi/audio/motors | pending |
| M6 Hardware validation | pending |

## M2 - T23 pinctrl, timers, storage

- Add T23 chip info, pin groups and function tables to
  `drivers/pinctrl/pinctrl-ingenic.c`; switch `t23.dtsi` compatibles from the
  T31 fallback to `ingenic,t23-pinctrl` / `ingenic,t23-gpio`.
- Verify TCU/OST timer setup and watchdog; verify GPIOs, I2C0/1/2, SFC,
  MMC0/SDIO on the T23.
- Keep this independent of M3, but needed before sensor/board hardware tests.

## M3 - open-tx-isp T23 on Linux 7.3.11

Order of work:

- [x] **M3.1 Build path and 7.x compile**
  - Enable `t23 && KERNEL_VERSION_7` in `package/open-tx-isp/Config.in`.
  - In `package/open-tx-isp/open-tx-isp.mk`, build only `driver/t23` on
    7.3.11 (no `sensor-src/t23`); add a `CONFIG_TX_ISP_T23_V4L2` switch.
  - Add a T23 kernel-7 compatibility layer (`tx_isp_t23_kernel_compat.h`
    / `tx_isp_t23_compat.c`, modelled on T41's compat files) covering:
    `__ioremap`, `ioremap_nocache`, `__pgprot`/old `remap_pfn_range`,
    `get_fs`/`set_fs`/`KERNEL_DS`, `vfs_read`/`vfs_write`,
    `proc_create_data` with `proc_ops`, `i2c_new_device`, `timeval`/
    `do_gettimeofday`/`getrawmonotonic`, `strlcpy`, `dma_cache_sync`,
    `dma_sync_single_for_device` and platform-driver callback signatures.
  - Compile `driver/t23` as `tx-isp-t23.ko` against the T23 7.3.11 kernel
    tree.
  - Done: `0056-t23-kernel-7x-compat.patch` (compat shim, proc_ops
    translation, copy_from_user size-check bypass, source-level API fixes).

- [x] **M3.2 Clocks, IRQs and reserved memory**
  - Alias vendor clock names to our T23 CGU: `cgu_isp` -> `isp`,
    `cgu_vpu` -> `vpu`, `sclka` -> `sclk_a` (plus existing `csi`,
    `ivdc`, `ahb0`, `mpll`). Verify `clk_enable`/prepare and parent/rate
    programming (no VPLL on T23).
  - Map vendor T23 IRQs to mainline hwirqs: ISP `37 -> 29`,
    VIC `38 -> 30`, IVDC `46 -> 38` before `request_threaded_irq()`.
  - Verify MMIO resources: core `0x13300000`, VIC `0x133e0000`, IVDC
    `0x13200000`, MIPI PHY `0x10022000`, MIPI CSI `0x10023000`.
  - Wire the private ispmem region (`get_isp_priv_mem` has no mainline
    provider yet) and confirm `rmem=` bootarg handling for frame buffers
    (`/dev/rmem` already exists in the 7.3.11 tree).
  - Done: `0057-t23-clocks-irqs-ispmem.patch` (clock aliases, IRQ
    mapping, ispmem/ispmem= parser, clock-parent rewrite, modern
    `struct resource` conversion, IRQ flag cleanup). `tx-isp-t23.ko`
    loads in QEMU and creates `/proc/jz/isp/{vin,isp-m0,isp-w02}` and
    `/proc/jz/sensor` without oops or IRQ warnings; no sensor attached
    yet, so no stream and `/dev/isp-fs` not active.

- [x] **M3.3 Mainline V4L2 sensor bridge for T23**
  - Add `driver/t23/tx_isp_t23_v4l2_sensor.c` (modelled on T41/T31):
    find the probed V4L2 subdev on the I2C adapter and implement T23's
    vendor sensor ABI offsets (`client` 0xd4, `attr` 0x270, width 0x23c,
    height 0x240, fps 0x27c, adapter 0x190, chip-id attr+4) and sensor
    controls/pad ops on top of it, publishing through T23 sinfo hooks.
  - Build it behind `CONFIG_TX_ISP_T23_V4L2`.
  - Done: `0058-t23-v4l2-sensor-bridge.patch` (T23 ABI offsets,
    attach/detach hooks in core, SC1A4T Q16 log2 gain table, T23
    init/s_stream/ioctl signatures, sinfo publish). Bridge compiles and
    runs in QEMU; `/proc/jz/isp/{vin,isp-m0,isp-w02}` appear.

- [ ] **M3.4 Module load and probe smoke test**
  - Load `tx_isp_t23.ko` on QEMU T23 (expect probe/init logs; QEMU does
    not emulate ISP DMA/MIPI) and on the real board once M2/M5 allow.
  - Confirm `/proc/jz/isp` and `/dev/isp-fs` appear and `/dev/rmem`
    allocates; no wrong-IRQ/oops.
  - Exit criteria: T23 ISP initialises and produces frames with the
    SC1A4T path from M4.

## M4 - SC1A4T mainline driver

- [x] Add `drivers/media/i2c/sc1a4t.c` patch (`0171-media-i2c-add-sc1a4t.patch`:
  register init, 1280x720@15 1-lane MIPI/RAW10, exposure/gain/flip/HTS/VTS
  controls, chip ID 0xda4d after reset/powerdown release).
- [x] Add `configs/sensors/t23/sc1a4t.dtsi` and add `t23` to the
  `SENSOR_DTSI_FILE` gate in `thingino.mk`.
- [x] Add the SC1A4T AE gain LUT to the T23 V4L2 bridge (191 entries,
  max gain 391733).
- [x] Wire IQ bin selection (`sc1a4t-t23.bin`) and `BR2_SENSOR_1_IQ_FILE`.
  Confirmed `open-tx-isp` installs `sc1a4t-t23.bin` from
  `sensor-iq/t23/sc1a4t.bin` into `/usr/share/sensor/`.
- [x] Validate sensor probe, chip-id, MIPI link and AE stability on hardware.
  Verified on Jooan A2R T23N: chip ID 0xda4d, 1280x720@15, AE active.

Notes from build: enabled `CONFIG_REGULATOR`/`CONFIG_REGULATOR_FIXED_VOLTAGE`
via open-tx-isp fixups (sensor DT fixed regulators were creating fw_devlink
suppliers and blocking probe); `KERNEL_PARTITION_SIZE_KB=2560` in the camera
defconfig fits the k7 kernel+media build (data partition 1024 KB).

## M5 - Board profile

- Move `jooan_a2r_t23n_sc1a4t_atbm6012bx` from `cameras-notported/` to
  `cameras/` with the required k7 fragments.
- Wire MMC0 SD, PWM/motors, audio GPIO 63, buttons/LEDs/IR-cut and WiFi
  (ATBM6012BX); check pin conflicts and sort the defconfig.
- Switch the streamer to the one supported by the OpenIMP T23 build.

## M6 - Validation and handoff

- Clean build with the default camera profile (ISP/TIMPS enabled).
- QEMU boot sanity check, then hardware on `192.168.88.33`: sensor probe,
  color/AE stability, RTSP, SD, motors, audio, IR day/night.
- Update this roadmap and the kickoff handoff; commit in milestone-sized
  chunks with Signed-off-by.
