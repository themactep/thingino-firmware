#!/bin/sh
# shellcheck disable=SC1091,SC3043

. /var/www/x/auth.sh
require_auth

CONFIG_SECTION="webtorrent"

# Defaults mirror rwd's own fallbacks (rwd_main.c; also the commented
# values in config/raptor.conf). The page's placeholders show exactly
# these, and an empty field means "use the default".
DEFAULT_TRACKER="wss://tracker.openwebtorrent.com"
DEFAULT_STUN_SERVER="stun.l.google.com"
DEFAULT_STUN_PORT="19302"
DEFAULT_VIEWER_URL="https://viewer.thingino.com/share.html"

send_json() {
	status="${2:-200 OK}"
	printf 'Status: %s\n' "$status"
	cat <<EOF
Content-Type: application/json
Cache-Control: no-store
Pragma: no-cache
Connection: close

$1
EOF
	exit 0
}

json_error() {
	code="${1:-400}"
	message="$2"
	# Keep the HTTP status line consistent with the JSON error code
	# unless the caller overrides it.
	status="${3:-}"
	if [ -z "$status" ]; then
		case "$code" in
			400) status="400 Bad Request" ;;
			422) status="422 Unprocessable Entity" ;;
			500) status="500 Internal Server Error" ;;
			504) status="504 Gateway Timeout" ;;
			*) status="$code" ;;
		esac
	fi
	send_json "{\"error\":{\"code\":$code,\"message\":\"$(json_escape "$message")\"}}" "$status"
}

json_escape() {
	printf '%s' "$1" | sed \
		-e 's/\\/\\\\/g' \
		-e 's/"/\\"/g' \
		-e "s/\r/\\r/g" \
		-e "s/\n/\\n/g"
}

bool_to_json() {
	[ "${1}" = "true" ] && printf 'true' || printf 'false'
}

normalize_bool() {
	case "${1}" in
		1 | true | TRUE | on | ON | yes | YES) printf 'true' ;;
		*) printf 'false' ;;
	esac
}

is_int_in_range() {
	value=$1
	min=$2
	max=$3
	case "$value" in
		'' | *[!0-9]*) return 1 ;;
	esac
	[ "$value" -ge "$min" ] 2>/dev/null && [ "$value" -le "$max" ] 2>/dev/null
}

# Recompute rwd's 4-char share-key prefix locally. rwd folds the
# configured key (seed 5a a5 3c c3, XOR into fold[i&3], %36 into
# lowercase alphanumerics) and serves prefix_<key> as the runtime
# share key. Used for down-fallback URLs and stale-state detection.
key_prefix_from_key() {
	local key="$1" i=0 c n
	local fold0=90 fold1=165 fold2=60 fold3=195
	local cs="abcdefghijklmnopqrstuvwxyz0123456789"
	while [ "$i" -lt "${#key}" ]; do
		c=$(printf '%d' "'$(printf '%s' "$key" | cut -c "$((i + 1))")")
		case "$((i % 4))" in
			0) fold0=$((fold0 ^ c)) ;;
			1) fold1=$((fold1 ^ c)) ;;
			2) fold2=$((fold2 ^ c)) ;;
			3) fold3=$((fold3 ^ c)) ;;
		esac
		i=$((i + 1))
	done
	local out=""
	for n in $fold0 $fold1 $fold2 $fold3; do
		out="$out$(printf '%s' "$cs" | cut -c "$((n % 36 + 1))")"
	done
	printf '%s' "$out"
}

