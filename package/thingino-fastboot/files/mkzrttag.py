#!/usr/bin/env python3
"""Build a 64 KiB Zeratul tag for the falcon-mode SPL (gtxaspec/u-boot, T30).

The layout follows the vendor format that boot/zrt_tag.c parses: head magic at
0, 4 KiB segments (CMDL, ENVI, BTIF and optionally SENS) in the first half,
the same segments again in the second half as backups, end marker at 0xfffc.

  mkzrttag.py -o tag.bin --cmdline "..." --kernel 0x190000@0x50000 \
      [--rootfs 0@0] [--sens sens.bin]

"--rootfs 0@0" keeps the root file system on flash (root= on the command
line), which is how the Thingino layout boots.
"""
import argparse
import struct

HEAD = 0xa108c309
END = 0x55aacc33
SEG = 0x1000
AREA = 0x10000


def segment(magic, payload):
    data = magic.encode() + payload
    if len(data) > SEG:
        raise SystemExit(f"{magic}: {len(data)} bytes, more than a segment")
    return data + b"\xff" * (SEG - len(data))


def ext(text):
    size, off = text.split("@")
    return int(size, 0), int(off, 0)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("-o", "--output", required=True)
    ap.add_argument("--cmdline", required=True)
    ap.add_argument("--env", default="")
    ap.add_argument("--kernel", required=True, help="SIZE@OFFSET")
    ap.add_argument("--rootfs", default="0@0", help="SIZE@OFFSET, 0@0 = none")
    ap.add_argument("--sens", help="raw SENS segment body (after the magic)")
    a = ap.parse_args()

    ks, ko = ext(a.kernel)
    rs, ro = ext(a.rootfs)
    btif = f"kernel={ks // 1024}K@0x{ko:X} rootfs={rs // 1024}K@0x{ro:X}"

    segs = []
    if a.sens:
        segs.append(segment("SENS", open(a.sens, "rb").read()))
    segs.append(segment("CMDL", a.cmdline.encode() + b"\0"))
    segs.append(segment("ENVI", a.env.encode() + b"\0"))
    segs.append(segment("BTIF", btif.encode() + b"\0"))

    half = AREA // 2
    if (1 + len(segs)) * SEG > half:
        raise SystemExit("too many segments")
    tag = bytearray(b"\xff" * AREA)
    struct.pack_into("<I", tag, 0, HEAD)
    for i, s in enumerate(segs):
        tag[(1 + i) * SEG:(2 + i) * SEG] = s
        tag[half + (1 + i) * SEG:half + (2 + i) * SEG] = s
    struct.pack_into("<I", tag, AREA - 4, END)
    open(a.output, "wb").write(tag)
    print(f"{a.output}: {btif}")


if __name__ == "__main__":
    main()
