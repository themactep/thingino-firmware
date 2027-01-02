#!/usr/bin/env python3
"""Pack and verify the files that the firmware upgrade page of UVision's
SigmaStar camera modules takes. There are two vendor firmwares, each with a
flash map and a format of its own:

  ANJOY888, Anjvision's (the MC modules). A 0x614-byte header, then the kernel
  (a uImage) and the rootfs (a squashfs):

    0x000  "ANJOY888"
    0x008  CRC32 of the header, this field as zero
    0x00c  file size
    0x010  the sections present, a bit each: 1 kernel, 2 rootfs; a few vendor
           files have further ones, which are not handled here
    0x014  kernel: offset, size, CRC32, version[256]
    0x120  rootfs: offset, size, version[256], CRC32
    0x22c  empty, a build date, or a further section's header

  The camera looks for its product name in the version strings, and ignores a
  file without it; --like takes them from a vendor file for the same camera.

  ABUF, of the N modules (N801B, N803). A 0x30-byte header, files, "ABEF":

    0x00  "ABUF"
    0x04  number of files, 0x08 restart afterwards, 0x0c version
    0x14  customer, 0xffffffff for any; 0x18 platform, a byte, 0 for any

  and for each file a 0xb0-byte header, then its data:

    0x00  name[128], 0x80 the name's checksum, 16 bits
    0x84  size, 0x8c type, 16 bits: 2 a file, 4 a script to run at the end
    0x90  offset of the data in the ABUF file

  Nothing in it tells the modules apart: they have the same platform. The
  script that writes the flash does, by the flash map, the RAM and the sensor.

Numbers are little-endian. The kernel's flash map decides which one make
writes:

    uvisionpack.py make --like VENDOR.bin uImage rootfs.squashfs OUT.bin
    uvisionpack.py make --kernel-version S --rootfs-version S uImage rootfs.squashfs OUT.bin
    uvisionpack.py make --sensor gc8613 uImage rootfs.squashfs OUT.bin
    uvisionpack.py verify FILE.bin

The page keeps the vendor's U-Boot, whose command line cannot start Thingino.
make takes only a kernel that forces a command line of its own, for one of the
vendor's flash maps (docs/cameras/uvision-infinity6c.md).
"""
import argparse
import hashlib
import lzma
import re
import struct
import sys
import zlib
from pathlib import Path

MAGIC = b'ANJOY888'
HDR_SIZE = 0x614
HEAD = struct.Struct('<8s3I')
KERNEL = struct.Struct('<3I256s')
ROOTFS = struct.Struct('<2I256sI')
KERNEL_ROOTFS = 1 | 2
KERNEL_AT = HEAD.size
ROOTFS_AT = KERNEL_AT + KERNEL.size
UIMAGE_MAGIC = b'\x27\x05\x19\x56'
UIMAGE_HDR = 64
# arch/arm/kernel/atags_parse.c has this message only with CONFIG_CMDLINE_FORCE;
# the command line's text is in the kernel either way.
FORCED = b'Ignoring tag cmdline (using the default kernel command line)'
# The vendors' flash maps, offset and size: where the page writes. "all" is what
# sysupgrade writes through to move the camera to the Thingino layout.
VENDOR_MAPS = {
    'ANJOY888': {'kernel': (0x30000, 0x200000), 'rootfs': (0x230000, 0xcd0000),
                 'data': (0xf00000, 0x100000), 'all': (0, 0x1000000)},
    'ABUF': {'kernel': (0x50000, 0x200000), 'rootfs': (0x250000, 0xd10000),
             'data': (0xf60000, 0xa0000), 'all': (0, 0x1000000)},
}

