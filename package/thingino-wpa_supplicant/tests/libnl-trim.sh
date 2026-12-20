#!/bin/sh
# Host test for libnl-trim.sh: builds fake libnl libraries and programs with
# the host compiler and checks which libraries the trim keeps.
# Usage: package/thingino-wpa_supplicant/tests/libnl-trim.sh

set -e

here=$(cd "$(dirname "$0")" && pwd)
trim="$here/../libnl-trim.sh"
cc="${CC:-cc}"
readelf="${READELF:-readelf}"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail() {
	echo "FAIL: $*"
	exit 1
}

mklib() {
	# mklib <dir> <name> [needed lib names...]
	dir="$1"
	name="$2"
	shift 2
	echo "int ${name%%-3}_x(void) { return 0; }" | tr '-' '_' >"$work/$name.c"
	links=""
	for n in "$@"; do
		links="$links -l:$n.so.200"
	done
	# shellcheck disable=SC2086 # links holds separate linker flags
	"$cc" -shared -fPIC -o "$dir/usr/lib/$name.so.200.0.0" \
		-Wl,-soname,"$name.so.200" "$work/$name.c" -L"$dir/usr/lib" \
		-Wl,--no-as-needed $links
	ln -sf "$name.so.200.0.0" "$dir/usr/lib/$name.so.200"
}

mkprog() {
	# mkprog <dir> <name> [needed lib names...]
	dir="$1"
	name="$2"
	shift 2
	echo "int main(void) { return 0; }" >"$work/$name.c"
	links=""
	for n in "$@"; do
		links="$links -l:$n.so.200"
	done
	# shellcheck disable=SC2086 # links holds separate linker flags
	"$cc" -o "$dir/usr/sbin/$name" "$work/$name.c" -L"$dir/usr/lib" \
		-Wl,--no-as-needed $links
}

mktarget() {
	t="$work/$1"
	mkdir -p "$t/usr/lib" "$t/usr/sbin"
	mklib "$t" libnl-3
	mklib "$t" libnl-genl-3 libnl-3
	mklib "$t" libnl-route-3 libnl-3
	mklib "$t" libnl-nf-3 libnl-route-3 libnl-3
	mklib "$t" libnl-idiag-3 libnl-3
	mklib "$t" libnl-xfrm-3 libnl-3
	mklib "$t" libnl-cli-3 libnl-route-3 libnl-3
	mkprog "$t" wpa_supplicant libnl-3 libnl-genl-3
	echo "$t"
}

present() {
	[ -e "$1/usr/lib/$2.so.200" ]
}

# 1: only wpa_supplicant links libnl: everything but libnl-3/genl goes
t=$(mktarget a)
"$trim" "$t" "$readelf" >/dev/null
present "$t" libnl-3 || fail "a: libnl-3 removed"
present "$t" libnl-genl-3 || fail "a: libnl-genl-3 removed"
for l in libnl-route-3 libnl-nf-3 libnl-idiag-3 libnl-xfrm-3 libnl-cli-3; do
	present "$t" "$l" && fail "a: $l kept"
	[ -e "$t/usr/lib/$l.so.200.0.0" ] && fail "a: $l.so.200.0.0 kept"
done

# 2: a program links libnl-nf-3: nf and its dependency route stay
t=$(mktarget b)
mkprog "$t" nfprog libnl-nf-3
"$trim" "$t" "$readelf" >/dev/null
present "$t" libnl-nf-3 || fail "b: libnl-nf-3 removed"
present "$t" libnl-route-3 || fail "b: libnl-route-3 removed (needed by libnl-nf-3)"
for l in libnl-idiag-3 libnl-xfrm-3 libnl-cli-3; do
	present "$t" "$l" && fail "b: $l kept"
done

echo "libnl-trim: all tests passed"
