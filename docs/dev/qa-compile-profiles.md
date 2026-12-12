# Compile-Verification Profiles for Package Bumps

A package bump (`thingino-ubus: update to faa929a`) is a one-line commit. The
build it implies cross-compiles vendored vendor code with a foreign toolchain,
against a 3.10 or 4.4 kernel and a uClibc userland - code nobody upstream
tests. A bump that does not compile is not discovered by CI until it has
rebuilt every camera in `configs/cameras/`, hundreds of images for one line of
change; and a bump that only fails inside an optional feature (WebRTC, SRT, an
OSD font backend, a Wi-Fi driver) is not discovered at all.

The QA profiles solve that by building a synthetic camera that turns on every
recently bumped package at once. Four of them cover the Wi-Fi and streamer
round they were written for (see [Known gaps](#known-gaps) for what is
outside). They exist to be compiled, not flashed.

Location:

```
configs/fragments/qa-recent-packages.fragment   shared package set
configs/cameras-testing/qa_*/                   one defconfig per profile
scripts/qa-wifi-sweep.sh                        per-driver Wi-Fi compile check
```

They live under the `testing` group so the normal build and CI never touch
them: `GROUP=testing` is what selects `configs/cameras-testing/`, and every
workflow enumerates `configs/cameras/` only.

## Why one config cannot hold everything

The tree has hard, Kconfig-level limits on what can be enabled together. Each
is a property of the hardware or of the vendor driver, not of the QA setup.

### 1. The streamer is a choice

`package/thingino-streamer/Config.in` declares a Kconfig `choice`, so exactly
one of prudynt-t, Raptor, Strero, timps and Divinus can be enabled. Every
streamer also drags in a different media stack (libimp providers, daynightd,
font/logo packages), so the leftover symbols cannot simply be forced on.

### 2. Exactly one Wi-Fi driver per image

`package/wifi/wifi.mk` collects every enabled `BR2_PACKAGE_WIFI_*` driver and
stops the build when it does not find exactly one:

```
package/wifi/wifi.mk:83: *** Multiple Thingino Wi-Fi drivers selected: atbm6012b
atbm6012bx atbm6031 ... Stop.
```

This is not an accident of the build system. The Wi-Fi init scripts, the
`wlan` CLI, the captive portal and the `wpa_supplicant` configuration are all
rendered from templates for one module and one netdev
(`WLAN_MODULE`, `WIFI_INTERFACE`, `WLAN_MODULE_NAME`), so two drivers in one
rootfs would install two sets of scripts fighting over the same interface.
(`CAMERA=build_cache` is the one exemption; it only warns, for the download
cache build.)

Verifying more than one driver therefore means one build per driver - which is
what the sweep script is for, not what a defconfig can express.

### 3. The drivers disagree about cfg80211 and mac80211

A single driver still leaves a choice that matters: which stack it builds
against. The AltoBeam drivers come from one vendor repository but their
`LINUX_CONFIG_FIXUPS` fall into four groups:

| Group | Kernel `CONFIG_CFG80211` / `CONFIG_MAC80211` | Drivers |
|---|---|---|
| A | `=y` / `=y`, driver links against the kernel's | atbm6012b, 6012bx, 6031, 6031x, 6032, 6032x, 6132cu, 6132s, 6132u, ssw101b |
| A2 | `=m` / `=y`, kernel's stack as a module | atbm6162s |
| B | off / `=y`, driver ships its own cfg80211 | atbm6062s, 6062u |
| C | off / off, driver ships both (full backports) | atbm6162u |

The intent is stated in the packages themselves:
`package/wifi-atbm6062u/wifi-atbm6062u.mk` says "Must disable kernel's
CFG80211, driver provides its own", and `package/wifi-atbm6162u/wifi-atbm6162u.mk`
spells out that linking the kernel's stack against the driver's bundled headers
is an ABI mismatch that corrupts kernel memory.

Groups are not composable: the fixups write the same kernel symbols, so
whichever package is applied last defines the kernel, and a driver from another
group then fails to compile against headers that are no longer generated. A
module built against a kernel configured for another group fails for reasons
that have nothing to do with the package bump. That is why the sweep
reconfigures the kernel when it crosses a group boundary.

### 4. Board-declared hardware selects package internals

`BR2_PACKAGE_THINGINO_MOTORS` selects the TCU backend only when the board
declares `BR2_THINGINO_MOTORS`. Without that symbol Kconfig warns
("unmet direct dependencies ... BR2_THINGINO_MOTORS_TCU") and the motors daemon
builds without the code path the bump touched. The shared fragment sets the
board symbol; a fragment that only enables packages can silently compile less
than it claims to.

## The profile set

Every profile includes `soc-xburst1 core` plus `qa-recent-packages`, so the
shared set is identical across builds and any failure outside it belongs to the
profile's own extras. Each profile names exactly one Wi-Fi driver, the way a
real camera does.

| Profile (`GROUP=testing CAMERA=...`) | Streamer | Wi-Fi | SoC / kernel |
|---|---|---|---|
| `qa_prudynt_t31x_gc2053_atbm6031` | prudynt-t, all codecs, WebRTC, websockets, burn-in fonts, prebuffer, privacy-lite | atbm6031 (group A) | T31X, 3.10.14 |
| `qa_timps_t31x_gc2053_atbm6031` | timps, SRT, Opus, WebTorrent, full audio preset, diag tools | atbm6031 (group A) | T31X, 3.10.14 |
| `qa_divinus_t31x_gc2053_atbm6031` | Divinus (proof-of-concept package) | atbm6031 (group A) | T31X, 3.10.14 |
| `qa_wifi6162u_t32lq_sc4336p_atbm6162u` | prudynt-t (default) | atbm6162u (group C) | T32LQ, 4.4.94 |

The T32LQ profile mirrors `cinnado_d1_t32lq_sc4336p_atbm6162u`, the only board
that ships the frontport driver: its bundled mac80211 is documented against
4.4.94, and group C is the one kernel configuration no T31X profile can reach.

Streamer features are enabled deliberately rather than left at their defaults:
a bump in prudynt's WebRTC or timps' SRT path is invisible to a build with the
defaults on, which is the case this whole exercise exists to catch.

## Running the profiles

```bash
# One profile
GROUP=testing CAMERA=qa_prudynt_t31x_gc2053_atbm6031 PRISTINE=1 make fast

# All four, keeping each log
for c in qa_prudynt_t31x_gc2053_atbm6031 qa_timps_t31x_gc2053_atbm6031 \
         qa_divinus_t31x_gc2053_atbm6031 \
         qa_wifi6162u_t32lq_sc4336p_atbm6162u; do
    GROUP=testing CAMERA="$c" PRISTINE=1 make fast >"$HOME/qa-$c.log" 2>&1
    printf '%s: %s\n' "$c" "$?"
done
```

Notes:

- `PRISTINE=1` points `THINGINO_USER_DIR` at `/dev/null`, so none of the
  developer's `local.fragment` or overlay layers leak into the QA config.
  Without it the profile is not reproducible across machines.
- `THINGINO_OUTPUT_DIR=/tmp/qa-cfg/<profile>` keeps QA build trees out of the
  normal output layout. `make defconfig` alone is enough for a fast
  config-only check of the profiles themselves.
- `make fast` is `user-dirs defconfig build_fast pack`. The `pack` step reports
  `ROOTFS PARTITION OVERFLOW` / `OVERSIZE` and continues; only `make ota`
  (via `check-image-fits`) refuses to flash. A QA image is supposed to be
  oversized: it carries go2rtc, WebRTC and libdatachannel at once.
- Logs are worth keeping. A failed package usually shows up as one compiler
  error wrapped in hundreds of lines of Buildroot output; `grep -n "Error [0-9]"
  "$HOME/qa-<profile>.log"` finds the summary line, and the package name is on
  the `>>> <pkg> <version> Building` line above it.

## The Wi-Fi sweep

The fourteen bumped drivers cannot live in a defconfig (one driver per image,
four kernel groups), so `scripts/qa-wifi-sweep.sh` verifies them one at a time
on top of the two profiles:

```bash
scripts/qa-wifi-sweep.sh                 # all fourteen, in group order
scripts/qa-wifi-sweep.sh atbm6162s       # one driver
QA_DRY=1 scripts/qa-wifi-sweep.sh        # print the commands, run nothing
```

What it does per driver:

1. writes a scratch user fragment
   (`$QA_OUT/user/common/local.fragment`, default `/tmp/qa-wifi`) that turns
   the profile's own driver off and the driver under test on. The config
   assembler appends user fragments **after** the camera defconfig, so the
   last assignment wins and the defconfig stays untouched;
2. `make defconfig` for that profile;
3. `make br-linux-reconfigure` when the driver's kernel group differs from the
   group currently built - `-reconfigure`, not `-rebuild`: the fixups run in
   the kernel's configure step, and `-rebuild` keeps the configure stamp;
4. `make br-wifi-<driver>-rebuild` - compiles and installs that one package.

Groups are read out of each driver's own `LINUX_CONFIG_FIXUPS` by the script
(`DISABLE_OPT`/`SET_OPT` patterns), so adding a driver to the list does not
require editing a group table. A driver whose `.mk` does not match the
expected patterns is reported as group `?` and gets its own kernel
reconfigure rather than sharing one.

Cost: one baseline `make fast` per profile (marker files
`$QA_OUT/.built-<profile>` keep it from repeating), four kernel reconfigures
(A, A2, B, and C which the T32LQ baseline already covers), and one rebuild per
driver. Logs land in `$QA_OUT/logs`, one file per step, plus
`$QA_OUT/summary.txt` with a `PASS`/`FAIL` line for each; the script exits
non-zero if any step failed. A baseline failure skips that profile's drivers,
because nothing compiled against a broken base is attributable.

Delete `$QA_OUT` to forget the baselines, and delete the profile's output tree
if you want the driver package downloaded from scratch.

## Reading the result

A clean profile means every package in it compiles and installs with the
external gcc 16 / uClibc toolchain against that kernel. Attribute failures as
follows:

| Failing item | Belongs to |
|---|---|
| a streamer, or a streamer-only dependency | the streamer profile |
| a Wi-Fi driver | `scripts/qa-wifi-sweep.sh`, never a profile; check the driver's group was reconfigured before the build |
| anything in the shared list | `qa-recent-packages.fragment`, i.e. a genuine bump regression |
| `BR2_THINGINO_MOTORS_TCU` unmet dependency warning | a fragment that enables `BR2_PACKAGE_THINGINO_MOTORS` without `BR2_THINGINO_MOTORS` |

The profiles do not exercise a package at runtime, and they deliberately carry
no `.dtsi`, `uenv.txt` or `thingino.json`: they build against the generic
family device tree and default board pins. **Never flash a QA image.** The
sensor named in the defconfig exists to make the kernel and the streamer link
something real, not to describe a board.

## Keeping the set current

Find the packages a bump round touched and compare against the profiles:

```bash
# Packages with a modified .mk since the last release tag, existing only
git log --since=firmware-2026-11-05 --name-only --pretty=format: -- 'package/*/*.mk' \
  | sed 's|/[^/]*\.mk$||' | sort -u \
  | while read -r p; do [ -d "$p" ] && echo "$p"; done
```

The result is a superset of what the profiles enable: it includes packages the
profile stack already pulls in transitively (no action needed), packages that
are deliberately out of scope, and host-only tools. Sort the output into those
three buckets before touching the fragments.

Then:

- **streamer-independent package** - add `BR2_PACKAGE_<NAME>=y` to
  `qa-recent-packages.fragment`;
- **streamer package** - enable it (and its non-default feature options) in the
  matching `qa_*_defconfig`;
- **Wi-Fi driver** - add it to the `DRIVERS` list in
  `scripts/qa-wifi-sweep.sh`. Only give it a profile if it needs a different
  SoC or kernel generation than the two the sweep already uses; then teach
  `profile_for` about it and seed the new defconfig with that driver;
- **new streamer choice entry** - add a new `qa_<streamer>_*` defconfig; the
  shared fragment cannot hold it.

After editing a defconfig, run the sorter. `make lint` and
`make sort-defconfigs` only walk `configs/cameras/`, so the QA files are not
covered by either:

```bash
scripts/sort_defconfig.py configs/cameras-testing/qa_*/qa_*_defconfig
```

## Known gaps

- **`wifi-atbm-wifi` cannot be selected.** Its `Config.in` exists but is not
  sourced from `package/wifi/Config.in` or anywhere else, so
  `BR2_PACKAGE_WIFI_ATBM_WIFI` does not exist in Kconfig. The driver packages
  still install its `/usr/share/wifi/*.txt` firmware data through
  `$(WIFI_ATBM_WIFI_PKGDIR)`, so the files ship; only the package's own
  install step is unreachable. It is therefore absent from the fragment and
  the sweep - a symbol Kconfig does not know is silently dropped, which would
  make the set look complete when it is not.
- **Coverage is the bump round, not every diff.** The profiles and the sweep
  were built for the AltoBeam Wi-Fi round plus the streamers and libraries
  bumped with it. Diffing `package/*/*.mk` against an older tag surfaces more
  packages than they enable:

  | Not covered | Why |
  |---|---|
  | Raptor, Strero | streamer choice; needs its own `qa_*_defconfig` |
  | `lightnvr`, `ms3200x`, `send2xmpp` | large, self-contained, off by default |
  | `wifi-bcm43438`, `wifi-bcmdhd-ap6181`, `wifi-swt6621s`, `wifi-syn4343`, `wifi-zt9101`, `wifi-atbm6441`, `wifi-atbm6461`, `wifi-hwsim` | other vendors' or older drivers; add to the sweep if they are being bumped |
  | `scriba` | host-only (`Config.in.host`), built only when requested |

  A userspace package is one fragment line away. A Wi-Fi driver is one entry in
  the sweep list. A large NVR-style package is better served by its own
  profile, since its dependencies (Go, FFmpeg, node) dominate the build.
- **Not in CI.** The profiles are a developer tool. Building four extra
  images per PR costs more than the regressions they catch.
- **No libimp provider variants.** The profiles use the stock
  `ingenic-lib`/`libimp` path. openimp and open-tx-isp are alternatives to it
  (`BR2_PACKAGE_OPENIMP`/`BR2_PACKAGE_OPEN_TX_ISP`) and would need their own
  profile, since enabling them changes what every streamer links against.