ABUF_HEAD = struct.Struct('<4s4x2I4xIB23x')
ABUF_FILE = struct.Struct('<128sH2xI4xH2xI28x')
ABUF_END = b'ABEF'
ABUF_PLAIN, ABUF_SCRIPT = 2, 4
BLOCK = 0x10000
# The vendor's firmware has the unit's address in its settings only, which
# Thingino replaces. The script leaves it in the last block of the rootfs
# partition, for the first start.
ABUF_MAC_BLOCK = VENDOR_MAPS['ABUF']['rootfs'][1] // BLOCK - 1
ABUF_KERNEL, ABUF_ROOTFS = '/tmp/thingino_kernel', '/tmp/thingino_rootfs'
ABUF_INSTALL = 'thingino_install.sh'
# Run as root by the vendor's firmware, which restarts the camera after it. It
# writes only the kernel (mtd2) and the rootfs (mtd3), never the bootloader
# (mtd0) or its environment (mtd1). The vendor's rootfs is in use while it is
# written, so every tool and both images are read into the page cache before
# that partition is erased: a tool that is not cached cannot be run afterwards.
# The vendor's firmware has little spare RAM, so nothing is copied to /tmp.
INSTALL = r"""#!/bin/sh
K=@KERNEL@
R=@ROOTFS@

say() {
	echo "thingino: $*" >/dev/console
}

stop() {
	say "$*. Nothing is written."
	exit 1
}

# The page takes a file for another of these modules too; refuse one that is
# not for this camera before anything is written.
map=$(sed -n 's/^mtd[0-9]*: \([0-9a-f]*\) .* "\(.*\)"$/\2:\1/p' /proc/mtd | tr '\n' ' ')
[ "$map" = "BOOT:0004f000 ENV:00001000 KERNEL:00200000 rootfs:00d10000 customer:000a0000 " ] ||
	stop "This is not the flash map the file is for"
grep -qE ' LX_MEM=(0x)?@RAM@( |$)' /proc/cmdline || stop "This camera's RAM is not 0x@RAM@"
grep -qi '_@SENSOR@' /proc/modules || stop "This camera's sensor is not the @SENSOR@"
mac=$(cat /sys/class/net/eth0/address)
echo "$mac" | grep -qE '^([0-9a-f]{2}:){5}[0-9a-f]{2}$' || stop "eth0 has no address"
[ "$(md5sum <"$K")" = "@KERNEL_MD5@  -" ] && [ "$(md5sum <"$R")" = "@ROOTFS_MD5@  -" ] ||
	stop "The file did not arrive whole"

# Cache every tool and both images before the rootfs is erased. The shared libc
# is already faulted in by the busybox calls above, which run before this.
for f in /bin/busybox /bin/sh /bin/dd /usr/bin/dd /bin/sync /usr/bin/sync \
	/bin/md5sum /usr/bin/md5sum /sbin/flash_eraseall /usr/sbin/flash_eraseall \
	/bin/reboot /sbin/reboot /usr/bin/killall "$K" "$R"; do
	[ -e "$f" ] && cat "$f" >/dev/null 2>&1
done

# put DEVICE FILE BLOCKS MD5
put() {
	for try in 1 2 3; do
		say "writing $1, try $try"
		flash_eraseall "$1" >/dev/null 2>&1
		dd if="$2" of="$1" bs=64k 2>/dev/null
		sync
		[ "$(dd if="$1" bs=64k count="$3" 2>/dev/null | md5sum)" = "$4  -" ] && return 0
	done
	return 1
}

# The kernel first, and its read-back is the gate: the mounted rootfs is left
# alone unless the kernel is in.
put /dev/mtd2 "$K" @KERNEL_BLOCKS@ @KERNEL_MD5@ || {
	say "The kernel could not be written, and the vendor's is erased."
	say "The camera needs its serial console or a flash programmer to start again."
	exit 1
}
put /dev/mtd3 "$R" @ROOTFS_BLOCKS@ @ROOTFS_MD5@ || say "The rootfs may be incomplete"
# The unit's MAC, in the last block of the rootfs partition, for the first boot.
echo "eth.mac=$mac" | dd of=/dev/mtd3 bs=64k seek=@MAC_BLOCK@ conv=sync 2>/dev/null
say "done, restarting"
sync
# A plain reboot can return without restarting here; the watchdog does not.
reboot -f 2>/dev/null
killall watchdog 2>/dev/null
exec 3>/dev/watchdog
while :; do :; done
"""


def text(raw):
    return raw.split(b'\0')[0].decode('ascii', 'replace')


def anjoy_parse(img):
    if len(img) < HDR_SIZE or img[:8] != MAGIC:
        raise ValueError('not an ANJOY888 file')
    _, crc, size, sections = HEAD.unpack_from(img)
    koff, ksize, kcrc, kver = KERNEL.unpack_from(img, KERNEL_AT)
    roff, rsize, rver, rcrc = ROOTFS.unpack_from(img, ROOTFS_AT)
    return {'crc': crc, 'size': size, 'sections': sections,
            'kernel': (koff, ksize, kcrc, text(kver)),
            'rootfs': (roff, rsize, rcrc, text(rver))}


def anjoy_header_crc(hdr):
    return zlib.crc32(hdr[:8] + bytes(4) + hdr[12:HDR_SIZE])