# Settings mirror the config FILE (/etc/raptor.conf): that is the
# persisted truth that the next restart will load. raptorctl `config get`
# would answer from the RUNNING daemon's in-memory copy when rwd is up,
# hiding just-saved or hand-edited values (cfg_live_get keeps that
# behavior for the live-vs-file comparison in build_state_payload).
# File reads are section-scoped (keys like `enabled` exist in several
# sections), ignore commented-out template defaults, and mirror the
# rwd loader (rss_config.c): strip from the first whitespace-preceded
# '#', then trim both ends. A '#' with no preceding whitespace stays,
# so '...#key=...' URLs survive. Quotes are kept, like the loader.
cfg_file_get() {
	key=$1
	awk -v key="$key" -v section="$CONFIG_SECTION" '
		$0 ~ "^\\[" section "\\]" { insec = 1; next }
		/^\[/ { insec = 0; next }
		insec && $0 ~ "^" key "[ \\t]*=" {
			sub("^" key "[ \\t]*=[ \\t]*", "")
			if (match($0, /[ \t]#/))
				$0 = substr($0, 1, RSTART - 1)
			gsub(/^[ \t\r]+|[ \t\r]+$/, "")
			print
			exit
		}
	' "${WT_CONF_FILE:-/etc/raptor.conf}" 2>/dev/null
}
config_get() {
	cfg_file_get "$1"
}
# What the running daemon (or the file, when it is down) reports.
cfg_live_get() {
	raptorctl config get "$CONFIG_SECTION" "$1" 2>/dev/null | tr -d '\r\n"'
}

config_set() {
	key=$1
	value=$2
	raptorctl config set "$CONFIG_SECTION" "$key" "$value" >/dev/null 2>&1
}

read_config() {
	wt_enabled=$(config_get enabled)
	wt_tracker=$(config_get tracker)
	wt_stun_server=$(config_get stun_server)
	wt_stun_port=$(config_get stun_port)
	wt_tls_verify=$(config_get tls_verify)
	wt_viewer_url=$(config_get viewer_url)
	wt_share_key=$(config_get share_key)
}

defaults() {
	case "$wt_enabled" in true | false) : ;; *) wt_enabled=false ;; esac
	case "$wt_tls_verify" in true | false) : ;; *) wt_tls_verify=true ;; esac
	case "$wt_stun_port" in
		'' | *[!0-9]*) wt_stun_port="" ;;
	esac
}

# Is sharing live-or-armed in this firmware? Up daemon: a success
# payload always carries a "key", while a refusal
# ({"status":"error","reason":"webtorrent not enabled"} - covers both
# not-compiled-in and compiled-in-but-disabled) does not. Down daemon:
# the config file is the authority for what the next start will do -
# enabled there means armed, same as before a first-ever start.
share_features_active() {
	rwd_share_cached
	if [ -n "$RWD_SHARE_PAYLOAD" ]; then
		[ -n "$(printf '%s' "$RWD_SHARE_PAYLOAD" | json_field key)" ]
		return
	fi
	[ "$(config_get enabled)" = "true" ]
}

viewer_default_url() {
	if [ -n "$wt_viewer_url" ]; then
		printf '%s' "$wt_viewer_url"
	else
		printf 'https://viewer.thingino.com/share.html'
	fi
}

# One `raptorctl rwd share` per CGI invocation; the URL and live-key
# readers reuse this payload. A single GET already spawns ~10 raptorctl
# calls and a T20 box feels each one.
RWD_SHARE_PAYLOAD=""
# Always re-read: a single CGI request may rotate/restart rwd between
# two readers, so a cached payload would silently go stale mid-request.
rwd_share_cached() {
	RWD_SHARE_PAYLOAD=$(raptorctl rwd share 2>/dev/null)
}

