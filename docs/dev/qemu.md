# Running Images in QEMU

`scripts/qemu-dev` boots a thingino firmware image under the
[Ingenic QEMU fork](https://github.com/gtxaspec/qemu) and keeps it running
in the background, so a change can be tried without a camera. Each command
is a plain shell command with a plain exit status, so it works the same
typed by hand, run from a script, or used by a coding agent; nothing needs
a terminal or a person at the console. It only ever touches the emulated
camera.

For the automated test suite that runs on the same machinery, see
[`scripts/qemu-test/README.md`](../../scripts/qemu-test/README.md).

## Quick start

```bash
make GROUP=testing CAMERA=qemu_t31x_eth fast   # build a QEMU test profile
scripts/qemu-dev up qemu_t31x_eth              # boot it; returns at a root shell
scripts/qemu-dev sh -- 'cat /proc/cmdline'     # run a command on it
scripts/qemu-dev down                          # stop it
```

To watch a boot from its first line and type at it, stock firmware
included:

```bash
scripts/qemu-dev up dump.bin --soc t31l --console   # Ctrl-] detaches
```

## Commands

| Command | What it does |
| --- | --- |
| `images` | the built images under the output root, with their SoCs |
| `up CAMERA\|IMAGE` | boot an image; returns at a root shell (about a minute), or with `--console` attaches you from power-on |
| `sh [NAME] -- CMD` | run `CMD` on the camera; exits with its status |
| `sh [NAME] --script FILE [-- ARG...]`, `sh [NAME] -` | copy a local script (or the script on stdin) onto the camera and run it, text unchanged |
| `put [NAME] LOCAL REMOTE` | copy a file onto the camera (`REMOTE` may be a directory) |
| `get [NAME] REMOTE LOCAL` | copy a file off it |
| `log [NAME]` | the console output: `-n N` lines, `--boot` for all of the current boot, `-f` to follow |
| `reboot [NAME]` | reboot and wait for the shell; `--hard` resets the machine instead, `--uboot` stops at the U-Boot prompt, `--no-wait` returns at once |
| `uboot [NAME] -- CMD` | run a U-Boot command at that prompt and exit with its status; `uboot -- boot` goes on to Linux and waits for the shell |
| `wait [NAME]` | wait for the shell, after `up --no-wait` or `reboot --no-wait` |
| `send [NAME] -- TEXT` | type at the console, as a person would; see below |
| `monitor [NAME] -- COMMAND` | a QEMU monitor command, such as `info registers` |
| `gpio [NAME] [PIN[=0\|1] ...]` | the pins set up as GPIO, or drive an input from outside; see below |
| `gpio [NAME] --log\|--watch\|--serve` | every pin change, listed, followed or on a live page; `--vcd FILE` writes a waveform; see below |
| `isp [NAME]` | the ISP trace of a session booted with `up --isp-trace`: each frame's changes, `--at` a point's registers, `--diff` another session's, `--serve` a live page; see Video |
| `pwm [NAME]` | the PWM outputs: each change with its frequency and duty, `--vcd FILE` every edge, `--serve` a live page; see below |
| `adc [NAME] [CH[=SAMPLE] ...]` | the samples the ADC channels convert, or set one |
| `light [NAME] N`, `light [NAME] --ramp A B SECONDS` | the image sensor's scene light in percent, set or ramped; see Video |
| `ae [NAME]` | the guest's AE exposure and gain: the ISP's lines and `raptorctl rvd get-exposure`; see Video |
| `console [NAME]` | attach your terminal to the console; Ctrl-] detaches, `--all` prints everything since power-on first |
| `info [NAME]`, `ls`, `down [NAME\|--all]` | show, list (with each age, and a flag on stuck or orphaned ones) and stop sessions |

`NAME` can be left out while only one session runs. `images`, `ls`, `info`
and `up` print JSON with `--json`. `scripts/qemu-dev <command> --help`
lists every option.

## Booting

`up` takes a camera name, meaning its newest build under the output root
(`THINGINO_OUTPUT_ROOT_DIR` and `THINGINO_OUTPUT_DIR` are honoured, as they
are by make), or the path to any image: a release image, or a stock
firmware dump of 16, 32 or 64 MiB of NOR. The SoC comes from the build's
`.config`, or else from the SoC in the camera name; `--soc` overrides both,
and names it for a dump. The QEMU machine and SoC variant follow from it.
A release image of a real camera takes `--sensor MODEL` for the sensor its
defconfig names, and `--wifi-chip` for a Wi-Fi chip its name does not give
(see Video and Wi-Fi); `--sensor` is the way to wire a sensor, and the
`-- -device image-sensor,...` form is for what it cannot express.

QEMU is always the release `package/qemu-ingenic` pins. If the image's
build tree was built with that pin, its QEMU is used; otherwise the
release is downloaded once into `~/.cache/thingino/qemu-ingenic/` and
checked against the pinned hash. `--qemu` or `QEMU_BIN` points at another
binary. The release binary needs glib, pixman and libslirp on the host
(`libpixman-1-0 libslirp0` on Debian and Ubuntu).

Each `up` boots a fresh copy of the image's flash, and the image itself is
never written, so a rebuild is picked up by the next `up`. Running `up`
again for a session that is already up replaces it. Other options:

- `--keep` boots the flash as the last session left it, to test what
  survives a power cycle.
- `--sd card.img` puts an SD card in MSC0; that file is written in place.
  The slot's card-detect switch holds its pin low while a card is in,
  from power-on, so U-Boot sees the card too: the pin is `gpio.mmc_cd`
  in the camera's thingino.json, or for a stock image MSC0's in its
  kernel's device tree (the 4.4 kernels have one), else the pin of the
  SoC's reference board. `--sd-cd PB26` names another, `--sd-cd none`
  leaves every pin alone. QEMU wires the switch from ingenic-0.7.36 on,
  and `up` tells it the camera's pin (see SD card).
