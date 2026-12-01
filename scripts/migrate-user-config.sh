#!/bin/sh
# Convert a legacy user-layer thingino.json to the split user file name.
# thingino.json was the pre-split single-file config; the user layer now
# carries thingino.user.json. Called once per layer by the build and by
# user-push, before the layer is read.

status=0
for dir in "$@"; do
	[ -n "$dir" ] && [ -d "$dir" ] || continue
	legacy="$dir/thingino.json"
	current="$dir/thingino.user.json"
	[ -f "$legacy" ] || continue
	if [ -e "$current" ]; then
		echo "user config: both $legacy and $current exist; keeping $current" >&2
		continue
	fi
	if mv "$legacy" "$current"; then
		echo "user config: migrated $legacy -> $current" >&2
	else
		echo "user config: cannot migrate $legacy" >&2
		status=1
	fi
done
exit "$status"
