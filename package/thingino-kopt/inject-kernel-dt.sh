#!/bin/sh
# Inject per-board MMC and Wi-Fi device-tree nodes into the mainline (7.x)
# kernel's generic board .dts at build time, read from the board's
# thingino.json. This is the kernel counterpart of the U-Boot injectors
# (package/thingino-uboot/inject-uboot-{mmc,gpio}-dt.sh): the GPIOs are
# board-specific while the kernel's device tree is one generic board per SoC,
# so they cannot live in the shared .dts and go into a per-board .dtsi that is
# #included from this build's copy of it (the way inject-usb-dt.sh does it).
# The fragment is rewritten only when it changes, so an unchanged board does
# not rebuild the dtb. The tree that is edited is the one the kernel config
# names in CONFIG_BUILTIN_DTB_NAME.
#
#   Wi-Fi         - when the profile's Wi-Fi interface is SDIO (the interface
#                   is passed in), MSC1 is enabled as the Wi-Fi host: the
#                   generic board's &msc1 carries the host capabilities (bus
#                   width, clock limit, non-removable, pinctrl), this adds
#                   only status and, with gpio.wlan, the power sequence. A
#                   non-removable host scans once at probe, so a module that a
#                   userspace gpio write powers afterwards would be found too
#                   late. USB and PCIe modules are left alone. With MSC1
#                   enabled the fragment also names the hosts (aliases
#                   mmc0 = &msc0, mmc1 = &msc1) on a board that does not, so
#                   the card slot stays mmcblk0.
#   gpio.wlan     - optional, an SDIO Wi-Fi module's power/enable/reset
#                   line(s), with the same json shapes as the U-Boot injector
#                   and S36wireless: bare pin (high enables), suffixed token
#                   ("47o" low enables, "47O" high), {pin, active_low,
#                   state/value} objects, or lists of those; the last level a
#                   pin is driven to is the level that enables the module. It
#                   becomes an mmc-pwrseq-simple on MSC1 (reset-gpios,
#                   asserted while the module is off), so the mmc core powers
#                   the module before it scans. Without the key the host is
#                   enabled with no power sequence (a module that is always
#                   powered). A pin whose last action is a toggle depends on
#                   prior state and cannot be a static level: it is skipped,
#                   and a key with no usable pin enables no host.
#   [usb]         - "0": the profile has no USB user (THINGINO_USES_USB), so &otg and
#                   &otg_phy are set to disabled; nothing probes or autoloads.
#   [usb-mode]    - "peripheral" (DWC2_DUAL_ROLE: the camera plugs into a host, as
#                   a UVC webcam or usb-direct network): the generic board's
#                   &otg gets dr_mode = "peripheral". The generic board is
#                   host-only, and the Ingenic PHYs have no ID or VBUS input
#                   wired to the controller on the camera boards, so "otg"
#                   would never see a valid B session; only a fixed dr_mode
#                   lets dwc2 tell the PHY to force it (phy_set_mode).
#   gpio.mmc_power - the SD slot supply, as a regulator-fixed and the slot's
#                   vmmc-supply. Same short notation as inject-uboot-mmc-dt.sh:
#                   a bare int is an active-high pin, an object
#                   {pin, active_low} states the polarity. The list form (more
#                   than one supply pin) is not a single regulator and is left
#                   alone. A regulator the generic board already declares as
#                   the &vmmc label is retargeted instead of duplicated, so
#                   two regulators never claim the same gpio. It is named
#                   "sd-power", never "vmmc": a host without a vmmc-supply
#                   (the SDIO Wi-Fi on MSC1) would otherwise find it by name
#                   and switch the SD slot as its own supply. The object may
#                   also carry "startup_delay_ms" (the supply's rise time
#                   before the card is clocked, default 100 on a regulator the
#                   injector declares, the generic board's own otherwise) and
#                   "off_on_delay_ms" (the least time the supply stays off
#                   before it is switched on again, default none): the
#                   regulator counts that from its probe, so a card the boot
#                   loader left powered is discharged for that long before
#                   the host powers it.
#   gpio.mmc_cd   - the SD card detect, active low with the pull-up on the pin,
#                   closed to ground by a card, like the U-Boot one: it
#                   replaces broken-cd and any detect the generic board has.
#   gpio.sensor_switch - the MIPI switch pad of a two- or three-sensor T23
#                   (7 = PA7, 54 = PB22, 62 = PB30): the ISP node gets a
#                   "mipi-switch" pin state with the generic board's
#                   pins_cim_mipi_switch on that pad, which the ISP module
#                   selects when the VIC takes the pad over.
#   gpio.speaker  - the speaker amp enable line, in the same short notation:
#                   a bare int is an active-high pin, {pin, active_low} states
#                   the polarity. It becomes the codec's spk-gpios. Without
#                   the key the generic board's spk-gpios is deleted, so a
#                   board without an amp line never has another board's pin
#                   driven (the U-Boot injector does the same).
#   amplifier     - a top-level object for an I2C speaker amplifier:
#                   {"compatible": "awinic,aw87xxx_pa", "i2c": 3,
#                   "address": "0x58", "reset": 63}. It becomes a child of
#                   that &i2cN; "reset" (optional) takes the gpio.mmc_power
#                   short notation: a bare int is a pin high while the amp
#                   runs, an object {pin, active_low} states the polarity.
#   ms419xx       - a Relmon MS41929 or MS41939 motor driver (a zoom and focus lens
#                   or a pan head), the "ms419xx" object of thingino.json:
#                   {"chip": "ms41929", "bus": "gpio", "sck": 61, "mosi": 59,
#                   "miso": 60, "cs": 62, "vd": 63, "oscin": 27000000, ...,
#                   "motors": [{"axis": 0, "label": "zoom", "travel": 330,
#                   "peak_pulse_width": 160, "home": 54, "home_position": 150}]}.
#                   "bus" is "gpio" (a spi-gpio bus on the sck, mosi, miso and cs
#                   pins) or "ssi1" (the SoC's SSI1 with the chip select cs on a
#                   GPIO). A pin is a bare number or {pin, active_low}; vd, reset
#                   and home take it too. Optional: reset, pwm_mode,
#                   pwm_resolution, start_wait, ircut, ircut_reverse,
#                   ircut_pulse_ms; per motor start_excitation_wait, hold_pulse_width
#                   (coils stay on at it when idle, else they go off),
#                   max_speed, home_speed, reverse. The driver is the
#                   ms419xx-motor package. On a gpio bus whose pins include the
#                   generic board's card detect pin, the detect is dropped
#                   (broken-cd) unless the profile has gpio.mmc_cd.
#   emmc          - a top-level object: MSC0 carries a soldered eMMC instead of
#                   a card slot. The host becomes non-removable and MMC only
#                   (no-sd, no-sdio) and gpio.mmc_cd is ignored. The generic
#                   board's clock limit stays.
#   bus-width     - how many SD data lines the board routes, passed in (the
#                   same BR2_PACKAGE_THINGINO_KOPT_MMC0_1BIT fact U-Boot gets).
#   dmic          - "1" when the profile has a digital microphone
#                   (BR2_THINGINO_AUDIO_DMIC): enables the generic board's
#                   &dmic, which it leaves disabled because its pins are often
#                   GPIOs on boards without one.
#   I2C buses     - the extra SoC I2C buses of the profile's
#                   BR2_PACKAGE_THINGINO_KOPT_I2C_BUS1/2 and their pin
#                   choices (read from the Buildroot .config passed in): the
#                   generic board's &i2c1/&i2c2 get that pin group and are
#                   enabled, and the three controllers are aliased i2c0..i2c2
#                   so the bus numbers match the vendor kernels'.
#   clock chip    - BR2_PACKAGE_THINGINO_KOPT_RTC_I2C with I2C1 enabled: a
#                   PCF8563 at 0x51 on &i2c1, aliased rtc0.
#   ethernet      - "0" when the profile has no wired Ethernet (no
#                   BR2_ETHERNET): disables the generic board's &mac, so its
#                   RMII pins are not muxed on a board that wires them to
#                   something else or not at all; U-Boot drops the MAC on the
#                   same condition. Empty leaves the MAC as the board has it.
#   SPI NAND      - with BR2_THINGINO_FLASH_NAND, the generic board's &sfc
#                   flash@0 becomes compatible = "spi-nand" with label
#                   "sfc_nand" (the MTD name the generated mtdparts= uses) and
#                   quad transfers on XBurst2 (single line on the T31); partitions stay the
#                   boot loader's.
#   leds          - the status LEDs of the profile's BR2_THINGINO_LED_<c>_GPIO
#                   and _ACTIVE_LOW, read from the Buildroot .config passed
#                   in: a gpio-leds node with one led_<c> each, off at boot,
#                   the names the vendor kernels' board files give them.
#   PWM pads      - with BR2_THINGINO_PWM_ENABLE, the lights (gpio.ir850,
#                   gpio.ir940, gpio.white) and any gpio entry the web UI gave
#                   a pwm_channel or pwm_level, when the pin is one of the PWM
#                   pads of the kernel's pin controller: &pwm gets that pad's
#                   group, so the pin starts on its PWM function with the
#                   channel off (low). An active-low pin would light there and
#                   is left a GPIO, as is a channel the system timer owns. A
#                   later GPIO write takes the pad back; pwm-ctrl returns it.
#                   The 4.4 T41 takes the same lights by the same rules as
#                   kernel options (t41-pwm-channels.py): keep them in step.
#
#   V4L2 sensor   - with BR2_SENSOR_1_V4L2, the node of the sensor's mainline
#                   driver (BR2_SENSOR_1_NAME) on its I2C bus: compatible,
#                   address, clock and bus (MIPI lanes and link frequency, or
#                   the DVP bus) from a table per SoC and sensor, the reset and
#                   power-down lines from reset_gpio= and pwdn_gpio= in
#                   BR2_SENSOR_1_PARAMS (the table's default reset line when
#                   absent). The node carries no pinctrl: the ISP node's
#                   pinctrl owns the MCLK and DVP pads. A sensor the table
#                   does not know on the SoC fails the build.
#                   With BR2_SENSOR_2_V4L2 as well, a second node of the same
#                   model (BR2_SENSOR_2_NAME is <model>s1, the name libimp
#                   registers it by) goes on the pair's own I2C bus without a
#                   reset line, and both carry the ovti,frame-sync role of the
#                   pair; a model without a pair in the table fails the build.
#
# Numeric gpio flags are emitted (ACTIVE_LOW=1) so the fragment needs no
# dt-bindings include. What the generic board does not describe is skipped
# with a message, never guessed: no &msc1 node with its pins, no gpio bank
# label, no pinctrl line on &msc0.
#
# Usage: inject-kernel-dt.sh <thingino.json> <linux-dir> [wifi-interface] [bus-width] [dmic] [ethernet] [br2-config] [usb] [usb-mode]
set -e

