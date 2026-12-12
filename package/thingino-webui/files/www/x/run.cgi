#!/bin/sh
# shellcheck disable=SC1091,SC2086,SC3037,SC3043

# Check authentication
. /var/www/x/auth.sh
require_auth

printf "Content-Type: text/html; charset=UTF-8\r\nCache-Control: no-store\r\nPragma: no-cache\r\n\r\n"

# cmd from the query string: each value is assigned, never evaluated,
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
			cmd) cmd=$value ;;
		esac
	done
	[ -n "$noglob" ] || set +f
}
cmd=''
# parse parameters from query string
read_query "$QUERY_STRING"

# exit if no command sent
[ -z "$cmd" ] && exit 1

# restore command from Base64 data
c=$(echo $cmd | base64 -d)

# exit if command is empty
[ -z "$c" ] && echo "No command!" && exit

prompt() {
	echo -e "<b># $1</b>"
}

export PATH=/bin:/sbin
cd /tmp || return
prompt "$c\n"
eval $c 2>&1

case "$?" in
	126)
		echo "-sh: $c: Permission denied"
		prompt
		;;
	127)
		echo "-sh: $c: not found"
		prompt
		;;
	0)
		prompt
		;;
	*)
		echo -e "\nEXIT CODE: $?"
		;;
esac

exit 0
