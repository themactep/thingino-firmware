#!/bin/sh
# shellcheck disable=SC1090,SC2046,SC2154,SC2155,SC3043

# Session management library for thingino webui
# Provides session creation, validation, and cleanup
# uhttpd checks a session by the same rules, for -G: a change here goes into
# thingino-uhttpd's 0011-file-send-a-file-for-a-session.patch too.

SESSION_DIR="/tmp/sessions"
SESSION_IDLE_MIN=1440
SESSION_MAX=64
COOKIE_NAME="thingino_session"

# Ensure session directory exists
ensure_session_dir() {
	mkdir -p "$SESSION_DIR"
	chmod 700 "$SESSION_DIR"
}

# Generate a random session ID
generate_session_id() {
	# Use urandom for cryptographically secure random ID
	head -c 16 /dev/urandom | hexdump -e '16/1 "%02x" "\n"'
}

# Accept only the 32 lowercase hex characters generate_session_id emits.
# The id is used as a path component below, so anything else (notably
# "../") would let a request address a file outside SESSION_DIR.
valid_session_id() {
	case "$1" in
		'' | *[!0-9a-f]*) return 1 ;;
	esac
	[ ${#1} -eq 32 ]
}

# Create a new session
# Usage: create_session <username> <is_default_password>
create_session() {
	local username="$1"
	local is_default="${2:-false}"

	ensure_session_dir

	local session_id=$(generate_session_id)
	local session_file="$SESSION_DIR/$session_id"
	local timestamp=$(date +%s)

	# Write session data
	cat >"$session_file" <<EOF
username=$username
created=$timestamp
last_access=$timestamp
is_default_password=$is_default
EOF

	chmod 600 "$session_file"
	cleanup_sessions "$session_file"
	echo "$session_id"
}

# Read a session as data, never as shell code, from fd 3
# Returns: 1 if it holds no valid login
load_session() {
	local name text

	username='' created='' last_access='' is_default_password=''
	while IFS='=' read -r name text || [ -n "$name" ]; do
		case "$name" in
			username) username=$text ;;
			created) created=$text ;;
			last_access) last_access=$text ;;
			is_default_password) is_default_password=$text ;;
		esac
	done <&3
	case "$username" in
		'' | *[!A-Za-z0-9._-]*) return 1 ;;
	esac
	valid_time "$created" && valid_time "$last_access"
}

# Seconds, short enough for shell arithmetic; a leading zero means octal there
valid_time() {
	case "$1" in
		'' | *[!0-9]* | 0?*) return 1 ;;
	esac
	[ ${#1} -le 12 ]
}

# Validate and update session
# Usage: validate_session <session_id>
# Returns: 0 if valid, 1 if invalid
# Side effect: sets $username, $created, $last_access, $is_default_password
# for the caller.
validate_session() {
	local session_id="$1"
	local session_file="$SESSION_DIR/$session_id"

	valid_session_id "$session_id" || return 1

	# Check if session file exists
	[ -f "$session_file" ] || return 1

	# The refresh goes through the file opened here, not through its name:
	# a logout in between must not bring the file back.
	# shellcheck disable=SC2094
	{
		if ! load_session; then
			rm -f "$session_file"
			return 1
		fi
		refresh_session
	} 3<"$session_file" || return 1
}

# Refresh last_access at most once per minute. Rewriting the file with
# sed -i on every request forked an extra process per hit for a
# timestamp nobody reads with more precision than that.
refresh_session() {
	local now

	# BusyBox ash has the time as a variable.
	# shellcheck disable=SC3028
	now=${EPOCHSECONDS:-$(date +%s)}
	[ $((now - last_access)) -ge 60 ] || return 0
	# Over the old text, not after emptying the file: a parallel request
	# must never read it empty. Only the digits of last_access change.
	printf 'username=%s\ncreated=%s\nlast_access=%s\nis_default_password=%s\n' \
		"$username" "$created" "$now" "$is_default_password" 1<>/proc/self/fd/3
	return 0
}

# Get session data
# Usage: get_session_data <session_id> <key>
get_session_data() {
	local session_id="$1"
	local key="$2"
	local session_file="$SESSION_DIR/$session_id"

	valid_session_id "$session_id" || return 1

	[ -f "$session_file" ] || return 1

	load_session 3<"$session_file" || return 1
	case "$key" in
		username) echo "$username" ;;
		created) echo "$created" ;;
		last_access) echo "$last_access" ;;
		is_default_password) echo "$is_default_password" ;;
		*) echo ;;
	esac
}

# Delete a session
# Usage: delete_session <session_id>
delete_session() {
	local session_id="$1"

	valid_session_id "$session_id" || return 1

	rm -f "$SESSION_DIR/$session_id"
}

# Delete the sessions not used for SESSION_IDLE_MIN minutes, and the longest
# unused ones beyond SESSION_MAX.
# Usage: cleanup_sessions <file written just now>
# validate_session rewrites a file in use, so its mtime is the last access.
# BusyBox -mmin takes a time in the future (clock set back) for an old one.
cleanup_sessions() {
	local count=0 name excess=

	find "$SESSION_DIR" -type f -mmin "+$SESSION_IDLE_MIN" ! -newer "$1" -delete 2>/dev/null
	# shellcheck disable=SC2045  # names of hex digits
	for name in $(ls -t "$SESSION_DIR"); do
		count=$((count + 1))
		[ "$count" -le "$SESSION_MAX" ] || [ "$SESSION_DIR/$name" = "$1" ] ||
			excess="$excess $SESSION_DIR/$name"
	done
	# shellcheck disable=SC2086  # a list
	[ -z "$excess" ] || rm -f $excess
}

# Extract session ID from Cookie header
# Usage: get_session_from_cookie
# Parses with shell builtins only: this runs on every authenticated CGI
# request, and the old echo|tr|grep|cut|tr pipeline forked five processes
# per hit.
get_session_from_cookie() {
	local c val IFS=';'
	for c in $HTTP_COOKIE; do
		c="${c# }"
		case "$c" in
			"$COOKIE_NAME"=*)
				val="${c#*=}"
				val="${val%% *}"
				valid_session_id "$val" || return 1
				printf '%s' "$val"
				return 0
				;;
		esac
	done
	return 1
}
