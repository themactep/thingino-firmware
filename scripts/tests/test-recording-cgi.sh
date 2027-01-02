#!/bin/bash
# Host test of the raptor Recording page: json-recording.cgi (state and
# settings), the agent's record action and the page's plugin manifest, with
# stand-ins for raptorctl, pidof and start-stop-daemon. The raptorctl one keeps
# the config file and a running rmr's own copy apart, as the real one does.
# Usage: bash scripts/tests/test-recording-cgi.sh ["shell command"]
#   the shell the scripts run under, default dash; "busybox sh" is the camera's
# shellcheck disable=SC2016,SC2086  # $SH is a command and its argument
set -uo pipefail
TREE=$(cd "$(dirname "$0")/../.." && pwd)
SH=${1:-dash}
R="$TREE/package/thingino-raptor/files"
for f in "$R/www/x/json-recording.cgi" "$R/raptor-record.webui.json" "$R/agent-adapter" \
	"$TREE/package/thingino-agent/files/agentctl" "$TREE/package/thingino-webui/scripts/assemble_plugins.py"; do
	[ -f "$f" ] || { echo "no $f"; exit 2; }
done
command -v "${SH%% *}" >/dev/null || { echo "${SH%% *} is not installed"; exit 2; }
[ "$(stat -c %d /dev/shm)" != "$(stat -c %d /)" ] || { echo "/dev/shm is on the root filesystem here"; exit 2; }

W=$(mktemp -d)
MEDIA=$(mktemp -d /dev/shm/rec-test.XXXXXX)
BASE=$MEDIA/raptor
OUTSIDE=$MEDIA/outside
ELSE=$(mktemp -d /var/tmp/rec-else.XXXXXX) # not under a root the page serves
# shellcheck disable=SC2329  # run by the EXIT trap
cleanup() {
	for f in "$W"/pids/*; do [ -f "$f" ] && kill "$(cat "$f")" 2>/dev/null; done
	rm -rf "$W" "$MEDIA" "$ELSE"
}
trap cleanup EXIT
mkdir -p "$W/bin" "$W/usrbin" "$W/pids" "$OUTSIDE"

printf 'require_auth() { :; }\n' >"$W/auth.sh"
sed -e "s#/var/www/x/auth.sh#$W/auth.sh#" -e "s#^CONF=.*#CONF=$W/raptor.conf#" -e "s#/usr/bin/#$W/usrbin/#g" \
	-e "s#^ALLOWED_ROOTS=.*#ALLOWED_ROOTS=\"/mnt/ /dev/shm/\"#" -e "s#/etc/default/raptor#$W/default-raptor#g" \
	-e "s#/proc/\$p/oom_score_adj#$W/oom-\$p#" -e "s#/var/run/rss#$W/rss#g" \
	"$R/www/x/json-recording.cgi" >"$W/cgi"
if ! grep -q '^ALLOWED_ROOTS="/mnt/"$' "$R/www/x/json-recording.cgi"; then
	echo "the CGI serves another root than /mnt/: is that meant?"
	exit 2
fi
if ! grep -q "^CONF=$W/raptor.conf" "$W/cgi" || ! grep -q "^RMR=$W/usrbin/rmr" "$W/cgi" || ! grep -q '/dev/shm/' "$W/cgi" || ! grep -q "$W/oom-" "$W/cgi"; then
	echo "the CGI's path lines were not found: the test's sed needs a look"
	exit 2
fi

cat >"$W/bin/raptorctl" <<'EOF'
#!/usr/bin/env python3
# config set edits the ini file as raptorctl does (one key, in its section);
# config get <section> <key> answers as a running daemon would when $W/running-<section>
# holds what it started with, else from the file; rmr status prints a kept reply.
import os, re, sys
w, conf = os.environ["W"], os.environ["RCONF"]
a = sys.argv[1:]
open(os.path.join(w, "raptorctl.log"), "a").write(" ".join(a) + "\n")
def read(sec, key):
    cur = None
    for line in open(conf):
        m = re.match(r"\s*\[([^\]]+)\]", line)
        if m:
            cur = m.group(1); continue
        m = re.match(r"\s*([a-z_0-9]+)\s*=\s*([^#\n]*)", line)
        if m and cur == sec and m.group(1) == key:
            return m.group(2).strip()
    return None
if a[:2] == ["config", "set"]:
    sec, key, val = a[2:5]
    if os.environ.get("FAILKEY") == key: sys.exit(1)
    lines, out, cur, done = open(conf).read().split("\n"), [], None, False
    for line in lines:
        m = re.match(r"\s*\[([^\]]+)\]", line)
        if m:
            if cur == sec and not done:
                out.append(f"{key} = {val}"); done = True
            cur = m.group(1)
        elif cur == sec and re.match(rf"\s*{key}\s*=", line):
            line = f"{key} = {val}"; done = True
        out.append(line)
    if not done:
        if cur != sec: out.append(f"[{sec}]")
        out.append(f"{key} = {val}")
    open(conf, "w").write("\n".join(out))
elif a[:2] == ["config", "get"]:
    kept = os.path.join(w, f"running-{a[2]}-{a[3]}")
    v = open(kept).read().strip() if os.path.exists(kept) and not os.environ.get("FROMFILE") else read(a[2], a[3])
    if v is None: sys.exit(1)
    print(v)
elif a[:2] == ["config", "save"]:
    pass
elif a[:2] == ["rmr", "status"]:
    # a kept reply; else a running rmr answers with its armed state, a dying one not at all
    p = os.path.join(w, "rmr-status")
    if os.path.exists(p):
        print(open(p).read().strip()); sys.exit(0)
    pf = os.path.join(w, "pids", "rmr")
    alive = os.path.exists(pf) and os.path.exists("/proc/" + open(pf).read().strip())
    if not alive or os.path.exists(os.path.join(w, "rmr-dying")): sys.exit(1)
    armed = open(os.path.join(w, "rmr-armed")).read().strip() if os.path.exists(os.path.join(w, "rmr-armed")) else "false"
    print('{"recording":%s,"clip":false,"enabled":%s,"mode":"x"}' % (armed, armed))
elif a[:2] == ["rmr", "restart"] and os.path.exists(os.path.join(w, "restart-fails")):
    print('{"status":"error","reason":"timeout"}'); sys.exit(1)
elif a[:2] == ["rmr", "restart"]:
    import subprocess, signal
    pf = os.path.join(w, "pids", "rmr")
    if os.path.exists(pf):
        try: os.kill(int(open(pf).read().strip()), signal.SIGTERM)
        except Exception: pass
        os.remove(pf)
    open(os.path.join(w, "restarts"), "a").write("restart\n")
    # a re-exec keeps the daemon's own environment, not the caller's
    env = {"PATH": os.environ["PATH"], "W": w, "RCONF": conf}
    dr = os.path.join(w, "default-raptor")
    if os.path.exists(dr):
        for line in open(dr):
            k, _, v = line.strip().partition("=")
            if k: env[k] = v
    subprocess.run([os.path.join(w, "bin", "start-stop-daemon"), "-S", "-b", "-x", "/usr/bin/rmr", "--", "-c", conf], env=env)
    print("restarting")
elif a[:2] in (["rmr", "enable"], ["rmr", "disable"]):
    open(os.path.join(w, "rmr-armed"), "w").write("true" if a[1] == "enable" else "false")
    print('{"status":"ok"}')
else:
    print('{"status":"ok"}')
EOF
cat >"$W/bin/pidof" <<'EOF'
#!/bin/sh
W=${W:-$(cd "$(dirname "$0")/.." && pwd)}
[ -e "$W/unkillable-$1" ] && echo 99999999 && exit 0 # above any pid_max
f="$W/pids/$1"
[ -f "$f" ] && kill -0 "$(cat "$f")" 2>/dev/null && cat "$f" && exit 0
exit 1
EOF
cat >"$W/bin/start-stop-daemon" <<'EOF'
#!/bin/sh
# -S -b -x <path> -- -c <conf>: a sleep stands for the daemon; the CGI starts
# it with a clean environment, so it finds the test's folder itself
W=${W:-$(cd "$(dirname "$0")/.." && pwd)}
export W RCONF="$W/raptor.conf" PATH="$W/bin:$PATH"
while [ $# -gt 0 ]; do
	[ "$1" = -x ] && name=${2##*/}
	shift