current_share_url() {
	local url key
	if ! share_features_active; then
		# Feature not live in this firmware: not compiled in, or compiled
		# in but disabled in config. The page hides the share card, and no
		# URL is synthesized - a pinned key with sharing off never serves
		# anything, so presenting one would be a lie.
		return
	fi
	rwd_share_cached
	url=$(printf '%s' "$RWD_SHARE_PAYLOAD" | json_field url)
	# Only rwd's absolute URLs pass through; anything else (bare fragment,
	# scheme-less host) is rebuilt from the configured/default viewer so
	# the page never shows an incomplete link.
	if [ -n "$url" ]; then
		case "$url" in
			http://* | https://*)
				printf '%s' "$url"
				return
				;;
		esac
	fi
	# rwd serves the pinned config key as prefix_<key> where prefix is a
	# deterministic fold of the key, so a live daemon with no reported URL
	# still has an exact next-start URL. Without a pin there is no
	# deterministic URL - show nothing rather than a link that never
	# worked.
	key=$(config_get share_key)
	if [ -n "$key" ]; then
		printf '%s#key=%s_%s' "$(viewer_default_url)" "$(key_prefix_from_key "$key")" "$key"
	fi
}

current_share_key() {
	local live
	if ! share_features_active; then
		return
	fi
	rwd_share_cached
	live=$(printf '%s' "$RWD_SHARE_PAYLOAD" | json_field key)
	if [ -n "$live" ]; then
		printf '%s' "$live"
	else
		config_get share_key
	fi
}

json_field() {
	tr ',' '\n' | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p"
}

build_state_payload() {
	local cfg_key live_key share_url pinned pending
	local pending_override="${1:-}"
	# The settings field mirrors the config key only; the live runtime key
	# (prefixed or random) belongs to the share payload and the URL.
	cfg_key=$(config_get share_key)
	live_key=$(current_share_key)
	share_url=$(current_share_url)
	if [ -n "$cfg_key" ]; then
		pinned=true
	else
		pinned=false
	fi
	# pending_restart: when rwd is up, compare the config FILE the next
	# restart will load against what the running daemon holds in memory.
	# Any difference (saved via this page or hand-edited with
	# `raptorctl config set`) means the URL/key shown is the one the
	# daemon STARTED with, and the page must say "restart to apply"
	# instead of presenting running state as configured state.
	# (config set writes the file only; it never notifies the daemon.)
	pending=false
	if [ "$pending_override" = "true" ]; then
		# Caller knows state the probe cannot see: daemon-down rotate.
		# Nothing from this payload is live; the new key goes live at
		# the next start.
		pending=true
	elif raptorctl rwd status >/dev/null 2>&1; then
		local f v
		for f in enabled tracker stun_server stun_port tls_verify viewer_url share_key; do
			v=$(cfg_live_get "$f")
			[ "$(config_get "$f")" != "$v" ] && pending=true
		done
	fi
	local url_json cfg_json key_json viewer_json
	local available_json
	if share_features_active; then
		available_json="true"
	else
		available_json="false"
	fi
	if [ -n "$share_url" ]; then
		url_json="\"$(json_escape "$share_url")\""
	else
		url_json="null"
	fi
	if [ -n "$live_key" ]; then
		key_json="\"$(json_escape "$live_key")\""
	else
		key_json="null"
	fi
	if [ -n "$cfg_key" ]; then
		cfg_json="\"$(json_escape "$cfg_key")\""
	else
		cfg_json="null"
	fi
	if [ -n "$wt_viewer_url" ]; then
		viewer_json="\"$(json_escape "$wt_viewer_url")\""
	else
		viewer_json="null"
	fi
	cat <<EOF
{
  "webtorrent_available": $available_json,
  "webtorrent": {
    "enabled": $(bool_to_json "$wt_enabled"),
    "tracker": $(if [ -n "$wt_tracker" ]; then printf '"%s"' "$(json_escape "$wt_tracker")"; else printf null; fi),
    "stun_server": $(if [ -n "$wt_stun_server" ]; then printf '"%s"' "$(json_escape "$wt_stun_server")"; else printf null; fi),
    "stun_port": $(if [ -n "$wt_stun_port" ]; then printf '%s' "$wt_stun_port"; else printf null; fi),
    "tls_verify": $(bool_to_json "$wt_tls_verify"),
    "viewer_url": $viewer_json,
    "share_key": $cfg_json
  },
  "share": {
    "url": $url_json,
    "key": $key_json,
    "pinned": $(bool_to_json "$pinned"),
    "pending_restart": $(bool_to_json "$pending")
  }
}
EOF
}

