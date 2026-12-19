# thingino-fastboot

Fast boot for battery cameras: the first JPEG with OSD (timps
`/snapshot.jpg`) 1.4 s after power-on on the ABUS PPIC90520 (T30N),
against 10.4 s with the plain profile (Linux starts at 0.55 s).

## How it boots

1. Boot ROM, TPL, SPL of gtxaspec/u-boot (ingenic-t-series; the ABUS
   board defconfig `isvp_t30n_abus_zrt320`). The SPL reads the Zeratul
   tag at 0x40000, loads the LZO kernel and the lzop ramdisk from the
   "fast" partition (quad SPI at 64.3 MHz, write-back cache, kernel data
   CRC, lzop checksums of the ramdisk, a failed read is retried on one
   data line) and jumps to Linux with a cached KSEG0 (falcon mode, no
   U-Boot proper, which sits at 0x24000 of the boot partition).
2. `/init` of the ramdisk is `fastinit`: it mounts the squashfs root and
   runs the fast path only when both come from the same build (BUILD_ID;
   an upgrade cut halfway boots the normal way). The fast path loads the
   modules of `/etc/modules.d/{20-isp,30-sensor}` (audio in the
   background; the .ko files are dropped from the RAM after loading),
   restores the config snapshot, starts `timpsd` and waits for its first
   localhost JPEG (at most 2 s). Then Thingino's `/init` runs on the root.
3. The normal boot adopts the running timpsd (`S95timps`). `S00fastroot`
   gives it the real system: its `/run` files (token) are copied into the
   real `/run`, and the real `/run`, `/tmp`, `/var`, `/mnt`, `/opt`, `/usr`,
   `/bin`, `/sbin`, `/lib` and `/etc` are bound over the ramdisk's (hook
   scripts such as daynight, SD recordings, config writes). `S96fastcfg`
   refreshes the snapshot; when the streamer's part of it was out of date
   (first boot, power cut before a save) it restarts the streamer with the
   real config.

## Flash layout (16 MB)

| Partition | Size | Content |
|---|---|---|
| boot | 320K | TPL + SPL + U-Boot, Zeratul tag at 0x40000 |
| env | 64K | U-Boot env (fallback boot path) |
| backup | 64K | config backup |
| kernel | 2048K | LZO uImage |
| rootfs | 4096K | squashfs (fixed size) |
| fast | 2048K | lzop initramfs; last 64K: fastcfg snapshot |
| data | rest | jffs2 overlay |

rootfs stays mtdblock4 and data is found by name. Sizes:
`BR2_PACKAGE_THINGINO_FASTBOOT_{KERNEL,ROOTFS,FAST}_KB`.

## Config snapshot (`fastcfg`)

The overlay is not mounted when timpsd starts. `fastcfg save` writes
`/etc/timps.conf` (without comment lines) and the TLS pair to the last 64K of
"fast" when they changed; `fastcfg show` lists the stored files. It runs at
boot (`S96fastcfg`) and before the XR871 standby (`xr871-bridge`). Without a
valid snapshot fastinit uses the copies built into the ramdisk.

Other packages add files to the snapshot with
`/usr/share/thingino-fastboot/snapshot.d/<package>.list` (one absolute path
per line; missing files, and files that do not fit after the streamer's, are
skipped). Only a change of the streamer's own files (timps.conf, the TLS
pair, /etc/hostname) restarts the fast streamer (`S96fastcfg`, fastcfg exit
3); a change of only such package files is saved without a restart (exit 4).

## Programs after the first JPEG

Other packages put programs into the ramdisk with
`/usr/share/thingino-fastboot/fast.d/<package>.list`:

| Line | Effect |
|---|---|
| `elf PATH` | the program and the libraries it needs |
| `file PATH` | a file (skipped when the target has none) |
| `run PATH [ARGS]` | like `elf`; fastinit starts it right after the first JPEG |
| `early PATH [ARGS]` | like `elf`; fastinit starts it right after the streamer (light helpers the picture needs, e.g. xr871d sets the clock for the OSD) |

`run` programs start detached and must stay in the foreground: when the ramdisk
and the root file system come from different builds, fastinit stops them
together with the streamer. `/run/fastboot` tells them that the initramfs
`/run` is usable already. `S00fastroot` later binds the real `/etc`, `/usr`,
`/overlay`, ... and, last, `/run` into the initramfs they keep as their root.

Users: `xr871-bridge` (xr871d early: the XR871 hands over the clock before
the first picture; xr871net after it, ~1.5 s after power-on instead of ~4 s) and `wake-notify` (the network on every wake, an MQTT event and the
first JPEG after a PIR or key wake, and `webhold`, which holds the first web
connections until uhttpd listens).

## Boot time options

Everything below keeps the vendor timing unless a camera profile sets it.

| Setting | Where | Effect |
|---|---|---|
| `BR2_PACKAGE_THINGINO_FASTBOOT_I2C0_KHZ` | defconfig | Sensor I2C bus clock (e.g. 400). |
| `reset_ms=`, `init_delay_ms=` | `BR2_SENSOR_1_PARAMS` | T30 IMX307: reset pulse and init table waits (vendor 50 ms / 24 ms). |
| `csi_reset_us=` | `BR2_ISP_PARAMS` | T30 ISP: the five MIPI PHY/CSI2 reset waits (vendor 10 ms each). |
| `BR2_PACKAGE_TIMPS_ENV` | defconfig | Environment for timpsd (e.g. OpenIMP tunables); fastinit sets it for the early timpsd only, S95timps on a normal start. |
| `OPENIMP_HELIX_JPEG_ONE_JOB=2`, `OPENIMP_HELIX_JPEG_BS_KB=2400` | `BR2_PACKAGE_TIMPS_ENV` | T30 (0x258000 parts): the first JPEG as one VPU job, ~13 ms instead of ~150 ms; +1376 KiB rmem (ABUS: `BR2_THINGINO_RMEM_MB=29`). See OpenIMP docs/HELIX_JPEG.md. |
| `BR2_PACKAGE_THINGINO_FASTBOOT_DEBUG` | defconfig | fastinit timing marks on ttyS0, streamer output in the kernel log. |

The ABUS PPIC90520 profile uses all of them except the debug build: first
JPEG with OSD 546 ms after fastinit starts (about 1.28 s after T30 power-on).

## Upgrades

- Moving a camera to this layout needs one full image write (sysupgrade full
  image or a programmer); back up the overlay first (`sysupgrade -B`).
- `sysupgrade -r` writes rootfs and the "fast" ramdisk together (the ramdisk
  carries copies of timpsd and its libraries) and keeps the snapshot block.
- `sysupgrade -p` (upgrade partition) is not supported with this layout.