done
stream=$(FROMFILE=1 raptorctl config get recording stream 2>/dev/null || echo 0)
fd9=closed
[ -e /proc/$$/fd/9 ] && fd9=open
echo "start $name RSS_TEST=${RSS_TEST:-} stream=$stream cookie=${HTTP_COOKIE:-none} fd9=$fd9" >>"$W/starts"
[ -e "$W/nostart" ] && exit 0
sleep 600 >/dev/null 2>&1 &
echo $! >"$W/pids/$name"
rm -f "$W/rmr-dying"
# what the new rmr started with: its stream, and armed from the config
echo "$stream" >"$W/running-recording-stream"
en=$(FROMFILE=1 raptorctl config get recording enabled 2>/dev/null)
[ "$en" = true ] && echo true >"$W/rmr-armed" || echo false >"$W/rmr-armed"
EOF
cat >"$W/bin/agentctl" <<'EOF'
#!/bin/sh
echo "$* rmr=$(pidof rmr >/dev/null 2>&1 && echo up || echo down)" >>"$W/agentctl.log"
EOF
chmod +x "$W/bin/"*
export W RCONF="$W/raptor.conf" PATH="$W/bin:$PATH"

fail=0
n=0
ok() {
	n=$((n + 1))
	if [ "$2" = "$3" ]; then echo "ok    $1"; else
		echo "FAIL  $1"
		echo "        want: $3"
		echo "        got:  $2"
		fail=$((fail + 1))
	fi
}
has() {
	n=$((n + 1))
	if printf '%s' "$2" | grep -qE -- "$3"; then echo "ok    $1"; else
		echo "FAIL  $1"
		echo "        want a match of: $3"
		echo "        got: $(printf '%s' "$2" | head -c 600)"
		fail=$((fail + 1))
	fi
}
hasnt() {
	n=$((n + 1))
	if printf '%s' "$2" | grep -qE -- "$3"; then
		echo "FAIL  $1"
		echo "        must not match: $3"
		fail=$((fail + 1))
	else echo "ok    $1"; fi
}

# cgi METHOD QUERY [BODY]: headers in $HDR, body in the file $W/body
cgi() {
	local body=${3:-}
	: >"$W/raptorctl.log"
	: >"$W/agentctl.log"
	printf '%s' "$body" | env REQUEST_METHOD="$1" QUERY_STRING="$2" CONTENT_LENGTH="${#body}" \
		HTTP_COOKIE="thingino_session=secret" $SH "$W/cgi" >"$W/resp" 2>"$W/stderr"
	python3 - "$W/resp" "$W/hdr" "$W/body" <<'EOF'
import sys
raw = open(sys.argv[1], "rb").read()
i = raw.find(b"\r\n\r\n")
open(sys.argv[2], "wb").write(raw[:i] if i >= 0 else raw)
open(sys.argv[3], "wb").write(raw[i + 4:] if i >= 0 else b"")
EOF
	HDR=$(tr -d '\r' <"$W/hdr")
	[ -s "$W/stderr" ] && { echo "      stderr: $(head -c 300 "$W/stderr")"; fail=$((fail + 1)); }
	return 0
}
jq_() { python3 -c "import json,sys; d=json.load(open('$W/body')); print(json.dumps(eval('d'+sys.argv[1]), separators=(',',':')))" "$1" 2>&1; }
running() { "$W/bin/pidof" "$1" >/dev/null 2>&1 && echo yes || echo no; }
conf_of() { FROMFILE=1 "$W/bin/raptorctl" config get "$1" "$2" 2>/dev/null || echo "(unset)"; }

# The image's file: the recording keys commented out, as raptor ships it.
write_conf() {
	cat >"$W/raptor.conf" <<'EOF'
[stream0]
bitrate = 2000000

[recording]
# enabled = false
# mode = continuous           # continuous, motion, or both
# storage_path = /mnt/mmcblk0p1/raptor  # auto-created when on mounted media
sei_timecode = false          # embed MISB ST 0604 UTC timecode SEI in every frame
sign = false                  # Ed25519 hash-chain provenance signing

[timelapse]
# enabled = false

[motion]
# enabled = false
# record = true               # start recording on motion
EOF
	rm -f "$W"/running-* "$W/rmr-status"
}
write_conf
touch "$W/usrbin/rmr" "$W/usrbin/rmd"
chmod +x "$W/usrbin/rmr" "$W/usrbin/rmd"

echo "== state, defaults, no storage ($SH)"
cgi GET ""
has "GET answers 200 JSON" "$HDR" '^Status: 200 OK'
ok "defaults as rmr reads them" "$(jq_ "['data']['settings']")" \
	'{"enabled":false,"mode":"continuous","stream":0,"streams":"","audio":true,"segment_minutes":5,"segment_seconds":0,"storage_path":"","max_storage_mb":0,"min_free_mb":0,"min_free_pct":null,"min_free_pct_default":10,"clip_max_mb":100,"prebuffer_sec":5,"clip_length_sec":60}'
ok "no path set, rmr not running: the path rmr picks with a card in the first slot" "$(jq_ "['data']['storage']['path']")" '"/mnt/mmcblk0p1/raptor"'
ok "built" "$(jq_ "['data']['built']")" true
ok "no card: not on media, not writable" "$(jq_ "['data']['storage']['on_media']"),$(jq_ "['data']['storage']['writable']")" "false,false"
ok "rmr not running" "$(jq_ "['data']['rmr']")" '{"running":false,"status":null}'
ok "a plain GET writes nothing and asks rmr nothing" "$(cat "$W/raptorctl.log")" ""

