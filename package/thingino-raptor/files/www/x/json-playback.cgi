#!/bin/sh
# shellcheck disable=SC1091,SC2154,SC3043
# One local day of what rmr recorded, or with watch= what is added to it, for
# the Playback page. The answer's lines are in the package's PLAYBACK.md.

. /var/www/x/auth.sh
require_auth
. /var/www/x/playback-lib.sh

valid_day() {
	case "$1" in
		[0-9][0-9][0-9][0-9]-[01][0-9]-[0-3][0-9]) return 0 ;;
	esac
	return 1
}

# A folder of ours: there, and not a link, which whoever holds the card can write
real_dir() {
	[ -d "$1" ] && [ ! -L "$1" ]
}

case "${REQUEST_METHOD:-GET}" in
	GET | HEAD) ;;
	*) fail "405 Method Not Allowed" "Method not allowed" ;;
esac

watch=
case "&${QUERY_STRING:-}&" in
	*"&watch="*)
		watch="&${QUERY_STRING}&"
		watch=${watch#*"&watch="}
		watch=${watch%%"&"*}
		case "$watch" in
			'' | *[!0-9]* | ???????????*) fail "400 Bad Request" "Not a place in the catalog" ;;
		esac
		;;
esac

day=
case "&${QUERY_STRING:-}&" in
	*"&day="*)
		day="&${QUERY_STRING}&"
		day=${day#*"&day="}
		day=${day%%"&"*}
		valid_day "$day" || fail "400 Bad Request" "Not a day"
		;;
esac

find_root

# A name of ours is a path under the root, as rmr makes them
INSIDE='
	function inside(p) {
		return p ~ /^((clips|locked)\/)?[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]\/([0-9][0-9]\/)?[0-9][0-9]-[0-9][0-9]-[0-9][0-9](_[A-Za-z0-9_-]+)?(\.[1-9])?\.mp4$/
	}
'

# The files rmr has open, one a line, and "stalled" when its storage takes nothing
open_files() {
	printf '%s\n' "$status" | tr ',' '\n' |
		sed -n 's/^[ {]*"\(file\|clip\)": *"\(\/[^"]*\)".*/\2/p' | sort -u
}
stalled() {
	# the first one is for the whole of rmr, each track's own follow
	case "$(printf '%s\n' "$status" | grep -o '"stalled": *[a-z]*' | head -n 1)" in
		*true) echo stalled ;;
	esac
}

# The catalog file's length, or nothing while its last line is not whole
length() {
	if [ ! -f "$1" ] || [ -L "$1" ]; then
		echo 0
	elif [ -z "$(tail -c 1 "$1")" ]; then
		stat -c %s "$1"
	fi
}

# Once a second, until the browser is gone. What is written fails then.
follow() {
	local n=0 soon=0 size new f idx="$root/index/$day.idx" now='' was=''
	printf 'Content-Type: text/event-stream\r\nCache-Control: no-store\r\n\r\n'
	while :; do
		new=
		size=$(length "$idx")
		if [ "${size:-$watch}" -lt "$watch" ]; then
			printf 'data: again\n\n'
			exit 0
		fi
		if [ "${size:-$watch}" -gt "$watch" ]; then
			new=$(tail -c "+$((watch + 1))" "$idx" | head -c "$((size - watch))" | awk "$INSIDE"'
				/\r/ || $1 !~ /^[0-9]+$/ || $2 !~ /^[0-9]+$/ { next }
				$3 ~ /^[a-z][a-z0-9_-]*$/ { if (NF >= 5) print; next }
				NF == 7 && $3 ~ /^[0-9]+$/ && ($4 == "segment" || $4 == "clip") && inside($7)')
			watch=$size
			# the next file is opened a moment after the last one's line
			soon=2
		fi
		case "$(raptorctl rmd status 2>/dev/null)" in
			*'"state":"active"'* | *'"state": "active"'*) now=active ;;
			*) now= ;;
		esac
		if [ -n "$new" ] || [ $soon -gt 0 ] || [ "$now" != "$was" ] || [ $((n % 5)) = 0 ]; then
			[ $soon = 0 ] || soon=$((soon - 1))
			status=$(raptorctl rmr status 2>/dev/null)
			{
				date '+now %s%ntoday %F'
				echo "at $watch"
				if real_dir "$root"; then echo storage ok; else echo storage none; fi
				[ -z "$now" ] || echo "$now"
				stalled
				open_files | while read -r f; do
					case "$f" in
						"$root"/*) stat -c '%s %n %Y' "$f" 2>/dev/null ;;
					esac
				done | awk -v root="$root/" "$INSIDE"'
					NF == 3 && index($2, root) == 1 {
						p = substr($2, length(root) + 1)
						if (inside(p)) print "open", $1, p, $3
					}'
				[ -z "$new" ] || printf '%s\n' "$new"
			} | sed -e 's/^/data: /' -e '$s/$/\n/' || exit 0
			was=$now
		fi
		n=$((n + 1))
		sleep 1
	done
}
if [ -n "$watch" ]; then
	[ -n "$day" ] || fail "400 Bad Request" "Not a day"
	[ "${REQUEST_METHOD:-GET}" != HEAD ] || exit 0
	follow
fi

# When a day begins, or nothing if there is no such day: BusyBox's date takes a
# month 13. With no midnight that day, musl gives a time of the day before.
midnight() {
	local h s
	for h in 00 01; do
		s=$(date -d "$1 $h:00:00" +%s 2>/dev/null)
		[ -n "$s" ] && [ "$(date -d "@$s" +%F)" = "$1" ] || continue
		echo "$s"
		return
	done
}

days=$(
	for d in "$root"/[0-9]*-*-* "$root"/clips/[0-9]*-*-* "$root"/locked/[0-9]*-*-*; do
		real_dir "${d%/*}" && real_dir "$d" && valid_day "${d##*/}" && printf '%s\n' "${d##*/}"
	done | sort -u
)
if [ -n "$day" ]; then
	from=$(midnight "$day")