- `--wifi SSID:PASS` gives the camera its Wi-Fi chip and an access point to
  join (see Wi-Fi).
- `--portal` leaves the camera in its setup portal, with an emulated phone
  joined to it (see Wi-Fi).
- `--speaker speaker.wav` records the camera's speaker, and `--mic` sets
  what its microphones hear (see Audio).
- `--tap DIR` writes every stream the camera's encoders code to DIR, to
  play while it runs (see Video).
- `--riscv` runs the SoC's RISC-V core beside it, for stock firmware that
  boots fast with one (see Fast boot).
- `--uboot` stops at the U-Boot prompt instead of booting Linux.
- `--no-wait` returns as soon as QEMU runs; `wait` logs in later.
- `--console` attaches your terminal to the console with all of the
  boot, from the first line the SPL prints; for a stock image, which
  qemu-dev cannot log into, this is how to watch it.
- `--ram MB`, `--machine NAME`, `--variant NAME` override the RAM, the
  QEMU machine and the SoC variant that follow from the SoC; `--net none`
  gives the camera no network at all; `--password` is the root password
  when the build's is not the default `root`.
- `--timeout SECONDS` is how long `up` waits for the shell (300 by
  default). A first boot with `--wifi` takes two minutes or more, as the
  camera is set up and rebooted once.
- Anything after `--` goes to QEMU as it is; `-- -bios ROM` runs the
  SoC's real bootrom (see Booting through the real bootrom).

A SPI NAND image (its boot header says so) boots with a 128 MiB
GigaDevice GD5F1GQ5UE for its flash, a chip the SPL, U-Boot and Linux of
thingino's and Ingenic's NAND builds know. The flash copy is padded to the
whole chip, erased, for the UBI volumes to grow into.

## Booting through the real bootrom

By default QEMU puts the SPL of the flash image straight into RAM and runs
it, as if the chip's bootrom had already done its work. With the SoC's own
bootrom the machine starts as the chip does: the 32 KiB ROM runs at the
reset vector, reads the boot-select pads, loads the SPL from the medium
they name, checks its signature when secure boot is fused on, and jumps to
it. That tests an image's layout, the medium an SPL was written for, and
the state the ROM leaves behind (clocks, pads, caches).

`up` has no option for it: the ROM is a QEMU option, so it goes after `--`,
with the strap that picks the boot medium:

```bash
scripts/qemu-dev up qemu_t31x --soc t31x -- \
    -bios t31x_bootrom.bin -global ingenic-gpio.in-pc=0xfffffffd
```

The ROM is Ingenic's code and is not shipped: use a dump of your own
chip's. One ROM serves a die, so every T31 variant shares one, while the
T30L and T30X, and the T40NN and T40XP, differ. QEMU has `-bios` from
ingenic-0.6.11 on; the fork's `contrib/ingenic/README.md` ("Boot ROM and
secure boot") has the rest. `up` waits for the shell as usual, a ROM boot
took 40 to 60 s here, and every other command works on the session.

The medium is the boot-select strap, PC[1:0] (PE[1:0] on the T10 and T20).
The model reads every pad high unless told otherwise:

| Strap | `-global` | Boots from |
|---|---|---|
| PC[1:0] = 01 | `ingenic-gpio.in-pc=0xfffffffd` | SPI NOR |
| PC[1:0] = 00 | `ingenic-gpio.in-pc=0xfffffffc` | the SD card in MSC0 (`--sd`) |
| nothing set | | USB boot |