echo "== a save is validated before anything is written"
before=$(md5sum <"$W/raptor.conf")
for bad in "mode=sometimes" "stream=2" "stream=x" "segment_minutes=0" "segment_minutes=61" "max_storage_mb=-1" \
	"max_storage_mb=99999999999999999999" "min_free_mb=-1" "min_free_mb=100001" "clip_max_mb=x" "prebuffer_sec=6" "clip_length_sec=4" \
	"storage_path=%2Fetc%2Fraptor" "storage_path=%2Fmnt%2F..%2Fetc" "storage_path=%2Fmnt%2Fa%20b" \
	"storage_path=%2Fmnt%2F" "storage_path=mnt%2Fx" "storage_path=%2Fmnt%2Fx%3Brm" 'storage_path=%2Fmnt%2F%24%28id%29' \
	"storage_path=%2Ftmp%2Frec" "segment_minutes=" "stream=*"; do
	cgi POST "" "action=save&enabled=true&$bad"
	has "refused: $bad" "$HDR" '^Status: 422'
done
ok "the config file is untouched after the refusals" "$(md5sum <"$W/raptor.conf")" "$before"
ok "no daemon was started by a refused save" "$(cat "$W/starts" 2>/dev/null)" ""
cgi POST "" "action=nonsense"
has "unknown action: 400" "$HDR" '^Status: 400'
cgi PUT "" ""
has "PUT: 405" "$HDR" '^Status: 405'
printf 'x%.0s' $(seq 1 5000) >"$W/big"
cgi POST "" "action=save&junk=$(cat "$W/big")"
has "an oversized body: 413" "$HDR" '^Status: 413'

echo "== the free share (min_free_pct) as rmr reads it"
# want MB,CAP,SHARE LINES: the page's two limits and the share in effect. The
# values are what rmr's rmr_storage_floor_pct() gives through raptor's config
# reader (gtxaspec/raptor#168) for the same lines.
want() {
	write_conf
	printf '[recording]\n%b\n' "$2" >>"$W/raptor.conf"
	cgi GET ""
	ok "$(printf '%.90s' "$2")" "$(limits)" "$1"
}
share() { python3 -c "import json;s=json.load(open('$W/body'))['data']['settings'];print(s['min_free_pct_default'] if s['min_free_pct'] is None else s['min_free_pct'])"; }
limits() { echo "$(jq_ "['data']['settings']['min_free_mb']"),$(jq_ "['data']['settings']['max_storage_mb']"),$(share)"; }
while IFS='|' read -r pct v; do
	want "0,0,$pct" "min_free_pct = $v"
done <<'EOF'
10|
0|0
5|5
10|10
90|90
90|91
90|100
10|10%
10|10 %
25|25 \t%
10|%
0|-3
0|-0
7|+7
10|010
8|08
10|0x10
10|abc
10|10abc
10|1 0
10|10%%
10|5.5
90|99999999999
0|-99999999999
7|7 # seven
EOF
# another limit, or a path, turns the default off; a share that is set stays
while IFS='|' read -r mb cap pct other; do
	want "$mb,$cap,$pct" "$other"
	want "$mb,$cap,0" "$other\nmin_free_pct = 0"
	want "$mb,$cap,10" "$other\nmin_free_pct = 10"
done <<'EOF'
500|0|0|min_free_mb = 500
0|9000|0|max_storage_mb = 9000
-5|0|10|min_free_mb = -5
0|-1|10|max_storage_mb = -1
0|0|0|storage_path = /mnt/x/rec
EOF
# lines as a hand might write them
while IFS='|' read -r limits lines; do
	want "$limits" "$lines"
done <<'EOF'
500,0,0|min_free_mb = 500 MB
0,50000,0|max_storage_mb = 50000 MB
0,60,0|max_storage_mb = 0\nmax_storage_mb = 60 GB
0,0,10|min_free_mb = 500\nmin_free_mb = none
0,0,10|min_free_mb = "500"
500,0,0|min_free_mb = 0x1F4
1,0,0|min_free_mb = 1.5
0,8,0|max_storage_mb = 010
500,0,0|min_free_mb = 500 # MB
0,0,0|storage_path =   # auto
0,0,0|storage_path = # auto
0,0,0|storage_path = /mnt/a # b
0,0,0|storage_path = /mnt/a#b
0,0,10|storage_path =
0,0,0|storage_path = "/mnt/x"
0,0,10|storage_path = "/mnt/x"\nstorage_path =
0,0,10|min_free_pct =   # none
0,0,20|min_free_pct = 20 %  # x
0,0,20|min_free_pct = 20\r
0,0,15|MIN_FREE_PCT = 15
0,0,10|min_free_pct = 20\nmin_free_pct = 1 0
0,0,10|min_free_pct = 0\nmin_free_pct = "10"
EOF
# a line of 512 characters is dropped whole, one of 511 is read
long=$(printf 'x%.0s' $(seq 1 493)) # with "min_free_pct = 5 #": 511
want 0,0,5 "min_free_pct = 20\nmin_free_pct = 5 #$long"
want 0,0,20 "min_free_pct = 20\nmin_free_pct = 5 #x$long"
want 0,0,0 'storage_path = "/mnt/x"'
ok "a path the page cannot show is left out of the field" "$(jq_ "['data']['settings']['storage_path']")" '""'
"$W/bin/start-stop-daemon" -S -b -x "$W/usrbin/rmr"
mkdir -p "$BASE"
printf '{"recording":true,"clip":false,"enabled":true,"mode":"continuous","storage_path":"%s"}\n' "$BASE" >"$W/rmr-status"
printf '#!/bin/sh\necho head\necho "/dev/mmcblk0p1 524287 1000 200000 1%% %s"\n' "$MEDIA" >"$W/bin/df"
chmod +x "$W/bin/df"
cgi GET ""
ok "... and a card under 512 MB on it is not rmr's own pick: not too small" "$(jq_ "['data']['storage']['too_small']")" false
rm -f "$W/bin/df" "$W/rmr-status"
kill "$(cat "$W/pids/rmr")" 2>/dev/null