def anjoy_pack(kernel, rootfs, kver, rver, like=None):
    """like: a vendor file whose unused header bytes are kept."""
    hdr = bytearray(like[:HDR_SIZE] if like else bytes(HDR_SIZE))
    HEAD.pack_into(hdr, 0, MAGIC, 0, HDR_SIZE + len(kernel) + len(rootfs),
                   KERNEL_ROOTFS)
    KERNEL.pack_into(hdr, KERNEL_AT, HDR_SIZE, len(kernel), zlib.crc32(kernel), kver)
    ROOTFS.pack_into(hdr, ROOTFS_AT, HDR_SIZE + len(kernel), len(rootfs), rver,
                     zlib.crc32(rootfs))
    struct.pack_into('<I', hdr, 8, anjoy_header_crc(hdr))
    return bytes(hdr) + kernel + rootfs


def abuf_checksum(name):
    """The Internet checksum of a file name."""
    name += bytes(len(name) % 2)
    total = sum(struct.unpack(f'<{len(name) // 2}H', name))
    while total >> 16:
        total = (total >> 16) + (total & 0xffff)
    return ~total & 0xffff


def abuf_pack(files):
    """files: (name, data, type), in the order the camera handles them."""
    out = bytearray(ABUF_HEAD.pack(b'ABUF', 1, 1, 0xffffffff, 0))
    struct.pack_into('<I', out, 4, len(files))
    for name, data, kind in files:
        name = name.encode('ascii')
        out += ABUF_FILE.pack(name, abuf_checksum(name), len(data), kind,
                              len(out) + ABUF_FILE.size)
        out += data
    return bytes(out + ABUF_END)


def abuf_parse(img):
    if len(img) < ABUF_HEAD.size + len(ABUF_END) or img[:4] != b'ABUF':
        raise ValueError('not an ABUF file')
    files, at, end = [], ABUF_HEAD.size, len(img) - len(ABUF_END)
    while at + ABUF_FILE.size <= end:
        name, crc, size, kind, offset = ABUF_FILE.unpack_from(img, at)
        at += ABUF_FILE.size
        files.append((name.split(b'\0')[0], crc, kind, offset == at, img[at:min(at + size, end)], size))
        at += size
    return struct.unpack_from('<I', img, 4)[0], files, at == end and img[end:] == ABUF_END