send_state_response() {
	local message="$1"
	local pending_override="${2:-}"
	read_config
	defaults
	local data
	if [ "$pending_override" = "true" ]; then
		data=$(build_state_payload true)
	else
		data=$(build_state_payload)
	fi
	if [ -n "$message" ]; then
		send_json "{\"ok\":true,\"message\":\"$(json_escape "$message")\",\"data\":$data}"
	else
		send_json "{\"ok\":true,\"data\":$data}"
	fi
}

# POST handler guard: with the feature not live (not compiled into this
# firmware, or compiled in but disabled), saving or rotating would write
# config keys that no running daemon reads and the page would imply
# sharing works. Answer 422 instead.
send_feature_unavailable() {
	json_error 422 "WebTorrent sharing is not built into this firmware or is disabled - build with Thingino Raptor WebTorrent sharing enabled and turn it on" "422 Unprocessable Entity"
}

urldecode() {
	printf '%b' "$(echo "$1" | sed 's/+/ /g; s/%\([0-9A-Fa-f][0-9A-Fa-f]\)/\\x\1/g')"
}

read_request_body() {
	request_body=""
	[ "$REQUEST_METHOD" = "POST" ] || return
	local length="${CONTENT_LENGTH:-0}"
	case "$length" in
		'' | *[!0-9]*) length=0 ;;
	esac
	if [ "$length" -gt 0 ] 2>/dev/null; then
		request_body=$(dd bs=1 count="$length" 2>/dev/null)
	else
		request_body=""
	fi
}

parse_form_data() {
	local data="$1" pair key value
	[ -z "$data" ] && return
	local oldifs="$IFS"
	IFS='&'
	for pair in $data; do
		IFS="$oldifs"
		case "$pair" in
			*=*)
				key="${pair%%=*}"
				value="${pair#*=}"
				;;
			*)
				key="$pair"
				value=""
				;;
		esac
		key=$(urldecode "$key")
		value=$(urldecode "$value")
		case "$key" in
			action) POST_action="$value" ;;
			enabled) POST_enabled="$value" ;;
			tracker) POST_tracker="$value" ;;
			stun_server) POST_stun_server="$value" ;;
			stun_port) POST_stun_port="$value" ;;
			tls_verify) POST_tls_verify="$value" ;;
			viewer_url) POST_viewer_url="$value" ;;
			share_key) POST_share_key="$value" ;;
			*) : ;;
		esac
		IFS='&'
	done
	IFS="$oldifs"
}