echo "== saving the free share"
write_conf
printf '[recording]\nmin_free_mb = 500\n' >>"$W/raptor.conf"
cgi POST "" "action=save&min_free_mb=0&min_free_pct=0"
ok "a limit is written before another is cleared" "$(grep '^config set' "$W/raptorctl.log" | cut -d' ' -f4,5 | tr '\n' ,)" "min_free_pct 0,min_free_mb 0,"
cgi POST "" "action=save&min_free_mb=500&min_free_pct="
ok "... in the other direction too" "$(grep '^config set' "$W/raptorctl.log" | cut -d' ' -f4,5 | tr '\n' ,)" "min_free_mb 500,min_free_pct ,"
for other in max_storage_mb=9000 "storage_path=$BASE"; do
	write_conf
	printf '[recording]\n%s\n' "$other" >>"$W/raptor.conf"
	key=${other%%=*}
	none=
	[ "$key" = storage_path ] || none=0
	cgi POST "" "action=save&$key=$none&min_free_pct=0"
	ok "... and before $key is" "$(grep '^config set' "$W/raptorctl.log" | cut -d' ' -f4,5 | tr '\n' ,)" "min_free_pct 0,$key $none,"
done
write_conf
printf '[recording]\nmin_free_mb = 500\n' >>"$W/raptor.conf"
export FAILKEY=min_free_pct
cgi POST "" "action=save&min_free_mb=0&min_free_pct=0"
unset FAILKEY
has "a limit that cannot be written: 500" "$HDR" '^Status: 500'
ok "... and the other limit is not cleared" "$(conf_of recording min_free_mb)" 500
write_conf
for bad in 91 -1 x 5.5 '%3F' 100 '10%25'; do
	cgi POST "" "action=save&min_free_pct=$bad"
	has "refused: min_free_pct=$bad" "$HDR" '^Status: 422'
done
ok "a refused share writes nothing" "$(conf_of recording min_free_pct)" "(unset)"
cgi POST "" "action=save&min_free_pct="
ok "an unset share saved empty: nothing written" "$(grep -c '^config set' "$W/raptorctl.log")" 0
cgi POST "" "action=save&min_free_pct=10"
ok "the default's own number can be set" "$(conf_of recording min_free_pct)" 10
cgi POST "" "action=save&min_free_mb=500"
ok "a set share stays beside an MB floor" "$(jq_ "['data']['settings']['min_free_pct']")" 10
cgi POST "" "action=save&min_free_pct="
ok "emptied: unset again, and with an MB floor the default is 0" "$(conf_of recording min_free_pct),$(jq_ "['data']['settings']['min_free_pct']"),$(jq_ "['data']['settings']['min_free_pct_default']")" ",null,0"
cgi POST "" "action=save&min_free_mb=0"
ok "the MB floor off: the default is 10 again" "$(jq_ "['data']['settings']['min_free_pct_default']")" 10
cgi POST "" "action=save&min_free_pct=0"
ok "0 is written, not taken as unset" "$(conf_of recording min_free_pct),$(jq_ "['data']['settings']['min_free_pct']")" "0,0"
write_conf

echo "== a save writes the changed keys and starts rmr"
echo 'RSS_TEST=exported' >"$W/default-raptor"
cgi POST "" "action=save&enabled=true&mode=continuous&stream=0&audio=true&segment_minutes=5&storage_path=$(printf '%s' "$BASE" | sed 's#/#%2F#g')&max_storage_mb=100&min_free_mb=0&prebuffer_sec=5&clip_length_sec=60"
has "save: 200" "$HDR" '^Status: 200 OK'
ok "only the three changed keys were written" "$(grep -c '^config set' "$W/raptorctl.log")" 3
ok "enabled in the file" "$(conf_of recording enabled)" true
ok "storage_path in the file" "$(conf_of recording storage_path)" "$BASE"
ok "max_storage_mb in the file" "$(conf_of recording max_storage_mb)" 100
ok "mode left as the commented default" "$(conf_of recording mode)" "(unset)"
ok "rmr started" "$(running rmr)" yes
has "started with /etc/default/raptor exported, as S31raptor does" "$(cat "$W/starts")" 'start rmr RSS_TEST=exported'
has "the message says it started" "$(jq_ "['message']")" 'the recorder started'
ok "the answer carries the new state" "$(jq_ "['data']['settings']['max_storage_mb']"),$(jq_ "['data']['storage']['on_media']"),$(jq_ "['data']['storage']['writable']")" "100,true,true"
ok "the agent's cached answers are dropped once rmr is up" "$(cat "$W/agentctl.log")" "invalidate rmr=up"
has "storage figures from df" "$(jq_ "['data']['storage']")" '"total_kib":[0-9]+,"avail_kib":[0-9]+'

pid1=$(cat "$W/pids/rmr")
cgi POST "" "action=save&enabled=true&max_storage_mb=100"
ok "the same values again: nothing written" "$(grep -c '^config set' "$W/raptorctl.log")" 0
ok "... and rmr left alone" "$(cat "$W/pids/rmr")" "$pid1"
ok "... and the agent's cache too" "$(cat "$W/agentctl.log")" ""
has "... and the message says so" "$(jq_ "['message']")" 'nothing changed for the recorder'

cgi POST "" "action=save&min_free_mb=250&clip_max_mb=500"
ok "the free space to keep and the clip quota are written" "$(conf_of recording min_free_mb),$(conf_of recording clip_max_mb)" "250,500"
ok "... and are in the answer" "$(jq_ "['data']['settings']['min_free_mb']"),$(jq_ "['data']['settings']['clip_max_mb']")" "250,500"
pid1=$(cat "$W/pids/rmr")
cgi POST "" "action=save&segment_minutes=10"
ok "one key changed: one write" "$(grep -c '^config set' "$W/raptorctl.log")" 1
n=$((n + 1))
if [ "$(cat "$W/pids/rmr")" != "$pid1" ] && [ "$(running rmr)" = yes ]; then echo "ok    rmr restarted to apply it"; else
	echo "FAIL  rmr restarted to apply it"
	fail=$((fail + 1))
fi
ok "a field the page did not send keeps its value" "$(conf_of recording max_storage_mb),$(conf_of recording enabled)" "100,true"

echo "== switching recording off"
cgi POST "" "action=save&enabled=false"
ok "recording and timelapse off: rmr stopped" "$(running rmr)" no
has "... and the message says so" "$(jq_ "['message']")" 'the recorder stopped'
cgi POST "" "action=save&enabled=true"
ok "on again: rmr started" "$(running rmr)" yes
sed -i 's/^# enabled = false$/enabled = true/' "$W/raptor.conf" # every commented "enabled", timelapse among them
sed -i '0,/^enabled = true$/s//# enabled = false/' "$W/raptor.conf"   # [recording]'s own stays as the save wrote it
ok "(the test's file now has the timelapse on)" "$(conf_of timelapse enabled)" true
cgi POST "" "action=save&enabled=false"
ok "recording off with the timelapse on: rmr runs on" "$(running rmr)" yes
has "... restarted, not stopped" "$(jq_ "['message']")" 'the recorder restarted'
ok "timelapse_enabled in the state" "$(jq_ "['data']['timelapse_enabled']")" true
ok "motion_enabled in the state (the test's file has [motion] on too)" "$(jq_ "['data']['motion_enabled']")" true
sed -i '/^\[motion\]/,/^\[/s/^enabled = true$/# enabled = false/' "$W/raptor.conf"
cgi GET ""
ok "motion_enabled false once [motion] enabled is commented out again" "$(jq_ "['data']['motion_enabled']")" false
sed -i '/^\[motion\]/,/^\[/s/^# enabled = false$/enabled = true/' "$W/raptor.conf"