The T10 and T20 want `-global ingenic-gpio.pinval=0xfffffffd` (every
port's pads at once) instead: with `in-pe` they did not boot. With a strap
the ROM finds nothing behind, `up` stops after 30 s with "printed nothing
on UART0 or UART1".

What went through the ROM to a shell or a U-Boot prompt, with the QEMU
that qemu-dev fetches (ingenic-0.7.38):

| SoC | SPI NOR | SD | USB | SPI NAND |
|---|---|---|---|---|
| T20, T21, T23, T30, T31, T32 | yes | yes | scripted | not tried |
| T10, T40 | yes | yes | not tried | not tried |
| T41, A1 | yes | yes | ROM waits | not tried |
| T33 | not tried | not tried | not tried | not tried |

NOR was run on every SoC above but the T33, with thingino's `qemu_*`
test images. SD was run again on the A1 only; the others booted from SD on
the QEMU of the time (ingenic-0.6.11 on for the T32, T40, T41 and A1, the
T10 to T31 from ingenic-0.6.25). The T33L's flash boots through its ROM as
the README describes, and that ROM also takes an SPL over Ethernet
(ingenic-0.7.25 on); neither was tried through `up`.

- **SPI NOR.** The image `up` copies is what the ROM reads, with the NOR
  strap. A thingino image boots to its shell.
- **SD.** The card needs an SD-boot U-Boot image, its SPL at the card's
  first sector (`dd if=IMAGE of=card.img conv=notrunc`), and `--sd card.img`
  with the SD strap. A NOR image on a card does not boot (tried on the
  T23, T31 and T41).
- **USB.** The ROM runs its USB boot, but nothing on the host can reach
  it: the release has no usbredir or USB pass-through, and `thingino-dfu
  -l` and the cloner see no device. On the XBurst1 SoCs the DWC2 model
  plays the host itself, as a fixed script that enumerates the ROM and
  sends it a two-instruction SPL spinning at 0x80001000, where the session
  ends (the "scripted" ones). The T41 and A1 ROMs wait
  for a host that never comes. It exercises the ROM and is no way to try
  thingino-dfu or the cloner, which need a camera.
- **SPI NAND.** `up` runs a NAND image on its GigaDevice chip; through a
  ROM it was not tried.

Secure boot stays off unless the eFuse is set, with `-global
ingenic-t31.efuse-security=` and `efuse-keyhash=` (`ingenic-t40.` on the
T40 and T41), as the README says: a key hash that does not match, or a
signature byte flipped, makes the ROM refuse the SPL.

## Getting in

Commands run on the serial console, as they would over a board's UART: on
every image, during failsafe, and with the network down or being
reconfigured. Standard output and standard error arrive together, and a
kernel message printed meanwhile lands in the output too.

When the image has a wired interface, the camera's SSH, HTTP and HTTPS are
also forwarded to ports on 127.0.0.1, and `put` and `get` use SSH with a
key the session installs, which is far faster than the console. `info`
prints the ports, the web UI address with its login, and an ssh command
line for your own use. Images without a wired interface cannot be
reached from the host unless they come up on Wi-Fi (`--wifi`), so files
go over the console too: a few seconds per 100 KB instead of well under a
second, still binary-safe and checked with md5sum. A copy that arrives
wrong is repeated, three times at most, then `put` and `get` fail. Kernel
messages that land in the middle of it are allowed for.

## SD card

A vendor kernel does not look for a card until the slot's card-detect
switch says one is in. From ingenic-0.7.36 on QEMU wires that switch, for
a machine started with a card, to the pin of the SoC's reference board,
low while a card is in:

| SoC | Pin | QEMU's property |
|---|---|---|
| T10, T20, T23, T30, T31 | PB27 | `ingenic-t31.sd-cd` |
| T21 | PB20 | `ingenic-t31.sd-cd` |
| T32, T33 | PB28 | `ingenic-t31.sd-cd` |
| T40 | PC6 | `ingenic-t40.sd-cd` |
| T41 | PB27 | `ingenic-t40.sd-cd` |
| A1 | PC11 | `ingenic-a1.sd-cd` |

Many cameras have the switch elsewhere and the reference pin on
something else: dml16_z533 (T41) detects its card on PB26 and has its
reset button on PB27. So `up --sd` always names the pin it knows for the
camera (`-global ingenic-t40.sd-cd=PB26`), from `--sd-cd`, thingino.json
or the device tree as under Booting, and `sd-cd=none` for `--sd-cd none`
and for a switch that reads high with a card in. Only an image it knows
no pin for, a stock 3.10 firmware as a rule, gets the reference board's,
and `up` says so.

The switch follows the card, so a card can be taken out and another put
in while the camera runs:

```bash
scripts/qemu-dev up wyze_cam4_t41nq_os04d10_atbm6062s --sd card.img
scripts/qemu-dev monitor -- eject sd0
scripts/qemu-dev monitor -- change sd0 other.img raw
```

With QEMU ingenic-0.6.17 to ingenic-0.7.35 `up` holds the camera's pin
low itself for as long as the session runs: the camera sees the card from
power-on, but never sees it leave, and an image with no known pin needs
`--sd-cd`. With an older QEMU still, insert the card with `gpio` once
Linux is up.

## Wi-Fi

`--wifi SSID:PASS` adds the camera's Wi-Fi chip to the machine, with a
WPA2 access point of that SSID and passphrase behind it, and sets the
camera up to join it:

```sh
scripts/qemu-dev up wyze_cam3_t31x_gc2053_atbm6031 --wifi thingino:thingino123 \
    --sensor gc2053
```

The chip comes from the build's `.config`, or from the camera name for a
release image; `--wifi-chip` overrides both. AltoBeam's ATBM60xx chips
are emulated, on SDIO (atbm6031, atbm6031x, atbm6041, atbm6062s,
atbm6162s) and on USB (atbm6012b, atbm6012bx, atbm6032, atbm6132u, atbm6062u, atbm6062cu,
atbm6132cu, atbm6132cu-6162), and Realtek's RTL8189FS, RTL8189ES and
RTL8192FS on SDIO (rtl8189fs, rtl8189es, rtl8192fs; cameras named
rtl8189ftv and rtl8189etv) and RTL8188FU, RTL8188EUS and RTL8733BU on
USB (rtl8188fu, cameras named rtl8188ftv; rtl8188eu, cameras named
rtl8188eu and rtl8188eus; rtl8733bu, cameras named rtl8731bu, rtl8731
and rtl8131bu), the Broadcom/Synaptics BCM43438 of the syn4343 package
on SDIO, iComm-semi's SSV6155P on USB (cameras named ssv6155 and
ssv6155p, and the SSV6256P ones, whose driver is the same), SSV6355 on
USB (ssv6355) and SSV6158 on SDIO (ssv6158), AICSemi's AIC8800D80 on USB
(the aic8800 package's AIC8800D80 USB model, and cameras named aic8800u;
an AIC8800D40, which its driver takes for one, too) and on SDIO (cameras
named aic8800d40), AIC8800DC and AIC8800DW on USB (aic8800dc, aic8800dw)
and the plain AIC8800 on USB (cameras named aic8800d), and MediaTek's
MT7601U on USB (mt7601u; cameras named mt7601, mt7601u and mt7601sta),
WuQi's WQ9001 on USB (wq9001; its own access point is wlan1),
HiSilicon's Hi3881 on SDIO (hi3881; its access point is ap0),
Huge-IC's TXW901U on USB (txw901u), HiSilicon's WS73V100 on USB
(ws73v100), Seekwave's SWT6621S on USB (swt6621s), Ralink's RT5370 on
USB (rt5370, the in-tree rt2800usb driver) and ZTop's ZT9101 on USB
(zt9101; cameras named zt9101uv20 and zt9101uv30). QEMU has the
first of them from ingenic-0.6.16 on and the AIC8800 variants,
RTL8188EUS, RTL8733BU, MT7601U, WQ9001, Hi3881, TXW901U, WS73V100 and
SWT6621S from ingenic-0.6.19 on, and the ATBM6031X, RT5370 and ZT9101
from ingenic-0.7.44 on. A Hi3881 image
needs a driver that terminates split_cmd_paras' copy and registers its
management frames without P2P: without those it reboots in a loop as a
station and its setup portal never comes up. A WS73V100 image needs a
driver that vmallocs its firmware for the sha256 check and keeps the AP
SME flag on 3.10.14: without those its radio never comes up on a 31 MB
kernel and its setup portal never comes up. The Aobocam A12 (T23DL,
TXW901U) gives its kernel
22 MB: with the radio up it pages from flash all the time and boots
several times slower than its siblings, so give `up` a longer
`--timeout`. `up` stops with a message when the QEMU it uses has no
model for the chip, and `--qemu` picks one that has. atbm6132cu-6162 is
the 6132CU part paired with Bluetooth, on USB id 0x6162: a build with
`BR2_PACKAGE_WIFI_ATBM6132CU_6162` gets it, a release image of such a
camera only with `--wifi-chip`, though its driver takes either id.

