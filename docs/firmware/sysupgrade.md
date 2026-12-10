# Sysupgrade & Flash-OTA

Thingino has two camera-side upgrade utilities:

| Script | Used for | Uploaded by |
|---|---|---|
| `flash-ota` | boot, kernel, rootfs partial upgrades | `fw_ota.sh` (host-driven Makefile targets) |
| `sysupgrade` | full firmware upgrades, on-camera GitHub downloads | `fw_ota.sh` (full mode) or user-invoked on camera |

## Partition Layout

All SFC (SPI NOR) builds share a fixed early-partition layout:

```
mtdparts=...:192k(boot),64k(env),64k(backup),1600k(kernel),*k(rootfs),*k(data),*@0(all)

mtd0   boot       192KB   fixed   U-Boot SPL + image
mtd1   env         64KB   fixed   U-Boot environment
mtd2   backup      64KB   fixed   config backup (raw, cfg-backup)
mtd3   kernel    1600KB   fixed   uImage
mtd4   rootfs     varies  dynamic squashfs
mtd5   data       varies  dynamic JFFS2 overlay
mtd6   all        varies  virtual — full chip
```

Kernel is fixed at 1600KB (the largest kernel across all cameras), so rootfs always starts at the same offset — enabling partial upgrades.

## flash-ota (partial upgrades)

`flash-ota` is a minimal, single-purpose script uploaded to the camera by
`fw_ota.sh` for boot, kernel, and rootfs OTA. It receives **pre-assembled,
partition-sized files** — no extraction, no magic detection, no GitHub
downloads.

```
flash-ota boot   /tmp/boot.bin /tmp/env.bin
flash-ota kernel /tmp/kernel.bin
flash-ota rootfs /tmp/rootfs.bin /tmp/data.bin
```

For rootfs mode, `flash-ota`:
1. Resolves MTD device names from `/proc/mtd` while rootfs is still rw.
2. Clones busybox to `/tmp/flash-ota.d/` so it survives the rootfs erase.
3. Remounts `/` read-only so the kernel allows writes to the MTD device.
4. Flashes using `flashcp -A` (auto-erase) when available, falling back to
   `flash_eraseall` + `flashcp`.
5. Reboots.

Boot and kernel modes skip the busybox-clone / remount step since they do not
touch the rootfs partition.

Boot mode checks that the padded boot image size matches the device's boot
partition before writing anything. A mismatch means env would land at the
wrong offset, so it refuses; changing the boot partition size requires a full
upgrade.

## sysupgrade (full upgrades)

The `sysupgrade` utility handles full firmware upgrades and on-camera GitHub
downloads. It validates image magic, supports config backup, and uses a
two-stage detached flash process with watchdog takeover.

```
sysupgrade -f              full upgrade from GitHub (flash entire image)
sysupgrade -b              bootloader only from GitHub
sysupgrade -k              kernel only from GitHub
sysupgrade -r              rootfs + data from GitHub
sysupgrade -B | --backup   create config backup before any flash
sysupgrade -d DATE         request a specific GitHub release date
sysupgrade -t BRANCH       full upgrade from another branch's release series

sysupgrade <file>          auto-detect magic and flash accordingly
sysupgrade <URL>           download from URL, then auto-detect
```

GitHub downloads follow the release series of the branch the running image
was built from: `master` firmware resolves the newest `master-YYYY-MM-DD`
prerelease, while `ciao` resolves through `/releases/latest` to the
`firmware-YYYY-MM-DD` series. `-d DATE` selects `master-DATE` or
`firmware-DATE` accordingly. Other branches resolve `<branch>-YYYY-MM-DD`.

Use `-t BRANCH` with a full upgrade to switch branches, for example
`sysupgrade -f -t master` on a `ciao` device. The target branch's release
series is used for the image; the upgrade scripts still self-update from the
running branch. Partial upgrades reject `-t` because mixing partitions from
two branches is not supported.

## Make Targets (OTA)

From the build host, use `make` targets to build and flash over the network.
All targets require `IP=<camera-ip>`.

```sh
make ota                  # full firmware upgrade (same as ota-full)
make ota-full             # full firmware (uses sysupgrade)
make ota-kernel           # kernel only (uses flash-ota)
make ota-uboot            # bootloader + env (uses flash-ota)
make ota-rootfs           # rootfs + data (uses flash-ota)
make ota-upgrade          # rootfs + data + config backup (uses flash-ota)
```

Shared environment variables:

| Variable | Effect |
|---|---|
| `IP=<addr>` | Camera IP address (required) |
| `CAMERA=<name>` | Camera config name (auto-detected from device if omitted) |
| `FORCE=1` | Skip IMAGE_ID mismatch check |
| `BACKUP=1` | Create config backup before flash (built-in for `ota-upgrade`) |

Examples:
```sh
IP=192.168.88.127 make ota-upgrade
IP=192.168.88.127 make ota-kernel FORCE=1
```

### How host-driven OTA works

1. `fw_ota.sh` pads partition files to exact MTD sizes on the host (boot to
   the build's boot partition size, env to 64KB, rootfs to 64KB-aligned, data
   as-is).
2. Uploads `flash-ota.sh` and the partition files to `/tmp/` on the camera.
3. Invokes `flash-ota.sh <mode> <file> [file2]` which flashes each partition
   directly to its MTD device and reboots.
4. `fw_ota.sh` closes the SSH mux and exits — the camera reboots independently.

