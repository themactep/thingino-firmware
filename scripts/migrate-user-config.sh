#!/bin/sh
# Convert legacy user-layer JSON files to the split user names.
# thingino.json was the pre-split single-file config and prudynt.json was
# the pre-split streamer override; the user layer now carries
# thingino.user.json and prudynt.user.json. Called once per layer by the
# build and by user-push, before the layer is read.

status=0

migrate() {
	legacy="$1"
	current="$2"
	[ -f "$legacy" ] || return 0
	if [ -e "$current" ]; then
		echo "user config: both $legacy and $current exist; keeping $current" >&2
		return 0
	fi
	if mv "$legacy" "$current"; then
		echo "user config: migrated $legacy -> $current" >&2
	else
		echo "user config: cannot migrate $legacy" >&2
		status=1
	fi
}

for dir in "$@"; do
	[ -n "$dir" ] && [ -d "$dir" ] || continue
	migrate "$dir/thingino.json" "$dir/thingino.user.json"
	migrate "$dir/prudynt.json" "$dir/prudynt.user.json"
done
exit "$status"
