#!/bin/sh
# shellcheck disable=SC1091,SC2154,SC3043
# Pieces of rmr's recordings in one answer, for the Playback page's timeline
# while it is dragged.

# Two of these run at a time, and none when memory is short.
busy() {
	printf 'Status: 503 Service Unavailable\r\nRetry-After: 1\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n'
	exit 0
}

room=0
while read -r name value _; do
	case "$name" in
		MemAvailable:)
			room=$value
			break
			;;
		# a 3.10 kernel has no MemAvailable; what is in /tmp counts as
		# cached there and cannot be freed
		MemFree: | Buffers: | Cached:) room=$((room + value)) ;;
		Shmem:)
			room=$((room - value))
			break
			;;
	esac
done </proc/meminfo
[ "$room" -ge 8192 ] || busy

exec 8>/tmp/.json-scrub.1 9>/tmp/.json-scrub.2
if flock -n 8; then
	exec 9>&-
elif flock -n 9; then
	exec 8>&-
else
	busy
fi

. /var/www/x/auth.sh
require_auth
. /var/www/x/playback-lib.sh

MOST=48         # pieces in an answer
LONGEST=1048576 # bytes in a piece

case "${REQUEST_METHOD:-GET}" in
	GET) ;;
	*) fail "405 Method Not Allowed" "Method not allowed" ;;
esac

ask=${QUERY_STRING:-}
case "$ask" in
	'' | *[!A-Za-z0-9._/:,\;-]* | *..* | *//*) fail "400 Bad Request" "Not a list of pieces" ;;
esac

find_root

number() {
	case "$1" in
		'' | *[!0-9]* | 0?* | ???????????*) return 1 ;;
	esac
}

printf 'Content-Type: application/octet-stream\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n'

IFS=';'
set -f
count=0
for part in $ask; do
	path=${part%%:*}
	size=0
	recording "$path" && size=$(stat -c %s "$real/$path" 2>/dev/null)
	IFS=','
	for piece in ${part#*:}; do
		count=$((count + 1))
		[ $count -le $MOST ] || exit 0
		from=${piece%-*}
		len=${piece#*-}
		if number "$from" && number "$len" && [ "$len" -gt 0 ] && [ "$len" -le $LONGEST ] &&
			[ $((from + len)) -le "${size:-0}" ]; then
			echo "$len"
			dd if="$real/$path" bs=65536 skip="$from" count="$len" iflag=skip_bytes,count_bytes 2>/dev/null || exit 0 # the page sees that it ends early
		else
			echo 0
		fi
	done
	IFS=';'
done
