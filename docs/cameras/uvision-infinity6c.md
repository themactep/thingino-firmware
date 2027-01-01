UVision SigmaStar cameras: installing from the vendor's upgrade page
===================================================================

UVision makes the camera modules behind a number of Anpviz, Anjvision, Jennov and Marquis cameras. All six here are SigmaStar Infinity6C modules with a 16 MB SPI NOR flash, SigmaStar's U-Boot 2015.01 and a Linux 5.10.61 kernel; they differ in the OEM userland. Two of those userlands have a web upgrade page that takes a file — the one way onto Thingino without opening the camera — each with a flash map and a file format of its own:

- the **MC** modules run Anjvision's firmware (its V3-generation userland, the one with the `ANJOY888` upgrade container; the software versions seen are `V3.3`–`V3.4`), and take an `ANJOY888` file;
- the **N** modules run the `nsd` firmware (`V1.0.4`, the `ABUF` container), and take an `ABUF` file.

The install runs Thingino under the vendor's U-Boot after step 1, and step 2 replaces it with Thingino's. A Thingino profile has to be in the tree for a board to have a file here.

| Module | Family | Sold as, among others | Thingino profile | SoC, RAM |
|---|---|---|---|---|
| MCL12D2 | MC | Jennov JL12D2 | `uvision_mcl12d2_ssc377d_imx335_eth` | SSC377D, 128 MB |
| MCF46D | MC | Anpviz IPC-B8A63WD-S | `uvision_mcf46d_ssc377d_gc4653_eth` | SSC377D, 128 MB |
| MCA85 | MC | Anpviz IPC-D3B83B-S, IPC-B8A83WD-S | `uvision_mca85_ssc378de_gc8613_eth` | SSC378DE, 128 MB |
| MC800S5 | MC | Anjvision JM800S5_AF | `uvision_mc800s5_ssc378qe_imx415_eth` | SSC378QE, 256 MB |
| N801B | N | Anpviz IPC-XD824(N), Marquis IPC-XD824 | `uvision_n801b_ssc378de_gc8613_eth` | SSC378DE, 128 MB |
| N803 | N | Anpviz N803-HS5X PTZ | `uvision_n803_ssc378qe_imx415_eth` | SSC378QE, 256 MB |

### Identify the camera

The two families run different vendor firmwares, each with its own web interface. The **MC** boards show `IP Camera Web Login`:

![The MC vendor login page](uvision-login-mc.png)

The **N** boards (N801B, N803) show `IP Camera Web Service`:

![The N vendor login page](uvision-login.png)

The version page of the web interface tells the firmware apart and, on the MC boards, the board — **Configuration → Information → Version** on the MC boards, **Configurations → Information** on the N boards. A board's interface is the same across its firmware versions, so one shot stands for all; only the numbers differ.

On the MC boards the **Firmware Version** field holds the camera's product string, which ends in a product-variant token (`_V4`, `_V0`, `_V100`) and the Anjvision software version (`V3.x`); the **Kernel Version** shows `Linux 5.10.61`. This is an MCF46D (an Anpviz `IPC-B8A63WD-S`); other brands of the board show a different prefix but the same `_V4` token:

![The MC vendor version page](uvision-version-mc.png)

On the N boards the page shows the software version (`V1.0.4.x`), one image across both boards:

![The N vendor version page](uvision-version.png)

**MC family.** On the version page the **Firmware Version** field reads the board's product string, then a dash and the software version — `YMF46D_IRC_N_AF_V4-A_Y_EN-RTMP-H5_L V3.4.2.2` on an MCF46D. The part before the dash names the board and its variant; the software version after it varies per unit and does not matter. Match the part before the dash to a row below to find the board, then use that board's file. The upgrade page accepts the file only when the camera's token matches the one the file carries, so each file is for one board at one variant — match the `_V` token on your own version page to the table rather than assuming the one shown here.

