# User-Specific Local Build Settings

Thingino exposes a user-local customization tree through `THINGINO_USER_DIR`.
By default it points to `user/` in the firmware checkout:

```make
THINGINO_USER_DIR ?= $(BR2_EXTERNAL)/user
```

This directory is intended for machine-local or user-specific build inputs that
should not be committed into camera configs, package sources, or the shared
root filesystem overlay.

The customization model is now layered. Common settings live under
`user/common/`, while camera-specific and device-specific overrides live
directly under `user/<camera>/`:

```text
user/common/
user/<camera>/
user/<camera>/<ip>/
```

For all supported file types, precedence is:

1. `user/common/`
2. `user/<camera>/`
3. `user/<camera>/<ip>/`

Later layers override or extend earlier ones.

## Default location and overriding it

Default location:

```text
user/
```

You can point it elsewhere for a specific build:

```bash
THINGINO_USER_DIR=$HOME/thingino-user CAMERA=atom_cam2_t31x_gc2053_atbm6031 make
```

You can also preset it in your shell environment:

```bash
export THINGINO_USER_DIR=$HOME/thingino-user
CAMERA=atom_cam2_t31x_gc2053_atbm6031 make
```

The build only consumes specific files and subdirectories from that tree. It is
not a generic catch-all include directory.

## Layered lookup model

For a build such as:

```bash
CAMERA=atom_cam2_t31x_gc2053_atbm6031 IP=192.168.88.31 make
```

the build looks for user customizations in this order:

```text
user/common/
user/atom_cam2_t31x_gc2053_atbm6031/
user/atom_cam2_t31x_gc2053_atbm6031/192.168.88.31/
```

If a file or directory exists in more than one location, the narrower scope
wins:

- global values provide defaults
- camera-scoped values override global ones for that camera family
- device-scoped values override both for the selected `IP`

The active device scope follows the current session `IP` value. If you want to
return to a generic build that ignores `user/<camera>/<ip>/`, run:

```bash
IP= make
```

## What the build reads from `THINGINO_USER_DIR`

### `local.fragment`

Paths:

```text
user/common/local.fragment
user/<camera>/local.fragment
user/<camera>/<ip>/local.fragment
```

Purpose:

- Appends extra Buildroot config symbols to the generated `OUTPUT_DIR/.config`
- Useful for temporary package enables, debug toggles, or local experiments

Build behavior:

- Added as a configuration dependency
- Concatenated into `OUTPUT_DIR/.config` before `olddefconfig`
- Applied in scope order: global, then camera, then device
- Participates in config regeneration checks

Typical use:

```text
BR2_PACKAGE_STRACE=y
BR2_ENABLE_DEBUG=y
```

### `local.mk`

Paths:

```text
user/common/local.mk
user/<camera>/local.mk
user/<camera>/<ip>/local.mk
```

Purpose:

- Adds user-scoped Buildroot package overrides such as `OVERRIDE_SRCDIR`
- Useful when you want per-user, per-camera, or per-device source overrides
  without putting them in the repository root `local.mk`

Build behavior:

- Matching files are concatenated into `OUTPUT_DIR/local.mk`
- Applied in scope order: global, then camera, then device
- Loaded by Thingino's aggregated package override entry point together with the
  repository root `local.mk`

Typical use:

```make
THINGINO_OVERRIDES_DIR = $(BR2_EXTERNAL_THINGINO_PATH)/overrides
INGENIC_SDK_OVERRIDE_SRCDIR = $(THINGINO_OVERRIDES_DIR)/ingenic-sdk
```

### `thingino.user.json`

Paths:

```text
user/common/thingino.user.json
user/<camera>/thingino.user.json
user/<camera>/<ip>/thingino.user.json
```

Purpose:

- Adds or overrides entries in the user layer of Thingino core settings
- On MTD images the layers become `/etc/thingino.user.json`, the runtime
  delta over the image file, rather than part of the image file

Build behavior:

1. `configs/common.thingino.json` is installed as the base
2. The camera's `thingino.json` is staged as `10-camera.json`
3. Each package that contributes defaults drops a JSON fragment into
   `/usr/share/thingino-defaults/<NN>-<name>.json` during its install step
4. At `target-finalize`, `thingino-core` merges all staged fragments in
   sorted priority order