For full firmware (`ota-full` / `ota`): the legacy `sysupgrade` script is
uploaded instead, along with the complete `thingino-*.bin` image. `sysupgrade`
handles extraction and two-stage detached flashing.

## Magic Validation (sysupgrade)

`sysupgrade` validates image magic bytes before flashing. Wrong image → wrong
partition is always rejected.

| Flag | Accepted input magic | Action |
|---|---|---|
| `-b` | `06050403` (U-Boot) | extract bootloader → mtd0 |
| `-k` | `06050403` (U-Boot) | extract kernel from full image → mtd3 |
| `-k` | `27051956` (uImage) | flash standalone kernel → mtd3 |
| `-r` | `06050403` (U-Boot) | extract rootfs+data from full image → mtd4+mtd5 |
| `-r` | `68737173` (squashfs) | flash pre-trimmed or standalone rootfs → mtd4+mtd5 |
| (auto) | `06050403` | full upgrade → each partition individually |
| (auto) | `27051956` | kernel → mtd3 |
| (auto) | `68737173` | rootfs → mtd4 |

Anything else → aborts with an error.

> **Note**: `flash-ota` does not validate magic — it receives files already
> known to be correct (padded to partition size by `fw_ota.sh` on the host).
> Validation is done at build time when the partition files are produced.

## Cameras on their vendor's U-Boot

Some cameras keep the U-Boot they shipped with: it loads the kernel and the
rootfs from fixed partitions, and its boot partition holds data of the board's
own (the MAC, on some). Their profiles set
`BR2_PACKAGE_THINGINO_SYSUPGRADE_OEM_UBOOT=y`, which installs
`/usr/share/sysupgrade/oem-uboot`. With that file present:

| Input | Action |
|---|---|
| `-k <uImage or URL>`, or a uImage file or URL | written whole to the `kernel` partition |
| `-r <squashfs or URL>`, or a squashfs file or URL | written whole to the `rootfs` partition |
| `-f`, `-b`, a file that starts with a bootloader, `-k` or `-r` with no file | refused, before anything is fetched or written |

- Partitions are found by name in `/proc/mtd`; the boot partition and the
  `data` partition (the overlay) are never written.
- The script does not update itself from GitHub.
- Stage 2 writes the partition. Its reboot stops the watchdog feeder, arms the
  watchdog and does not feed it, so the chip resets even if `reboot -f` does
  not.
- The web UI's upgrade page hides the GitHub update and takes an uploaded
  kernel or rootfs.
- On the SigmaStar cameras, `thingino-update` writes a kernel and a rootfs
  together, before one reboot, from the vendor's upgrade image (ANJOY888, or
  the N803-HS5X's ABUF): an update from the image the vendor's web uploader
  takes, and the revert to the vendor's firmware, whose kernel and rootfs
  must change together. `thingino-update -h` has its options.

## Config Backup (`--backup` / `-B`)

Stores selected config files to the raw 64KB backup partition (mtd2) before flashing.

`sysupgrade` calls `cfg-backup write` before flashing (and `fw_ota.sh` does the same for
`ota-upgrade`). On rootfs/kernel-only upgrades the backup partition is untouched, so the
snapshot survives the flash. On full upgrades (`-f` / `-B`) the image is written
linearly, so bytes land at the offsets baked into the image. The backup slot can move
when the bootloader partition changes size between releases, so `sysupgrade` copies the
snapshot to tmpfs, flashes the image untouched, then writes the snapshot back at the
offset found in the image (the blank 64KB block before the kernel). The downloaded image
stays byte-identical to the release artifact. The `S37cfg-autorestore`
boot script puts the files back into the fresh system automatically: on the first boot
after any upgrade that wiped the overlay (rootfs+data and full-chip flashes), it runs
`cfg-backup restore`, removes itself from the overlay, and reboots once more for a clean
boot with the restored files. A fresh copy ships with every flashed image. Upgrades that
keep the overlay (kernel, bootloader) never run it, and fresh installs with no valid
backup have it remove itself quietly on the first boot.

```sh
# Manually (on the camera):
cfg-backup write                     # backs up everything in /etc/cfg-backup.list
cfg-backup write /etc/myextra.conf   # backs up list file + custom paths
cfg-backup restore                   # restores after upgrade
```

Default manifest (`/etc/cfg-backup.list`):
```
/etc/passwd /etc/shadow               # user accounts
/etc/wpa_supplicant.conf              # WiFi
/etc/TZ /etc/timezone                 # timezone
/etc/tz.user.json                     # user timezone overrides
/etc/timezone.source /etc/ntp.source  # timezone/NTP source of truth
/etc/default/ntp.conf                 # user NTP servers
/etc/dropbear                         # SSH host keys
/root/.ssh/authorized_keys            # SSH access
/etc/thingino.user.json              # runtime delta over the image config
/etc/timps.conf /etc/onvif.json       # streamer and ONVIF settings
/etc/raptor.conf                      # raptor streamer settings
/etc/prudynt.user.json                # prudynt settings over the image core
/etc/hostname                         # camera name
```

The list file itself is always included in the backup, so a restore gives you back the exact manifest that was used.

`/etc/thingino.json` is not in the manifest. The image file stays in `/rom`,
only the user delta is backed up, and the delta is applied to the new image
at boot. A legacy backup that still carries the full file is converted to a
delta once on restore.

Format: 64-byte text header (magic `THNG_BCKUP`, size, MD5) followed by a tar archive, gzipped when `gzip` is present. Restore detects both forms by the gzip magic bytes, so backups written before compression still load. Fits in one 64KB erase block.