| Board | Version page Firmware Version, before the `-` | SoC | Camera token |
|---|---|---|---|
| MCL12D2 | `JL12D2_AF_V100` | SSC377D | `MCL12D2_V100` |
| MCF46D | `YMF46D_IRC_N_AF_V4` | SSC377D | `MCF46D_V4` |
| MCA85 | `YMA85_IRCN_AF_V0` | SSC378DE | `MCA85_V0` |
| MC800S5 | `JM800S5_AF_V100` | SSC378QE | `MC800S5_V100` |

The two things to match are the leading name (`JL12D2`, `YMF46D`, `YMA85`, `JM800S5`) and the trailing `_V<n>`; the middle (`_IRC_N_AF` and the like) is the brand's and differs between cameras of a board. The match is by substring: the installer file for a board carries the rootfs version `<camera token>_THINGINO` (so `MCF46D_V4_THINGINO`), and the upgrade page accepts it because the camera's own token (`MCF46D_V4`, the last column) is contained in that string. All four rows are read off units — an MCF46D, MCA85, MCL12D2 and MC800S5. The MC800S5's firmware calls its SoC 378DE in the kernel's version string (`MSTAR_I6C_LINUX_378DE`), and its file has to do the same.

**N family.** The `nsd` firmware is one multi-sensor image: the version page shows the software version (`V1.0.4.12` and the like) but not the board, and its upgrade header is the same on both N boards. So a file is told apart by the camera itself: N801B is an 8 MP turret with a GC8613, N803 an 8 MP PTZ dome with an IMX415, and the file's own script refuses to write if the camera's RAM or sensor is not the one it is for. It stops before it touches the flash, with a message on the serial console, and the camera stays on the vendor's firmware. So a wrong N file does not harm the camera, but pick the right one by the model all the same.

### How the install works

The upgrade page writes the kernel and the rootfs and leaves the bootloader. A Thingino release cannot be installed that way in one step: its layout and its U-Boot are different. So there are two:

1. The installer, a build for the vendor's layout, from the upgrade page. The vendor's U-Boot starts it.
2. `sysupgrade` with the release image, which brings Thingino's U-Boot and layout.

> [!WARNING]
> The way back to the vendor's firmware is a copy of the camera's whole flash made before step 1, and that needs a flash programmer on the chip: the vendor's firmware offers no way to make one. Without it, the install is one-way.
>
> A camera that does not start after either step needs its serial console or a programmer. The upgrade page is gone after step 1.

#### Flash layout

The two families lay the vendor flash out differently; both keep the first-stage loader and its partition table, and both end on Thingino's own layout after step 2.

**MC family**

| Partition | Vendor | Thingino |
|---|---|---|
| boot | 0x000000, 192 KB | 0x000000, 320 KB |
| env | inside boot | 0x050000, 64 KB |
| backup | none | 0x060000, 64 KB |
| kernel | 0x030000, 2 MB | 0x070000, 3 MB |
| rootfs | 0x230000, 12.8 MB | 0x370000, 7 MB |
| data | 0xf00000, 1 MB | 0xa70000, to the end |

**N family**

| Partition | Vendor | Thingino |
|---|---|---|
| boot | 0x000000, 316 KB | 0x000000, 320 KB |
| env | 0x04f000, 4 KB | 0x050000, 64 KB |
| kernel | 0x050000, 2 MB | 0x070000, 3 MB |
| rootfs | 0x250000, 13.06 MB | 0x370000, 7 MB |
| data | 0xf60000, 640 KB | 0xa70000, to the end |

The first stages belong to the unit and are kept by both steps. No image holds them, so make the copy of step 2 too.

### 1. The installer

Download the file of the camera's board, and its checksum, from the [`uvision-installer`](https://github.com/themactep/thingino-firmware/releases/tag/uvision-installer) release:

| Board | File |
|---|---|
| MCL12D2 | [`installer-uvision_mcl12d2_ssc377d_imx335_eth.bin`](https://github.com/themactep/thingino-firmware/releases/download/uvision-installer/installer-uvision_mcl12d2_ssc377d_imx335_eth.bin) |
| MCF46D | [`installer-uvision_mcf46d_ssc377d_gc4653_eth.bin`](https://github.com/themactep/thingino-firmware/releases/download/uvision-installer/installer-uvision_mcf46d_ssc377d_gc4653_eth.bin) |
| MCA85 | [`installer-uvision_mca85_ssc378de_gc8613_eth.bin`](https://github.com/themactep/thingino-firmware/releases/download/uvision-installer/installer-uvision_mca85_ssc378de_gc8613_eth.bin) |
| MC800S5 | [`installer-uvision_mc800s5_ssc378qe_imx415_eth.bin`](https://github.com/themactep/thingino-firmware/releases/download/uvision-installer/installer-uvision_mc800s5_ssc378qe_imx415_eth.bin) |
| N801B | [`installer-uvision_n801b_ssc378de_gc8613_eth.bin`](https://github.com/themactep/thingino-firmware/releases/download/uvision-installer/installer-uvision_n801b_ssc378de_gc8613_eth.bin) |
| N803 | [`installer-uvision_n803_ssc378qe_imx415_eth.bin`](https://github.com/themactep/thingino-firmware/releases/download/uvision-installer/installer-uvision_n803_ssc378qe_imx415_eth.bin) |

```bash
sha256sum -c installer-<camera>.bin.sha256sum
```

A board without a file there has none yet: its profile is not in the tree, or the files have not been published since it came. The files are the same for every camera of a board, and need no newer build for a newer release: step 2 fetches that. To build one instead ([below](#building-the-installer)):

```bash
scripts/uvision-installer.sh <camera>
```

There is no way back after this step, so see first that step 2 has something to fetch: one of the `master-YYYY-MM-DD` [releases](https://github.com/themactep/thingino-firmware/releases) has to have a `thingino-<camera>.bin`; `sysupgrade -f` takes the newest that does. Without any, it stops before it touches the firmware, and the camera stays on the installer until a release has the board.

Upload the file on the firmware upgrade page of the camera's web interface, and leave the power on until the camera has restarted. It comes up in Thingino, under the vendor's U-Boot, and asks the network for an address again. The upgrade page may not find it by itself: look for the hostname `ing-...` in the router's list of clients ([The MAC address](#the-mac-address)).

If an MC camera comes back with the vendor's firmware, the file was ignored: its version strings do not hold the camera's board and hardware version. An N camera that is sent the wrong board's file does the same, by the file's own check; its serial console says which test failed.

### 2. The move to the release image

Log in over SSH as `root`, password `root`, and set a new one when asked. First copy the whole flash off the camera, from your computer. It is no way back to the vendor's firmware, but it holds what belongs to this unit: its loader, its partition table, and the vendor's U-Boot with its environment.

```bash
ssh root@<address> 'cat /dev/mtd$(sed -n "s/^mtd\([0-9]*\): .* \"all\"$/\1/p" /proc/mtd)' > flash-after-step-1.bin
```

The `all` partition is the whole 16 MB chip, and the copy is 16777216 bytes long.

Then, on the camera, with the network up:

```bash
sysupgrade -f
```

The installer looks for the release image in the `master-YYYY-MM-DD` prereleases, which have these boards. The `firmware-YYYY-MM-DD` releases come from another branch and do not.

It gives ten seconds to cancel, downloads the newest release for this camera's profile, checks its SHA-256, and moves the camera to it. The unit keeps its MAC address ([The MAC address](#the-mac-address)). The installer's settings are not carried over.

From a file of such a release instead, check it first: `sysupgrade` refuses a file that is cut short or not laid out for this flash, but not one with damaged contents or for another of these boards, and the bootloader is in it.

```bash
sha256sum -c thingino-<camera>.bin.sha256sum
```

With the image on an SD card, on the camera, where `sha256sum` must give the same sum again:

```bash
sha256sum /mnt/mmcblk0p1/thingino-<camera>.bin
sysupgrade -x /mnt/mmcblk0p1/thingino-<camera>.bin
```

Without a card, from your computer. Stop the streamer first to make room:

```bash
ssh root@<address> '/etc/init.d/S95prudynt stop 2>/dev/null; /etc/init.d/S96raptor stop 2>/dev/null'
ssh root@<address> 'cat > /tmp/thingino.bin' < thingino-<camera>.bin
ssh root@<address> 'sha256sum /tmp/thingino.bin'
ssh root@<address> 'sysupgrade -x /tmp/thingino.bin'
```

`-x` keeps the `sysupgrade` of the running build.

> [!WARNING]
> Do not cut the power during the move. From the first write until the restart, a camera that loses power does not start again: it needs the serial console, or a flash programmer once the bootloader is being written.

### The MAC address

No file on this page has a MAC address in it. The camera brings its own, and how depends on the family.

**MC family.** The vendor's U-Boot gives eth0 its address, step 1 leaves that U-Boot in place, and step 2 writes the address eth0 has into the environment of Thingino's U-Boot, where it stays.

| The vendor's environment has | eth0 gets | Step 2 |
|---|---|---|
| an address of the camera's own, as on most units seen | that address | keeps it |
| a default of SigmaStar's, or none | one the vendor's U-Boot makes from the chip's id, the same at each start | keeps it |
| the same, and the chip's id gives no usable address | a default | refuses, and writes nothing |

To see which one a camera has, look at eth0 after step 1. An address that starts with `f0:00:06` is the camera's own.

```bash
cat /sys/class/net/eth0/address
```

On a camera with an address made from the chip's id, do not wait for the upgrade page to come back to Thingino by itself after step 1: the camera can get a new lease. Look for the hostname `ing-...` in the router's list of clients, and not for the address on the label, if there is one: it is another. To use that one, set it before step 2:

```bash
jct /etc/thingino.json set eth.mac <address>
reboot
```

**N family.** The MAC address in the vendor's U-Boot environment is a shared default, the same in every unit; the unit's real address lives in a separate vendor config partition that Thingino does not read. The vendor's firmware has already applied the real address to eth0, so the installer's own script copies eth0's address — read while the vendor's firmware is still running — into the last block of the rootfs partition before it writes; Thingino's first boot reads it back and keeps it. The MAC is handled with no action on your part, and the camera keeps the address it had. If the camera comes up on a new address all the same, look for the hostname `ing-...` in the router's list of clients.

### Building the installer

`scripts/uvision-installer.sh` builds the camera's own profile with three differences:

- The kernel forces its command line. The vendor's U-Boot passes one for its own firmware.
- Thingino's U-Boot is left out, and with it a setting that would be fatal here: `fw_setenv` would write to the kernel's partition, which in the vendor's map holds the kernel, not the environment.
- The kernel has `CONFIG_SHMEM` and `CONFIG_TMPFS`, so that `sysupgrade` sees how much room `/tmp` has. Without them it downloads to an SD card only.

For an N board it adds one more file to the build: an init script that, on the first Thingino boot, reads the unit's MAC back from where the installer stashed it and sets `eth.mac`.

It builds from scratch each time, in `output/installer/`. The settings in `user/` are not used, but a `local.mk` at the top of the tree is. The build has to be in a git checkout. `BUILD_CHANNEL=firmware` in the environment makes the installer's `sysupgrade` look in the `firmware-` releases.

Do not use the full image (`thingino-<camera>.bin`) of this build for anything: it is laid out for neither step.

`scripts/uvisionpack.py` then packs the kernel and the rootfs into the vendor's format. The kernel's own flash map decides which of the two it writes:

- an `ANJOY888` file for the MC map, with version strings that hold the board's. `make --like vendor.bin` takes the strings from an upgrade file of the vendor's for the same camera and hardware version; `--kernel-version` and `--rootfs-version` give them by hand.
- an `ABUF` file for the N map, whose script writes the flash and carries the MAC. `--sensor` names the camera's sensor, which the script checks on the camera.

It refuses a kernel that does not force a command line of its own for one of the two maps, a damaged kernel, a rootfs that is cut short, a part larger than its partition, and version strings that name another SoC than the kernel's device tree (but for the MC800S5's 378DE). It does not check the memory sizes in an MC command line, or which build the rootfs is from: a release's rootfs would write its U-Boot settings over the kernel at its first start. `scripts/uvisionpack.py verify FILE` checks a file, the vendor's `ANJOY888` files too.

The `uvision-installer` workflow builds the file of every board whose profile is in the tree and, with `publish`, replaces those of the release.
