#!/bin/sh
# shellcheck disable=SC1091

# Slow heartbeat: one-shot JSON of the payload S99heartbeat keeps.

. /var/www/x/auth.sh
require_auth

. /usr/libexec/thingino-webui/heartbeat-client.sh

printf 'Content-Type: application/json\r\n'
printf 'Cache-Control: no-cache\r\n'
printf 'Connection: close\r\n\r\n'

heartbeat_data=
heartbeat_fetch
printf '%s\n' "$heartbeat_data"
