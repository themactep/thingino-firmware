# thingino-fastboot

Fast boot for battery cameras: the first JPEG with OSD (timps
`/snapshot.jpg`) 1.4 s after power-on on the ABUS PPIC90520 (T30N),
against 10.4 s with the plain profile (Linux starts at 0.55 s).

## How it boots

1. Boot ROM, TPL, SPL of gtxaspec/u-boot (T30: the `t30-zrt-v2` series of Lu-Fi/u-boot). The SPL
   reads the Zeratul tag at 0x40000, loads the LZO kernel and the lzop
   ramdisk from the "fast" partition (quad SPI, write-back cache, kernel
   data CRC, optional lzop checksums of the ramdisk, fallback to one data
   line and to the vendor flash clock) and jumps to Linux with a cached
   KSEG0 (falcon mode, no U-Boot proper).
2. `/init` of the ramdisk is `fastinit`: it mounts the squashfs root and
   runs the fast path only when both come from the same build (BUILD_ID;
   an upgrade cut halfway boots the normal way). The fast path loads the
   modules of `/etc/modules.d/{20-isp,30-sensor}` (audio in the
   background; the .ko files are dropped from the RAM after loading),
   restores the config snapshot, starts `timpsd` and waits for its first
   localhost JPEG (at most 2 s). Then Thingino's `/init` runs on the root.
3. The normal boot adopts the running timpsd (`S95timps`). `S96fastcfg`
   gives it the real system: its `/run` files (token) are copied into the
   real `/run`, and the real `/run`, `/tmp`, `/var`, `/mnt`, `/opt`, `/usr`,
   `/bin`, `/sbin`, `/lib` and `/etc` are bound over the ramdisk's (hook
   scripts such as daynight, SD recordings, config writes). It refreshes
   the snapshot; when the snapshot was out of date (first boot, power cut
   before a save) it restarts the streamer with the real config.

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

## Boot time options

Everything below keeps the vendor timing unless a camera profile sets it.

| Setting | Where | Effect |
|---|---|---|
| `BR2_PACKAGE_THINGINO_FASTBOOT_I2C0_KHZ` | defconfig | Sensor I2C bus clock (e.g. 400). |
| `reset_ms=`, `init_delay_ms=` | `BR2_SENSOR_1_PARAMS` | T30 IMX307: reset pulse and init table waits (vendor 50 ms / 24 ms). |
| `BR2_PACKAGE_THINGINO_FASTBOOT_DEBUG` | defconfig | fastinit timing marks on ttyS0, streamer output in the kernel log. |

The ABUS PPIC90520 profile uses all of them except the debug build.

## Suspend-to-RAM (experimental)

`BR2_PACKAGE_THINGINO_FASTBOOT_SUSPEND` builds the kernel with
`CONFIG_SUSPEND` and the T30 sleep code (`pm.c`, never enabled by the
vendor), the `t30wake` module (wake GPIO from
`BR2_PACKAGE_THINGINO_FASTBOOT_WAKE_GPIO`, armed only around a suspend) and
`t30suspend` (`-s` stops and restarts the streamer around it).

It is meant for measuring first: whether the T30 suspends and resumes
reliably (RAM contents intact over many cycles), the current in suspend,
and the time from the wake edge to a picture. Not done yet: the streamer
does not stop the ISP across a suspend by itself, and the companion MCU
firmware must keep the T30 powered and pulse the wake line instead of
switching the power. Off in every profile.

## Upgrades

- Moving a camera to this layout needs one full image write (sysupgrade full
  image or a programmer); back up the overlay first (`sysupgrade -B`).
- `sysupgrade -r` writes rootfs and the "fast" ramdisk together (the ramdisk
  carries copies of timpsd and its libraries) and keeps the snapshot block.
- `sysupgrade -p` (upgrade partition) is not supported with this layout.