"$W/bin/raptorctl" config set timelapse enabled false # behind the page's back, rmr still running
cgi POST "" "action=save&enabled=false"
ok "nothing changed, but nothing wants rmr any more: stopped" "$(running rmr)" no
"$W/bin/raptorctl" config set timelapse enabled true
"$W/bin/start-stop-daemon" -S -b -x "$W/usrbin/rmr"

echo "== a recorder that does not start is reported"
kill "$(cat "$W/pids/rmr")" 2>/dev/null
touch "$W/nostart"
cgi POST "" "action=save&enabled=true"
has "the message says it did not start" "$(jq_ "['message']")" 'did not start'
rm -f "$W/nostart"
rm -f "$W/usrbin/rmr"
cgi GET ""
ok "rmr missing from the image: built false" "$(jq_ "['data']['built']")" false
cgi POST "" "action=save&enabled=true"
has "... and a save is refused" "$HDR" '^Status: 409'
touch "$W/usrbin/rmr"
chmod +x "$W/usrbin/rmr"

echo "== the storage path left unset, and rmr's own pick"
write_conf
"$W/bin/start-stop-daemon" -S -b -x "$W/usrbin/rmr"
printf '{"recording":true,"clip":false,"enabled":true,"mode":"continuous","storage_path":"%s","file":"%s/2026-12-12/17/17-00-00.mp4","frames":10,"dropped":0,"bytes":2048}\n' "$BASE" "$BASE" >"$W/rmr-status"
mkdir -p "$BASE"
cgi GET ""
ok "no path in the file: settings.storage_path is empty" "$(jq_ "['data']['settings']['storage_path']")" '""'
ok "... and the state shows the one rmr picked" "$(jq_ "['data']['storage']['path']")" "\"$BASE\""
ok "... which is on media and writable" "$(jq_ "['data']['storage']['on_media']"),$(jq_ "['data']['storage']['writable']")" "true,true"
ok "rmr's status is passed on" "$(jq_ "['data']['rmr']['status']['recording']")" true
cgi POST "" "action=save&enabled=false&storage_path="
ok "an empty path posted while none is set writes no path" "$(conf_of recording storage_path)" "(unset)"
"$W/bin/raptorctl" config set recording storage_path "$BASE"
cgi POST "" "action=save&storage_path="
has "an empty path posted once one is set: saved" "$HDR" '^Status: 200'
ok "... as an empty storage_path, rmr's automatic path" "$(conf_of recording storage_path)" ""
ok "... and the field reads empty again" "$(jq_ "['data']['settings']['storage_path']")" '""'
printf '[recording]\nstreams = main,s1_main:R\n' >>"$W/raptor.conf"
cgi GET ""
ok "a streams key is reported" "$(jq_ "['data']['settings']['streams']")" '"main,s1_main:R"'
kill "$(cat "$W/pids/rmr")" 2>/dev/null
rm -f "$W/rmr-status"

echo "== the file read as rmr reads it; numbers; the environment of the rmr it starts"
write_conf
cat >>"$W/raptor.conf" <<'EOF2'
[Recording]
Enabled = True
audio = maybe
segment_minutes = 120 # longer than the page offers
clip_length_sec = 0
EOF2
cgi GET ""
ok "section and key in other case, True: on, as rmr reads it" "$(jq_ "['data']['settings']['enabled']")" true
ok "a boolean that is neither: the key's default (audio true)" "$(jq_ "['data']['settings']['audio']")" true
ok "a value outside the page's range is shown as it is" "$(jq_ "['data']['settings']['segment_minutes']")" 120
cgi POST "" "action=save&enabled=true&mode=continuous&stream=0&audio=true&segment_minutes=120&max_storage_mb=0&min_free_mb=0&clip_max_mb=100&prebuffer_sec=5&clip_length_sec=0&storage_path="
has "the unchanged form saves although two values are outside the page's ranges" "$HDR" '^Status: 200'
ok "... and writes nothing" "$(grep -c '^config set' "$W/raptorctl.log")" 0
cgi POST "" "action=save&segment_minutes=010&max_storage_mb=0999&clip_length_sec=0060"
has "numbers with leading zeros: saved" "$HDR" '^Status: 200'
ok "... written as decimals (rmr reads a leading 0 as octal)" "$(conf_of recording segment_minutes),$(conf_of recording max_storage_mb),$(conf_of recording clip_length_sec)" "10,999,60"
printf '[recording]\nmin_free_mb = 0100\n' >>"$W/raptor.conf"
cgi GET ""
ok "a leading zero in the file: read as octal, as rmr's strtol does (0100 is 64)" "$(jq_ "['data']['settings']['min_free_mb']")" 64
ok "the rmr it starts gets no request variable (the session cookie)" "$(grep -c 'cookie=thingino' "$W/starts")" 0
has "... and /etc/default/raptor's" "$(tail -n 1 "$W/starts")" 'RSS_TEST=exported'
kill "$(cat "$W/pids/rmr")" 2>/dev/null

echo "== values as rmr reads them, a stream the select lacks, a stop that fails, a read-only card, the stack's lock"
write_conf
cat >>"$W/raptor.conf" <<'EOF2'
[recording]
mode = Motion
segment_minutes = 010
prebuffer_sec = -2
streams = main, s1_main:R
segment_seconds = 30
stream = 2
EOF2
cgi GET ""
ok "mode Motion: continuous, as rmr's strcmp reads it" "$(jq_ "['data']['settings']['mode']")" '"continuous"'
ok "segment_minutes 010: 8" "$(jq_ "['data']['settings']['segment_minutes']")" 8
ok "prebuffer_sec -2: 0, as rmr clamps it" "$(jq_ "['data']['settings']['prebuffer_sec']")" 0
ok "streams with a space: reported" "$(jq_ "['data']['settings']['streams']")" '"main, s1_main:R"'
ok "segment_seconds reported" "$(jq_ "['data']['settings']['segment_seconds']")" 30
ok "stream 2 reported" "$(jq_ "['data']['settings']['stream']")" 2
ok "motion_built from rmd in the image" "$(jq_ "['data']['motion_built']")" true
cgi POST "" "action=save&enabled=false&mode=continuous&stream=2&audio=true&segment_minutes=8&storage_path=&max_storage_mb=0&min_free_mb=0&clip_max_mb=100&prebuffer_sec=0&clip_length_sec=60"
has "the unchanged form with stream 2 saves" "$HDR" '^Status: 200'
ok "... and writes nothing" "$(grep -c '^config set' "$W/raptorctl.log")" 0
rm -f "$W/usrbin/rmd"
cgi GET ""
ok "no rmd in the image: motion_built false" "$(jq_ "['data']['motion_built']")" false
touch "$W/usrbin/rmd"
chmod +x "$W/usrbin/rmd"