else
	# the latest folder whose name is a day
	for day in $(printf '%s\n' "$days" | sort -r) "$(date +%F)"; do
		from=$(midnight "$day")
		[ -z "$from" ] || break
	done
fi
[ -n "$from" ] || fail "400 Bad Request" "Not a day"
# noon is in the day whatever a change of the clock does to its length
to=$(midnight "$(date -d "@$((from + 129600))" +%F)")

printf 'Content-Type: text/plain\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n'
[ "${REQUEST_METHOD:-GET}" != HEAD ] || exit 0

printf 'day %s %s %s\n' "$day" "$from" "$to"
date '+now %s%ntoday %F'
zone=
[ ! -r /etc/timezone ] || read -r zone </etc/timezone
[ -z "$zone" ] || printf 'zone %s\n' "$zone"
if ! real_dir "$root"; then
	printf 'storage none\nend\n'
	exit 0
fi
# shellcheck disable=SC2086 # one line of days
echo storage ok && echo days $days
stalled
# before the lines are read: what comes in between is sent twice, not left out
at=$(length "$root/index/$day.idx")
[ -z "$at" ] || echo "at $at"

# The files there now: "SIZE TIME PATH" with the path from the root
set --
for d in "$root/$day" "$root/clips/$day" "$root/locked/$day"; do
	real_dir "${d%/*}" && real_dir "$d" && set -- "$@" "$d"
done
there=
[ $# -eq 0 ] || there=$(find "$@" -type f -name '*.mp4' -exec stat -c '%s %Y %n' {} +)
open=$(open_files)

# The days beside this one too: a line can reach over midnight. grep takes the
# lines near the window first, as awk is slow at a long day's numbers.
lines() {
	local d f near='' t=$(((from - 7200) / 10000))
	real_dir "$root/index" || return 0
	while [ $t -le $((to / 10000)) ]; do
		near="$near${near:+|}$t"
		t=$((t + 1))
	done
	for d in "$(date -d "@$((from - 43200))" +%F)" "$day" "$(date -d "@$((to + 43200))" +%F)"; do
		f=$root/index/$d.idx
		[ -f "$f" ] && [ ! -L "$f" ] || continue
		# a last line with no newline is torn
		if [ -n "$(tail -c 1 "$f")" ]; then sed '$d' "$f"; else cat "$f"; fi
	done | grep -aE "^($near)"
}

{
	printf '%s\n' "$there" | sed 's/^/T /'
	printf '%s\n' "$open" | sed 's/^/O /'
	lines | sed 's/^/L /'
} | awk -v root="$root/" -v day="$day" -v a="$from" -v b="$to" "$INSIDE"'
	$1 == "T" && NF == 4 {
		p = substr($4, length(root) + 1)
		if (index($4, root) == 1 && inside(p)) { size[p] = $2; written[p] = $3 }
		next
	}
	$1 == "O" && NF == 2 {
		if (index($2, root) == 1) open[substr($2, length(root) + 1)] = 1
		next
	}
	$1 != "L" || $2 !~ /^[0-9]+$/ || $3 !~ /^[0-9]+$/ { next }
	{
		t = $2 / 1000000
		if (t >= b || (t + $3 / 1000000 <= a && t < a)) next
		line = substr($0, 3)
	}
	$4 ~ /^[a-z][a-z0-9_-]*$/ {
		if (NF >= 6) print line
		next
	}
	# of two lines with one path the later one holds
	NF == 8 && $4 ~ /^[0-9]+$/ && ($5 == "segment" || $5 == "clip") && inside($8) { file[$8] = line }
	END {
		for (p in open) if (p in size) print "open", size[p], p, written[p]
		for (p in file) {
			if (p in open) continue
			if (p in size) print file[p]
			# in the folder of the day before or after
			else if (index(p, day "/") == 0 && !system("[ -f " root p " ] && [ ! -L " root p " ]")) print file[p]
		}
		for (p in size) if (!(p in file) && !(p in open)) print "plain", size[p], p, written[p]
	}'
echo end