# Validate the POST_* fields and persist them to the config FILE.
# json_error-exits on any validation or persist failure; returns on
# success. Shared by the plain save action and save_restart.
apply_save_settings() {
	read_config
	wt_enabled=$(normalize_bool "$POST_enabled")
	# Empty = "use the default". The form fields hold nothing until the
	# user types, and placeholders are display-only, so saving an empty
	# field must not pin an empty value over rwd's built-in fallback
	# (present-but-empty beats the default in rss_config_get_str).
	wt_tracker=${POST_tracker:-$DEFAULT_TRACKER}
	wt_stun_server=${POST_stun_server:-$DEFAULT_STUN_SERVER}
	wt_stun_port=${POST_stun_port:-$DEFAULT_STUN_PORT}
	wt_tls_verify=$(normalize_bool "$POST_tls_verify")
	wt_viewer_url=${POST_viewer_url:-$DEFAULT_VIEWER_URL}
	wt_share_key="$POST_share_key"

	if [ -n "$wt_tracker" ]; then
		case "$wt_tracker" in
			wss://* | ws://*) : ;;
			*) json_error 422 "Tracker URL must start with wss:// or ws://" ;;
		esac
	fi
	if [ -n "$wt_viewer_url" ]; then
		case "$wt_viewer_url" in
			http://* | https://*) : ;;
			*) json_error 422 "Viewer URL must start with http:// or https://" ;;
		esac
	fi
	# Values land verbatim in raptor.conf single-line "key = value" lines:
	# reject CR/LF/TAB (newline injection) and cap lengths. The ${var%x}
	# sentinel keeps printf's control characters intact - a plain
	# $(printf '\n') collapses to an empty string. grep is NOT usable
	# here: [[:cntrl:]] never matches the newline because it is the
	# line separator, not line content.
	nl=$(printf '_\n_')
	nl=${nl#_}
	nl=${nl%_}
	cr=$(printf '_\r_')
	cr=${cr#_}
	cr=${cr%_}
	tab=$(printf '_\t_')
	tab=${tab#_}
	tab=${tab%_}
	for v in "$wt_tracker" "$wt_viewer_url" "$wt_stun_server"; do
		case "$v" in
			*"$nl"* | *"$cr"* | *"$tab"*)
				json_error 422 "Control characters are not allowed in URL or host fields"
				;;
		esac
	done
	if ! is_int_in_range "${#wt_tracker}" 0 128; then
		json_error 422 "Tracker URL must be 128 characters or fewer"
	fi
	if ! is_int_in_range "${#wt_viewer_url}" 0 128; then
		json_error 422 "Viewer URL must be 128 characters or fewer"
	fi
	if ! is_int_in_range "${#wt_stun_server}" 0 64; then
		json_error 422 "STUN server must be 64 characters or fewer"
	fi
	if [ -n "$wt_stun_port" ]; then
		if ! is_int_in_range "$wt_stun_port" 1 65535; then
			json_error 422 "STUN port must be an integer between 1 and 65535"
		fi
	fi
	case "$wt_share_key" in
		'')
			# Pin by default: an empty key field generates a fresh
			# key so the share URL survives streamer restarts.
			# Clearing a pin is done via Rotate, not by emptying.
			wt_share_key=$(config_fresh_key)
			;;
		*[!A-Za-z0-9_-]*)
			json_error 422 "Share key may only contain letters, digits, hyphen and underscore"
			;;
		*)
			# rwd requires >= 4 chars and <= sizeof(share_key) - 6
			# (share_key[32] = 4-char prefix + '_' + null = 26 usable)
			if ! is_int_in_range "${#wt_share_key}" 4 26; then
				json_error 422 "Share key length must be between 4 and 26 characters"
			fi
			;;
	esac

	local save_ok=true
	config_set enabled "$wt_enabled" || save_ok=false
	config_set tracker "$wt_tracker" || save_ok=false
	config_set stun_server "$wt_stun_server" || save_ok=false
	config_set stun_port "$wt_stun_port" || save_ok=false
	config_set tls_verify "$wt_tls_verify" || save_ok=false
	config_set viewer_url "$wt_viewer_url" || save_ok=false
	config_set share_key "$wt_share_key" || save_ok=false
	if [ "$save_ok" != true ]; then
		json_error 500 "Failed to persist WebTorrent settings" "500 Internal Server Error"
	fi
}

process_save() {
	apply_save_settings

	# config set already wrote /etc/raptor.conf; `config save` would tell
	# the running daemon to write back its own stale in-memory copy.
	# The state below mirrors the file we just wrote; pending_restart
	# (file vs daemon memory) tells the page the running key is old.
	send_state_response "Settings saved. Restart the streamer to apply."
}

# Restart rwd so pending settings take effect, then return fresh state so
# the page can refill keys and URLs without another round trip.
# uhttpd runs CGIs with -T 15 (S60uhttpd): 8 s of readiness polling plus a
# 2 s settle stays under it. A slow restart answers 504 instead of being
# killed mid-response, which is what the page can explain.
wait_for_rwd() {
	local n=0
	while [ "$n" -lt 8 ]; do
		raptorctl rwd status >/dev/null 2>&1 && return 0
		usleep 1000000 2>/dev/null || sleep 1
		n=$((n + 1))
	done
	return 1
}

