#!/bin/sh
# shellcheck disable=SC1091,SC2154,SC3043
# Sends one of rmr's recordings or a range of it, or deletes it, for the
# Playback page.

. /var/www/x/auth.sh
require_auth
. /var/www/x/playback-lib.sh

file='' action='' dl=''
# The names rmr gives need no encoding but the slash's
parse() {
	local pair value oldifs="$IFS"
	set -f
	IFS='&'
	for pair in $1; do
		value=${pair#*=}
		while :; do
			case "$value" in
				*%2[Ff]*) value=${value%%\%2[Ff]*}/${value#*%2[Ff]} ;;
				*) break ;;
			esac
		done
		case "$pair" in
			file=*) file=$value ;;
			action=*) action=$value ;;
			dl=*) dl=$value ;;
		esac
	done
	IFS=$oldifs
	set +f
}

# Digits as a decimal number: a leading zero would make it octal
decimal() {
	n=$1
	while :; do
		case "$n" in
			0?*) n=${n#0} ;;
			*) break ;;
		esac
	done
}

headers() {
	local how=inline
	[ "$dl" != 1 ] || how=attachment
	printf 'Content-Type: video/mp4\r\nAccept-Ranges: bytes\r\nCache-Control: no-store\r\n'
	printf 'Content-Disposition: %s; filename="%s"\r\n' "$how" "$(printf '%s' "$file" | tr / _)"
}

send() {
	local size range="${HTTP_RANGE:-}" from to
	size=$(stat -c %s "$real/$file" 2>/dev/null) || fail "404 Not Found" "No such recording"
	from=${range#bytes=}
	to=${from#*-}
	from=${from%%-*}
	# one range of plain numbers; anything else gets the whole file
	case "$range" in
		bytes=*-*) ;;
		*) range= ;;
	esac
	case "$from$to" in
		'' | *[!0-9]*) range= ;;
	esac
	[ ${#from} -le 12 ] && [ ${#to} -le 12 ] || range=
	if [ -z "$range" ]; then
		printf 'Status: 200 OK\r\n'
		headers
		printf 'Content-Length: %s\r\n\r\n' "$size"
		[ "$REQUEST_METHOD" != HEAD ] || exit 0
		exec head -c "$size" "$real/$file"
	fi
	if [ -z "$from" ]; then
		# the last so many bytes
		decimal "$to"
		[ "$n" -le "$size" ] || n=$size
		from=$((size - n))
		to=$((size - 1))
	else
		decimal "$from"
		from=$n
		decimal "${to:-$size}"
		to=$n
		[ "$to" -lt "$size" ] || to=$((size - 1))
	fi
	if [ "$from" -gt "$to" ] || [ "$from" -ge "$size" ]; then
		printf 'Status: 416 Range Not Satisfiable\r\nContent-Range: bytes */%s\r\n\r\n' "$size"
		exit 0
	fi
	printf 'Status: 206 Partial Content\r\n'
	headers
	printf 'Content-Range: bytes %s-%s/%s\r\n' "$from" "$to" "$size"
	printf 'Content-Length: %s\r\n\r\n' $((to - from + 1))
	[ "$REQUEST_METHOD" != HEAD ] || exit 0
	exec dd if="$real/$file" bs=65536 skip="$from" count=$((to - from + 1)) iflag=skip_bytes,count_bytes 2>/dev/null
}

# rmr can hold a file its status no longer names: the writer closes it later
is_open() {
	local pid fd
	for pid in $(pidof rmr); do
		for fd in /proc/"$pid"/fd/*; do
			[ "$(readlink "$fd" 2>/dev/null)" != "$real/$file" ] || return 0
		done
	done
	return 1
}

delete() {
	local folder
	! is_open || fail "409 Conflict" "The recorder has this file open"
	rm -f "$real/$file" 2>/dev/null
	[ ! -e "$real/$file" ] || fail "500 Internal Server Error" "Could not delete the file"
	# the hour's folder and the day's go with their last file
	folder=$real/${file%/*}
	case "${folder##*/}" in
		[0-9][0-9]) rmdir "$folder" 2>/dev/null && folder=${folder%/*} ;;
	esac
	rmdir "$folder" 2>/dev/null
	printf 'Status: 200 OK\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n{"ok":true}\n'
}

REQUEST_METHOD=${REQUEST_METHOD:-GET}
case "$REQUEST_METHOD" in
	GET | HEAD)
		parse "${QUERY_STRING:-}"
		find_root
		recording "$file" || fail "404 Not Found" "No such recording"
		send
		;;
	POST)
		case "${CONTENT_LENGTH:-}" in
			'' | *[!0-9]* | ????*) fail "400 Bad Request" "Not a request of the page" ;;
		esac
		parse "$(head -c "$CONTENT_LENGTH")"
		[ "$action" = delete ] || fail "400 Bad Request" "Unknown action"
		find_root
		recording "$file" || fail "404 Not Found" "No such recording"
		delete
		;;
	*) fail "405 Method Not Allowed" "Method not allowed" ;;
esac
