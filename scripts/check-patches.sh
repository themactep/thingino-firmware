#!/bin/sh
# Dry-run every package patch against the source the build would use.
#
# For each package that carries *.patch files, run Buildroot's own extract and
# patch steps in a scratch output dir. That is the same code path a real build
# takes: patch order, -p1, the global patch dir, fuzz rules.
#
# Usage: check-patches.sh <output-dir> [package...]

set -u

TOP=$(cd "$(dirname "$0")/.." && pwd)
cd "$TOP" || exit 1

OUT=${1:?usage: check-patches.sh <output-dir> [package...]}
shift

if [ $# -gt 0 ]; then
	PKGS=$*
else
	PKGS=$(find package -mindepth 2 -maxdepth 2 -name '*.patch' -printf '%h\n' |
		sed 's|^package/||' | sort -u)
fi

BR2_MAKE="make -C /home/paul/src/buildroot BR2_EXTERNAL=$TOP O=$OUT \
          BR2_DL_DIR=${BR2_DL_DIR:-/home/paul/output/.cache/thingino/dl}"

pass=0
fail=0
failed=

skipped=
for p in $PKGS; do
	# A local-source package patches a tree that only exists during a build
	# (e.g. a driver inside the kernel tree); it cannot be checked here.
	if grep -qs '_SITE_METHOD *= *local' package/"$p"/*.mk; then
		printf 'skip  %-26s local source, patch against its site dir\n' "$p"
		skipped="$skipped $p"
		continue
	fi
	log=/tmp/patchcheck-$p.log
	# shellcheck disable=SC2086
	if $BR2_MAKE "$p-dirclean" "$p-patch" >"$log" 2>&1; then
		n=$(find "package/$p" -maxdepth 1 -name '*.patch' | wc -l)
		printf 'ok    %-26s %s patch(es)\n' "$p" "$n"
		pass=$((pass + 1))
	else
		printf 'FAIL  %-26s %s\n' "$p" "$log"
		grep -E "Hunk .* FAILED|does not apply|error: |Reversed|patch: \*\*\*|No file to patch|patching file" "$log" |
			head -8 | sed 's/^/        /'
		fail=$((fail + 1))
		failed="$failed $p"
	fi
done

printf '\n%d package(s) ok, %d failed\n' "$pass" "$fail"
[ -n "$failed" ] && printf 'failed:%s\n' "$failed"
[ -n "$skipped" ] && printf 'skipped (local source):%s\n' "$skipped"
[ "$fail" -eq 0 ]
