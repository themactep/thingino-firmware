# shellcheck shell=sh disable=SC2034,SC3043
# For the Playback page's scripts: where rmr's recordings are.

ALLOWED_ROOTS="/mnt/"

fail() {
	printf 'Status: %s\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n' "$1"
	[ "${REQUEST_METHOD:-GET}" = HEAD ] || printf '{"error":{"message":"%s"}}\n' "$2"
	exit 0
}

allowed() {
	local r
	case "$1" in
		*[!A-Za-z0-9._/-]* | *..* | *//*) return 1 ;;
	esac
	for r in $ALLOWED_ROOTS; do
		case "$1" in
			"$r"?*) return 0 ;;
		esac
	done
	return 1
}

# Puts the folder in $root as rmr names it, in $real with its links resolved,
# and rmr's answer in $status. With no setting rmr takes the largest card.
find_root() {
	status=$(raptorctl rmr status 2>/dev/null)
	root=
	case "$status" in
		*'"storage_path":'*)
			root=${status#*'"storage_path":'}
			root=${root#*'"'}
			root=${root%%'"'*}
			;;
	esac
	[ -n "$root" ] || root=$(raptorctl config get recording storage_path 2>/dev/null)
	case "$root" in
		/*) ;;
		*)
			root=$(df -kP 2>/dev/null | awk '
				$1 ~ /^\/dev\/mmcblk/ && $6 ~ /^\/mnt\// && $2 >= 524288 && $2 > best { best = $2; m = $6 }
				END { if (m != "") print m "/raptor" }')
			[ -n "$root" ] || root=/mnt/mmcblk0p1/raptor
			;;
	esac
	root=${root%/}
	allowed "$root" || fail "403 Forbidden" "The storage path is not under /mnt/, so this page does not list it"
	real=$root
	if [ -e "$root" ]; then
		real=$(readlink -f "$root")
		allowed "$real" || fail "403 Forbidden" "The storage path leads out of /mnt/"
	fi
}

# Whether $1 is a recording of rmr's under the root, by its name, and reached
# through no link: whoever holds the card can write one
recording() {
	local r="$1" d='[0-9][0-9]'
	case "$r" in
		*[!A-Za-z0-9._/-]* | *..* | *//*) return 1 ;;
		clips/* | locked/*) r=${r#*/} ;;
	esac
	# shellcheck disable=SC2254 # patterns
	case "$r" in
		$d$d-$d-$d/$d/*/*) return 1 ;;
		$d$d-$d-$d/$d/$d-$d-$d*.mp4 | $d$d-$d-$d/$d-$d-$d*.mp4) ;;
		*) return 1 ;;
	esac
	case "${r#*/}" in
		$d/*) ;;
		*/*) return 1 ;;
	esac
	# after the time: nothing, or _TAG, and then .1 to .9 or nothing
	r=${r##*/}
	r=${r#????????}
	r=${r%.mp4}
	case "$r" in
		*.[1-9]) r=${r%.?} ;;
	esac
	case "$r" in
		_*[!A-Za-z0-9_-]*) return 1 ;;
		"" | _?*) ;;
		*) return 1 ;;
	esac
	[ -f "$real/$1" ] && [ "$(readlink -f "$real/$1")" = "$real/$1" ]
}
