#!/bin/sh
# shellcheck disable=SC1091

. /var/www/x/auth.sh
require_auth

CONFIG=/etc/thingino.json

send_json() {
	printf 'Status: %s\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n%s\n' \
		"${2:-200 OK}" "$1"
	exit 0
}

# Polled every few seconds: the readers below start no process.

# Set $num from a sysfs file, null if it is missing or does not read.
read_num() {
	num=
	{ read -r num <"$1"; } 2>/dev/null
	case "${num#-}" in
		'' | *[!0-9]*) num=null ;;
	esac
}

# Set $str, safe inside a JSON string.
read_str() {
	str=
	{ read -r str <"$1"; } 2>/dev/null
	case "$str" in
		*[\"\\]*) str=$(printf '%s' "$str" | tr -d "\"\\\\") ;;
	esac
}

add_sensor() {
	sensors="$sensors${sensors:+,}{\"id\":\"$1\",\"name\":\"$2\",\"temp\":$3,\"trips\":[$4]}"
}

if [ "$REQUEST_METHOD" = POST ]; then
	case "$CONTENT_LENGTH" in
		'' | *[!0-9]*) send_json '{"error":"Bad request"}' "400 Bad Request" ;;
	esac
	[ "$CONTENT_LENGTH" -le 64 ] || send_json '{"error":"Bad request"}' "400 Bad Request"
	warn=$(head -c "$CONTENT_LENGTH")
	case "$warn" in
		warn=*) warn=${warn#warn=} ;;
		*) send_json '{"error":"Bad request"}' "400 Bad Request" ;;
	esac
	case "$warn" in
		'' | *[!0-9]* | 0?* | ????*) send_json '{"error":"The limit must be 0 to 999"}' "422 Unprocessable Entity" ;;
	esac
	jct "$CONFIG" set webui.temp_warn "$warn" >/dev/null 2>&1 ||
		send_json '{"error":"Saving failed"}' "500 Internal Server Error"
	send_json '{"status":"ok"}'
fi

sensors=
for zone in /sys/class/thermal/thermal_zone*; do
	[ -e "$zone" ] || continue
	trips=
	for file in "$zone"/trip_point_*_temp; do
		[ -e "$file" ] || continue
		read_num "$file"
		temp=$num
		read_str "${file%_temp}_type"
		trips="$trips${trips:+,}{\"type\":\"${str:-trip}\",\"temp\":$temp}"
	done
	read_str "$zone/type"
	read_num "$zone/temp"
	add_sensor "${zone##*/}" "${str:-${zone##*/}}" "$num" "$trips"
done

for mon in /sys/class/hwmon/hwmon*; do
	# a thermal zone's own hwmon device is the same sensor again
	[ -e "$mon/device/policy" ] && continue
	for file in "$mon"/temp*_input; do
		[ -e "$file" ] || continue
		read_str "${file%_input}_label"
		label=${str:-${file##*/}}
		label=${label%_input}
		read_str "$mon/name"
		read_num "$file"
		add_sensor "${mon##*/}_${file##*/}" "${str:-hwmon} $label" "$num" ""
	done
done

# the saved limit costs a process, so only when asked for
warn=null
if [ "$QUERY_STRING" = limit ]; then
	warn=$(jct "$CONFIG" get webui.temp_warn 2>/dev/null)
	warn=${warn#\"}
	warn=${warn%\"}
	case "$warn" in
		'' | *[!0-9]* | 0?*) warn=0 ;;
	esac
fi

send_json "{\"warn\":$warn,\"sensors\":[$sensors]}"