atbm6031x is the ATBM6031X with its Bluetooth controller, for a build with
Bluetooth or a release image whose name ends in `_ble`; without it such a
camera gets atbm6031. QEMU has a phone that sets the camera up over BLE:
`--wifi <ssid>:<passphrase> --no-wait` puts the network on the air and
leaves the camera unconfigured, and after `--`
`-global atbm6031x.ble-phone-ssid=<ssid>` and
`-global atbm6031x.ble-phone-psk=<passphrase>` give the phone the network
to hand over.

The ATBM6441 and ATBM6461 of the battery cameras (atbm6441: jooan_s7u;
atbm6461: wansview_a1, cinnado_b6) are emulated from ingenic-0.7.35 on,
and from ingenic-0.7.36 on as their firmware behaves. That firmware joins
the network itself: thingino hands it the SSID and passphrase at boot
(`atbm_iot_cli` on the 6441, `mcu_test` on the 6461) and runs no
wpa_supplicant. The chip takes the DHCP lease too and reports the address
in its connect event, and thingino puts that address on wlan0. The model
leases from the DHCP server of the user network `up --wifi` puts behind
the access point, so the camera ends with an address as on any other
chip; without a DHCP server the chip reports no connection at all, as on
a camera. With ingenic-0.7.35 the model joins but reports no address: a
6461 camera then leases one itself, and a 6441 camera stays without one,
which `up` says. The 6441 is the camera's MCU as well, on the SoC's
UART0: `up` wires that UART to the model, which answers pir_daemon's
power requests (the battery is the model's `battery=` and `battery-mv=`),
so the console of such a camera is UART1 only. thingino has no setup
portal on the 6441, and `--portal` refuses it; on the 6461 the emulated
phone does not get through to the portal. The 6461's `mcu_test` and
`atbm6461-battery` commands are answered by the model (version `qemu`).

The ATBM6461 is also the MCU that switches the SoC on, and its master
watchdog resets the SoC 12 s later unless the image has stopped it by
then; QEMU has it from ingenic-0.7.36 on. thingino stops it about 8 s
into a boot, and a boot under QEMU is not held to the camera's pace: an
image's first cold boot takes longer there and is reset once before it
gets that far. So `up` turns the watchdog off (the model's
`mcu-wdt-ms=0`), and `up --mcu-wdt` leaves it as on the camera: 12 s,
then a reset of the whole machine.

With ingenic-0.7.36, jooan_s7u (`--sensor sc2336,address=0x32`) joins
and is reached over its Wi-Fi. wansview_a1 does not get that far with a
master image: its prebuilt atbm6461 driver expects a kernel with
`CONFIG_XFRM` and faults on the first frame it receives. On a kernel
built with it the chip joins, but `up --wifi` can stop at
`wlan configure`, as that image does not let a file be created in /etc,
and S38wpa_supplicant does not take the chip's lease when its last byte
is below 16 (the user network's first, 10.0.2.15, is) and asks udhcpc
instead. cinnado_b6 and the ATBM6041 have not been run with a thingino
image.

thingino reads its Wi-Fi mode once, at boot, so the first `up` of a
camera that was not set up for the SSID runs `wlan configure` and reboots
it onto the access point; with `--keep` it is set up already. That first
`up` takes two minutes or more. The camera then scans, associates,
completes the WPA2 handshake and takes a DHCP address as it would at
home. SSH, HTTP and HTTPS are then forwarded over the Wi-Fi, and `put`
and `get` go over SSH. A wrong passphrase fails the handshake as a real
access point does: `wpa_state` stays at `SCANNING`, dmesg shows
"deauthenticated ... (Reason: 15)", and logread shows nothing. `wlan
reset` and a reboot put the camera back in its setup portal, at
172.16.0.1.

A camera with a wired port too stops its Wi-Fi at boot when the port has a
link, so `--wifi` and `--portal` start it with the cable out (the
camera's Ethernet is the QEMU network `n0`, its Wi-Fi `w0`). Plug the
cable in once it is up:

```sh
scripts/qemu-dev monitor -- set_link n0 on     # `off` pulls it again
```

On the image tried, eth0 then took an address and the Wi-Fi stayed
associated, the wired route preferred. Both up from power-on cannot be
had: with the cable in at boot the camera never starts its Wi-Fi (`up
--wifi --no-wait` followed at once by `monitor -- set_link n0 on` left it
with eth0 only). For Ethernet only on such an image, run `up` without
`--wifi`: the camera has no Wi-Fi chip and the cable is in.

`--portal` tests the setup portal instead: the camera keeps its
first-boot Wi-Fi mode, an access point of its own, and an emulated phone
joins it. The forwards go through the phone, so the web address `up`
prints is the portal, and SSH reaches the camera too; when SSH cannot
get through the phone, `up` says so and files go over the console. The
MT7601U cameras' portal takes a passphrase, as their driver runs no open
access point (package/wifi/wifi.mk), and `up` gives the phone that one.
With `--wifi`, the portal's scan lists that network and can set the
camera up on it:

```sh
scripts/qemu-dev up wyze_cam3_t31x_gc2053_atbm6031 --portal --wifi thingino:thingino123 \
    --sensor gc2053
```

Saving in the portal reboots the camera; the next command logs in again,
and once the camera has joined, the forwards move onto that network.

## Commands, files and reboots

`sh` runs its command the way `ssh` does: the words after `--` are joined
and run by the camera's `/bin/sh`, so quote what the camera should see.
It exits with the command's status, 124 when `--timeout` (120 s by
default) runs out, and 255 when the camera resets under the command.

A script goes over untouched, so nothing in it needs escaping for the
host shell: `sh --script fix.sh -- ARG...` copies the file onto the camera
and runs it with the words after `--` as its arguments, and
`sh - <<'EOF' ... EOF` runs the script on stdin. A script that starts with
`#!` runs under that interpreter, else under `sh`.

Reboot with `reboot`, which waits until the camera is back at a shell.
When the camera resets on its own, from a crash, a watchdog or a `reboot`
run through `sh`, the next command waits for the new boot and logs in
again. A session left at the U-Boot prompt says so and refuses `sh`;
`uboot -- boot` or `reboot` gets it back to Linux.

## Driving the console

Everything a person would do at the console can be done with `send`. It
types its text exactly as given (`\n` is Enter, `\xHH` any byte,
`\x03` Ctrl-C) and prints the last 40 lines the console shows after it;
the rest is in `log`. `--expect` waits for a pattern in that output and
exits 124 if it never comes, `--after` waits for one before typing, and
`--repeat` types the text again every so many seconds until `--expect`
matches.

```bash
# answer a program's questions
scripts/qemu-dev send --expect 'name\? $' -- 'printf "name? "; read x; echo "got $x"\n'
scripts/qemu-dev send --expect 'got bob' -- 'bob\n'

# thingino's failsafe mode: press f once the kernel starts
scripts/qemu-dev reboot --no-wait
scripts/qemu-dev send --after 'Starting kernel' --repeat 0.3 --expect 'Failsafe mode' --timeout 120 -- f

# stop at U-Boot by hand, then go on with uboot
scripts/qemu-dev reboot --no-wait
scripts/qemu-dev send --after 'U-Boot SPL' --repeat 0.1 --expect '(=>|#) $' -- '\x03'
scripts/qemu-dev uboot -- printenv bootcmd
```

Ctrl-C stops autoboot in U-Boot and clears a half-typed line at the shell
prompt, but it cannot stop a running command: the console is not the
shell's controlling terminal. A command started with `send` holds the
console until it ends. `sh` commands are ended by a timeout on the camera
itself, so the console always comes back. Start long-running jobs with
their output redirected (`daemon >/dev/null 2>&1 &`), or it lands in the
output of later commands.

`monitor` reaches QEMU itself: `info registers` shows where a hung guest
is, `set_link n0 off` and `set_link n0 on` pull and replug the network
cable, `stop` and `cont` pause and resume the machine, `system_reset` is
the reset button and `gdbserver` starts a gdb stub.

## Pins and the ADC

The camera's GPIO pins behave as on the silicon: an output reads back
what the camera drives, and an input reads what is driven onto it from
outside, high until a test says otherwise. `gpio` lists the pins set up
as GPIO with their mode and level, shows the pins named, or drives
inputs. A pin is `PB14` or its Linux GPIO number (`46`). Driving a pin
fires its interrupt as the hardware would, so a button press or a card
insertion reaches the camera's drivers. Pins no test has driven never
interrupt.

```bash
scripts/qemu-dev gpio                  # what the camera has set up
scripts/qemu-dev gpio PB28=0           # press a button wired to PB28 (active low) ...
scripts/qemu-dev gpio PB28=1           # ... and let go
scripts/qemu-dev gpio 50=0             # assert a card-detect pin, by GPIO number
```

`adc` does the same for the SADC's eight channels: `adc 0=150` makes
channel 0 read 150 of 4095, a dark room to a photoresistor (raptor's
`ric` reads one in its adc trigger mode). Every channel starts at 2025.

`gpio --log` lists every pin change since the session came up: when, the
pin, what it was and now is, and the guest PC that changed it (`ext` when
it was driven from outside). `--watch` goes on printing changes as they
happen, and `--vcd FILE` writes them as a waveform for PulseView or
GTKWave, where a pin in a device function reads `z`. A device function
is named from Ingenic's pinout sheet for the SoC, or its datasheet where
there is no sheet; the T20, the T10 die with other clocks, uses the T10
datasheet with the names its reference schematic adds
(`scripts/qemu-test/make-pin-tables.py` makes the tables). The T10, T21
and T30 datasheets don't number the functions. The vendor kernels, the
T21's and T30's PWM pads as measured on the chips, and the order the
datasheets list them in fix most numbers; a name ending in `?` has a
guessed one.
Sessions log pin changes from QEMU ingenic-0.6.15 on.

```bash
scripts/qemu-dev gpio --log
#  12.041784  PA18   18  reset state -> out 1  0x80017874
#  72.061851  PB28   60  in 1 -> in 0  ext
scripts/qemu-dev gpio --vcd boot.vcd
scripts/qemu-dev gpio --serve          # http://127.0.0.1:<port>/
```

`gpio --serve` puts the same on a live page: the SoC's pins in its
layout, coloured by what each is and flashing as it changes, a timeline,
the changes as they come, the console, and for a pin its functions, its
history and buttons that drive it from outside. The page can also set an
ADC channel and pause the machine.

The PWM outputs, the timer unit's channels and (T32, T33, T41, A1) the
PWM block's, are logged too, from the QEMU that traces them on, and read
with the fork's `pin-trace.py`: each change with its frequency and share
of time high, every edge as a waveform, or a live page. An IR LED's
brightness is its output's duty. A pad carries its channel only in the
pad's PWM function: the T21's PWM6 is PC15's function 1, as on the chip,
from QEMU ingenic-0.7.36 on (function 0 before).

```bash
scripts/qemu-dev pwm
#  48.224695078  pwm0     263.214 Hz, 37.5% high, now 0, an edge in 2372209 ns  0x55ecd7c0
#  49.269497394  pwm0     263.214 Hz, 62.5% high, now 0, an edge in 1396908 ns  hw
scripts/qemu-dev pwm --vcd pwm.vcd
scripts/qemu-dev pwm --serve           # http://127.0.0.1:<port>/
```

## Video

The emulated camera streams once its session has the camera's image
sensor: give it after `--`, and the SoC's ISP and video encoder do the
rest, so raptor streams as it does on the board. Every T-series SoC and
the T40 and T41 stream from QEMU ingenic-0.6.14 on (the T31, T40 and T41
from ingenic-0.6.12).

```bash
scripts/qemu-dev up qemu_t31x_eth -- -device image-sensor,model=gc2053,bus=i2c0
```

The test profiles' sensors:

| Profile | After `-device image-sensor,` |
| --- | --- |
| `qemu_t10n` | `model=jxh42,bus=i2c0` |
| `qemu_t20x` | `model=jxf22,bus=i2c0` |
| `qemu_t21n` | `model=sc2232h,bus=i2c0` |
| `qemu_t23n` | `model=sc2336,bus=i2c0` |
| `qemu_t30x` | `model=sc4236,bus=i2c0` |
| `qemu_t31x*` | `model=gc2053,bus=i2c0` |
| `qemu_t32nq` | `model=cv8001,bus=i2c0` |
| `qemu_t40nn*` | `model=imx307,bus=i2c1` |
| `qemu_t41nq` | `model=gc4023,bus=i2c0` |

A real camera's image takes the sensor its defconfig names
(`BR2_SENSOR_1_NAME`). From QEMU ingenic-0.6.16 the fork has a model for
the sensor of every one-sensor camera, at the I2C address its driver
probes, and its `contrib/ingenic/README.md` lists them with the sensor's
options; the imx327 of the T23, T30 and T31 drivers answers at 0x36, so
give it `address=0x36`. Give it the sensor even when video is not the
point: without one, the vendor ISP driver can oops as the streamer
starts and hold up the boot. The sensor sees colour bars that a white
stripe crosses every two seconds.

`up --sensor MODEL` does the wiring: it adds `-device image-sensor,
model=MODEL,id=sens` on the SoC's sensor bus (`i2c1` on the T40, `i2c0`
elsewhere; options after the model, as in `--sensor imx327,address=0x36`,
go to the device), and once the shell is up runs `fw_setenv sensor MODEL`
(raptor already runs on it since the boot: the image loads the module of
the sensor it was built for). `light` then changes the scene as the sensor
sees it, and `ae` shows what the guest's AE made of it:

```bash
scripts/qemu-dev up qemu_t31x --sensor gc2053
scripts/qemu-dev light 20                  # dusk
scripts/qemu-dev light --ramp 100 5 60     # a minute of sunset, in the model
scripts/qemu-dev ae
```

A camera with two sensors takes both, the second with `input=1`, which
mirrors its scene so that a stream shows which sensor sent it. The eufy
T8416 (T40) streams both from QEMU ingenic-0.6.22 on, and a T23 behind a
MIPI switch such as the jooan W8U from ingenic-0.6.24 on, given the
switch's GPIO; its sensors take turns, each at half the rate given. The
W8U's profile needs no `[mipi_switch]` in raptor: tx-isp has the VIC flip
the switch.

```bash
scripts/qemu-dev up eufy_t8416_t40xp_sc830_aic8800d40 -- \
    -device image-sensor,model=sc830ai,bus=i2c1 \
    -device image-sensor,model=sc3338,bus=i2c3,address=0x32,input=1
scripts/qemu-dev up jooan_w8u_t23n_sc2336_atbm6132u -- \
    -device image-sensor,model=sc2336p,bus=i2c0,fps=30 \
    -device image-sensor,model=sc2336p,bus=i2c0,address=0x32,input=1,fps=30 \
    -global ingenic-t31.mipi-switch=7
```

A recording and a snapshot can be fetched from any image, wired or not.
`ringdump main -i` asks for a key frame and the recording starts with
it, give or take a frame or two that the player skips; `ringdump sub`
is the second stream:

```bash
scripts/qemu-dev sh -- 'ringdump main -i; ringdump main -d -s -n 60 > /tmp/main.h264'
scripts/qemu-dev sh -- 'ringdump jpeg0 -d -s -n 1 > /tmp/snap.jpg'
scripts/qemu-dev get /tmp/main.h264 main.h264
scripts/qemu-dev get /tmp/snap.jpg snap.jpg
ffplay main.h264
```

The emulated encoders can also write every stream themselves, from any
image, stock firmware included, with nothing changed in the camera:
`--tap DIR` (QEMU ingenic-0.7.11 on) gives each stream a file in DIR,
named for its encoder and its order (`avpu-0.h264` the T31's first,
`helix-1.h264` a T23's second, `.h265` and `.mjpg` the rest), which
grows a picture at a time from its first key frame:

```bash
scripts/qemu-dev up qemu_t31x --tap /tmp/tap
ffplay -f h264 -follow 1 -i file:/tmp/tap/avpu-0.h264
```

A FIFO made at a stream's path before it starts (`mkfifo
/tmp/tap/avpu-0.h264`) is written instead; the camera never waits for
a slow player, which skips to the next key frame. The QEMU fork's
contrib/ingenic/README.md ("Stream tap") has the details.

The ISP's own pictures, ahead of any encoder, can be written the same
way (QEMU ingenic-0.7.12 on): each channel's picture as a YUV4MPEG2
stream, `isp-<pipe>-<chan>.y4m`, and the raw Bayer frame each VIC takes
from the sensor, `raw-<n>-<W>x<H>-<pixfmt>.raw`. Give the ISP's
`x-frame-tap` after `--` (on a T10 or T20, and for a T30's raw frame,
it is `ingenic-t20-isp.x-frame-tap`):

```bash
scripts/qemu-dev up qemu_t31x -- -device image-sensor,model=gc2053,bus=i2c0 \
    -global ingenic-isp.x-frame-tap=/tmp/frames
ffplay -follow 1 -i file:/tmp/frames/isp-0-0.y4m
```

At 1080p a channel's file grows by 3 MB a frame, so for more than a few
seconds make a FIFO at its path first. The QEMU fork's
contrib/ingenic/README.md ("Frame tap") has the details.

With the main stream over IVDC (`direct_mode=1` in
`/etc/modules.d/20-isp`, `ivdc = true` under `[stream0]` in
`/etc/raptor.conf`), the snapshot comes from the second stream as
`jpeg1`, and the OSD has to be the ISP's (`isp_osd = true` under
`[osd]`): the frames reach libimp with no buffer, at physical address 0,
and the IPU's OSD writes over the kernel there. The T23's driver drops a
picture its encoder starts too late (`valid_data_line` in dmesg), which
a busy guest does as the streamer starts; the stream then predicts from
the wrong rows until its next IDR.

An image with a wired interface can be watched live over RTSP: `--fwd`
forwards a camera port, and `info` shows where it went.

```bash
scripts/qemu-dev up qemu_t31x_eth --fwd 554 -- -device image-sensor,model=gc2053,bus=i2c0
scripts/qemu-dev info                  # forwards 34399 -> 554
ffplay -rtsp_transport tcp rtsp://thingino:thingino@127.0.0.1:34399/ch0
```

From QEMU ingenic-0.6.23 on, `up --isp-trace` has the ISP and the image
sensor trace what a driver programs and what the hardware does with it:
register writes by name and the PC behind each, shadow-port pairs as the
registers they set, frames, interrupts, channel buffers, why the VIC
waits, and the sensor's register writes, gain and exposure (the T10's,
T20's and T30's Apical ISP too). `isp` reads the trace with the fork's
`isp-trace.py`, which comes with that QEMU:

```bash
scripts/qemu-dev up qemu_t31x_eth --isp-trace -- -device image-sensor,model=gc2053,bus=i2c0
scripts/qemu-dev isp                     # each frame's events, then what it changed
scripts/qemu-dev isp --at frame:30       # the registers as frame 30 starts
scripts/qemu-dev isp --serve             # the registers on a live page
scripts/qemu-dev isp mine --diff stock   # where two sessions' registers differ
```

`--diff` compares two sessions' registers at a point (as the VIC starts,
unless `--at`), a driver of your own against the stock one, rather than
the order they were written in. The trace is the session's `isp.log`,
which `down` deletes; the fork's `contrib/ingenic/README.md` lists the
events and `isp-trace.py`'s options, which `isp` passes on after `--`.

If rvd logs `IMP_FrameSource_EnableChn(0) failed` or exits after
`enc_create_channel`, the image keeps too little memory for video (`rmem`
on the kernel command line). Give it more and reboot:

```bash
scripts/qemu-dev sh -- 'fw_setenv osmem 64M@0x0; fw_setenv rmem 64M@0x4000000'
scripts/qemu-dev reboot
```

That is for an XBurst1 SoC with 128 MB, which test images built before
the 128 MB profiles got 64 MB of rmem need. The T40 and T41 keep 8 MB of
nmem at the top: `osmem 56M@0x0` and `rmem 64M@0x3800000`. A 64 MB T21
image built before `qemu_t21n` got 22 MB of rmem needs `osmem 42M@0x0` and
`rmem 22M@0x2a00000`.

A `qemu_t30x` image built before its profile set a 150 MHz ISP clock runs
the ISP at 90 MHz, too slow for the sc4236's line rate: the ISP drops every
frame, as a T30X does. Give it the clock and reboot:

```bash
scripts/qemu-dev sh -- "echo 'tx_isp_t30 isp_clk=150000000' > /etc/modules.d/20-isp"
scripts/qemu-dev reboot
```

The encoders run on the host CPU, so a 4K stream may run below the
sensor's frame rate.

## USB webcam mode

From QEMU ingenic-0.7.12 a PC can sit on the camera's USB port: the
fork's `dwc2-uvc-host` enumerates the camera's webcam gadget (g_webcam,
fed by raptor's rwc), streams each format it is given in turn and saves
the frames as the camera sent them, `uvc-0.mjpg`, `uvc-1.h264` and so on,
in a directory. The `qemu_t31x_webcam` profile builds such a camera:

```bash
make GROUP=testing CAMERA=qemu_t31x_webcam fast
scripts/qemu-dev up qemu_t31x_webcam -- -device image-sensor,model=gc2053,bus=i2c0 \
    -device dwc2-uvc-host,x-out=/tmp/uvc,x-format=mjpeg+h264,x-frames=20
ffplay /tmp/uvc/uvc-1.h264
```

`x-frames` is the frames saved of each format (5 by default). qemu-test
runs the profile's `webcam` suite, which decodes them and compares them
with the pictures the encoder stream tap saw. Only bulk streaming is
emulated. The profile runs its sensor at 5 fps: at 25 fps some H.264
pictures leave the camera with another picture's slice header (libimp or
rvd overwrite it before rwc copies the stream), so now and then one does
not decode.

## Audio

The SoC's audio controller and codec are emulated, as is the digital
microphone of the T30, T31, T32, T33, T40 and T41, so rad and rac record
and play as on the board. `--speaker` says where the speaker plays: a WAV
file, or a host audio backend such as `pa`, `pipewire` or `alsa` to hear
it live, when the QEMU has that driver (`qemu-system-mipsel -audiodev
help`; the fork's release builds have none of them, only WAV files).
`--mic` says what the microphones hear: a test tone, `tone[:HZ[:DBFS]]`
(1 kHz at -20 dBFS by default), a 16-bit PCM WAV file to loop, or `host`,
the input of the `--speaker` backend. With `--mic` alone the speaker
plays to nowhere.

```bash
scripts/qemu-dev up qemu_t31x_eth --speaker speaker.wav --mic tone:1000
scripts/qemu-dev sh -- 'rac beep -f 440 -d 3000'
```

libimp adds 10 dB of gain of its own at raptor's default volume, so the
default tone records at -10 dBFS. The microphones need QEMU
ingenic-0.6.12, the A1's audio ingenic-0.6.20.

## Fast boot

Stock firmware built with Ingenic's fast-boot SDKs (Zeratul, and Tassadar
for the T32 and T33) runs the camera's first exposure on the SoC's small
RISC-V core while Linux loads, and Linux takes it over from there.
`--riscv` runs that core's firmware in the `qemu-system-riscv32` beside
the session's QEMU (the fork's Linux and macOS releases ship one from
ingenic-0.6.18), linked to it over a socket in the session's directory;
it ends with the session, and `info` shows its log. The T23, T31, T32,
T33, T40, T41 and A1 have a core; the T10, T20, T21 and T30 have none.
thingino's own images do not use it. A T23 or T31 Zeratul kernel takes
the camera over from the core without hanging on the VIC and ISP
interrupts from QEMU ingenic-0.7.36 on.

```bash
scripts/qemu-dev up stock.bin --soc t31zx --riscv --console -- \
    -device image-sensor,model=sc5235,bus=i2c0
```

## Iterating on a package

A package change can be tried without building and booting a new image:

```bash
make GROUP=testing CAMERA=qemu_t31x_eth rebuild-thingino-raptor
scripts/qemu-dev put output/<branch>/qemu_t31x_eth-<kernel>-<libc>/target/usr/bin/rsd /usr/bin/
scripts/qemu-dev sh -- '/etc/init.d/S31raptor restart'
```

Files put on the camera live in its overlay, so they survive `reboot`, and
the next `up` without `--keep` starts clean again.

## Sessions

Each session is one QEMU process with its own flash copy, console logs,
QMP socket and SSH key, kept under `$XDG_RUNTIME_DIR/thingino-qemu-dev/`
(`QEMU_DEV_DIR` moves it), plus a small relay that holds the console open
for as long as QEMU runs: QEMU stops reading a console pty for up to a
second each time its last reader closes it, which would slow every
command. Sessions are named after the camera; `--name`
runs two of the same. With more than one session up, give the name first:
`scripts/qemu-dev sh qemu_t31x_eth -- uptime`. One command at a time uses
a session's console and another waits its turn; SSH copies run alongside.
`down` stops a session and deletes its files.

`ls` gives each session's age and state, and flags the ones that are not
what they seem: a QEMU that has gone, an `up` that exited (or ran past its
`--timeout`) before the camera reached a shell, and a QEMU binary built
for another architecture than the host, which runs under binfmt emulation
at a fraction of the speed. `up` refuses such a binary outright; pass
`--qemu` with one for this host.

## Limits

- The `qemu_*` profiles in `configs/cameras-testing/` are built for QEMU.
  Real camera images boot as well, and stream with their sensor (see
  Video), but only the radios under Wi-Fi are emulated, and board
  details may not match.
- The emulated phone of `--portal` joins open portals only, bar the
  MT7601U cameras' (see Wi-Fi).
- The guest runs under TCG: its timing is not the hardware's.
- The emulated NAND never wears by itself, and with qemu-dev its spare
  areas are blank again whenever QEMU starts. Bad blocks and ECC errors
  can be set from QEMU ingenic-0.7.11 on (`nand-bad-blocks`,
  `nand-ecc-correctable`, `nand-ecc-uncorrectable`; the QEMU fork's
  contrib/ingenic/README.md, "SPI NAND").
- The console is UART1 on most cameras and UART0 on a few, and some run
  U-Boot on one and Linux on the other; `up` follows the UART the
  kernel prints its banner on.
