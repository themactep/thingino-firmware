#!/bin/sh
# Remove the libnl libraries that no program on the target links.
# Usage: libnl-trim.sh <target dir> <readelf>
# wpa_supplicant needs only libnl-3 and libnl-genl-3; a library listed in the
# DT_NEEDED entries of any other target ELF file is kept.

set -e

target="$1"
readelf="$2"
candidates="libnl-route-3 libnl-nf-3 libnl-idiag-3 libnl-xfrm-3 libnl-cli-3"

[ -d "$target/usr/lib" ] || exit 0

is_candidate() {
	for c in $candidates; do
		case "$1" in
			"$c".so*) return 0 ;;
		esac
	done
	return 1
}

needed_of() {
	"$readelf" -d "$1" 2>/dev/null |
		sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p'
}

# NEEDED entries of every ELF file except the candidate libraries themselves
needed=$(
	find "$target" -type f | while read -r f; do
		is_candidate "${f##*/}" && continue
		[ "$(head -c 4 "$f" 2>/dev/null | od -An -c | tr -d ' ')" = '177ELF' ] || continue
		needed_of "$f"
	done | sort -u
)

keep=""
changed=1
while [ "$changed" = 1 ]; do
	changed=0
	for c in $candidates; do
		case " $keep " in
			*" $c "*) continue ;;
		esac
		if printf '%s\n' "$needed" | grep -q "^$c\.so"; then
			keep="$keep $c"
			changed=1
			for lib in "$target"/usr/lib/"$c".so*; do
				[ -f "$lib" ] && [ ! -L "$lib" ] || continue
				needed=$(printf '%s\n%s\n' "$needed" "$(needed_of "$lib")")
			done
		fi
	done
done

for c in $candidates; do
	case " $keep " in
		*" $c "*)
			echo "libnl-trim: keeping $c (linked by a target program)"
			;;
		*)
			rm -f "$target"/usr/lib/"$c".so*
			;;
	esac
done