write_conf
cgi POST "" "action=save&enabled=true&storage_path=$(printf '%s' "$BASE" | sed 's#/#%2F#g')"
ok "(rmr running)" "$(running rmr)" yes
: >"$W/restarts"
pidR=$(cat "$W/pids/rmr")
cgi POST "" "action=save&segment_minutes=7"
ok "a change applied by rmr's own restart, not a stop and a start" "$(cat "$W/restarts")" restart
n=$((n + 1))
if [ "$(cat "$W/pids/rmr")" != "$pidR" ] && [ "$(running rmr)" = yes ]; then echo "ok    ... a new rmr answers"; else
	echo "FAIL  ... a new rmr answers"
	fail=$((fail + 1))
fi
has "... and the message says so" "$(jq_ "['message']")" 'the recorder restarted'
mkdir -p "$W/rss"
flock "$W/rss/.lock" sleep 5 &
lockpid=$!
sleep 0.3
cgi POST "" "action=save&segment_minutes=9"
has "while S31raptor holds the stack's lock: refused" "$HDR" '^Status: 409'
has "... and says so" "$(jq_ "['error']['message']")" 'recorder is busy, so nothing was saved'
ok "... nothing is written" "$(conf_of recording segment_minutes)" 7
wait "$lockpid"
: >"$W/restarts"
cgi POST "" "action=save&segment_minutes=9"
ok "saved again after the lock is free: written" "$(conf_of recording segment_minutes)" 9
ok "... and rmr restarted to apply it" "$(cat "$W/restarts")" restart
cgi HEAD ""
has "HEAD: 200" "$HDR" '^Status: 200'
ok "... and no body" "$(wc -c <"$W/body")" 0
printf '[recording]\nstorage_path = /mnt/card/my clips=a\n' >"$W/raptor.conf.path"
cp "$W/raptor.conf" "$W/raptor.conf.keep"
cp "$W/raptor.conf.path" "$W/raptor.conf"
cgi GET ""
ok "a storage path with a space and = in the config is shown" "$(jq_ "['data']['settings']['storage_path']")" '"/mnt/card/my clips=a"'
cgi POST "" "action=save&storage_path=%2Fmnt%2Fcard%2Fmy%20clips%3Da&segment_minutes=5"
has "... and saving it back unchanged is accepted" "$HDR" '^Status: 200'
ok "... without rewriting it" "$(grep -c '^config set recording storage_path' "$W/raptorctl.log")" 0
printf '[recording]\nstorage_path = /mnt/a"b\nsegment_minutes = 10 min\n' >"$W/raptor.conf"
cgi GET ""
ok "a storage path with a quote in the config is left out, the rest read (10 min is 10)" "$(jq_ "['data']['settings']['segment_minutes']"),$(jq_ "['data']['settings']['storage_path']")" '10,""'
cp "$W/raptor.conf.keep" "$W/raptor.conf"
printf '[recording]\nclip_max_pct = 10\n' >"$W/raptor.conf"
cgi GET ""
ok "clips capped by a share of the card: no cap in MB, as rmr takes it" "$(jq_ "['data']['settings']['clip_max_mb']")" 0
printf '[recording]\nclip_max_pct = 10\nclip_max_mb = 300\n' >"$W/raptor.conf"
cgi GET ""
ok "... and the file's own cap when it has both" "$(jq_ "['data']['settings']['clip_max_mb']")" 300
cp "$W/raptor.conf.keep" "$W/raptor.conf"
touch "$W/unkillable-rmr"
cgi POST "" "action=save&enabled=false"
has "an rmr that survives SIGKILL: reported" "$(jq_ "['message']")" 'could not be stopped'
rm -f "$W/unkillable-rmr"
kill "$(cat "$W/pids/rmr")" 2>/dev/null

