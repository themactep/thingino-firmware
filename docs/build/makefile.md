Makefile Guide
==============

This document provides comprehensive documentation for working with the Thingino firmware build system. The Makefile is the primary interface for building firmware, managing configurations, and interacting with packages.

## Table of Contents

- [Quick Start](#quick-start)
- [Environment Variables](#environment-variables)
- [Main Build Targets](#main-build-targets)
- [Configuration Management](#configuration-management)
- [Package Management](#package-management)
- [Buildroot Integration](#buildroot-integration)
- [Firmware Deployment](#firmware-deployment)
- [Overlay Backup](#overlay-backup)
- [Shared Host Directory](#shared-host-directory)
- [Advanced Usage](#advanced-usage)
- [Troubleshooting](#troubleshooting)

---

## Quick Start

### Basic Build Workflow

```bash
# 1. Select your camera profile (or let make prompt for it)
export CAMERA=t31_gc2053_lite

# 2. Build firmware (default: fast parallel build)
make

# 3. Flash to camera
make ota IP=192.168.1.10
```

To force a generic, non-device-specific build from the command line, clear the
saved IP for the current terminal session:

```bash
IP= make
```

### Common Commands

```bash
make                   # Build firmware (clean + parallel)
make dev               # Serial build for debugging
make fast              # Fast incremental build (no clean)
make clean             # Clean build artifacts
make distclean         # Complete clean (removes OUTPUT_DIR)
```

---

## Environment Variables

### Camera Selection

**`CAMERA`** - Specifies which camera profile to build
- Required for most build operations
- Camera profiles are located in `configs/cameras/` or `configs/cameras-*/`
- Example: `CAMERA=t31_gc2053_lite`
- If omitted, `make` prompts for a camera and reuses that choice in the current terminal session

**`GROUP`** - Camera configuration group
- `github` → `configs/github/`
- (empty) → `configs/cameras/` (default)
- `exp` → `configs/cameras-exp/`
- Custom: `GROUP=exp` → `configs/cameras-exp/`

### Network Configuration

**`IP`** - Camera IP address for OTA updates and per-device build overlays.
- If `IP` is not provided on the command line, interactive camera selection prompts for it
- The last non-empty value is reused in the current terminal session
- Clear it with `IP=` to return to a generic build/output path
```bash
make ota IP=192.168.88.111

# Force a generic build for the current session
IP= make
```

**`TFTP_IP_ADDRESS`** - TFTP server IP (default: `192.168.1.254`)

### Build Paths

**`BR2_DL_DIR`** - Buildroot downloads directory (default: `$(BR2_EXTERNAL)/dl`)
```bash
export BR2_DL_DIR=/path/to/local/downloads
make
```

Point this at fast local storage. Buildroot reads it on every download, so a
network filesystem here makes even cache hits slow.

**`DL_MIRROR_DIR`** - shared source mirror (default: empty)
```bash
export BR2_DL_DIR=/mnt/fastdisk/thingino/dl
export DL_MIRROR_DIR=/path/to/network/downloads
make
```

`DL_MIRROR_DIR` is honored only when it lives on a network filesystem
(NFS, CIFS/SMB, sshfs, 9p, davfs). When it does, `make` adds it to the
generated `.config` as Buildroot's `BR2_PRIMARY_SITE`, so a local cache miss
is copied from the mirror instead of downloaded from upstream.
`BR2_PRIMARY_SITE_ONLY` stays unset, so upstream still serves anything the
mirror lacks.

A local directory is not a mirror: point `BR2_DL_DIR` at it directly instead.
`DL_MIRROR_DIR` on local storage is ignored and reported, never used.

After a successful `make`/`fast`/`dev`/`cleanbuild`, files downloaded during
the build are pushed back to the mirror. The push only covers names not
already recorded for this cache, and neither side ever deletes anything.

- `make dl-pull` - bulk pre-warm: copy the whole mirror into `BR2_DL_DIR`.
  Not needed for normal builds; lazy fill on cache misses is the default.
- `make dl-push` - push local files missing from the mirror.
- `make dl-sync` - `dl-pull` followed by `dl-push`.

The mirror is probed only when the configuration is regenerated, never on every
`make` invocation (an unavailable autofs mount must not stall parsing). If the
mirror was unreachable when `.config` was generated, run `make force-config`
once it is back to pick it up.

**`DL_SYNC`** - set to `0` to disable the automatic push (default: `1`)

**`OUTPUT_DIR`** - Build output directory
- Auto-generated based on `CAMERA` and git branch
- Default pattern: `output/<branch>/<camera>-<kernel>-<libc>`
- If a non-empty session `IP` is active, the directory becomes `output/<branch>/<camera>-<kernel>-<libc>-<ip>`
- Can be overridden manually

**`THINGINO_OUTPUT_ROOT_DIR`** / **`THINGINO_OUTPUT_DIR`** - Namespaced output overrides
- Safe to export in the global shell environment (e.g. `.bashrc`) without
  clashing with other projects that use generic `OUTPUT_DIR` names
- Take precedence over `OUTPUT_ROOT_DIR` / `OUTPUT_DIR`
- `THINGINO_OUTPUT_ROOT_DIR` moves the whole output tree while keeping the
  per-branch/per-camera layout: `<root>/<branch>/<camera>-<kernel>-<libc>`
- `THINGINO_OUTPUT_DIR` forces the exact output directory, bypassing the
  branch/camera subpaths (not recommended globally — all cameras would share
  one directory)
```bash
export THINGINO_OUTPUT_ROOT_DIR=/mnt/fastdisk/thingino-output
make
```

### Advanced Variables

**`WORKFLOW`** - Skip dependency checks (used in CI/CD)

---

## Main Build Targets

### Standard Build Targets

#### `all` (default)
Fast parallel incremental build - the recommended default.
```bash
make all
# or simply
make
```
Equivalent to: `defconfig build_fast pack`

#### `dev`
Serial build for debugging compilation issues. Runs single-threaded to make error messages clearer.
```bash
make dev
```
Equivalent to: `defconfig build pack`

#### `fast`
Fast incremental build without cleaning. Useful for rapid iteration.
```bash
make fast
```
Equivalent to: `defconfig build_fast pack`

#### `cleanbuild`
Complete clean build with parallel compilation. Removes all previous build artifacts first.
```bash
make cleanbuild
```
Equivalent to: `distclean defconfig build_fast pack`

### Build Process Targets

#### `bootstrap`
Install system dependencies required for building.
```bash
make bootstrap
```
Runs `scripts/dep_check.sh` to verify and install build prerequisites.

#### `build`
Serial build (single-threaded) without cleaning.
```bash
make build
```

#### `build_fast`
Parallel build using all available CPU cores.
```bash
make build_fast
```
Uses `make -j$(nproc)` internally.

#### `pack`
Assemble final firmware images from built components.
```bash
make pack
```
Creates:
- `thingino-<camera>.bin` (full image with bootloader)
- `thingino-<camera>-update.bin` (update image without bootloader)

#### `repack`
Remove binary files and reassemble firmware images.
```bash
make repack
```
Forces a full reassembly (removes `uImage`, `rootfs.squashfs`, the data image,
and U-Boot, then rebuilds everything). Overlay and per-package target changes
are already picked up automatically by `make`/`make pack`, so `repack` is only
needed as an escape hatch to force a rebuild when you know the tree is stale
for another reason.

### Cleanup Targets

#### `clean`
Remove target directory and generated images, but preserve compiled packages.
```bash
make clean
```
Removes:
- `$(OUTPUT_DIR)/target/`
- `$(OUTPUT_DIR)/config/`
- `$(OUTPUT_DIR)/extras/`
- Firmware binaries

#### `clean-nfs-debug`
Clean camera-specific NFS debug artifacts (when debug builds are enabled).
```bash
make clean-nfs-debug
```

#### `distclean`
Complete cleanup - removes entire output directory.
```bash
make distclean
```
**Warning**: This deletes all build artifacts. Next build will be from scratch.

#### `clean-config`
Remove only configuration files.
```bash
make clean-config
```

### RAM Builds

Build the entire output tree on a tmpfs (RAM) so the build's writes never
reach the SSD, then copy the finished artifacts back to disk. This is intended
for **cold builds**: a from-scratch build is the most disk-write-intensive
operation, pushing roughly 9 GB of compilation output at the storage device.
Incremental development rebuilds (`make fast`) are cheap on the SSD and should
be done on a real disk instead.

```bash
make ram-setup        # once per boot: raise the tmpfs inode limit
CAMERA=<camera> make ram-build
```

#### `ram-setup`
Remounts the tmpfs backing `RAM_BUILD_DIR` (default `/tmp/thingino-build`)
with `nr_inodes=4m`. A full build creates ~1.1M files and dirs (per-package
dirs alone are ~800k entries), which exceeds the stock `/tmp` limit of
`nr_inodes=1m`. The remount is lost on reboot, so re-run it after each boot or
make it permanent with a `tmp.mount` drop-in.

#### `ram-build`
Redirects `OUTPUT_DIR` to the tmpfs, runs a normal build (`all`), then:

1. copies `images/` and `logs/` back to the disk output dir,
2. copies `.config*`, `buildscope-report.json`, and `uenv.txt` back,
3. removes the tmpfs tree, freeing RAM for the next camera.

The generated `images/<camera>.md` records a `Disk Writes:` line - bytes
written to the physical disk during the build, measured from
`/proc/diskstats` - so the wear savings of a RAM build versus a disk build can
be compared directly.

Every `ram-build` is a cold build because the tmpfs tree is wiped afterward.
ccache (`~/.buildroot-ccache`) and the download cache (`dl/`) stay on disk and
make the recompile cheap.

#### `ram-dev`
Resumable parallel dev build on the same tmpfs.  It runs the same parallel
incremental build (`fast`) but NEVER wipes the tmpfs output tree, so if the
build crashes partway through you can simply re-run it and pick up exactly where
it stopped - Buildroot rebuilds only the packages whose stamp files were left
incomplete by the failed run.

```bash
CAMERA=<camera> make ram-dev       # first (or fresh) run
CAMERA=<camera> make ram-dev       # re-run anytime to resume after a crash
```

The tmpfs inode check is relaxed on resume (a nearly-complete build may have
consumed most of the inode budget, which would otherwise block you from
continuing).  On success the images/logs are copied back to disk but the tmpfs
tree is kept for the next iteration.  To abandon the tree and force a clean
build, wipe it by hand and run again:

```bash
rm -rf /tmp/thingino-build
```

---

## Configuration Management

### Configuration Files

Thingino uses a layered configuration system:

1. **Fragment files** (`configs/fragments/*.fragment`) - Modular config pieces
2. **Module config** - SoC/sensor specific configuration
3. **Camera config** - Camera-specific overrides
4. **Local overrides**:
   - `user/common/local.fragment` - Local Buildroot config additions
   - `user/common/local.uenv.txt` - Local U-Boot environment
   - `user/common/thingino.user.json` - Layered `/etc/thingino.json` additions and overrides
   - `local.mk` - Local Makefile overrides

### Configuration Targets

#### `defconfig`
Configure buildroot with auto-detection of changes.
```bash
make defconfig
```
Only regenerates if configuration files have been modified.

#### `check-config`
Check if configuration needs regeneration without building.
```bash
make check-config
```

#### `force-config`
Force configuration regeneration regardless of timestamps.
```bash
make force-config
```

#### `show-config-deps`
Display configuration input files and dependency tracking information.
```bash
make show-config-deps
```

### Interactive Configuration

#### `menuconfig`
Launch ncurses-based Buildroot configuration menu.
```bash
make menuconfig
```

#### `nconfig`
Alternative ncurses configuration interface.
```bash
make nconfig
```

#### `saveconfig`
Save menuconfig changes back to defconfig file.
```bash
make saveconfig
```

### Editing Configuration Files

#### `edit`
Interactive menu to edit various configuration files.
```bash
make edit
```
Presents a dialog menu with options:
1. Camera Config (defconfig)
2. Module Config
3. System Config
4. Camera U-Boot Environment
5. Local Fragment
6. Local Makefile
7. Local U-Boot Environment

#### Direct Edit Targets

```bash
make edit-defconfig      # Edit camera's defconfig
make edit-config         # Edit system config
make edit-uenv           # Edit U-Boot environment
make edit-localfragment  # Edit local.fragment
make edit-localmk        # Edit local.mk
make edit-localuenv      # Edit local.uenv.txt
```

The system will use the first available editor from: `nano`, `vim`, `vi`, `ed`

---

## Package Management

### Rebuilding Packages

#### `rebuild-<package>`
Clean and rebuild a specific package.
```bash
make rebuild-telegrambot
make rebuild-prudynt-t
make rebuild-linux
```
Equivalent to: `force-config` + `<package>-dirclean` + `<package>` + `<package>-reinstall`

The reinstalled files land in the package's per-package target tree. A
subsequent `make`, `make fast`, or `make pack` detects the change and
automatically regenerates the rootfs image and reassembles the firmware, so no
manual `rm images/rootfs.squashfs` or `make repack` is required:

```bash
make rebuild-prudynt-t
make pack        # or just `make` — repacks because the package tree changed
```

### Buildroot Package Targets (with `br-` prefix)

For backward compatibility, you can use the `br-` prefix to explicitly call buildroot targets:

```bash
make br-telegrambot           # Build telegrambot package
make br-telegrambot-dirclean  # Clean telegrambot build files
make br-linux-menuconfig      # Configure kernel
make br-busybox-menuconfig    # Configure busybox
```

### Direct Buildroot Targets (NEW)

**As of the latest update**, you can now call buildroot targets directly **without the `br-` prefix**:

```bash
make telegrambot              # Build telegrambot package
make telegrambot-dirclean     # Clean telegrambot build files
make linux-menuconfig         # Configure kernel
make busybox-menuconfig       # Configure busybox
make linux-rebuild            # Rebuild kernel
```

#### How It Works

The Makefile includes a catch-all pattern rule that forwards any undefined target to buildroot:

```makefile
%: check-config
	$(BR2_MAKE) $@
```

This means:
- If a target is defined in the Thingino Makefile, it runs locally
- If not found, it's automatically forwarded to buildroot
- The `br-` prefix still works for explicit clarity

#### Common Buildroot Targets

```bash
# Kernel
make linux-menuconfig         # Configure kernel
make linux-rebuild            # Rebuild kernel
make linux-dirclean           # Clean kernel build

# Busybox
make busybox-menuconfig       # Configure busybox
make busybox-rebuild          # Rebuild busybox

# Packages
make <package>                # Build a package
make <package>-rebuild        # Rebuild a package
make <package>-dirclean       # Clean a package
make <package>-reconfigure    # Reconfigure a package
```

---

## Buildroot Integration

### Buildroot Submodule

The buildroot submodule is located at `buildroot/` and is managed automatically.

```bash
# Initialize buildroot submodule
git submodule init
git submodule update

# Or let the Makefile do it
make buildroot/Makefile
```

### Buildroot Commands

The `BR2_MAKE` variable is used internally to call buildroot:

```bash
BR2_MAKE = $(MAKE) -C $(BR2_EXTERNAL)/buildroot \
           BR2_EXTERNAL=$(BR2_EXTERNAL) \
           O=$(OUTPUT_DIR) \
           BR2_DL_DIR=$(BR2_DL_DIR)
```

### Source Downloads

```bash
# Download sources for all packages
make source

# Download buildroot cache bundle
make download-cache
```

### SDK and Toolchain

```bash
# Build SDK (fast parallel)
make sdk

# Build toolchain (serial)
make toolchain
```

---

## Firmware Deployment

### Over-The-Air (OTA) Updates

#### `ota` / `ota-full`
Flash full firmware image (includes bootloader). Uses `sysupgrade`.
```bash
make ota IP=192.168.1.10
```

#### `ota-kernel`
Flash kernel only. Uploads `uImage` directly — no full firmware needed.
```bash
make ota-kernel IP=192.168.1.10
```

#### `ota-uboot`
Flash bootloader and U-Boot environment.
```bash
make ota-uboot IP=192.168.1.10
```

#### `ota-rootfs`
Flash rootfs + data partitions.
```bash
make ota-rootfs IP=192.168.1.10
```

#### `ota-upgrade`
Flash rootfs + data with automatic config backup before flashing.
```bash
make ota-upgrade IP=192.168.1.10
```

If a session IP is already active, the same command can be run without repeating
`IP=...`.

### TFTP Upload

```bash
make upload_tftp TFTP_IP_ADDRESS=192.168.1.254
```

Uploads the full firmware image to TFTP server for network installation.

### Overlay Backup

#### `backup-overlay`
Back up the `/overlay/` filesystem from a running camera to a local tarball.
No camera profile required — the image name is auto-detected from the device.

```bash
make backup-overlay IP=192.168.1.10
```

Tarballs are stored in `THINGINO_BACKUP_DIR` (default: `~/.thingino/backups/`)
with a timestamped filename: `<camera>-<ip>-<YYYYMMDD-HHMMSS>.tar.gz`.

```bash
# Custom backup directory
make backup-overlay IP=192.168.1.10 THINGINO_BACKUP_DIR=/mnt/nas/camera-backups
```

 See [overlay-backup.md](../firmware/overlay-backup.md) for full details including restore
instructions and troubleshooting.

---

## Shared Host Directory

The shared host directory feature allows multiple camera builds to reuse the same host tools, significantly speeding up builds and saving disk space.

### How It Works

- First build: Creates `host-shared/` with host tools
- Subsequent builds: Automatically reuse `host-shared/` instead of rebuilding
- Buildroot version is tracked to detect incompatibilities

### Usage

#### `populate-shared-host`
Manually populate the shared host directory from current build.
```bash
# First, build any camera
make CAMERA=t31_gc2053_lite

# Then populate shared host
make populate-shared-host
```

#### `auto-populate-shared-host`
Automatically called after successful builds to update the shared host directory.

#### `check-shared-host`
Check the status of the shared host directory.
```bash
make check-shared-host
```
Shows:
- Whether shared host exists
- Buildroot version compatibility
- Last update timestamp
- Directory size

### Version Compatibility

The system tracks the buildroot git commit hash:
- If buildroot version changes, you'll get a warning
- Auto-population is skipped when versions don't match
- Manual rebuild recommended after buildroot updates:
  ```bash
  rm -rf host-shared
  make CAMERA=any_camera
  make populate-shared-host
  ```

---

## Advanced Usage

### Repository Updates

#### `update`
Update repository and submodules.
```bash
make update
```
- Pulls latest changes with rebase
- Updates submodules
- Makes buildroot read-only to prevent accidental changes

#### `update_manual`
Download latest buildroot manuals.
```bash
make update_manual
```
Downloads:
- `docs/buildroot/manual.pdf`
- `docs/buildroot/manual.txt`

#### `update-certs`
Refresh the static CA trust store shipped in the rootfs overlay.
```bash
make update-certs
```
- Downloads the current Mozilla root store extract from `https://curl.se/ca/cacert.pem`
- Validates the bundle before replacing `overlay/etc/ssl/certs/ca-certificates.crt`

### Information and Debugging

#### `info`
Display detailed build configuration information.
```bash
make info
```
Shows:
- Architecture details
- SOC family and model
- Kernel version and sources
- Sensor models
- Flash size
- Toolchain information
- SDK versions

#### `agent-info`
Show rebuild conventions and key variables (useful for automation/assistants).
```bash
make agent-info
```

#### `show-vars`
Print key build variables.
```bash
make show-vars
```
Displays:
- `BR2_EXTERNAL`
- `OUTPUT_DIR`
- `BR2_DL_DIR`
- `CAMERA_SUBDIR`
- `CAMERA`
- `HOST_DIR`
- `BR2_MAKE`

#### `help`
Display help message with common targets.
```bash
make help
```

---

## Troubleshooting

### Configuration Issues

**Problem**: Configuration seems outdated after editing fragments
```bash
# Force regeneration
make force-config

# Or clean and rebuild
make distclean
make
```

**Problem**: Want to see what configuration files are being used
```bash
make show-config-deps
```

### Build Issues

**Problem**: Compilation errors are hard to read
```bash
# Use serial build for clearer error messages
make dev
```

**Problem**: Package won't rebuild properly
```bash
# Force clean rebuild of specific package
make rebuild-<package>

# Or manually
make <package>-dirclean
make <package>
```

**Problem**: Kernel configuration changes not taking effect
```bash
# Clean kernel and rebuild
make linux-dirclean
make linux-menuconfig
make linux
```

### Output Directory Issues

**Problem**: Want to change output directory
```bash
# Set OUTPUT_DIR before building
export OUTPUT_DIR=/path/to/custom/output
make

# Or use the THINGINO_-prefixed variants, safe for the global environment:
export THINGINO_OUTPUT_ROOT_DIR=/path/to/output/root   # keeps <branch>/<camera> layout
export THINGINO_OUTPUT_DIR=/path/to/exact/output/dir   # exact directory
make
```

**Problem**: Build artifacts from different branches interfering
```bash
# The Makefile automatically segregates by branch:
# - master → ~/output/<camera>
# - other → ~/output-<branch>/<camera>

# For complete isolation, use distclean
make distclean
```

### Shared Host Issues

**Problem**: Buildroot version mismatch warning
```bash
# Check status
make check-shared-host

# Rebuild shared host
rm -rf host-shared
make CAMERA=any_camera
make populate-shared-host
```

**Problem**: Want to disable shared host
```bash
# Simply remove or rename it
mv host-shared host-shared.backup

# Next build will use per-build host directory
```

### Package Issues

**Problem**: Package source download fails
```bash
# Download sources separately
make source

# Or download buildroot cache bundle
make download-cache
```

**Problem**: Need to reconfigure package
```bash
make <package>-reconfigure
```

**Problem**: Want to see all available targets for a package
```bash
# Most buildroot packages support:
make <package>              # Build
make <package>-rebuild      # Rebuild
make <package>-reconfigure  # Reconfigure
make <package>-dirclean     # Clean
make <package>-menuconfig   # Configure (if supported)
```

### Firmware Size Issues

**Problem**: Firmware too large for flash
```bash
# Check partition layout
make pack

# The output shows a table with sizes and alignment
# Look for "OVERSIZE" in the output!

# Solutions:
# - Disable unnecessary packages in menuconfig
# - Use external storage for extras partition
# - Use larger flash chip
```

`pack` only prints these as warnings. Every `make ota*` target runs the same
checks as a hard preflight and refuses to flash a build whose partitions do
not fit (`U_BOOT PARTITION OVERFLOW`, `KERNEL PARTITION OVERFLOW`, `DATA
PARTITION OVERFLOW`, `DATA PARTITION TOO SMALL FOR JFFS2`, `OVERSIZE`). The
device-side flash stage also refuses a full image larger than the sum of its
partitions, before erasing anything.

**Problem**: Extras partition too small
```bash
# Check the pack output - you'll see "EXTRAS PARTITION IS TOO SMALL"

# This happens when:
# EXTRAS_PARTITION_SIZE < 163840 bytes (5 × 32KB blocks)

# Solutions:
# - Reduce kernel or rootfs size
# - Disable packages that install to /opt/
```

---

## Makefile Structure

### Key Variables

- **Paths**: `BR2_EXTERNAL`, `OUTPUT_DIR`, `BR2_DL_DIR`, `HOST_DIR`
- **Camera**: `CAMERA`, `CAMERA_SUBDIR`, `GROUP`
- **Network**: `IP`, `CAMERA_IP_ADDRESS`, `TFTP_IP_ADDRESS`
- **Git Info**: `GIT_BRANCH`, `GIT_HASH`, `GIT_DATE`, `BUILD_DATE`
- **Sizes**: `SIZE_*` constants for partition alignment
- **Partitions**: `*_OFFSET`, `*_PARTITION_SIZE` for firmware layout

### Included Makefiles

1. **`board.mk`** - Camera board selection and validation
2. **`thingino.mk`** - Core Thingino-specific build logic
3. **`local.mk`** (optional) - Repository-local Buildroot package overrides
4. **User-scoped `local.mk` layers** (optional) - `user/common/local.mk`, `user/<camera>/local.mk`, and `user/<camera>/<ip>/local.mk`, aggregated into `OUTPUT_DIR/local.mk`
5. **`external.mk`** - Buildroot external package definitions

### Kernel Version Pinning

Kernels come from one of two sources:

- **3.10.14** — the official kernel.org tarball plus one cumulative patch under
  `package/all-patches/linux/3.10.14/`. No commit pin.
- **4.4.94** — the official kernel.org tarball plus a common patch
  (`package/all-patches/linux/4.4.94/0001-4.4.94-common.patch`) and a per-SoC
  patch under `package/all-patches/linux/4.4.94/soc/<soc>/`. `KERNEL_SOC`
  (derived from the SoC family; c100 uses t31) selects the SoC patch. Binary
  ISP firmware and other non-text assets that a text patch cannot carry are
  restored from `package/linux/files/4.4.94/<soc>/`. The snapped commits are
  recorded in `package/all-patches/linux/4.4.94/SOURCES` and the patches are
  produced by `scripts/generate_kernel_4.4.94_patches.rb`.
- **Everything else** (7.1-rc1 and the t40/a1 branches) — the custom
  `github.com/gtxaspec/thingino-linux` repo. `thingino.mk` maps each branch to
  a pinned commit in the `KERNEL_HASH` table, so builds are reproducible and
  `make` does not hit the network at parse time.
  The a1 and t40 trees also set `KERNEL_SOC := a1` / `KERNEL_SOC := t40`,
  so fixes for them live as patches under
  `package/all-patches/linux/4.4.94/soc/a1/` and `.../soc/t40/` (no common or
  `0001-4.4.94-<soc>` patch there: the git tree already is the SoC kernel).

When a custom-git kernel branch advances, bump its pin:

```bash
scripts/update_kernel_hashes.sh            # report drift (exit 1 if stale)
scripts/update_kernel_hashes.sh --apply    # bump stale pins in place
```

Branches not present in the table still resolve to their live branch tip as a
fallback (the old behavior).

### Partition Layout

Firmware is assembled from multiple partitions:

| Partition | Offset     | Size    | Contents                   |
|-----------|------------|---------|----------------------------|
| U-Boot    | 0x000000   | 192 KB  | Bootloader                 |
| UB_ENV    | 0x030000   | 64 KB   | U-Boot environment         |
| KERNEL    | 0x050000   | Dynamic | Linux kernel (uImage)      |
| ROOTFS    | Dynamic    | Dynamic | Root filesystem (SquashFS) |
| DATA      | Dynamic    | Dynamic | Overlay layers (JFFS2)      |

Sizes are 64KB-aligned for JFFS2 compatibility.

`FLASH_SIZE_MB` is the physical chip size. To build an 8 MB or 16 MB layout on
a camera with a larger chip, set `BR2_THINGINO_FLASH_CAP_8M=y` or
`BR2_THINGINO_FLASH_CAP_16M=y` in its defconfig. The effective layout size is
`FLASH_LAYOUT_MB` and drives the partition table, the data partition, and the
final image size. The 8 MB cap wins when both are enabled.

---

## Best Practices

### Development Workflow

1. **Use incremental builds** during development:
   ```bash
   make fast  # or just `make` for the first build
   ```

2. **Use `dev` for debugging** compilation issues:
   ```bash
   make dev
   ```

3. **Use `cleanbuild` when switching cameras** or after major changes:
   ```bash
   make cleanbuild
   ```

### Configuration Management

1. **Never edit `.config` directly** - use `menuconfig` or edit defconfig files
2. **Save changes** after menuconfig:
   ```bash
   make menuconfig
   make saveconfig
   ```
3. **Use fragments** for modular configurations instead of duplicating full configs
4. Validate with a clean build path before committing

### Package Development

1. **Use `rebuild-<package>`** for iterative package development:
   ```bash
   make rebuild-prudynt-t
   make pack
   ```
   `make pack` (or `make`) detects the reinstalled package and regenerates the
   rootfs and image automatically.
2. **Clean build** after modifying package makefiles:
   ```bash
   make <package>-dirclean
   make <package>
   ```
3. **Check package dependencies** in menuconfig before building

### Repository Hygiene

1. **Regular updates**:
   ```bash
   make update
   ```
2. **Don't modify buildroot** - use overrides in `package/thingino-*/`
3. **Keep local.* files out of git** - they're in `.gitignore`

---

## Quick Reference

### Most Used Commands

```bash
# Build
make                           # Default build
make dev                       # Debug build
make CAMERA=t31_gc2053_lite    # Specify camera

# Configuration
make menuconfig               # Configure buildroot
make saveconfig               # Save menuconfig changes

# Packages
make rebuild-<package>        # Rebuild package
make <package>-menuconfig     # Configure package (kernel, busybox, etc.)

# Deploy
make ota IP=x.x.x.x               # Flash full firmware
make ota-kernel IP=x.x.x.x        # Flash kernel only
make ota-uboot IP=x.x.x.x         # Flash bootloader + env
make ota-rootfs IP=x.x.x.x        # Flash rootfs + data
make ota-upgrade IP=x.x.x.x       # Flash rootfs + data + config backup
make backup-overlay IP=x.x.x.x    # Backup /overlay/ from camera

# Clean
make clean                    # Clean build artifacts
make distclean                # Complete clean

# Info
make info                     # Show build info
make help                     # Show help
```

### Environment Variable Cheat Sheet

```bash
export CAMERA=t31_gc2053_lite        # Camera profile
export GROUP=github                  # Camera group
export IP=192.168.1.10               # Camera IP / device-specific build scope
export BR2_DL_DIR=/path/to/downloads # Local download cache
export DL_MIRROR_DIR=/path/to/mirror  # Shared source mirror (read-through + write-back)
export DL_SYNC=0                      # Disable the automatic mirror push
export OUTPUT_DIR=/custom/path       # Build output
export THINGINO_OUTPUT_ROOT_DIR=/custom/root  # Output root (safe globally, keeps layout)
export THINGINO_OUTPUT_DIR=/custom/path       # Exact output dir (namespaced)
```

---

For more information, see:
- [Buildroot Documentation](buildroot.md)
- [Firmware Structure](../firmware/firmware-image-structure.md)
- [Best Practices](../dev/best-practices.md)
