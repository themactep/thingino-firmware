# thingino-fastboot

Fast boot for battery cameras: the first JPEG with OSD (timps
`/snapshot.jpg`) about 2.0 s after power-on on the ABUS PPIC90520 (T30N),
against 10.4 s with the plain profile.

## How it boots

1. Boot ROM, TPL, SPL of gtxaspec/u-boot (T30: the `t30-zrt` series). The SPL
   reads the Zeratul tag at 0x40000, loads the LZO kernel and the lzop
   ramdisk from the "fast" partition (quad SPI, write-back cache, data CRC,
   fallback to one data line and to the vendor flash clock) and jumps to
   Linux (falcon mode, no U-Boot proper).
2. `/init` of the ramdisk is `fastinit`: it loads the modules of
   `/etc/modules.d/{20-isp,30-sensor}` (audio in the background), restores
   the config snapshot, starts `timpsd`, waits for its first localhost JPEG
   (at most 2 s), then mounts the squashfs root and runs Thingino's `/init`.
3. The normal boot adopts the running timpsd (`S95timps`), and `S96fastcfg`
   binds the real `/etc` over the ramdisk's `/etc` of that timpsd (its own
   config writes reach the overlay) and refreshes the snapshot.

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

## Upgrades

- Moving a camera to this layout needs one full image write (sysupgrade full
  image or a programmer); back up the overlay first (`sysupgrade -B`).
- `sysupgrade -r` writes rootfs and the "fast" ramdisk together (the ramdisk
  carries copies of timpsd and its libraries) and keeps the snapshot block.
- `sysupgrade -p` (upgrade partition) is not supported with this layout.