if unshare -rm true 2>/dev/null; then
	mkdir -p "$MEDIA/ro"
	out=$(unshare -rm $SH -c '
		mount -t tmpfs -o ro none "$1" || exit 9
		printf "[recording]\nstorage_path = %s\n" "$1" >"$2/raptor.conf"
		REQUEST_METHOD=GET $3 "$2/cgi" | tr -d "\r" | sed -n "/^{/,\$p"' sh "$MEDIA/ro" "$W" "$SH")
	ok "a read-only card: on media, not writable (root passes -w)" \
		"$(printf '%s' "$out" | python3 -c "import json,sys; d=json.load(sys.stdin)['data']['storage']; print(d['on_media'], d['writable'])")" "True False"
else
	echo "skip  a read-only card: no user namespaces here"
fi

echo "== a card partition under 512 MB that rmr picked itself: it stands by"
write_conf
"$W/bin/start-stop-daemon" -S -b -x "$W/usrbin/rmr"
mkdir -p "$BASE"
printf '{"recording":true,"clip":false,"enabled":true,"mode":"continuous","storage_path":"%s"}\n' "$BASE" >"$W/rmr-status"
card() { # a df that shows the storage as a partition of $1 KiB on a card, or on $2
	printf '#!/bin/sh\necho head\necho "%s %s 1000 200000 1%% %s"\n' "${2:-/dev/mmcblk0p1}" "$1" "$MEDIA" >"$W/bin/df"
	chmod +x "$W/bin/df"
}
card 524287
cgi GET ""
ok "under 512 MB, no path set: too small" "$(jq_ "['data']['storage']['too_small']")" true
card 524287 192.168.1.2:/nas
cgi GET ""
ok "... only a card partition: a share is not" "$(jq_ "['data']['storage']['too_small']")" false
card 524288
cgi GET ""
ok "512 MB: not too small" "$(jq_ "['data']['storage']['too_small']")" false
card 524287
"$W/bin/raptorctl" config set recording storage_path "$BASE"
cgi GET ""
ok "under 512 MB with the path set: rmr records there" "$(jq_ "['data']['storage']['too_small']")" false
rm -f "$W/bin/df" "$W/rmr-status"
kill "$(cat "$W/pids/rmr")" 2>/dev/null

echo "== a section line without its ]: skipped, as raptor's config reader does"
write_conf
printf '[recording]\nsegment_minutes = 7\nmode = both\n[timelapse\nclip_length_sec = 30\n[motion]\n[recording\nsegment_minutes = 9\nmode = motion\n' >>"$W/raptor.conf"
cgi GET ""
ok "keys after [recording are not [recording]'s" "$(jq_ "['data']['settings']['segment_minutes']"),$(jq_ "['data']['settings']['mode']")" '7,"both"'
ok "... and [timelapse does not end [recording]" "$(jq_ "['data']['settings']['clip_length_sec']")" 30

echo "== an rmr that does not take a restart (one the watcher has just started)"
write_conf
cgi POST "" "action=save&enabled=true&storage_path=$(printf '%s' "$BASE" | sed 's#/#%2F#g')"
pidW=$(cat "$W/pids/rmr")
touch "$W/restart-fails"
cgi POST "" "action=save&segment_minutes=3"
rm -f "$W/restart-fails"
n=$((n + 1))
if [ "$(cat "$W/pids/rmr")" != "$pidW" ] && [ "$(running rmr)" = yes ]; then echo "ok    the restart failed: stopped and started instead"; else
	echo "FAIL  the restart failed: stopped and started instead"
	fail=$((fail + 1))
fi
has "... and the message says it restarted" "$(jq_ "['message']")" 'the recorder restarted'
kill "$(cat "$W/pids/rmr")" 2>/dev/null

echo "== the rmr the page starts does not keep S31raptor's lock"
write_conf
mkdir -p "$W/rss"
: >"$W/starts"
cgi POST "" "action=save&enabled=true&storage_path=$(printf '%s' "$BASE" | sed 's#/#%2F#g')"
ok "(started by the page, with the stack's lock taken)" "$(grep -c '^start rmr' "$W/starts")" 1
ok "fd 9 (the lock) is closed in the process it starts" "$(grep -o 'fd9=[a-z]*' "$W/starts")" "fd9=closed"
kill "$(cat "$W/pids/rmr")" 2>/dev/null

echo "== OOM protection of the rmr the page starts"
write_conf
cgi POST "" "action=save&enabled=true&storage_path=$(printf '%s' "$BASE" | sed 's#/#%2F#g')"
ok "rmr started" "$(running rmr)" yes
ok "... and its oom_score_adj written as S31raptor does" "$(cat "$W/oom-$(cat "$W/pids/rmr")" 2>/dev/null)" "-500"
kill "$(cat "$W/pids/rmr")" 2>/dev/null

echo "== the agent's record action (the Rec buttons)"
sed -e "s#/usr/libexec/agent/lib.sh#$TREE/package/thingino-agent/files/agent-lib#" \
	-e "s#/usr/libexec/agent/adapter.sh#$W/adapter.sh#" "$TREE/package/thingino-agent/files/agentctl" >"$W/agentctl"
sed -e "s#/usr/bin/rmr#$W/usrbin/rmr#g" -e "s#/proc/\$_p/oom_score_adj#$W/oom-\$_p#" "$R/agent-adapter" >"$W/adapter.sh"
agent() {
	: >"$W/raptorctl.log"
	AGENT_CONFIG="$W/raptor.conf" $SH "$W/agentctl" "$@" 2>"$W/agent.err"
}
write_conf
rm -f "$W/pids/rmr" "$W/starts"
out=$(agent record continuous 0)
has "Rec ch0 from nothing: accepted" "$out" '"status":"accepted","action":"continuous","stream_id":0'
ok "... rmr started" "$(running rmr)" yes
ok "... enabled and stream 0 in the file" "$(conf_of recording enabled),$(conf_of recording stream)" "true,0"
ok "... with S31raptor's OOM protection" "$(cat "$W/oom-$(cat "$W/pids/rmr")" 2>/dev/null)" "-500"
hasnt "... and no enable to the new rmr (it arms from the config)" "$(cat "$W/raptorctl.log")" '^rmr enable$'
pidA=$(cat "$W/pids/rmr")
out=$(agent record continuous 0)
ok "Rec ch0 again: the same rmr" "$(cat "$W/pids/rmr")" "$pidA"
has "... told to enable (continuous)" "$(cat "$W/raptorctl.log")" '^rmr enable$'
out=$(agent record continuous 1)
has "Rec ch1 while it records ch0: accepted" "$out" '"stream_id":1'
n=$((n + 1))
if [ "$(cat "$W/pids/rmr")" != "$pidA" ] && [ "$(running rmr)" = yes ]; then echo "ok    ... rmr restarted, so it reads stream 1"; else
	echo "FAIL  ... rmr restarted, so it reads stream 1"
	fail=$((fail + 1))
fi
ok "... the new rmr started with stream 1 in the file" "$(tail -n 1 "$W/starts" | grep -o 'stream=[0-9]*')" "stream=1"
out=$(agent record stop 1)
has "Stop: accepted" "$out" '"status":"accepted","action":"stop"'
ok "... timelapse off: rmr stopped" "$(running rmr)" no
ok "... enabled false in the file" "$(conf_of recording enabled)" false
"$W/bin/raptorctl" config set timelapse enabled true
out=$(agent record continuous 1)
ok "(recording again, the timelapse on)" "$(running rmr)" yes
pidB=$(cat "$W/pids/rmr")
out=$(agent record stop 1)
ok "Stop with the timelapse on: rmr runs on" "$(cat "$W/pids/rmr" 2>/dev/null),$(running rmr)" "$pidB,yes"
has "... after a disable" "$(cat "$W/raptorctl.log")" '^rmr disable$'
touch "$W/rmr-dying"
out=$(agent record continuous 1)
has "Rec while the rmr found answers no status (on its way out): accepted" "$out" '"status":"accepted"'
n=$((n + 1))
if [ "$(cat "$W/pids/rmr")" != "$pidB" ] && [ "$(running rmr)" = yes ]; then echo "ok    ... a new rmr started"; else
	echo "FAIL  ... a new rmr started"
	fail=$((fail + 1))
fi
kill "$(cat "$W/pids/rmr")" 2>/dev/null
"$W/bin/raptorctl" config set timelapse enabled false

write_conf
printf '[recording]\nstreams = main,sub\n' >>"$W/raptor.conf"
rm -f "$W/pids/rmr"
out=$(agent record continuous 0)
pidS=$(cat "$W/pids/rmr")
out=$(agent record continuous 1)
ok "with [recording] streams, Rec on the other channel keeps the same rmr" "$(cat "$W/pids/rmr")" "$pidS"
kill "$(cat "$W/pids/rmr")" 2>/dev/null

for mode in motion both; do
	write_conf
	"$W/bin/raptorctl" config set recording mode "$mode"
	rm -f "$W/pids/rmr"
	out=$(agent record continuous 0)
	ok "$mode mode, Rec from nothing: rmr started" "$(running rmr)" yes
	hasnt "... and not sent enable, which starts a clip in $mode mode" "$(cat "$W/raptorctl.log")" '^rmr enable$'
	pidM=$(cat "$W/pids/rmr")
	out=$(agent record continuous 0)
	ok "$mode mode, Rec again with rmr armed: the same rmr" "$(cat "$W/pids/rmr")" "$pidM"
	hasnt "... and no enable" "$(cat "$W/raptorctl.log")" '^rmr enable$'
	echo false >"$W/rmr-armed" # disarmed at run time
	out=$(agent record continuous 0)
	n=$((n + 1))
	if [ "$(cat "$W/pids/rmr")" != "$pidM" ] && [ "$(running rmr)" = yes ]; then echo "ok    $mode mode, Rec with rmr disarmed: restarted to arm from the config"; else
		echo "FAIL  $mode mode, Rec with rmr disarmed: restarted to arm from the config"
		fail=$((fail + 1))
	fi
	hasnt "... and no enable" "$(cat "$W/raptorctl.log")" '^rmr enable$'
	kill "$(cat "$W/pids/rmr")" 2>/dev/null
done

write_conf
"$W/bin/raptorctl" config set recording mode both
rm -f "$W/pids/rmr" "$W/rmr-status"
out=$(agent record continuous 0)
pidF=$(cat "$W/pids/rmr")
printf '%s\n' '{"recording":false,"clip":false,"enabled":true,"mode":"both"}' >"$W/rmr-status"
out=$(agent record continuous 0)
ok "both mode, armed but not recording: the same rmr" "$(cat "$W/pids/rmr")" "$pidF"
has "... resumed (the card filled; enable would start a clip)" "$(cat "$W/raptorctl.log")" '^rmr resume$'
hasnt "... and no enable" "$(cat "$W/raptorctl.log")" '^rmr enable$'
rm -f "$W/rmr-status"
kill "$(cat "$W/pids/rmr")" 2>/dev/null

write_conf
"$W/bin/raptorctl" config set recording mode Motion
rm -f "$W/pids/rmr"
out=$(agent record continuous 0)
pidU=$(cat "$W/pids/rmr")
out=$(agent record continuous 0)
ok "mode Motion is continuous to rmr: the same rmr" "$(cat "$W/pids/rmr")" "$pidU"
has "... and enable, as continuous" "$(cat "$W/raptorctl.log")" '^rmr enable$'
kill "$(cat "$W/pids/rmr")" 2>/dev/null

write_conf
"$W/bin/raptorctl" config set recording mode both
rm -f "$W/pids/rmr"
out=$(agent record continuous 0)
printf '[recording]\n[timelapse\nmode = continuous\n[recording # old]\nmode = motion\n[motion]\n[recording\nmode = motion\n' >>"$W/raptor.conf"
out=$(agent record continuous 0)
has "the agent too skips a section line without its ] (mode continuous)" "$(cat "$W/raptorctl.log")" '^rmr enable$'
kill "$(cat "$W/pids/rmr")" 2>/dev/null

write_conf
r=
for c in main 1-2 - -1; do
	if agent record continuous "$c" >/dev/null 2>&1; then r="$r $c"; fi
done
ok "Rec on a stream that is no number: refused" "$r" ""
ok "... and nothing is written" "$(conf_of recording stream)" "(unset)"

echo "== a save that posts no field (the page with nothing edited)"
write_conf
rm -f "$W/pids/rmr"
cgi POST "" "action=save&enabled=true&storage_path=$(printf '%s' "$BASE" | sed 's#/#%2F#g')"
pidN=$(cat "$W/pids/rmr")
cp "$W/raptor.conf" "$W/raptor.conf.keep"
cgi POST "" "action=save"
has "accepted, and says nothing changed" "$(jq_ "['message']")" 'nothing changed for the recorder'
ok "... the file is as it was, the same rmr" "$(cmp -s "$W/raptor.conf" "$W/raptor.conf.keep" && echo same),$(cat "$W/pids/rmr")" "same,$pidN"
kill "$(cat "$W/pids/rmr")" 2>/dev/null

echo "== the heartbeat's recording state"
# rec_state STATUS: what the heartbeat takes from that rmr status
rec_state() {
	mkdir -p "$W/hb"
	printf '#!/bin/sh\n[ "$1 $2" = "rmr status" ] && cat "%s/hb/status"\nexit 0\n' "$W" >"$W/hb/raptorctl"
	chmod +x "$W/hb/raptorctl"
	printf '%s\n' "$1" >"$W/hb/status"
	sed -n '/^thingino_heartbeat_raptor_query() {/,/^}/p' "$TREE/package/thingino-webui/files/heartbeat-lib.sh" >"$W/hb/query"
	PATH="$W/hb:$PATH" $SH -c '. "$1" && thingino_heartbeat_raptor_query && echo "$hb_recording"' sh "$W/hb/query"
}
ok "motion mode, armed, no clip being written: on" "$(rec_state '{"status":"ok","recording":false,"mode":"motion","enabled":true}')" true
ok "motion mode, not armed: off" "$(rec_state '{"status":"ok","recording":false,"mode":"motion","enabled":false}')" false
ok "both, stopped by a full card: off" "$(rec_state '{"status":"ok","recording":false,"mode":"both","enabled":true}')" false

echo "== the manifest"
S="$W/stage"
mkdir -p "$S/var/www/a/plugins"
cp "$R/raptor.webui.json" "$R/raptor-record.webui.json" "$S/var/www/a/plugins/"
cp "$R/www/tool-recording.html" "$S/var/www/"
printf 'window.thinginoUIConfig = { device: {} };\n' >"$S/var/www/a/runtime-config.js"
asm=$(python3 "$TREE/package/thingino-webui/scripts/assemble_plugins.py" "$S" 2>&1)
has "assemble_plugins.py takes it" "$asm" 'raptor-record'
js=$(cat "$S/var/www/a/plugins.js" 2>/dev/null)
has "the recorder feature flag is set" "$js" 'recorder"?\]? = true'
has "the page is in the menu" "$js" '"href": ?"/tool-recording.html"'
order=$(python3 - "$S/var/www/a/plugins.js" <<'EOF'
import re, sys
s = open(sys.argv[1]).read()
a, b = s.find("/tool-recording.html"), s.find("/tool-timelapse.html")
m = re.search(r'before:Timelapse Recorder', s)
print("before" if (m or (0 <= a < b)) else "after")
EOF
)
ok "... placed before the Timelapse Recorder" "$order" before
has "the page got the plugins.js include" "$(cat "$S/var/www/tool-recording.html")" '/a/plugins\.js'
rm "$S/var/www/a/plugins/raptor-record.webui.json" "$S/var/www/a/plugins.js"
python3 "$TREE/package/thingino-webui/scripts/assemble_plugins.py" "$S" >/dev/null 2>&1
hasnt "without the manifest (rmr not built) there is no recorder flag" "$(cat "$S/var/www/a/plugins.js")" 'recorder'

echo
if [ "$fail" -eq 0 ]; then echo "PASS: $n checks"; else echo "FAILED: $fail of $n checks"; fi
exit $((fail > 0))
