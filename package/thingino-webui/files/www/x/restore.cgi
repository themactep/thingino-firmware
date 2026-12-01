#!/bin/sh
# shellcheck disable=SC1091,SC2046,SC2181

# Check authentication
. /var/www/x/auth.sh
require_auth

# Parse query string
if [ -n "$QUERY_STRING" ]; then
	eval $(echo "$QUERY_STRING" | sed "s/&/;/g")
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

# The runtime thingino.json is built in tmpfs from the image file and the user
# delta. Resetting it means clearing the delta; the overlay config file is
# never written.
if [ "$file" = "/etc/thingino.json" ]; then
	if printf '{}\n' >/etc/thingino.user.json; then
		[ ! -x /usr/sbin/thingino-config ] || /usr/sbin/thingino-config merge
	else
		false
	fi
else
	cp "/rom/$file" "$file"
fi

if [ $? -eq 0 ]; then
	printf 'Status: 302 Found\n'
	printf 'Connection: close\n'
	printf 'Location: %s?success=%s\n\n' "$referer" "$(echo "File $file restored from ROM." | sed 's/ /%20/g')"
else
	printf 'Status: 302 Found\n'
	printf 'Connection: close\n'
	printf 'Location: %s?error=%s\n\n' "$referer" "$(echo "Cannot restore $file!" | sed 's/ /%20/g;s/!/%21/g')"
fi