JSON="$1"
LINUX="$2"
WIFI="$3"
BUSW="$4"
DMIC="$5"
ETH="$6"
BR2CFG="$7"
USB="$8"
USBMODE="$9"
DTSDIR="$LINUX/arch/mips/boot/dts/ingenic"

[ -f "$LINUX/.config" ] && [ -d "$DTSDIR" ] || exit 0
name=$(sed -n 's/^CONFIG_BUILTIN_DTB_NAME="\(.*\)"/\1/p' "$LINUX/.config")
name=${name##*/}
dts="$DTSDIR/$name.dts"
[ -n "$name" ] && [ -f "$dts" ] || exit 0

inc="$name-thingino-board.dtsi"
rm -f "$DTSDIR/$inc.tmp"
if [ -f "$JSON" ] || [ -n "$BUSW" ] || [ -n "$DMIC" ] || [ -n "$ETH" ] || [ -f "$BR2CFG" ]; then
	python3 - "$JSON" "$dts" "$WIFI" "$BUSW" "$DMIC" "$ETH" "$BR2CFG" \
		"$LINUX/drivers/pinctrl/pinctrl-ingenic.c" "$USB" "$USBMODE" >"$DTSDIR/$inc.tmp" <<'PY'
import json, os, re, sys

jpath, dts, wifi, busw, dmic, eth, br2cfg, pinsrc, usb, usbmode = sys.argv[1:11]
name = os.path.basename(dts)
root = json.load(open(jpath)) if os.path.isfile(jpath) else {}
g = root.get("gpio", {})


def load(path, seen):
    if path in seen or not os.path.isfile(path):
        return ""
    seen.add(path)
    s = open(path).read()
    for inc in re.findall(r'^\s*#include\s+"([^"]+)"', s, re.M):
        if inc.endswith("-thingino-board.dtsi"):  # this script's own output
            continue
        s += "\n" + load(os.path.join(os.path.dirname(path), inc), seen)
    return s


tree = load(dts, set())
out = []

# ---- no USB user in the profile: the controller and its PHY stay off ----------
if usb == "0":
    for lbl in ("otg", "otg_phy", "otg0", "otg1", "otg2", "otg_phy0", "otg_phy1", "otg_phy2"):
        if re.search(r"^&%s\s*\{" % lbl, tree, re.M):
            out.append("&%s {\t/* no USB user in the profile */\n\tstatus = \"disabled\";\n};\n" % lbl)

# ---- the camera is a USB device: the controller is fixed to peripheral --------
elif usbmode == "peripheral" and re.search(r"^&otg\s*\{", tree, re.M):
    out.append("&otg {\t/* the profile is a USB device */\n\tdr_mode = \"peripheral\";\n};\n")


def say(msg):
    print("thingino-kopt: %s: %s" % (name, msg), file=sys.stderr)


def bank(pin):  # PA..PE -> gpa..gpe label, None when the tree has none
    label = "gp" + "abcde"[pin // 32] if pin // 32 < 5 else None
    if label and re.search(r"^\s*%s\s*:" % label, tree, re.M):
        return label
    return None


def is_true(v):
    if isinstance(v, bool):
        return v
    if isinstance(v, (int, float)):
        return v == 1
    if isinstance(v, str):
        w = v.split()
        return bool(w) and w[0].lower() in ("1", "true", "yes", "on", "enable", "enabled")
    return False


# ---- gpio.wlan: the level that enables the module (see the U-Boot injector) --
def norm_state(v):
    if isinstance(v, bool):
        return 1 if v else 0
    if isinstance(v, int):
        return v if v in (0, 1) else None
    if isinstance(v, str):
        w = v.split()
        if not w:
            return None
        if w[0] in ("0", "1"):
            return int(w[0])
        return {"true": 1, "high": 1, "on": 1, "enable": 1, "enabled": 1,
                "false": 0, "low": 0, "off": 0, "disable": 0, "disabled": 0}.get(w[0].lower())
    return None


def token(tok):  # S36wireless parse_legacy_token -> (pin, level | None = toggle)
    if tok and tok[-1] in "oOtT~":
        pin, sfx = tok[:-1], tok[-1]
    else:
        pin, sfx = tok, ""
    if not pin.isdigit():
        return None
    return (int(pin), {"o": 0, "O": 1, "": 1}.get(sfx))


def obj(o):  # S36wireless emit_wlan_object_path final state
    pin = o.get("pin")
    if isinstance(pin, dict):
        al = pin.get("active_low", o.get("active_low"))
        pin = pin.get("pin")
    else:
        al = o.get("active_low")
    if isinstance(pin, str) and pin.isdigit():
        pin = int(pin)
    if isinstance(pin, bool) or not isinstance(pin, int) or pin < 0:
        return None
    action = o.get("action") or o.get("mode")
    state = o.get("state")
    if state in (None, ""):
        state = o.get("value")
    if not action and isinstance(state, str) and state.lower() in ("toggle", "~"):
        action, state = "toggle", None
    if action == "toggle":
        return (pin, None)
    if state in (None, ""):
        return (pin, 0 if is_true(al) else 1)
    s = norm_state(state)
    return (pin, s) if s is not None else None


events = []


def walk(v):
    if isinstance(v, dict):
        r = obj(v)
        r and events.append(r)
    elif isinstance(v, list):
        for e in v:
            walk(e)
    elif isinstance(v, int) and not isinstance(v, bool):
        r = token(str(v))
        r and events.append(r)
    elif isinstance(v, str):
        for t in v.split():
            r = token(t)
            r and events.append(r)


def msc1_has_pins():
    m = re.search(r"^&msc1\s*\{(.*?)^\};", tree, re.M | re.S)
    return bool(m and "pinctrl-0" in m.group(1))


if wifi == "sdio":
    cells = []
    if "wlan" in g:
        walk(g["wlan"])
        final, order = {}, []
        for pin, lvl in events:
            if pin not in order:
                order.append(pin)
            final[pin] = lvl
        pins = [(p, final[p]) for p in order if final[p] is not None]
        for p, lvl in pins:
            b = bank(p)
            if b is None:
                say("gpio.wlan pin %d has no gpio bank label, skipped" % p)
                continue
            # reset-gpios is asserted while the module is off: asserted must be
            # the level that disables it, so a high-enabled pin is ACTIVE_LOW
            cells.append("<&%s %d %d>" % (b, p % 32, 1 if lvl == 1 else 0))
            say("gpio.wlan %d enables at %s" % (p, "high" if lvl == 1 else "low"))
    if "wlan" in g and not cells:
        say("gpio.wlan: no static level to use, no Wi-Fi host")
    elif not msc1_has_pins():
        say("no &msc1 with its pins in the generic board, no Wi-Fi host")
    else:
        pwrseq = ""
        if cells:
            out.append("/ {\n\twlan_pwrseq: msc1-pwrseq {\n\t\tcompatible = \"mmc-pwrseq-simple\";\n"
                       "\t\treset-gpios = %s;\n\t\tpost-power-on-delay-ms = <100>;\n\t};\n};\n" % ", ".join(cells))
            pwrseq = "\tmmc-pwrseq = <&wlan_pwrseq>;\n"
        out.append("&msc1 {\t/* SDIO Wi-Fi module */\n\tstatus = \"okay\";\n%s};\n" % pwrseq)
        # two hosts probe in either order: without aliases the card slot is
        # mmcblk0 on one boot and mmcblk1 on the next
        if not re.search(r"^\s*mmc0\s*=", tree, re.M) and re.search(r"^\s*msc0\s*:", tree, re.M):
            out.append("/ {\n\taliases {\n\t\tmmc0 = &msc0;\n\t\tmmc1 = &msc1;\n\t};\n};\n")
            say("mmc0/mmc1 aliases for the card slot and the Wi-Fi host")

# ---- gpio.mmc_power: slot supply, single pin only -------------------------
mp = g.get("mmc_power")
delays = {"startup": None, "off_on": None}
if isinstance(mp, dict):
    pin, al = mp.get("pin"), is_true(mp.get("active_low"))
    for key, k in (("startup_delay_ms", "startup"), ("off_on_delay_ms", "off_on")):
        v = mp.get(key)
        if isinstance(v, int) and not isinstance(v, bool) and v >= 0:
            delays[k] = v
        elif v is not None:
            say("gpio.mmc_power %s is not a non-negative integer, ignored" % key)
elif isinstance(mp, int) and not isinstance(mp, bool) and mp >= 0:
    pin, al = mp, False
else:
    pin, al = None, False
if isinstance(mp, list):
    say("gpio.mmc_power is a list, not a single supply, left alone")
if isinstance(pin, int) and not isinstance(pin, bool) and pin >= 0:
    b = bank(pin)
    if b is None:
        say("gpio.mmc_power pin %d has no gpio bank label, skipped" % pin)
    else:
        gpio = "gpio = <&%s %d %d>;" % (b, pin % 32, 1 if al else 0)
        # without enable-active-high the gpio core treats the pin as active low
        eah = "" if al else "\n\tenable-active-high;"
        dly = ""
        if delays["off_on"] is not None:
            dly = "\n\toff-on-delay-us = <%d>;" % (delays["off_on"] * 1000)
        # the generic board's own regulator keeps its startup delay unless the profile sets one
        sdly = "\n\tstartup-delay-us = <%d>;" % (delays["startup"] * 1000) if delays["startup"] is not None else ""
        new_sdly = "\n\tstartup-delay-us = <%d>;" % ((100 if delays["startup"] is None else delays["startup"]) * 1000)
        if re.search(r"^\s*vmmc\s*:", tree, re.M):
            out.append("&vmmc {\t/* MMC slot supply, board gpio.mmc_power=%d */\n\tregulator-name = \"sd-power\";\n\t%s%s%s%s\n};\n" % (pin, gpio, eah or "\n\t/delete-property/ enable-active-high;", sdly, dly))
        else:
            out.append("/ {\n\tvmmc: regulator-vmmc {\t/* MMC slot supply, board gpio.mmc_power=%d */\n"
                       "\t\tcompatible = \"regulator-fixed\";\n\t\tregulator-name = \"sd-power\";\n"
                       "\t\tregulator-min-microvolt = <3300000>;\n\t\tregulator-max-microvolt = <3300000>;\n"
                       "\t\t%s%s%s\n\t};\n};\n" % (pin, gpio, eah.replace("\n\t", "\n\t\t"), (new_sdly + dly).replace("\n\t", "\n\t\t")))
        out.append("&msc0 {\n\tvmmc-supply = <&vmmc>;\n};\n")
        say("gpio.mmc_power %d (%s)" % (pin, "active low" if al else "active high"))

# ---- gpio.mmc_cd and bus-width on the card slot ---------------------------
cd = g.get("mmc_cd")
msc0 = []
emmc = root.get("emmc")
if isinstance(emmc, dict):
    msc0 += ["/delete-property/ broken-cd;", "non-removable;", "no-sd;", "no-sdio;",
             "cap-mmc-highspeed;"]
    say("eMMC on msc0")
    if cd is not None:
        say("gpio.mmc_cd ignored, an eMMC has no card detect")
        cd = None
if isinstance(cd, int) and not isinstance(cd, bool) and cd >= 0:
    b = bank(cd)
    blk = re.search(r"^&msc0\s*\{(.*?)^\};", tree, re.M | re.S)
    m = re.search(r"pinctrl-0\s*=\s*<([^>]*)>", blk.group(1)) if blk else None
    if b is None:
        say("gpio.mmc_cd pin %d has no gpio bank label, skipped" % cd)
    elif not m:
        say("no pinctrl-0 on &msc0 in the generic board, gpio.mmc_cd skipped")
    else:
        pn = "P%s%d" % ("ABCDE"[cd // 32], cd % 32)
        out.append("&pinctrl {\n\tpins_mmc0_cd: mmc0-cd {\t/* pull-up: a card closes the detect to ground */\n"
                   "\t\tpins = \"%s\";\n\t\tbias-pull-up;\n\t};\n};\n" % pn)
        msc0 += ["/delete-property/ broken-cd;", "cd-gpios = <&%s %d 1>;" % (b, cd % 32),
                 "pinctrl-0 = <%s>, <&pins_mmc0_cd>;" % m.group(1).strip()]
        say("gpio.mmc_cd %d" % cd)
if busw in ("1", "4", "8"):
    msc0.append("bus-width = <%s>;" % busw)
if msc0:
    out.append("&msc0 {\t/* the card slot */\n" + "".join("\t%s\n" % p for p in msc0) + "};\n")

# ---- gpio.sensor_switch: the VIC's MIPI switch pad --------------------------
sw = g.get("sensor_switch")
sw_groups = {7: "cim-mipi-switch-a7", 54: "cim-mipi-switch-b22", 62: "cim-mipi-switch-b30"}
if isinstance(sw, int) and not isinstance(sw, bool):
    blk = re.search(r"^&isp\s*\{(.*?)^\};", tree, re.M | re.S)
    m = re.search(r"pinctrl-0\s*=\s*<([^>]*)>", blk.group(1)) if blk else None
    if sw not in sw_groups:
        say("gpio.sensor_switch %d is not a VIC switch pad (7, 54, 62), skipped" % sw)
    elif not re.search(r"^\s*pins_cim_mipi_switch\s*:", tree, re.M) or not m:
        say("no pins_cim_mipi_switch or no pinctrl-0 on &isp in the generic board, "
            "gpio.sensor_switch skipped")
    else:
        out.append("&pins_cim_mipi_switch {\n\tgroups = \"%s\";\n};\n" % sw_groups[sw])
        out.append("&isp {\t/* the VIC's MIPI switch, board gpio.sensor_switch=%d */\n"
                   "\tpinctrl-names = \"default\", \"mipi-switch\";\n"
                   "\tpinctrl-1 = <%s>, <&pins_cim_mipi_switch>;\n};\n" % (sw, m.group(1).strip()))
        say("gpio.sensor_switch %d" % sw)

# ---- the DMIC: only on a profile that has one ------------------------------
if dmic == "1":
    if re.search(r"^\s*dmic\s*:", tree, re.M):
        out.append("&dmic {\t/* BR2_THINGINO_AUDIO_DMIC */\n\tstatus = \"okay\";\n};\n")
        say("DMIC enabled")
    else:
        say("no dmic node in the generic board, DMIC left alone")

# ---- gpio.speaker: the codec's speaker amp enable line --------------------
if re.search(r"^\s*codec\s*:", tree, re.M):
    sp = g.get("speaker")
    if isinstance(sp, dict):
        pin, al = sp.get("pin"), is_true(sp.get("active_low"))
    else:
        pin, al = sp, False
    if isinstance(pin, str) and pin.isdigit():
        pin = int(pin)
    if sp is None:
        out.append("&codec {\t/* no gpio.speaker: no amp enable line */\n"
                   "\t/delete-property/ spk-gpios;\n};\n")
    elif isinstance(pin, bool) or not isinstance(pin, int) or pin < 0:
        say("gpio.speaker is not a pin, skipped")
    elif bank(pin) is None:
        say("gpio.speaker pin %d has no gpio bank label, skipped" % pin)
    else:
        out.append("&codec {\t/* speaker amp, board gpio.speaker=%d */\n"
                   "\tspk-gpios = <&%s %d %d>;\n};\n" % (pin, bank(pin), pin % 32, 1 if al else 0))
        say("gpio.speaker %d (%s)" % (pin, "active low" if al else "active high"))

# ---- amplifier: an I2C speaker amp on one of the board's I2C buses ----------
amp = root.get("amplifier")
if isinstance(amp, dict):
    comp, bus, addr = amp.get("compatible"), amp.get("i2c"), amp.get("address")
    if isinstance(addr, str):
        try:
            addr = int(addr, 0)
        except ValueError:
            addr = None
    rst = amp.get("reset")
    if isinstance(rst, dict):
        rpin, ral = rst.get("pin"), is_true(rst.get("active_low"))
    else:
        rpin, ral = rst, False
    if not isinstance(comp, str) or isinstance(bus, bool) or not isinstance(bus, int) \
            or isinstance(addr, bool) or not isinstance(addr, int) or not 0 < addr < 0x80:
        say("amplifier needs compatible, i2c and address, skipped")
    elif not re.search(r"^&i2c%d\s*\{" % bus, tree, re.M):
        say("no &i2c%d in the generic board, amplifier skipped" % bus)
    else:
        props = ["compatible = \"%s\";" % comp, "reg = <0x%02x>;" % addr]
        if isinstance(rpin, int) and not isinstance(rpin, bool) and rpin >= 0:
            b = bank(rpin)
            if b is None:
                say("amplifier reset pin %d has no gpio bank label, left out" % rpin)
            else:
                props.append("reset-gpio = <&%s %d %d>;" % (b, rpin % 32, 1 if ral else 0))
        out.append("&i2c%d {\n\tamplifier@%x {\t/* board amplifier */\n%s\t};\n};\n"
                   % (bus, addr, "".join("\t\t%s\n" % p for p in props)))
        say("amplifier %s on i2c%d 0x%02x" % (comp, bus, addr))

# ---- the extra I2C buses: BR2_PACKAGE_THINGINO_KOPT_I2C_BUSn ----------------
cfg = open(br2cfg).read() if os.path.isfile(br2cfg) else ""
i2c_groups = {
    1: (("PA16_PA17", "i2c1-data-a"), ("PB25_PB26", "i2c1-data-b")),
    2: (("PB20_PB21", "i2c2-data-b1"), ("PB27_PB28", "i2c2-data-b2")),
}
# the T10, T20 and T30 have one I2C1 pad pair (PB25/PB26), in an unsuffixed group
if re.search(r'"ingenic,t[123]0-pinctrl"', tree):
    i2c_groups[1] = (("PB25_PB26", "i2c1-data"),)
i2c_nodes, i2c_pins, i2c_on = [], [], []
for n in (1, 2):
    if not re.search(r"^BR2_PACKAGE_THINGINO_KOPT_I2C_BUS%d=y$" % n, cfg, re.M):
        continue
    if not re.search(r"^&i2c%d\s*\{|^\s*i2c%d\s*:" % (n, n), tree, re.M):
        say("no i2c%d node in the SoC, skipped" % n)
        continue
    grp = None
    for pad, gname in i2c_groups[n]:
        if re.search(r"^BR2_PACKAGE_THINGINO_KOPT_I2C_BUS%d_%s=y$" % (n, pad), cfg, re.M):
            grp = (pad, gname)
    if grp is None:
        say("i2c%d has no pin choice, skipped" % n)
        continue
    i2c_pins.append("\tpins_i2c%d: i2c%d {\t/* %s */\n\t\tfunction = \"i2c%d\";\n"
                    "\t\tgroups = \"%s\";\n\t};\n" % (n, n, grp[0], n, grp[1]))
    i2c_on.append(n)
    i2c_nodes.append("&i2c%d {\t/* BR2_PACKAGE_THINGINO_KOPT_I2C_BUS%d */\n\tstatus = \"okay\";\n"
                     "\tclock-frequency = <100000>;\n\n\tpinctrl-names = \"default\";\n"
                     "\tpinctrl-0 = <&pins_i2c%d>;\n};\n" % (n, n, n))
    say("i2c%d on %s" % (n, grp[0]))
if i2c_nodes:
    if not re.search(r"\bi2c1\s*=", tree):
        out.append("/ {\n\taliases {\n\t\ti2c0 = &i2c0;\n\t\ti2c1 = &i2c1;\n\t\ti2c2 = &i2c2;\n\t};\n};\n")
    out.append("&pinctrl {\n" + "\n".join(i2c_pins) + "};\n")
    out.extend(i2c_nodes)

# ---- the I2C clock chip: BR2_PACKAGE_THINGINO_KOPT_RTC_I2C, on I2C1 ---------
if re.search(r"^BR2_PACKAGE_THINGINO_KOPT_RTC_I2C=y$", cfg, re.M):
    if 1 not in i2c_on:
        say("no I2C1 for the clock chip (BR2_PACKAGE_THINGINO_KOPT_I2C_BUS1), not described")
    else:
        # rtc0 is what the kernel sets the time from and writes it back to
        out.append("/ {\n\taliases {\n\t\trtc0 = &i2c_rtc;\n\t};\n};\n")
        out.append("&i2c1 {\n\ti2c_rtc: rtc@51 {\t/* BR2_PACKAGE_THINGINO_KOPT_RTC_I2C */\n"
                   "\t\tcompatible = \"nxp,pcf8563\";\n\t\treg = <0x51>;\n\t};\n};\n")
        say("PCF8563 on i2c1 as rtc0")

# ---- the on-chip MAC: off on a profile without wired Ethernet ---------------
if eth == "0":
    if re.search(r"^&mac\s*\{", tree, re.M):
        out.append("&mac {\t/* no BR2_ETHERNET */\n\tstatus = \"disabled\";\n};\n")
        say("no Ethernet, MAC disabled")

# ---- SPI NAND: the SFC flash node is spi-nand, named for mtdparts= ----------
# The generic board describes a jedec,spi-nor chip. mtd_set_of_node() takes the
# MTD name from the label property, and the mtdparts= the boot loader passes
# (NAND_FLASH_CONTROLLER in thingino.mk) must name that MTD, so every SoC gets
# the same label. The controller is &sfc, or &sfc0 on the SoCs that have two.
if re.search(r"^BR2_THINGINO_FLASH_NAND=y$", cfg, re.M):
    blk = re.search(r"^&(sfc0?)\s*\{(.*?)^\};", tree, re.M | re.S)
    if blk and re.search(r"^\s*flash@0\s*\{", blk.group(2), re.M):
        # a NOR partition table in the generic board must not outlive the chip
        drop = "\t\t/delete-node/ partitions;\n" if re.search(r"^\s*partitions\s*\{", blk.group(2), re.M) else ""
        # quad on the XBurst2 SoCs (silicon-tested on the T40XP); the T31's WP/HOLD pads are
        # shared with board GPIOs on some boards, so it stays on a single line
        quad = "\t\tspi-rx-bus-width = <4>;\n\t\tspi-tx-bus-width = <4>;\n" \
            if re.search(r'^BR2_SOC_FAMILY="(t40|t41|a1)"$', cfg, re.M) else ""
        out.append("&%s {\t/* BR2_THINGINO_FLASH_NAND */\n\tflash@0 {\n\t\tcompatible = \"spi-nand\";\n"
                   "\t\tlabel = \"sfc_nand\";\n%s%s\t};\n};\n" % (blk.group(1), quad, drop))
        say("SPI NAND on the SFC (MTD name sfc_nand)")
    else:
        say("no &sfc flash@0 in the generic board, SPI NAND left alone")

# ---- the status LEDs of the profile -----------------------------------------
leds = []
for c in "bgrvwy":
    m = re.search(r"^BR2_THINGINO_LED_%s_GPIO=(\d+)$" % c.upper(), cfg, re.M)
    if not m:
        continue
    pin = int(m.group(1))
    al = bool(re.search(r"^BR2_THINGINO_LED_%s_ACTIVE_LOW=y$" % c.upper(), cfg, re.M))
    if bank(pin) is None:
        say("LED %s pin %d has no gpio bank label, skipped" % (c, pin))
        continue
    leds.append("\tled-%s {\n\t\t\tlabel = \"led_%s\";\n\t\t\tgpios = <&%s %d %d>;\n"
                "\t\t\tdefault-state = \"off\";\n\t\t};\n" % (c, c, bank(pin), pin % 32, 1 if al else 0))
    say("LED led_%s on gpio %d (%s)" % (c, pin, "active low" if al else "active high"))
if leds:
    out.append("/ {\n\tleds {\t/* BR2_THINGINO_LED_* */\n\t\tcompatible = \"gpio-leds\";\n\n\t"
               + "\n\t".join(leds) + "\t};\n};\n")

# ---- PWM pads: the lights of a profile with PWM -----------------------------
def pwm_pads():  # pin -> (group, channel), read from the kernel's pin controller
    m = re.search(r'compatible\s*=\s*"(ingenic,[a-z0-9]+-pinctrl)"', tree)
    src = open(pinsrc).read() if os.path.isfile(pinsrc) else ""
    m = m and re.search(r'"%s",\s*\.data\s*=[^&}]*&(\w+)' % re.escape(m.group(1)), src)
    m = m and re.search(r"\b%s\s*=\s*\{(.*?)^\};" % m.group(1), src, re.M | re.S)
    m = m and re.search(r"\.groups\s*=\s*(\w+)", m.group(1))
    m = m and re.search(r"\b%s\[\]\s*=\s*\{(.*?)^\};" % m.group(1), src, re.M | re.S)
    pads = {}
    for grp, ident in re.findall(r'INGENIC_PIN_GROUP\("(pwm\d+[^"]*)",\s*(\w+),', m.group(1) if m else ""):
        p = re.search(r"\b%s_pins\[\]\s*=\s*\{\s*(\w+),?\s*\}" % ident, src)
        if p:
            pads.setdefault(int(p.group(1), 0), (grp, int(re.match(r"pwm(\d+)", grp).group(1))))
    return pads


if re.search(r"^BR2_THINGINO_PWM_ENABLE=y$", cfg, re.M) and g:
    pads = pwm_pads()
    m = re.search(r"ingenic,pwm-channels-mask\s*=\s*<([^>]+)>", tree)
    mask = int(m.group(1), 0) if m else ~0
    blk = re.search(r"^&pwm\s*\{(.*?)^\};", tree, re.M | re.S)
    m = blk and re.search(r"pinctrl-0\s*=\s*<([^>]*)>", blk.group(1))
    refs = [m.group(1).strip()] if m else []
    nodes = []
    for key in sorted(g):
        v = g[key]
        asked = isinstance(v, dict) and ("pwm_channel" in v or "pwm_level" in v)
        if key not in ("ir850", "ir940", "white") and not asked:
            continue
        pin, al = (v.get("pin"), is_true(v.get("active_low"))) if isinstance(v, dict) else (v, False)
        if isinstance(pin, str) and pin.isdigit():
            pin = int(pin)
        if isinstance(pin, bool) or not isinstance(pin, int) or pin < 0:
            continue
        if pin not in pads:
            asked and say("gpio.%s pin %d is not a PWM pad, left a GPIO" % (key, pin))
            continue
        grp, ch = pads[pin]
        label = "pins_" + grp.replace("-", "_")
        if not re.search(r"^\s*pwm\s*:", tree, re.M):
            say("no pwm node in the SoC, gpio.%s left a GPIO" % key)
        elif al:
            say("gpio.%s pin %d is active low, an idle PWM%d would light it: left a GPIO" % (key, pin, ch))
        elif not mask >> ch & 1:
            say("gpio.%s pin %d: PWM%d is the system timer's channel, left a GPIO" % (key, pin, ch))
        elif "&%s" % label not in refs:
            nodes.append("\t%s: %s {\t/* board gpio.%s=%d */\n\t\tfunction = \"pwm%d\";\n"
                         "\t\tgroups = \"%s\";\n\t};\n" % (label, grp, key, pin, ch, grp))
            refs.append("&%s" % label)
            say("gpio.%s %d on PWM%d (%s)" % (key, pin, ch, grp))
    if nodes:
        out.append("&pinctrl {\n" + "\n".join(nodes) + "};\n")
        out.append("&pwm {\t/* BR2_THINGINO_PWM_ENABLE */\n\tpinctrl-names = \"default\";\n"
                   "\tpinctrl-0 = %s;\n\tstatus = \"okay\";\n};\n" % ", ".join("<%s>" % r for r in refs))

# ---- the V4L2 sensor: BR2_SENSOR_1_V4L2 -------------------------------------
# (soc, sensor) -> i2c bus, address, compatible, clock lines, default reset
# pin, power-down pin, endpoint properties; the values of the boards' device
# trees in the kernel (thingino-<soc>-<sensor>.dts)
MIPI1 = lambda f: "data-lanes = <1>;\n\t\t\t\tlink-frequencies = /bits/ 64 <%d>;" % f
MIPI = lambda f: "data-lanes = <1 2>;\n\t\t\t\tlink-frequencies = /bits/ 64 <%d>;" % f
DVP = ("bus-type = <5>;\n\t\t\t\tbus-width = <10>;\n\t\t\t\thsync-active = <1>;\n"
       "\t\t\t\tvsync-active = <1>;\n\t\t\t\tpclk-sample = <1>;")
DVP12 = ("bus-type = <5>;\n\t\t\t\tbus-width = <12>;\n\t\t\t\thsync-active = <1>;\n"
       "\t\t\t\tvsync-active = <1>;\n\t\t\t\tpclk-sample = <1>;")
CIM24 = "clocks = <&cgu %s_CLK_CIM>;\n\t\tassigned-clocks = <&cgu %s_CLK_CIM>;\n\t\tassigned-clock-rates = <24000000>;"
V4L2_SENSORS = {
    ("t31", "gc2053"): (0, 0x37, "galaxycore,gc2053", "clocks = <&cgu T31_CLK_CIM>;", 18, None, MIPI(312000000)),
    ("t31", "gc4653"): (0, 0x29, "galaxycore,gc4653",
        "clocks = <&cgu T31_CLK_CIM>;\n\t\t/* 27 MHz is an integer divide of the 1080 MHz VPLL only */\n"
        "\t\tassigned-clocks = <&cgu T31_CLK_VPLL>, <&cgu T31_CLK_CIM>;\n"
        "\t\tassigned-clock-parents = <0>, <&cgu T31_CLK_VPLL>;\n"
        "\t\tassigned-clock-rates = <1080000000>, <27000000>;", 18, None, MIPI(324000000)),
    ("t10", "ov9712"): (0, 0x30, "ovti,ov9712", CIM24 % ("T20", "T20"), 18, 21, DVP),
    ("t20", "jxf23"): (0, 0x40, "soi,jxf23", CIM24 % ("T20", "T20"), 18, None, DVP),
    ("t21", "ov2735b"): (0, 0x3c, "ovti,ov2735b", CIM24 % ("T21", "T21"), 18, None, DVP),
    ("t23", "sc2336"): (0, 0x30, "smartsens,sc2336", "clocks = <&cgu T23_CLK_CIM>;", 18, None, MIPI(202500000)),
    ("t23", "os02n10"): (0, 0x3c, "ovti,os02n10", "clocks = <&cgu T23_CLK_CIM>;", 18, None, MIPI(391500000)),
    ("t30", "sc4236"): (0, 0x30, "smartsens,sc4236", CIM24 % ("T30", "T30"), 18, None, MIPI(300000000)),
    ("t32", "sc4336p"): (0, 0x30, "smartsens,sc4336p", "clocks = <&cgu T32_CLK_CIM>;", 20, None, MIPI(315000000)),
    ("t33", "gc5613"): (0, 0x31, "galaxycore,gc5613", "clocks = <&cgu T32_CLK_CIM>;", 20, None, MIPI(424000000)),
    ("t40", "gc4653"): (1, 0x29, "galaxycore,gc4653",
        "clocks = <&cgu T40_CLK_CIM1>;\n\t\t/* 27 MHz is an integer divide of the 891 MHz EPLL */\n"
        "\t\tassigned-clocks = <&cgu T40_CLK_EPLL>, <&cgu T40_CLK_CIM1>;\n"
        "\t\tassigned-clock-parents = <0>, <&cgu T40_CLK_EPLL>;\n"
        "\t\tassigned-clock-rates = <891000000>, <27000000>;\n"
        "\t\tgalaxycore,fpn-reduction;", 91, None, MIPI(324000000)),
    ("t41", "gc4023"): (0, 0x29, "galaxycore,gc4023",
        "clocks = <&cgu T41_CLK_CIM>;\n\t\t/* 27 MHz divides the 1080 MHz VPLL the boot loader leaves running */\n"
        "\t\tassigned-clocks = <&cgu T41_CLK_CIM>;\n"
        "\t\tassigned-clock-parents = <&cgu T41_CLK_VPLL>;\n"
        "\t\tassigned-clock-rates = <27000000>;", 91, None, MIPI(351000000)),
    ("t23", "sc2336p"): (0, 0x30, "smartsens,sc2336p", "clocks = <&cgu T23_CLK_CIM>;", 18, None, MIPI(198000000)),
    ("t31", "sc2336p"): (0, 0x30, "smartsens,sc2336p", "clocks = <&cgu T31_CLK_CIM>;", 18, None, MIPI(198000000)),
    ("t31", "sc2336"): (0, 0x30, "smartsens,sc2336", "clocks = <&cgu T31_CLK_CIM>;", 18, None, MIPI(202500000)),
    ("t31", "sc4336p"): (0, 0x30, "smartsens,sc4336p", "clocks = <&cgu T31_CLK_CIM>;", 18, None, MIPI(315000000)),
    ("t31", "sc3336"): (0, 0x30, "smartsens,sc3336", "clocks = <&cgu T31_CLK_CIM>;", 18, None, MIPI(255000000)),
    ("t31", "sc3338"): (0, 0x30, "smartsens,sc3338", "clocks = <&cgu T31_CLK_CIM>;", 18, None, MIPI(255000000)),
    ("t23", "sc3336"): (0, 0x30, "smartsens,sc3336", "clocks = <&cgu T23_CLK_CIM>;", 18, None, MIPI(255000000)),
    ("t31", "gc2083"): (0, 0x37, "galaxycore,gc2083", "clocks = <&cgu T31_CLK_CIM>;\n\t\t/* 27 MHz is an integer divide of the 1080 MHz VPLL only */\n"
        "\t\tassigned-clocks = <&cgu T31_CLK_VPLL>, <&cgu T31_CLK_CIM>;\n"
        "\t\tassigned-clock-parents = <0>, <&cgu T31_CLK_VPLL>;\n"
        "\t\tassigned-clock-rates = <1080000000>, <27000000>;", 18, None, MIPI(247500000)),
    ("t31", "os02g10"): (0, 0x3c, "ovti,os02g10", CIM24 % ("T31", "T31"), 18, None, MIPI(720000000)),
    ("t23", "os02g10"): (0, 0x3c, "ovti,os02g10", CIM24 % ("T23", "T23"), 18, None, MIPI(720000000)),
    ("t23", "sc3332"): (0, 0x30, "smartsens,sc3332", "clocks = <&cgu T23_CLK_CIM>;", 18, None, MIPI(255000000)),
    ("t23", "sc1a4t"): (0, 0x30, "smartsens,sc1a4t", "clocks = <&cgu T23_CLK_CIM>;", 16, (18, 1), MIPI1(360000000)),
    ("t23", "sc2331"): (0, 0x30, "smartsens,sc2331", "clocks = <&cgu T23_CLK_CIM>;", 18, None, MIPI(180000000)),
    ("t31", "sc2332"): (0, 0x30, "smartsens,sc2332", "clocks = <&cgu T31_CLK_CIM>;", 18, None, MIPI(180000000)),
    ("t41", "gc5603"): (0, 0x31, "galaxycore,gc5603", "clocks = <&cgu T41_CLK_CIM>;\n\t\t/* 27 MHz divides the 1080 MHz VPLL the boot loader leaves running */\n"
        "\t\tassigned-clocks = <&cgu T41_CLK_CIM>;\n"
        "\t\tassigned-clock-parents = <&cgu T41_CLK_VPLL>;\n"
        "\t\tassigned-clock-rates = <27000000>;", 91, None, MIPI(423000000)),
    ("t40", "imx307"): (1, 0x1a, "sony,imx307lqr",
        "clocks = <&cgu T40_CLK_CIM1>;\n\t\tclock-names = \"xclk\";\n\t\t/* 37.125 MHz is an integer divide of the 891 MHz EPLL */\n"
        "\t\tassigned-clocks = <&cgu T40_CLK_EPLL>, <&cgu T40_CLK_CIM1>;\n"
        "\t\tassigned-clock-parents = <0>, <&cgu T40_CLK_EPLL>;\n"
        "\t\tassigned-clock-rates = <891000000>, <37125000>;", 91, None,
        "data-lanes = <1 2>;\n\t\t\t\tlink-frequencies = /bits/ 64 <445500000 297000000>;"),  # the imx290 driver wants the link rate of every mode listed, 1080p first
    ("t31", "gc1084"): (0, 0x37, "galaxycore,gc1084", "clocks = <&cgu T31_CLK_CIM>;\n\t\t/* 27 MHz is an integer divide of the 1080 MHz VPLL only */\n"
        "\t\tassigned-clocks = <&cgu T31_CLK_VPLL>, <&cgu T31_CLK_CIM>;\n"
        "\t\tassigned-clock-parents = <0>, <&cgu T31_CLK_VPLL>;\n"
        "\t\tassigned-clock-rates = <1080000000>, <27000000>;", 18, None, MIPI1(198000000)),
    ("t31", "sc4336"): (0, 0x30, "smartsens,sc4336", "clocks = <&cgu T31_CLK_CIM>;", 18, None, MIPI(315000000)),
    ("t31", "sc401ai"): (0, 0x30, "smartsens,sc401ai", "clocks = <&cgu T31_CLK_CIM>;", 18, None, MIPI(315000000)),
    ("t31", "sc3335"): (0, 0x30, "smartsens,sc3335", "clocks = <&cgu T31_CLK_CIM>;", 18, None, MIPI(255000000)),
    ("t31", "sc3235"): (0, 0x30, "smartsens,sc3235", "clocks = <&cgu T31_CLK_CIM>;", 18, None, MIPI(243000000)),
    ("t31", "sc500ai"): (0, 0x30, "smartsens,sc500ai", "clocks = <&cgu T31_CLK_CIM>;", 18, None, MIPI(396000000)),
    ("t31", "sc301iot"): (0, 0x30, "smartsens,sc301iot", "clocks = <&cgu T31_CLK_CIM>;", 18, None, MIPI(270000000)),
    ("t31", "jxq03p"): (0, 0x40, "soi,jxq03p", "clocks = <&cgu T31_CLK_CIM>;", 18, None, MIPI(400000000)),
    ("t31", "jxq03"): (0, 0x40, "soi,jxq03", "clocks = <&cgu T31_CLK_CIM>;", 18, None, MIPI(360000000)),
    ("t31", "jxk04"): (0, 0x40, "soi,jxk04", "clocks = <&cgu T31_CLK_CIM>;", 18, None, MIPI(400000000)),
    ("t31", "jxf37"): (0, 0x40, "soi,jxf37", "clocks = <&cgu T31_CLK_CIM>;", 18, None, MIPI(324000000)),
    ("t23", "gc2083"): (0, 0x37, "galaxycore,gc2083", "clocks = <&cgu T23_CLK_CIM>;\n\t\t/* 27 MHz is an integer divide of the 1080 MHz VPLL only */\n"
        "\t\tassigned-clocks = <&cgu T23_CLK_VPLL>, <&cgu T23_CLK_CIM>;\n"
        "\t\tassigned-clock-parents = <0>, <&cgu T23_CLK_VPLL>;\n"
        "\t\tassigned-clock-rates = <1080000000>, <27000000>;", 18, None, MIPI(247500000)),
    ("t23", "gc1084"): (0, 0x37, "galaxycore,gc1084", "clocks = <&cgu T23_CLK_CIM>;\n\t\t/* 27 MHz is an integer divide of the 1080 MHz VPLL only */\n"
        "\t\tassigned-clocks = <&cgu T23_CLK_VPLL>, <&cgu T23_CLK_CIM>;\n"
        "\t\tassigned-clock-parents = <0>, <&cgu T23_CLK_VPLL>;\n"
        "\t\tassigned-clock-rates = <1080000000>, <27000000>;", 18, None, MIPI1(198000000)),
    ("t41", "gc3003a"): (0, 0x37, "galaxycore,gc3003a", "clocks = <&cgu T41_CLK_CIM>;\n\t\t/* 27 MHz divides the 1080 MHz VPLL the boot loader leaves running */\n"
        "\t\tassigned-clocks = <&cgu T41_CLK_CIM>;\n"
        "\t\tassigned-clock-parents = <&cgu T41_CLK_VPLL>;\n"
        "\t\tassigned-clock-rates = <27000000>;", None, (4, 1), MIPI(250000000)),
    ("t20", "jxf22"): (0, 0x40, "soi,jxf22", CIM24 % ("T20", "T20"), 18, None, DVP),
    ("t20", "jxh62"): (0, 0x30, "soi,jxh62", CIM24 % ("T20", "T20"), 18, None, DVP),
    ("t21", "jxh62"): (0, 0x30, "soi,jxh62", CIM24 % ("T21", "T21"), 18, None, DVP),
    ("t10", "jxh62"): (0, 0x30, "soi,jxh62", CIM24 % ("T20", "T20"), 18, None, DVP),
    ("t10", "jxh42"): (0, 0x30, "soi,jxh42", CIM24 % ("T20", "T20"), 18, None, DVP),
    ("t20", "sc2235"): (0, 0x30, "smartsens,sc2235", CIM24 % ("T20", "T20"), 18, None, DVP),
    ("t21", "sc2235"): (0, 0x30, "smartsens,sc2235", CIM24 % ("T21", "T21"), 18, None, DVP),
    ("t21", "sc2300"): (0, 0x30, "smartsens,sc2300", CIM24 % ("T21", "T21"), 18, None, DVP),
    ("t30", "sc1235"): (0, 0x30, "smartsens,sc1235", CIM24 % ("T30", "T30"), 18, None, DVP12),
    ("t30", "sc2235"): (0, 0x30, "smartsens,sc2235", CIM24 % ("T30", "T30"), 18, None, DVP),
    ("t21", "os02b10"): (0, 0x3c, "ovti,os02b10", CIM24 % ("T21", "T21"), 18, None, DVP),
    ("t23", "jxh63p"): (0, 0x40, "soi,jxh63p", CIM24 % ("T23", "T23"), 18, None, MIPI1(108000000)),
    ("t21", "jxf37"): (0, 0x40, "soi,jxf37", CIM24 % ("T21", "T21"), 18, None, DVP),
    ("t31", "jxh62"): (0, 0x30, "soi,jxh62", "clocks = <&cgu T31_CLK_CIM>;", 18, None, MIPI1(400000000)),
    ("t20", "ps5250"): (0, 0x48, "pixart,ps5250", CIM24 % ("T20", "T20"), 18, None, DVP),
    ("t21", "ps5260"): (0, 0x48, "pixart,ps5260", CIM24 % ("T21", "T21"), 18, None, DVP),
}
# two sensors of the same model, a frame synchronised pair (BR2_SENSOR_2_V4L2):
# (soc, model) -> the I2C bus of the ISP's first and second sensor (the pairing
# is the board's: on the QC5 the MIPI switch gives the first slot to the
# sensor on I2C1, found by driving one bus's exposure and seeing which
# channel moves), the address, the role in the frame sync of each (the
# primary sensor, which also has the reset line, is on I2C0) and which of the
# two has the reset line (None: neither)
V4L2_PAIRS = {
    ("t23", "os02n10"): ((1, 0), 0x3c, ("slave", "master"), 1),
}


def v4l2_cfgval(key):
    m = re.search(r'^%s="?([^"\n]*)"?$' % key, cfg, re.M)
    return m.group(1) if m else ""


def v4l2_sensor_node(n):
    soc = v4l2_cfgval("BR2_SOC_FAMILY")
    # the second sensor of a pair is named <model>s1 for libimp
    model = v4l2_cfgval("BR2_SENSOR_%d_NAME" % n)
    if n == 2 and model.endswith("s1"):
        model = model[:-2]
    params = v4l2_cfgval("BR2_SENSOR_%d_PARAMS" % n)
    ent = V4L2_SENSORS.get((soc, model))
    if ent is None:
        say("BR2_SENSOR_%d_V4L2: no device tree node known for %s on %s" % (n, model or "?", soc or "?"))
        sys.exit(1)
    bus, addr, comp, clk, reset, pwdn, ep = ent
    props = ""
    slot = None
    if n == 2 or re.search(r"^BR2_SENSOR_2_V4L2=y$", cfg, re.M):
        pair = V4L2_PAIRS.get((soc, model))
        if pair is None:
            say("BR2_SENSOR_2_V4L2: no pair known for %s on %s" % (model or "?", soc or "?"))
            sys.exit(1)
        props = "\t\tovti,frame-sync = \"%s\";\n" % pair[2][n - 1]
        bus, addr = pair[0][n - 1], pair[1]
        reset = reset if pair[3] == n - 1 else None
        slot = n - 1
    pwdn_flag = 0
    if isinstance(pwdn, tuple):
        pwdn, pwdn_flag = pwdn
    for key in ("reset_gpio", "pwdn_gpio"):
        m = re.search(r"\b%s=(\d+)" % key, params)
        if m and key == "reset_gpio":
            reset = int(m.group(1))
        elif m:
            pwdn = int(m.group(1))
    gpios = ""
    for prop, pin, flag in (("reset-gpios", reset, 1), ("powerdown-gpios", pwdn, pwdn_flag)):
        if pin is None:
            continue
        if bank(pin) is None:
            say("V4L2 sensor %s pin %d has no gpio bank label, skipped" % (prop, pin))
            continue
        gpios += "\t\t%s = <&%s %d %d>;\n" % (prop, bank(pin), pin % 32, flag)
    sfx = "" if n == 1 else str(n)
    out.append("&i2c%d {\t/* BR2_SENSOR_%d_V4L2 */\n\tv4l2_sensor%s: camera@%x {\n\t\tcompatible = \"%s\";\n"
               "\t\treg = <0x%x>;\n\n\t\t%s\n\n"
               "\t\t/* no pinctrl: the MCLK pad is muxed by &isp's, which the vendor ISP module claims */\n\n"
               "%s%s\n\t\tport {\n\t\t\tv4l2_sensor%s_out: endpoint {\n%s\t\t\t\t%s\n\t\t\t};\n\t\t};\n\t};\n};\n"
               % (bus, n, sfx, addr, comp, addr, clk, gpios, props, sfx,
                  "" if slot is None else "\t\t\t\treg = <%d>;\n" % slot, ep))
    say("V4L2 sensor %d: %s (%s) on i2c%d at 0x%02x, reset gpio %s" % (n, model, comp, bus, addr, reset))


for n in (1, 2):
    if re.search(r"^BR2_SENSOR_%d_V4L2=y$" % n, cfg, re.M):
        v4l2_sensor_node(n)


# ---- ms419xx: the Relmon MS41929 / MS41939 SPI motor driver --------------------
def ms419xx_node():
    m = root.get("ms419xx")
    if not isinstance(m, dict):
        return

    def fail(msg):
        say("ms419xx: %s" % msg)
        sys.exit(1)

    def gp(v, what):  # bare pin or {pin, active_low} -> (label, bit, active_low)
        al = 0
        if isinstance(v, dict):
            al = 1 if is_true(v.get("active_low")) else 0
            v = v.get("pin")
        if isinstance(v, bool) or not isinstance(v, int) or v < 0:
            fail("%s is not a pin" % what)
        lbl = bank(v)
        if lbl is None:
            fail("%s: pin %d has no gpio bank label" % (what, v))
        return (lbl, v % 32, al, v)

    def cell(t):
        return "<&%s %d %d>" % t[:3]

    def num(key, lo, hi, default=None, d=m):
        v = d.get(key, default)
        if v is None:
            return None
        if isinstance(v, bool) or not isinstance(v, int) or not lo <= v <= hi:
            fail("%s must be %d to %d" % (key, lo, hi))
        return v

    chip = m.get("chip")
    if chip not in ("ms41929", "ms41939"):
        fail('chip must be "ms41929" or "ms41939"')
    bus = m.get("bus")
    oscin = num("oscin", 1000000, 100000000)
    if oscin is None:
        fail("oscin (the chip's clock in Hz) is required")
    vd = gp(m.get("vd"), "vd")
    cs = gp(m.get("cs"), "cs")
    if cs[2]:
        fail("cs is active high (the node says spi-cs-high): no active_low on it")
    pins = [cs[3]]
    if bus == "gpio":
        sck, mosi, miso = (gp(m.get(k), k) for k in ("sck", "mosi", "miso"))
        pins += [sck[3], mosi[3], miso[3]]
    elif bus != "ssi1":
        fail('bus must be "gpio" or "ssi1"')
    elif not re.search(r"^\s*ssi1\s*:", tree, re.M) or "ssi1-b2-nce" not in open(pinsrc).read():
        fail("this kernel has no SSI1 pads for a GPIO chip select")

    used = list(pins) + [vd[3]]
    if m.get("reset") is not None:
        used.append(gp(m["reset"], "reset")[3])
    for mo in m.get("motors") or []:
        if isinstance(mo, dict) and mo.get("home") is not None:
            used.append(gp(mo["home"], "home")[3])
    if len(set(used)) != len(used):
        fail("two lines on one pin")
    # DT1 + DT2 must leave the chip half of the 16.7 ms period to run in
    dt1 = num("start_wait", 1, 15, 1)
    dt2 = max([num("start_excitation_wait", 1, 15, 4, d=mo) for mo in m.get("motors") or [] if isinstance(mo, dict)] or [4])
    if (dt1 + dt2) * 8192 * 1000000 // oscin > 8333:
        fail("start_wait + start_excitation_wait leave too little of the period")

    props = "\t\treg = <0>;\n\t\tspi-max-frequency = <500000>;\n\t\tspi-cpha;\n\t\tspi-cpol;\n" \
            "\t\tspi-cs-high;\n\t\tspi-lsb-first;\n\n\t\tclock-frequency = <%d>;\n" \
            "\t\tvd-gpios = %s;\n" % (oscin, cell(vd))
    if m.get("reset") is not None:
        props += "\t\treset-gpios = %s;\n" % cell(gp(m["reset"], "reset"))
    # the ranges are the binding's
    for key, prop, lo, hi in (("pwm_mode", "pwm-mode", 0, 31), ("pwm_resolution", "pwm-resolution", 0, 2),
                              ("start_wait", "start-wait", 1, 15)):
        v = num(key, lo, hi)
        if v is not None:
            props += "\t\trelmon,%s = <%d>;\n" % (prop, v)
    if is_true(m.get("ircut")):
        props += "\t\trelmon,ircut;\n"
        if is_true(m.get("ircut_reverse")):
            props += "\t\trelmon,ircut-reverse;\n"
        v = num("ircut_pulse_ms", 10, 2000)
        if v is not None:
            props += "\t\trelmon,ircut-pulse-ms = <%d>;\n" % v
    props += "\n\t\t#address-cells = <1>;\n\t\t#size-cells = <0>;\n"

    motors = m.get("motors")
    if not isinstance(motors, list) or not motors:
        fail("motors must list the axes")
    for mo in motors:
        if not isinstance(mo, dict):
            fail("a motor is an object")
        axis = num("axis", 0, 1, d=mo)
        if axis is None or (chip == "ms41939" and axis == 0):
            fail("axis is 0 (A/B, MS41929 only) or 1 (C/D)")
        travel = num("travel", 1, 1048576, d=mo)
        ppw = num("peak_pulse_width", 1, 255, d=mo)
        if travel is None or ppw is None:
            fail("a motor needs travel (steps) and peak_pulse_width")
        label = str(mo.get("label", "motor%d" % axis))
        if not re.fullmatch(r"[A-Za-z0-9_-]{1,15}", label):
            fail("label %r is not a short name" % label)
        node = "\n\t\tmotor@%d {\n\t\t\treg = <%d>;\n\t\t\tlabel = \"%s\";\n" % (axis, axis, label)
        node += "\t\t\trelmon,travel-steps = <%d>;\n\t\t\trelmon,peak-pulse-width = <%d>;\n" % (travel, ppw)
        for key, prop, lo, hi in (("home_position", "home-position", 0, travel),
                                  ("hold_pulse_width", "hold-pulse-width", 1, 255),
                                  ("start_excitation_wait", "start-excitation-wait", 1, 15),
                                  ("max_speed", "max-speed", 10, 1500),
                                  ("home_speed", "home-speed", 1, 1500)):
            v = num(key, lo, hi, d=mo)
            if v is not None:
                node += "\t\t\trelmon,%s = <%d>;\n" % (prop, v)
        if is_true(mo.get("reverse")):
            node += "\t\t\trelmon,reverse-direction;\n"
        if mo.get("home") is not None:
            node += "\t\t\thome-gpios = %s;\n" % cell(gp(mo["home"], "home"))
        node += "\t\t};\n"
        props += node

    dev = "\tms419xx: motor-driver@0 {\n\t\tcompatible = \"relmon,%s\";\n%s\t};\n" % (chip, props)
    if bus == "gpio":
        out.append("/ {\t/* ms419xx: %s on a GPIO SPI bus */\n\tspi-ms419xx {\n\t\tcompatible = \"spi-gpio\";\n"
                   "\t\tsck-gpios = %s;\n\t\tmosi-gpios = %s;\n\t\tmiso-gpios = %s;\n\t\tcs-gpios = %s;\n"
                   "\t\tnum-chipselects = <1>;\n\t\t#address-cells = <1>;\n\t\t#size-cells = <0>;\n\n%s\t};\n};\n"
                   % (chip, cell(sck), cell(mosi), cell(miso), cell(cs), dev.replace("\n\t", "\n\t\t").replace("\tms419xx:", "\t\tms419xx:", 1)))
    else:
        out.append("&ssi1 {\t/* ms419xx: %s, the chip select is a GPIO */\n\tstatus = \"okay\";\n\tnum-cs = <1>;\n"
                   "\tcs-gpios = %s;\n\tpinctrl-names = \"default\";\n\tpinctrl-0 = <&pins_ms419xx>;\n\n%s};\n"
                   % (chip, cell(cs), dev))
        out.append("&pinctrl {\n\tpins_ms419xx: ms419xx-ssi1 {\n\t\tfunction = \"ssi1\";\n"
                   "\t\tgroups = \"ssi1-b2-nce\";\n\t};\n};\n")
    # the generic board's card detect on a pad of the lens bus
    cd = re.search(r"cd-gpios\s*=\s*<&(gp[a-e])\s+(\d+)\s", tree)
    if cd and g.get("mmc_cd") is None:
        pin = "abcde".index(cd.group(1)[2]) * 32 + int(cd.group(2))
        if pin in pins:
            out.append("&msc0 {\t/* the card detect pad is the lens bus's */\n\t/delete-property/ cd-gpios;\n\tbroken-cd;\n};\n")
    # a second SPI bus must not take the flash controller's number: the boot loader's
    # mtdparts= names the flash by it
    if re.search(r"^\s*sfc\s*:", tree, re.M) and not re.search(r"^\s*spi0\s*=", tree, re.M):
        out.append("/ {\t/* the flash controller stays spi0 */\n\taliases {\n\t\tspi0 = &sfc;\n\t};\n};\n")
    say("ms419xx: %s on %s, %d motor(s)" % (chip, bus, len(motors)))


ms419xx_node()

if out:
    print("/* Generated by thingino-kopt from the board's profile. */\n")
    print("\n".join(out), end="")
PY
fi

if [ -s "$DTSDIR/$inc.tmp" ]; then
	if cmp -s "$DTSDIR/$inc.tmp" "$DTSDIR/$inc"; then
		rm -f "$DTSDIR/$inc.tmp"
	else
		mv "$DTSDIR/$inc.tmp" "$DTSDIR/$inc"
	fi
	grep -q "#include \"$inc\"" "$dts" || printf '\n#include "%s"\n' "$inc" >>"$dts"
else
	rm -f "$DTSDIR/$inc.tmp" "$DTSDIR/$inc"
	sed -i "/#include \"$inc\"/d" "$dts"
fi
exit 0