# Restart (or cold-start) rwd and give the share machinery a moment to
# initialize, then return fresh state. Exits with a JSON error on failure.
restart_rwd_or_die() {
	local action="restart"
	if ! raptorctl rwd status >/dev/null 2>&1; then
		# Nothing to restart; bring it up fresh.
		action="start"
	fi
	if ! raptorctl rwd "$action" >/dev/null 2>&1; then
		json_error 500 "Failed to $action the streamer" "500 Internal Server Error"
	fi
	if ! wait_for_rwd; then
		json_error 504 "Streamer restarted but did not become ready in time - reload the page to check state" "504 Gateway Timeout"
	fi
	# rwd answers `status` as soon as its control socket is up, but the
	# share subsystem (torrent session + tracker announce) can lag behind;
	# without this settle the state response still shows the pre-restart
	# key and no share URL. The page also re-fetches after the restart as
	# a belt-and-suspenders refresh.
	sleep 2
}

process_restart() {
	restart_rwd_or_die
	send_state_response "Streamer restarted. Settings are now live."
}

process_save_restart() {
	apply_save_settings
	restart_rwd_or_die
	send_state_response "Settings saved and the streamer restarted. Settings are now live."
}

config_fresh_key() {
	local key
	key=$(dd if=/dev/urandom bs=1 count=12 2>/dev/null | base64 | tr '+/=' '_-')
	printf '%s' "$key"
}

process_rotate() {
	# Rotate = generate a fresh key WE choose, persist it, and bounce the
	# streamer so the running key matches the config. rwd's own
	# share-rotate generates a full-length random key that cannot be
	# stored in the config (26-char bound vs 31 random chars), so a
	# rotated key can never be pinned directly - the previous flow
	# silently pinned a DIFFERENT key instead. Bouncing also invalidates
	# the old link immediately instead of at some later restart.
	local new_key
	new_key=$(config_fresh_key)
	if ! config_set share_key "$new_key"; then
		json_error 500 "Failed to persist share key" "500 Internal Server Error"
	fi
	if raptorctl rwd status >/dev/null 2>&1; then
		if ! raptorctl rwd restart >/dev/null 2>&1; then
			json_error 500 "Key rotated in config but the streamer refused to restart" "500 Internal Server Error"
		fi
		if ! wait_for_rwd; then
			json_error 504 "Key rotated in config but the streamer did not become ready in time - reload the page to check state" "504 Gateway Timeout"
		fi
		send_state_response "Share key rotated. The new key is live and the old link no longer works."
	else
		# Streamer down: the config is authoritative for the next start,
		# and nothing shown from this state response is live yet. Flag
		# pending_restart so the page does not present the new URL as
		# serving when the daemon is not even running.
		send_state_response "Share key rotated. The streamer is not running - the new key goes live at the next start." true
	fi
}

REQUEST_METHOD=${REQUEST_METHOD:-GET}

case "$REQUEST_METHOD" in
	GET | HEAD)
		send_state_response ""
		;;
	POST)
		read_request_body
		parse_form_data "$request_body"
		case "$POST_action" in
			rotate)
				if ! share_features_active; then
					send_feature_unavailable
				fi
				process_rotate
				;;
			restart)
				process_restart
				;;
			save_restart)
				# Deliberately NOT gated on share_features_active: this is
				# the cold-start path (feature off, daemon down, user ticks
				# enable and saves). share_features_active reads the FILE
				# only when the daemon is down, which is stale by one save
				# here anyway - gating it would re-create the "enable never
				# sticks" trap on the combined action.
				process_save_restart
				;;
			*) process_save ;;
		esac
		;;
	*)
		json_error 405 "Method not allowed" "405 Method Not Allowed"
		;;
esac