5. The user layers are combined on top of that and written to
   `/etc/thingino.user.json` as a delta. On MMC roots, which have no
   `/rom`, they are merged into the image file instead

A pre-split layer file named `thingino.json` is renamed to
`thingino.user.json` the first time the build or `user-push` sees it. If
both names exist, the build keeps `thingino.user.json` and warns.

Merge order (later wins for conflicting keys):

| Priority | Source | Description |
|----------|--------|-------------|
| base | `configs/common.thingino.json` | Common defaults |
| `10-camera.json` | camera `thingino.json` | Per-camera overrides |
| `20-agent.json` | `thingino-agent` | Agent defaults |
| `30-motors.json` | `thingino-motors` | Motor defaults |
| `40-daynightd.json` | `thingino-daynightd` | Day/night defaults |
| `50-ha.json` | `thingino-ha` | Home Assistant defaults |
| `55-ha-doorbell.json` | `thingino-ha` (conditional) | Doorbell entity |
| user common | `user/common/thingino.user.json` | User global overrides |
| user camera | `user/<camera>/thingino.user.json` | User camera overrides |
| user device | `user/<camera>/<ip>/thingino.user.json` | User device overrides |

Device-scoped user values win over camera-scoped user values, which
win over global user values, which win over package and camera defaults.

On MTD images the user layers are part of the runtime delta, not the image
file. Runtime edits are separate on MTD:

- The image config stays in `/rom/etc/thingino.json` and is never written.
- Runtime edits are stored in `/etc/thingino.user.json` as a delta. `jct`
  writes to `/etc/thingino.json` are routed there and only keys that differ
  from the image are kept.
- `/etc/thingino.json` is a working view built in tmpfs from the image file
  and the delta, then bind-mounted over the image path. The overlay copy is
  never edited or removed. Use `jct` or edit the user file.
- `jct ... del` removes a user override. A key that exists only in the image
  file stays until the image changes.
- `cfg-backup` saves only `/etc/thingino.user.json`.

Example:

```json
{
  "webui": {
    "paranoid": true
  },
  "mqtt_sub": {
    "enabled": true,
    "host": "192.168.1.10",
    "port": 1883
  },
  "motors": {
    "steps_pan": 2000,
    "steps_tilt": 1100,
    "speed_pan": 8,
    "speed_tilt": 8
  }
}
```

### `prudynt.user.json`

Paths:

```text
user/common/prudynt.user.json
user/<camera>/prudynt.user.json
user/<camera>/<ip>/prudynt.user.json
```

Purpose:

- Adds or overrides entries in the prudynt streamer configuration
- Applied on top of the package and camera defaults when building the image

A pre-split layer file named `prudynt.json` is renamed to
`prudynt.user.json` the first time the build or `user-push` sees it. If both
names exist, the build keeps `prudynt.user.json` and warns.

### `overlay/`

Paths:

```text
user/common/overlay/
user/<camera>/overlay/
user/<camera>/<ip>/overlay/
```

Purpose:

- Seeds files into the writable data partition (overlayfs upperdir)
- Best for user-specific config files, init scripts, certificates, and other
  files you want present on first boot but still editable on the device

Build behavior:

- `OUTPUT_DIR/data/overlay/root/` is rebuilt from scratch for each data image
- Overlay directories are copied in scope order: global, then camera, then device
- Packed into `images/data.jffs2` as the overlay upperdir (under `root/`)
- Not included in `rootfs.squashfs`
- Not included in `rootfs.tar`

Path mapping mirrors the target filesystem. For example:

```text
user/common/overlay/etc/init.d/S99local
```

becomes:

```text
/etc/init.d/S99local
```

Use this when you want to provide a full file as-is.

If the same file exists in multiple overlay scopes, the device-scoped copy wins.

### `opt/`

Paths:

```text
user/common/opt/
user/<camera>/opt/
user/<camera>/<ip>/opt/
```

Purpose:

- Adds user content directly into the overlay upperdir at `opt/`
- The overlay covers the full filesystem, so these files appear at `/opt/`
  at runtime, shadowing any package-installed files from the rootfs
- Suitable for optional binaries, models, helper scripts, and other
  user-managed add-ons

Build behavior:

