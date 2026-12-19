#!/bin/sh
# shellcheck disable=SC1091,SC2086,SC2154,SC3043

# Check authentication
. /var/www/x/auth.sh
require_auth

MOTORS_CONFIG="/etc/thingino.json"

# Get motor config values
steps_pan_val=$(jct "$MOTORS_CONFIG" get motors.steps_pan 2>/dev/null)
[ -z "$steps_pan_val" ] && steps_pan_val=0
steps_tilt_val=$(jct "$MOTORS_CONFIG" get motors.steps_tilt 2>/dev/null)
[ -z "$steps_tilt_val" ] && steps_tilt_val=0
speed_pan_val=$(jct "$MOTORS_CONFIG" get motors.speed_pan 2>/dev/null)
[ -z "$speed_pan_val" ] && speed_pan_val=0
speed_tilt_val=$(jct "$MOTORS_CONFIG" get motors.speed_tilt 2>/dev/null)
[ -z "$speed_tilt_val" ] && speed_tilt_val=0
accel_pan_val=$(jct "$MOTORS_CONFIG" get motors.accel_pan 2>/dev/null)
[ -z "$accel_pan_val" ] && accel_pan_val=0
accel_tilt_val=$(jct "$MOTORS_CONFIG" get motors.accel_tilt 2>/dev/null)
[ -z "$accel_tilt_val" ] && accel_tilt_val=0
motion_driver_val=$(jct "$MOTORS_CONFIG" get motors.motion_driver 2>/dev/null)
[ -z "$motion_driver_val" ] && motion_driver_val=legacy
preview_control_mode_val=$(jct "$MOTORS_CONFIG" get motors.preview_control_mode 2>/dev/null)
[ -z "$preview_control_mode_val" ] && preview_control_mode_val=step
pos_0_x_val=$(jct "$MOTORS_CONFIG" get motors.presets.0.x 2>/dev/null)
[ -z "$pos_0_x_val" ] && pos_0_x_val=0
pos_0_y_val=$(jct "$MOTORS_CONFIG" get motors.presets.0.y 2>/dev/null)
[ -z "$pos_0_y_val" ] && pos_0_y_val=0

# Mounting position: the picture flips against the ones the image shipped
# with (base down); both turned is base up, one alone custom.
agent_flip() {
	case "$(agentctl get-setting "image/$1" 2>/dev/null)" in
		*true*) echo 1 ;;
		*false*) echo 0 ;;
		*) echo x ;;
	esac
}

rom_flip() {
	if [ -f /rom/etc/raptor.conf ]; then
		awk -v k="$1" '/^[ \t]*[#;]/ { next }
			/^[ \t]*\[/ { s = $0; sub(/^[ \t]*\[/, "", s); sub(/\].*/, "", s); gsub(/[ \t]/, "", s); s = tolower(s); next }
			s == "image" && (i = index($0, "=")) { key = substr($0, 1, i - 1); gsub(/[ \t]/, "", key); if (tolower(key) == k) f = (substr($0, i + 1) + 0 != 0) }
			END { print f + 0 }' /rom/etc/raptor.conf
	elif [ -f /rom/etc/prudynt.json ]; then
		case "$(jct /rom/etc/prudynt.json get "image.$1" 2>/dev/null)" in
			true) echo 1 ;;
			*) echo 0 ;;
		esac
	else
		echo 0
	fi
}

mounting_get() {
	h=$(agent_flip hflip)
	v=$(agent_flip vflip)
	case "$h$v" in
		*x*)
			echo unknown
			return
			;;
	esac
	case "$((h ^ $(rom_flip hflip)))$((v ^ $(rom_flip vflip)))" in
		00) echo down ;;
		11) echo up ;;
		*) echo custom ;;
	esac
}

mounting_val=
case "&$QUERY_STRING&" in
	*"&mounting=1&"*) mounting_val=$(mounting_get) ;;
esac

