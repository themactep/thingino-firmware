#!/usr/bin/env python3
"""The T41 PWM channels a board's lights need, as kernel options.

The 4.4 kernel's T41 PWM driver (CONFIG_PWM_INGENIC) takes its channels and
the pad of each at build time: PWM_CHANNEL<n>_ENABLE and a choice of two
pads per channel. This reads the camera's thingino.json and prints, one per
line, +OPTION for each option to turn on and -OPTION for the other pad of
the same channel, for the lights on a PWM pad: gpio.ir850, gpio.ir940,
gpio.white, and any gpio entry with a pwm_channel or pwm_level: the keys
and rules inject-kernel-dt.sh uses for the PWM pads on 7.x (keep the two
in step). The pin picks the pad: a T41 channel has two, so an entry with a
pwm_channel and no pin gets no channel. An active-low pin is left a GPIO
(a channel at rest drives its pad low, which would light it), as is a pin
that is not a PWM pad, or a channel another light already has; the lights
are taken before other entries. Notes go to stderr.

Usage: t41-pwm-channels.py <thingino.json>
"""
import json
import sys

# GPIO number -> (channel, pad): the T41's PWM pads, as the kernel's
# PWM_CHANNEL<n>_<pad> options name them
PADS = {
    49: (0, "PB17"), 79: (0, "PC15"),
    50: (1, "PB18"), 80: (1, "PC16"),
    40: (2, "PB08"), 81: (2, "PC17"),
    41: (3, "PB09"), 82: (3, "PC18"),
    45: (4, "PB13"), 105: (4, "PD09"),
    46: (5, "PB14"), 106: (5, "PD10"),
    47: (6, "PB15"), 107: (6, "PD11"),
    48: (7, "PB16"), 108: (7, "PD12"),
}
OTHER = {}
for _pin, (_ch, _pad) in PADS.items():
    OTHER.setdefault(_ch, []).append(_pad)


def say(msg):
    print("t41-pwm-channels: " + msg, file=sys.stderr)


def is_true(v):
    return v is True or str(v).lower() in ("true", "1", "yes")


def main(path):
    try:
        with open(path) as f:
            root = json.load(f)
    except (OSError, ValueError) as e:
        say("%s: %s, no PWM channels" % (path, e))
        return
    gpio = root.get("gpio") if isinstance(root, dict) else None
    if not isinstance(gpio, dict):
        say("%s: no gpio object, no PWM channels" % path)
        return
    lights = ("ir850", "ir940", "white")
    taken = {}
    for key in [k for k in lights if k in gpio] + sorted(k for k in gpio if k not in lights):
        v = gpio[key]
        asked = isinstance(v, dict) and ("pwm_channel" in v or "pwm_level" in v)
        if key not in lights and not asked:
            continue
        pin, low = (v.get("pin"), is_true(v.get("active_low"))) if isinstance(v, dict) else (v, False)
        if isinstance(pin, str) and pin.isdigit():
            pin = int(pin)
        if isinstance(pin, bool) or not isinstance(pin, int) or pin < 0:
            if isinstance(v, dict) and "pwm_channel" in v:
                say("gpio.%s: pwm_channel %s with no pin; the T41 needs the pin to pick the "
                    "pad, no channel" % (key, v.get("pwm_channel")))
            continue
        if pin not in PADS:
            if asked:
                say("gpio.%s pin %d is not a PWM pad, left a GPIO" % (key, pin))
            continue
        ch, pad = PADS[pin]
        if isinstance(v, dict) and "pwm_channel" in v and str(v["pwm_channel"]) != str(ch):
            say("gpio.%s: pwm_channel %s, but pin %d is PWM%d's pad: PWM%d" % (key, v["pwm_channel"], pin, ch, ch))
        if low:
            say("gpio.%s pin %d is active low, left a GPIO" % (key, pin))
            continue
        if ch in taken:
            say("gpio.%s pin %d: PWM%d is gpio.%s's, left a GPIO" % (key, pin, ch, taken[ch]))
            continue
        taken[ch] = key
        say("gpio.%s %d on PWM%d (%s)" % (key, pin, ch, pad))
        print("+CONFIG_PWM_CHANNEL%d_ENABLE" % ch)
        print("+CONFIG_PWM_CHANNEL%d_%s" % (ch, pad))
        for other in OTHER[ch]:
            if other != pad:
                print("-CONFIG_PWM_CHANNEL%d_%s" % (ch, other))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