def abuf_install(kernel, rootfs, ram, sensor):
    """The files of an installer. The kernel and the rootfs are padded to
    whole blocks, which the script can read back."""
    parts = [data + b'\xff' * (-len(data) % BLOCK) for data in (kernel, rootfs)]
    script = INSTALL
    for key, value in (('KERNEL', ABUF_KERNEL), ('ROOTFS', ABUF_ROOTFS),
                       ('KERNEL_MD5', hashlib.md5(parts[0]).hexdigest()),
                       ('ROOTFS_MD5', hashlib.md5(parts[1]).hexdigest()),
                       ('KERNEL_BLOCKS', len(parts[0]) // BLOCK),
                       ('ROOTFS_BLOCKS', len(parts[1]) // BLOCK),
                       ('MAC_BLOCK', ABUF_MAC_BLOCK), ('RAM', f'{ram:x}'), ('SENSOR', sensor)):
        script = script.replace(f'@{key}@', str(value))
    return [(ABUF_KERNEL, parts[0], ABUF_PLAIN), (ABUF_ROOTFS, parts[1], ABUF_PLAIN),
            (ABUF_INSTALL, script.encode('ascii'), ABUF_SCRIPT)]


def kernel_data(uimage):
    """The kernel in a uImage, unpacked."""
    if len(uimage) < UIMAGE_HDR or uimage[:4] != UIMAGE_MAGIC:
        raise ValueError('the kernel is not a uImage')
    hcrc, size, dcrc = (struct.unpack_from('>I', uimage, at)[0] for at in (4, 12, 24))
    if zlib.crc32(uimage[:4] + bytes(4) + uimage[8:UIMAGE_HDR]) != hcrc:
        raise ValueError('the uImage is damaged: its header fails its CRC')
    data = uimage[UIMAGE_HDR:UIMAGE_HDR + size]
    if len(data) != size or zlib.crc32(data) != dcrc:
        raise ValueError('the uImage is cut short or damaged: its data fails its CRC')
    try:
        return lzma.LZMADecompressor().decompress(data)
    except lzma.LZMAError:
        return data  # not compressed


def kernel_cmdline(data):
    """The command line with a flash map that the kernel forces."""
    m = re.search(rb'[ -~]*mtdparts=NOR_FLASH:[ -~]+', data)
    if not m:
        raise ValueError('the kernel has no command line of its own with a flash map: '
                         "it would not start under the vendor's U-Boot")
    if FORCED not in data:
        raise ValueError('the kernel does not force its command line (CONFIG_CMDLINE_FORCE): '
                         "it would take the vendor's and not start")
    return m.group().decode()


def check_cmdline(cmdline):
    """The format of the vendor whose flash map the command line has. Any other
    one is refused."""
    units = {'': 1, 'k': 1024, 'm': 1024 * 1024}
    number = r'(0x[0-9a-fA-F]+|\d+)([kKmM]?)'
    parts, names, at = {}, [], 0
    for part in re.search(r'mtdparts=NOR_FLASH:(\S+)', cmdline).group(1).split(','):
        m = re.fullmatch(number + '(?:@' + number + r')?\(([^)]+)\)(?:ro)?', part)
        if not m:
            raise ValueError(f"cannot read {part!r} in the kernel's flash map")
        size, unit, off, off_unit, name = m.groups()
        if off:
            at = int(off, 0) * units[off_unit.lower()]
        size = int(size, 0) * units[unit.lower()]
        parts[name] = (at, size)
        names.append(name)
        at += size
    # The one with this kernel partition, for a message that helps
    fmt = next((f for f, m in VENDOR_MAPS.items() if parts.get('kernel') == m['kernel']), 'ANJOY888')
    for name, (off, size) in VENDOR_MAPS[fmt].items():
        if parts.get(name) != (off, size):
            have = '0x%x at 0x%x' % parts[name][::-1] if name in parts else 'none'
            raise ValueError(f"not a kernel for the vendor's flash map: its {name} partition "
                             f'is {have}, not 0x{size:x} at 0x{off:x}')
    for word in (f"root=/dev/mtdblock{names.index('rootfs')}", 'init=/init'):
        if word not in cmdline.split():
            raise ValueError(f"the kernel's command line does not have {word}")
    return fmt


# The vendor's MC800S5 firmware calls the SoC 378DE, and the module has an
# SSC378QE. Every other board's version string has its own SoC.
MC800S5_SOC = ('SSC378QE', '378DE', 'MC800S5_')


def check_soc(data, kver, rver):
    """The model in the kernel's device tree, refused if it names another SoC
    than the version string does: the letters after the number tell the RAM."""
    m = re.search(rb'[ -~]+ \((SSC\w+) \+ [ -~]+\)', data)
    if not m:
        return 'no model found'
    model, soc = m.group().decode(), m.group(1).decode()
    want = re.search(r'LINUX_(\d\w+)', kver or '')
    mc800s5 = want and (soc, want.group(1), (rver or '')[:8]) == MC800S5_SOC
    if want and 'SSC' + want.group(1) != soc and not mc800s5:
        raise ValueError(f'the kernel is for {model}, and the version string {kver!r} for another SoC')
    return model


def check_squashfs(rootfs):
    if len(rootfs) < 96 or rootfs[:4] != b'hsqs':
        raise ValueError('the rootfs is not a squashfs')
    used = struct.unpack_from('<Q', rootfs, 0x28)[0]
    if not 96 < used <= len(rootfs):
        raise ValueError(f'the rootfs is cut short or damaged: {len(rootfs)} bytes, '
                         f'and its superblock says {used}')


def version(value):
    raw = value.encode('ascii')
    if not raw or len(raw) > 255:
        raise ValueError(f'bad version string {value!r}')
    return raw


def make_anjoy(args, kernel, rootfs):
    like = None
    kver, rver = args.kernel_version, args.rootfs_version
    if args.sensor:
        raise ValueError('--sensor is for the N modules, and this kernel is for the ANJOY888 flash map')
    if args.like:
        like = Path(args.like).read_bytes()
        info = anjoy_parse(like)
        if anjoy_header_crc(like) != info['crc'] or info['size'] != len(like):
            raise ValueError(f'{args.like} is cut short or damaged')
        if info['sections'] != KERNEL_ROOTFS:
            raise ValueError(f"{args.like} is not a kernel and a rootfs only "
                             f"(sections 0x{info['sections']:x})")
        kver, rver = kver or info['kernel'][3], rver or info['rootfs'][3]
    if not kver or not rver:
        raise ValueError('give --like, or both --kernel-version and --rootfs-version')
    return (anjoy_pack(kernel, rootfs, version(kver), version(rver), like), kver, rver,
            f'kernel {len(kernel)} ({kver}), rootfs {len(rootfs)} ({rver})')


def make_abuf(args, kernel, rootfs, cmdline):
    if args.like or args.kernel_version or args.rootfs_version:
        raise ValueError('version strings are for ANJOY888 files, and this kernel is for the ABUF flash map')
    if not re.fullmatch(r'[a-z]+\d+[a-z]*', args.sensor or ''):
        raise ValueError("give --sensor, the camera's (gc8613, imx415)")
    ram = re.search(r' LX_MEM=(0x[0-9a-fA-F]+)(?: |$)', cmdline)
    if not ram:
        raise ValueError("the kernel's command line does not have LX_MEM")
    ram = int(ram.group(1), 16)
    return (abuf_pack(abuf_install(kernel, rootfs, ram, args.sensor)), None, None,
            f'kernel {len(kernel)}, rootfs {len(rootfs)}, for 0x{ram:x} of RAM and the {args.sensor}')


def cmd_make(args):
    kernel = Path(args.kernel).read_bytes()
    rootfs = Path(args.rootfs).read_bytes()
    data = kernel_data(kernel)
    cmdline = kernel_cmdline(data)
    fmt = check_cmdline(cmdline)
    if fmt == 'ABUF':
        img, kver, rver, what = make_abuf(args, kernel, rootfs, cmdline)
    else:
        img, kver, rver, what = make_anjoy(args, kernel, rootfs)
    model = check_soc(data, kver, rver)
    check_squashfs(rootfs)
    room = {name: VENDOR_MAPS[fmt][name][1] for name in ('kernel', 'rootfs')}
    if fmt == 'ABUF':
        room['rootfs'] = ABUF_MAC_BLOCK * BLOCK
    for name, part in (('kernel', kernel), ('rootfs', rootfs)):
        if len(part) > room[name]:
            raise ValueError(f'the {name} is {len(part)} bytes, over its partition of {room[name]}')
    Path(args.out).write_bytes(img)
    print(f'{args.out}: {fmt}, {what}')
    print(f'The kernel is for: {model}')
    print(f'It forces: {cmdline}')
    return 0


def verify_anjoy(img, check):
    info = anjoy_parse(img)
    check(f"header crc 0x{info['crc']:08x}", anjoy_header_crc(img) == info['crc'])
    check(f"file size {info['size']}", info['size'] == len(img))
    for name in ('kernel', 'rootfs'):
        off, size, crc, ver = info[name]
        data = img[off:off + size]
        check(f'{name} at 0x{off:x} size {size} crc 0x{crc:08x} "{ver}"',
              size > 0 and len(data) == size and zlib.crc32(data) == crc)
    if info['sections'] & KERNEL_ROOTFS != KERNEL_ROOTFS:
        check(f"kernel and rootfs present (sections 0x{info['sections']:x})", False)
    elif info['sections'] != KERNEL_ROOTFS:
        print(f"  sections 0x{info['sections']:x}: only the kernel and the rootfs are checked")


def verify_abuf(img, check):
    count, files, whole = abuf_parse(img)
    sums = {}
    for name, crc, kind, placed, data, size in files:
        good = crc == abuf_checksum(name) and placed and len(data) == size
        check(f"{text(name)} type {kind} size {size}", good)
        sums[text(name)] = hashlib.md5(data).hexdigest()
        script = data if kind == ABUF_SCRIPT else b''
    check(f'{count} files, and the end mark', whole and count == len(files))
    if ABUF_INSTALL in sums:
        for name in (ABUF_KERNEL, ABUF_ROOTFS):
            check(f'the script has the md5 of {name}', sums.get(name, '-').encode() in script)
        print('  the rest of the script is not checked')
    else:
        print('  the format has no checksum of the data: only its structure is checked')


def cmd_verify(args):
    img = Path(args.image).read_bytes()
    ok = True

    def check(label, good):
        nonlocal ok
        ok &= good
        print(f"  {label} {'ok' if good else 'BAD'}")

    if img[:4] == b'ABUF':
        verify_abuf(img, check)
    elif img[:8] == MAGIC:
        verify_anjoy(img, check)
    else:
        raise ValueError(f'{args.image} is neither an ANJOY888 nor an ABUF file')
    print('OK' if ok else 'FAILED')
    return 0 if ok else 1


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest='cmd', required=True)
    p = sub.add_parser('make', help='pack a kernel and a rootfs')
    p.add_argument('--like', metavar='VENDOR.bin', help='take the version strings from this file')
    p.add_argument('--kernel-version')
    p.add_argument('--rootfs-version')
    p.add_argument('--sensor', help='for the N modules: install only on a camera with this sensor')
    p.add_argument('kernel')
    p.add_argument('rootfs')
    p.add_argument('out')
    p.set_defaults(func=cmd_make)
    p = sub.add_parser('verify', help='check a file')
    p.add_argument('image')
    p.set_defaults(func=cmd_verify)
    args = ap.parse_args()
    try:
        return args.func(args)
    except (OSError, ValueError) as e:
        print(f'uvisionpack: {e}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