read_post_data() {
	if [ -n "$CONTENT_LENGTH" ] && [ "$CONTENT_LENGTH" -gt 0 ]; then
		# POST_<key> for each key=value pair of the form body: a key must
		# be a shell name, and the value is assigned, never evaluated.
		local body pair key value
		body=$(dd bs=1 count="$CONTENT_LENGTH" 2>/dev/null)
		local IFS='&' noglob=
		case $- in *f*) noglob=1 ;; esac
		set -f
		for pair in $body; do
			key=${pair%%=*}
			case "$key" in
				'' | *[!A-Za-z0-9_]*) continue ;;
			esac
			value=
			case "$pair" in
				*=*) value=${pair#*=} ;;
			esac
			case "$value" in
				*[%+]*) value=$(urldecode "$value") ;;
			esac
			eval "POST_$key=\$value"
		done
		[ -n "$noglob" ] || set +f
	fi
}

# Decode a form value ('+' a space, %XX a byte; a NUL or a final newline is
# lost). Backslashes are doubled first, so printf %b expands only %XX.
urldecode() {
	printf '%b' "$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/+/ /g; s/%\([0-9A-Fa-f][0-9A-Fa-f]\)/\\x\1/g')"
}

if [ "$REQUEST_METHOD" = "POST" ]; then
	read_post_data

	changed=0

	case "$POST_preview_control_mode" in
		step | continuous)
			if [ "$POST_preview_control_mode" != "$preview_control_mode_val" ]; then
				jct "$MOTORS_CONFIG" set motors.preview_control_mode "$POST_preview_control_mode" >/dev/null 2>&1
				preview_control_mode_val=$POST_preview_control_mode
				changed=1
			fi
			;;
	esac

	case "$POST_speed_pan" in
		'' | *[!0-9]* | 0?*) ;;
		*)
			if [ "$POST_speed_pan" != "$speed_pan_val" ]; then
				jct "$MOTORS_CONFIG" set motors.speed_pan "$POST_speed_pan" >/dev/null 2>&1
				speed_pan_val=$POST_speed_pan
				changed=1
			fi
			;;
	esac

	case "$POST_speed_tilt" in
		'' | *[!0-9]* | 0?*) ;;
		*)
			if [ "$POST_speed_tilt" != "$speed_tilt_val" ]; then
				jct "$MOTORS_CONFIG" set motors.speed_tilt "$POST_speed_tilt" >/dev/null 2>&1
				speed_tilt_val=$POST_speed_tilt
				changed=1
			fi
			;;
	esac

	case "$POST_mounting" in
		down | up)
			[ -n "$mounting_val" ] || mounting_val=$(mounting_get)
			if [ "$POST_mounting" != "$mounting_val" ] && [ "$mounting_val" != unknown ]; then
				turn=0
				[ "$POST_mounting" = up ] && turn=1
				hflip=false
				[ $(($(rom_flip hflip) ^ turn)) = 1 ] && hflip=true
				vflip=false
				[ $(($(rom_flip vflip) ^ turn)) = 1 ] && vflip=true
				# the agent's on-change hook reloads motors-daemon after the flips
				if body_file=$(mktemp); then
					printf '{"image":{"hflip":%s,"vflip":%s}}\n' "$hflip" "$vflip" >"$body_file"
					agentctl apply-config "$body_file" >/dev/null 2>&1
					rm -f "$body_file"
				fi
				# read back: the modal compares it with what it asked for
				mounting_val=$(mounting_get)
			fi
			;;
	esac

	[ "$changed" = 1 ] && motors -R >/dev/null 2>&1
fi

printf 'Status: 200 OK\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n'

mounting_json=
[ -n "$mounting_val" ] && mounting_json=",\"mounting\":\"$mounting_val\""

printf '{"steps_pan":%s,"steps_tilt":%s,"speed_pan":%s,"speed_tilt":%s,"accel_pan":%s,"accel_tilt":%s,"motion_driver":"%s","preview_control_mode":"%s","pos_0_x":%s,"pos_0_y":%s%s}' "$steps_pan_val" "$steps_tilt_val" "$speed_pan_val" "$speed_tilt_val" "$accel_pan_val" "$accel_tilt_val" "$motion_driver_val" "$preview_control_mode_val" "$pos_0_x_val" "$pos_0_y_val" "$mounting_json"
