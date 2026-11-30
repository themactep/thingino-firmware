#!/bin/sh
# shellcheck disable=SC1091,SC2181,SC3043

# Check authentication
. /var/www/x/auth.sh
require_auth

# f from the query string: each value is assigned, never evaluated,
# and any other key is ignored.
read_query() {
	local pair key value IFS='&' noglob=
	case $- in *f*) noglob=1 ;; esac
	set -f
	for pair in $1; do
		key=${pair%%=*}
		value=
		case "$pair" in
			*=*) value=${pair#*=} ;;
		esac
		case "$key" in
			f) f=$value ;;
		esac
	done
	[ -n "$noglob" ] || set +f
}
f=''
# Parse query string
if [ -n "$QUERY_STRING" ]; then
	read_query "$QUERY_STRING"
fi

# Get referer for redirect back
referer="${HTTP_REFERER:-/}"

# Validate file parameter
if [ -z "$f" ]; then
	printf 'Status: 302 Found\n'
	printf 'Connection: close\n'
	printf 'Location: %s?error=%s\n\n' "$referer" "$(echo 'Nothing to restore.' | sed 's/ /%20/g')"
	exit 1
fi

file="$f"

# Check if file exists in ROM
if [ ! -f "/rom/$file" ]; then
	printf 'Status: 302 Found\n'
	printf 'Connection: close\n'
	printf 'Location: %s?error=%s\n\n' "$referer" "$(echo "File /rom/$file not found!" | sed 's/ /%20/g;s/\//%2F/g')"
	exit 1
fi

# The runtime thingino.json is generated from the image file and the user
# delta; restoring it means dropping the delta.
if [ "$file" = "/etc/thingino.json" ]; then
	rm -f /etc/thingino.user.json
fi

# Restore file from ROM
cp "/rom/$file" "$file"

if [ $? -eq 0 ]; then
	printf 'Status: 302 Found\n'
	printf 'Connection: close\n'
	printf 'Location: %s?success=%s\n\n' "$referer" "$(echo "File $file restored from ROM." | sed 's/ /%20/g')"
else
	printf 'Status: 302 Found\n'
	printf 'Connection: close\n'
	printf 'Location: %s?error=%s\n\n' "$referer" "$(echo "Cannot restore $file!" | sed 's/ /%20/g;s/!/%21/g')"
fi