- User `opt/` directories are copied into `OUTPUT_DIR/data/overlay/root/opt/`
  in scope order: global, then camera, then device
- Packed into `images/data.jffs2` as part of the overlay upperdir (under `root/`)

Important detail:

- If the same file exists in multiple scopes, the device-scoped copy wins
- Files from `$(TARGET_DIR)/opt/` installed by packages remain in the rootfs
  and are visible through the overlay lowerdir

### `local.uenv.txt`

Paths:

```text
user/common/local.uenv.txt
user/<camera>/local.uenv.txt
user/<camera>/<ip>/local.uenv.txt
```

Purpose:

- Adds local U-Boot environment entries
- Useful for extra boot arguments or user-specific environment variables

Build behavior:

1. `configs/common.uenv.txt` is read (provides universal defaults:
   `baudrate=115200`, `panic_timeout=2`, `enable_updates=true`,
   `loadaddr=0x80600000`)
2. The camera's `uenv.txt` is read (provides board-specific defaults:
   `serialport=ttyS1`, `kernel_params`, `sdupdate`)
3. User U-Boot fragments are read in scope order: global, then camera, then device
4. Comment lines and blank lines are removed
5. The combined file is deduplicated with `sort -u`
6. Generated partition-specific lines such as `mtdparts`, `bootcmd`,
   `kern_addr`, and `kern_size` are rewritten at the end

In practice, use this for additional environment keys, not for replacing the
auto-generated partition layout.

## JSON add-ons: what is supported and what is not

The user-scoped JSON import hooks wired into the build are:

```text
user/common/thingino.user.json
user/<camera>/thingino.user.json
user/<camera>/<ip>/thingino.user.json
user/common/prudynt.user.json
user/<camera>/prudynt.user.json
user/<camera>/<ip>/prudynt.user.json
```

Other JSON files are handled differently:

- `/etc/thingino.json` supports user-layered import through `thingino.user.json`
- `/etc/prudynt.json` supports user-layered import through `prudynt.user.json`
- Other JSON configs such as `/etc/timelapse.json` do not have a generic
  user-side merge hook in the current build system

If you need to seed one of those files from your user tree, provide the full file
through `user/common/overlay/`, for example:

```text
user/common/overlay/etc/timelapse.json
```

The same pattern also works in camera-scoped and device-scoped overlay trees.

That replaces the file content in the config overlay rather than merging JSON
objects key-by-key.

## Choosing the right mechanism

Use `local.fragment` when you need to change Buildroot symbols.

Use `local.mk` when you need Buildroot `OVERRIDE_SRCDIR` or other package
override variables.

Use `thingino.user.json` when you need to add or override keys in the user
layer of `/etc/thingino.json`.

Use `prudynt.user.json` when you need to add or override keys in the
prudynt streamer configuration.

Use `user/common/overlay/` when you need to place complete files into the writable
config partition.

Use `user/common/opt/` when you need files in the extras partition at `/opt`.

Use `local.uenv.txt` for additional U-Boot environment variables.

Use camera-scoped paths when the customization applies to every device of one
camera model.

Use device-scoped paths when the customization should apply only to one unit,
selected by the build-time `IP` value.

## Minimal example tree

```text
user/
├── common/
│   ├── local.fragment
│   ├── local.mk
│   ├── thingino.user.json
│   ├── prudynt.user.json
│   ├── local.uenv.txt
│   ├── opt/
│   │   └── bin/
│   │       └── my-helper
│   └── overlay/
│       └── etc/
│           ├── init.d/
│           │   └── S99local
│           └── ssl/
│               └── my-ca.pem
└── atom_cam2_t31x_gc2053_atbm6031/
  ├── local.fragment
  ├── local.mk
  ├── thingino.user.json
  ├── prudynt.user.json
  ├── local.uenv.txt
  └── 192.168.88.31/
    ├── local.fragment
    ├── local.mk
    ├── thingino.user.json
    ├── prudynt.user.json
    ├── local.uenv.txt
    └── overlay/
      └── etc/
        └── hostname
```

## Related documents

- `docs/firmware/overlayfs.md` explains why `user/common/overlay/` ends up in the
   writable overlay partition
- `docs/build/local-overrides.md` covers package source overrides through `local.mk`
- `docs/build/makefile.md` covers the general build workflow and config generation
