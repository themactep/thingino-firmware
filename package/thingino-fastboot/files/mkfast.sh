#!/bin/sh
# mkfast.sh TARGET_DIR FASTINIT GEN_INIT_CPIO LZOP READELF MAX OUT
#
# Builds the "fast" partition payload: an initramfs with /fastinit as /init,
# the streamer (timpsd) with the libraries it needs, the ISP/sensor/audio
# modules of /etc/modules.d and the sensor data, packed as an lzop cpio in the
# Zeratul ramdisk format (the lzop magic replaced by the payload length) that
# the falcon SPL loads. Fails when the result is larger than MAX bytes (the
# last 64 KiB of the partition hold the fastcfg config snapshot).
# shellcheck disable=SC3043  # busybox ash supports local; POSIX does not define it
set -e

T=$1
FASTINIT=$2
GEN=$3
LZOP=$4
READELF=$5
MAX=$6
OUT=$7

W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
L=$W/list
: >"$L"
SEEN=" "

# real file behind a path inside the target dir (symlinks may be absolute)
resolve() {
	local p l n
	p=$1
	n=0
	while [ -L "$T$p" ] && [ $n -lt 16 ]; do
		l=$(readlink "$T$p")
		case "$l" in
			/*) p=$l ;;
			*) p=$(dirname "$p")/$l ;;
		esac
		n=$((n + 1))
	done
	[ -f "$T$p" ] && echo "$T$p"
}

add_file() { # path-in-initramfs source mode
	case "$SEEN" in *" $1 "*) return 0 ;; esac
	SEEN="$SEEN$1 "
	echo "file $1 $2 $3 0 0" >>"$L"
}

find_lib() {
	local d
	for d in /lib /usr/lib; do
		[ -e "$T$d/$1" ] || [ -L "$T$d/$1" ] || continue
		echo "$d/$1"
		return 0
	done
	return 1
}

add_elf() { # path-in-target: the file and, recursively, its NEEDED libraries
	local src interp needed lib p
	src=$(resolve "$1") || {
		echo "mkfast: $1 missing" >&2
		exit 1
	}
	case "$SEEN" in *" $1 "*) return 0 ;; esac
	add_file "$1" "$src" 755
	interp=$("$READELF" -lW "$src" | sed -n 's/.*Requesting program interpreter: \(.*\)\]/\1/p')
	needed=$("$READELF" -dW "$src" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p')
	[ -n "$interp" ] && add_elf "$interp"
	for lib in $needed; do
		p=$(find_lib "$lib") || {
			echo "mkfast: $lib (needed by $1) missing" >&2
			exit 1
		}
		add_elf "$p"
	done
}

for d in /dev /bin /sbin /usr /usr/bin /usr/sbin /lib /lib/modules /usr/lib \
	/etc /etc/default /etc/ssl /etc/ssl/certs /etc/ssl/private /etc/modules.d /proc /sys \
	/run /tmp /var /newroot /usr/share /usr/share/sensor /usr/share/fonts; do
	echo "dir $d 755 0 0" >>"$L"
done
echo "nod /dev/console 600 0 0 c 5 1" >>"$L"
echo "nod /dev/null 666 0 0 c 1 3" >>"$L"

add_elf /usr/bin/timpsd

# modules: the lists fastinit loads, each module under /lib/modules/<name>.ko
for list in 20-isp 30-sensor 40-audio; do
	[ -f "$T/etc/modules.d/$list" ] || continue
	add_file "/etc/modules.d/$list" "$T/etc/modules.d/$list" 644
	grep -v '^[[:space:]]*\(#\|$\)' "$T/etc/modules.d/$list" | while read -r name _; do
		# modprobe treats - and _ alike; the list may use either
		alt=$(echo "$name" | tr _ -)
		ko=$(find "$T/lib/modules" \( -name "$name.ko" -o -name "$alt.ko" \) | head -n 1)
		[ -n "$ko" ] || {
			echo "mkfast: module $name missing" >&2
			exit 1
		}
		echo "file /lib/modules/$name.ko $ko 644 0 0" >>"$L"
	done
done

# sensor data, OSD font and the files timpsd reads from /etc at start
for f in "$T"/usr/share/sensor/*; do
	[ -f "$f" ] && add_file "/usr/share/sensor/${f##*/}" "$f" 644
done
# /etc/sensor is usually an absolute link, which -e cannot follow here
{ [ -e "$T/etc/sensor" ] || [ -L "$T/etc/sensor" ]; } &&
	echo "slink /etc/sensor /usr/share/sensor 777 0 0" >>"$L"
f=$(resolve /usr/share/fonts/default.ttf) && add_file /usr/share/fonts/default.ttf "$f" 644
for e in timps.conf default/timpsd TZ hostname passwd group; do
	f=$(resolve "/etc/$e") && add_file "/etc/$e" "$f" 644
done
f=$(resolve /usr/lib/os-release) && add_file /etc/os-release "$f" 644

# Other packages add to the initramfs with lists in
# /usr/share/thingino-fastboot/fast.d/*.list, one entry per line:
#   elf PATH         a program and the libraries it needs
#   file PATH        a file (skipped when the target has none)
#   run PATH [ARGS]  like elf; fastinit starts it after the first JPEG
#   early PATH [ARGS] like elf; fastinit starts it right after the streamer
RUN=$W/fastinit.run
EARLY=$W/fastinit.early
: >"$RUN"
: >"$EARLY"
for list in "$T"/usr/share/thingino-fastboot/fast.d/*.list; do
	[ -f "$list" ] || continue
	while read -r kind path args; do
		case "$kind" in
			elf) add_elf "$path" ;;
			file) f=$(resolve "$path") && add_file "$path" "$f" 644 ;;
			run)
				add_elf "$path"
				echo "$path $args" >>"$RUN"
				;;
			early)
				add_elf "$path"
				echo "$path $args" >>"$EARLY"
				;;
			"" | "#"*) ;;
			*)
				echo "mkfast: ${list##*/}: unknown entry '$kind'" >&2
				exit 1
				;;
		esac
	done <"$list"
done
[ -s "$RUN" ] && add_file /etc/fastinit.run "$RUN" 644
[ -s "$EARLY" ] && add_file /etc/fastinit.early "$EARLY" 644

add_file /init "$FASTINIT" 755

"$GEN" "$L" >"$W/fast.cpio"
"$LZOP" -9 -q -o "$W/fast.cpio.lzo" "$W/fast.cpio"
python3 - "$W/fast.cpio.lzo" "$OUT" "$MAX" <<'PY'
import struct, sys
b = bytearray(open(sys.argv[1], 'rb').read())
b[0:4] = struct.pack('<I', len(b))	# Zeratul: length in place of the lzop magic
if len(b) > int(sys.argv[3]):
    sys.exit(f"mkfast: {len(b)} bytes, more than {sys.argv[3]}")
open(sys.argv[2], 'wb').write(b)
PY
echo "mkfast: $(wc -c <"$OUT") bytes ($(wc -c <"$W/fast.cpio") unpacked)"
