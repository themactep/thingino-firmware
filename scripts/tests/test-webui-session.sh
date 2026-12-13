#!/bin/sh
# Host test for the webui session id check. The id is a path component and the
# session file is sourced, so anything outside 32 lowercase hex characters
# must be rejected before it reaches the filesystem.
# Usage: sh scripts/tests/test-webui-session.sh
set -u

WT=$(cd "$(dirname "$0")/../.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
PASS=0
FAIL=0

result() {
	if [ "$2" = "$3" ]; then
		PASS=$((PASS + 1))
		echo "ok   $1"
	else
		FAIL=$((FAIL + 1))
		printf "FAIL %s: got '%s', want '%s'\n" "$1" "$2" "$3"
	fi
}

file_state() {
	if [ -f "$1" ]; then
		printf 'present'
	else
		printf 'gone'
	fi
}

# shellcheck disable=SC1090
. "$WT/package/thingino-webui/files/www/x/session.sh"
SESSION_DIR="$T/sessions"
ensure_session_dir

printf 'username=root\n' >"$T/canary"

# a real session works end to end
id=$(create_session admin false)
result "session id is 32 lowercase hex" "$(printf '%s' "$id" | grep -c '^[0-9a-f]\{32\}$')" 1
validate_session "$id"
result "validate accepts a real session" "$?" 0
result "validate exposes the user" "${username:-}" admin
delete_session "$id"
result "delete removes the real session" "$(file_state "$SESSION_DIR/$id")" gone

# traversal must not validate or delete outside SESSION_DIR
validate_session "../canary"
result "validate rejects traversal" "$?" 1
delete_session "../canary"
result "delete leaves an outside file alone" "$(file_state "$T/canary")" present

# the cookie parser rejects the same values before validate_session sees them
parse_cookie() {
	HTTP_COOKIE="$1"
	get_session_from_cookie
}
result "cookie parser rejects traversal" "$(parse_cookie 'thingino_session=../canary')" ""
result "cookie parser returns a real id" "$(parse_cookie 'thingino_session=0123456789abcdef0123456789abcdef')" 0123456789abcdef0123456789abcdef
result "cookie parser handles a leading cookie" "$(parse_cookie 'other=1; thingino_session=0123456789abcdef0123456789abcdef')" 0123456789abcdef0123456789abcdef

echo "pass=$PASS fail=$FAIL"
[ "$FAIL" -eq 0 ]
