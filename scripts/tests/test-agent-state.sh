#!/bin/sh
# Host test of the agent's state keeper (agent-state.c): what it writes to the
# state file, what it refuses, and when it builds an answer again. The paths
# compiled into it are pointed at a temporary directory, a page counts as
# closed after 2 s instead of 15, and changes are looked for every 2 s.
# Usage: sh scripts/tests/test-agent-state.sh
set -u
WT=$(cd "$(dirname "$0")/../.." && pwd)
SRC=$WT/package/thingino-agent/files
CC=${CC:-cc}
# Short: the compiler checks the paths against the buffers they go into.
T=$(mktemp -d /tmp/XXXXXX)
KEEPER=
DAEMONS=
trap 'kill $KEEPER $DAEMONS 2>/dev/null; rm -rf "$T"' EXIT
PASS=0
FAIL=0

result() {
	if [ "$2" = "$3" ]; then
		PASS=$((PASS + 1))
		echo "ok   $1"
	else
		FAIL=$((FAIL + 1))
		echo "FAIL $1: got '$2', want '$3'"
	fi
}

mkdir "$T/agent" "$T/state.d" "$T/rss"
STATE=$T/agent/state.json
sed -e 's/^#define READ_WINDOW 15000/#define READ_WINDOW 2000/' \
	-e 's/^#define LIVE_IDLE 10000/#define LIVE_IDLE 1000/' \
	-e 's/^#define WATCH_READ 10000/#define WATCH_READ 2000/' \
	-e 's/^#define WATCH_IDLE 30000/#define WATCH_IDLE 2000/' \
	-e 's/^#define COLLECT_IDLE.*/#ifndef COLLECT_IDLE\n&\n#endif/' \
	-e "s|\"/run/agent\"|\"$T/agent\"|" \
	-e "s|\"/usr/sbin/agentctl\"|\"$T/agentctl\"|" \
	-e "s|\"/usr/libexec/agent/state.d\"|\"$T/state.d\"|" \
	-e "s|\"/var/run/rss\"|\"$T/rss\"|" "$SRC/agent-state.c" >"$T/agent-state.c"
cp "$SRC/agent-state.h" "$T/"
cat >"$T/main.c" <<'EOC'
#include <signal.h>
#include <sys/wait.h>
#include "agent-state.h"
int main(void)
{
    pid_t keeper = agent_state_start(-1, -1);

    return keeper < 0 || waitpid(keeper, 0, 0) != keeper;
}
EOC
$CC -Wall -Wextra -Werror -D_GNU_SOURCE -o "$T/keeper" "$T/main.c" "$T/agent-state.c" || exit 1
# The same with answers that are built again after 3 s.
$CC -Wall -Wextra -Werror -D_GNU_SOURCE -DCOLLECT_IDLE=3000 -o "$T/keeper-old" "$T/main.c" "$T/agent-state.c" || exit 1

# A daemon: answers every request with the text of a file, or not at all while
# the file is empty.
cat >"$T/daemon.c" <<'EOC'
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
int main(int argc, char **argv)
{
    struct sockaddr_un addr = { .sun_family = AF_UNIX };
    int fd = socket(AF_UNIX, SOCK_STREAM, 0), kept = -1, client;
    unsigned char text[1026];
    char request[512];
    size_t n;
    FILE *in;

    if (argc != 3)
        return 1;
    snprintf(addr.sun_path, sizeof(addr.sun_path), "%s", argv[1]);
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) || listen(fd, 8))
        return 1;
    while ((client = accept(fd, NULL, NULL)) >= 0) {
        in = fopen(argv[2], "r");
        n = in ? fread(text + 2, 1, 1024, in) : 0;
        if (in)
            fclose(in);
        if (!n) {
            close(kept);
            kept = client;
            continue;
        }
        text[0] = (unsigned char)(n >> 8);
        text[1] = (unsigned char)n;
        if (read(client, request, sizeof(request)) > 0 && write(client, text, n + 2) > 0)
            shutdown(client, SHUT_WR);
        close(client);
    }
    return 0;
}
EOC
$CC -Wall -Wextra -Werror -o "$T/daemon" "$T/daemon.c" || exit 1
for name in rvd rad; do
	echo "{\"$name\":1}" >"$T/$name"
	"$T/daemon" "$T/rss/$name.sock" "$T/$name" &
	DAEMONS="$DAEMONS $!"
done

cat >"$T/agentctl" <<EOS
#!/bin/sh
if [ "\$1" = watched ]; then
	echo "file $T/conf"
	echo 'rvd {"cmd":"one"}'
	echo 'rad {"cmd":"one"} gain=r_gain'
	echo 'rmd {"cmd":"not running"}'
	exit
fi
echo run >>"$T/collects"
[ ! -f "$T/fail" ] || exit 1
value=\$(cat "$T/conf")
echo "/api/v1/unseen \$(cat "$T/unseen")"
echo "/api/v1/volume \$(sed 's/,.*/}/' "$T/rad")"
sleep 1
if [ -s "$T/rvd" ]; then echo '/api/v1/image {"contrast":128}'; else echo '/api/v1/image {"contrast":null}'; fi
echo "/api/v1/config {\"value\":\$value}"
echo '/api/v1/gain {"r_gain":0,"b_gain":5}'
echo '/api/v1/ranges {"r_gain":{"max":9}}'
[ ! -f "$T/extra" ] || echo '/api/v1/extra {}'
echo '/broken {"value":'
echo '/bad"name {}'
EOS
cat >"$T/state.d/webui" <<EOS
#!/bin/sh
printf '{"theme":"%s"}' "\$(cat "$T/theme")"
EOS
cat >"$T/state.d/lamp" <<EOS
#!/bin/sh
echo run >>"$T/lamps"
echo "every 1"
echo "look $T/pin"
printf '{"lamp":%s}' "\$(cat "$T/lamp")"
EOS
printf '#!/bin/sh\necho '\''{"error":"no login"}'\''\n' >"$T/state.d/refused"
chmod 755 "$T/agentctl" "$T/state.d/webui" "$T/state.d/lamp" "$T/state.d/refused"

stamp() {
	echo "$1" >"$T/agent/new"
	mv "$T/agent/new" "$T/agent/changed"
}

# The names out of date, and the value of the configuration.
stale() { sed 's/.*"stale":\[\([^]]*\)\].*/\1/' "$STATE"; }
config() { sed -n 's/.*"\/api\/v1\/config":{"value":\([0-9]*\)}.*/\1/p' "$STATE"; }
volume() { sed -n 's/.*"\/api\/v1\/volume":{"rad":\([0-9]*\)}.*/\1/p' "$STATE"; }
unseen() { sed -n 's/.*"\/api\/v1\/unseen":\([0-9]*\).*/\1/p' "$STATE"; }
gain() { sed -n 's/.*"\/api\/v1\/gain":{"r_gain":\([0-9]*\),"b_gain":5}.*/\1/p' "$STATE"; }
theme() { sed -n 's/.*"theme":"\([a-z0-9]*\)".*/\1/p' "$STATE"; }
builds() { wc -l <"$T/collects" | tr -d ' '; }

settled() {
	n=0
	while [ "$n" -lt 50 ]; do
		[ ! -f "$STATE" ] || [ -n "$(stale)" ] || [ "$(config)" != "$1" ] || return 0
		sleep 0.1
		n=$((n + 1))
	done
}

echo dark >"$T/theme"
echo 1 >"$T/unseen"
echo 0 >"$T/lamp"
echo 0 >"$T/conf"
touch "$T/extra"
chrt -b 0 "$T/keeper" &
KEEPER=$!
while [ ! -f "$T/collects" ]; do sleep 0.1; done
result "it runs at normal priority under any listener" \
	"$(chrt -p "$(pgrep -P "$KEEPER")" | grep -c SCHED_OTHER)" 1
sleep 0.5
echo 1 >"$T/conf"
settled 0
settled 1
result "a change during the first build is not lost" "$(config)" 1
rm "$T/extra"
result "an answer that is given is in the file" "$(grep -c '"/api/v1/extra"' "$STATE")" 1
result "the configuration is in the file" "$(config)" 1
result "a program's answer is in the file" "$(theme)" dark
result "only root reads the file" "$(stat -c %a "$STATE")" 600
result "broken JSON is left out" "$(grep -c '"/broken"' "$STATE")" 0
result "a name that is no JSON key is left out" "$(grep -c 'bad"name' "$STATE")" 0
result "a refusal is no answer" "$(grep -c 'no login' "$STATE")" 0

stamp 1.1.start
sleep 0.3
result "outdated while a write runs" "$(stale | grep -c '"webui".*"/api/v1/config"')" 1
count=$(builds)
sleep 1
result "no build while a write runs" "$(builds)" "$count"
echo 2 >"$T/conf"
stamp 1.1.exit
sleep 0.5
echo 3 >"$T/conf"
stamp 2.1.exit
settled 3
result "a write during a build is not lost" "$(config)$(stale)" 3

echo light >"$T/theme"
stamp 3.1.now.webui
sleep 0.5
result "the answer a save names comes first" "$(theme) $(stale | grep -c '"webui"')$(stale | grep -c '"/api/v1/config"')" 'light 01'
settled 3

echo 44 >"$T/conf"
count=$(builds)
n=0
while [ "$(config)" != 44 ] && [ "$n" -lt 40 ]; do
	sleep 1
	n=$((n + 1))
done
result "a file changed by hand is seen" "$(config)" 44
settled 44
result "and read once" "$(($(builds) - count))" 1

# What a daemon changed by itself, and one that has stopped answering.
seen() {
	n=0
	while [ "$($1 2>/dev/null)" != "$2" ] && [ "$n" -lt 80 ]; do
		sleep 0.1
		n=$((n + 1))
	done
	result "$3" "$($1)" "$2"
}
result "an answer that is given no more is gone" "$(grep -c '"/api/v1/extra"' "$STATE")" 0
echo '{"rad":2}' >"$T/rad"
seen volume 2 "a change in the second daemon is seen"
settled 44
echo '{"rad":2,"gain":7}' >"$T/rad"
seen gain 7 "a value that moves by itself is in the answer"
settled 44
count=$(builds)
echo '{"rad":2,"gain":8}' >"$T/rad"
seen gain 8 "and follows the daemon"
result "without a build" "$(builds)" "$count"
: >"$T/rad"
seen gain 0 "a daemon that stops answering: the collected value"
echo '{"rad":2,"gain":8}' >"$T/rad"
result "an object of that name is left alone" "$(grep -c '"/api/v1/ranges":{"r_gain":{"max":9}}' "$STATE")" 1
: >"$T/rvd"
sleep 3
late=0
for i in 1 2 3 4 5 6; do
	stamp "4.$i.start"
	sleep 0.3
	[ "$(stale | grep -c '"/api/v1/config"')" = 1 ] || late=$((late + 1))
	stamp "4.$i.exit"
	sleep 0.7
done
result "a write is seen while a daemon does not answer" "$late" 0
echo 45 >"$T/conf"
seen config 45 "and a file changed by hand too"
echo '{"rvd":1}' >"$T/rvd"

# What was built while the daemon did not answer.
image() { sed -n 's/.*"\/api\/v1\/image":{"contrast":\([a-z0-9]*\)}.*/\1/p' "$STATE"; }
: >"$T/rvd"
stamp 5.1.exit
seen image null "an answer built while a daemon does not"
echo '{"rvd":1}' >"$T/rvd"
seen image 128 "is built again when it does"
sleep 4
settled 45
count=$(builds)
sleep 5
result "and once" "$(builds)" "$count"

# A daemon that is silent or gone only while the answers are collected, which
# read it after a second.
missed() {
	wrong=0
	n=0
	while [ "$n" -lt 80 ]; do
		case "$(image) $(stale)" in
			null*/api/v1/image*) ;;
			null*) wrong=$((wrong + 1)) ;;
			"128 ") [ "$n" -lt 25 ] || break ;;
		esac
		sleep 0.1
		n=$((n + 1))
	done
	result "$1" "$wrong $(image)" "0 128"
}
for i in 1.6 4; do
	count=$(builds)
	stamp "6.$i.exit"
	while [ "$(builds)" = "$count" ]; do sleep 0.05; done
	: >"$T/rvd"
	(
		sleep "$i"
		echo '{"rvd":1}' >"$T/rvd"
	) &
	missed "an answer without a daemon silent for $i s is not current"
	settled 45
	sleep 4
done
count=$(builds)
stamp 7.1.exit
while [ "$(builds)" = "$count" ]; do sleep 0.05; done
sleep 0.5
mv "$T/rvd" "$T/rvd.was"
: >"$T/rvd"
rm "$T/rss/rvd.sock"
"$T/daemon" "$T/rss/rvd.sock" "$T/rvd" &
DAEMONS="$DAEMONS $!"
sleep 0.7
mv "$T/rvd.was" "$T/rvd"
missed "nor one without a daemon that was started again"
settled 45
sleep 4

# A daemon that has gone just before the answers are collected.
rvd_goes() {
	kill "${DAEMONS##* }"
	wait "${DAEMONS##* }" 2>/dev/null
	rm "$T/rss/rvd.sock"
	mv "$T/rvd" "$T/rvd.was"
	: >"$T/rvd"
}
rvd_comes() {
	mv "$T/rvd.was" "$T/rvd"
	"$T/daemon" "$T/rss/rvd.sock" "$T/rvd" &
	DAEMONS="$DAEMONS $!"
}
rvd_goes
stamp 7.2.exit
(
	sleep 2
	mv "$T/rvd.was" "$T/rvd"
	exec "$T/daemon" "$T/rss/rvd.sock" "$T/rvd"
) &
DAEMONS="$DAEMONS $!"
missed "nor one without a daemon that is back after 2 s"
settled 45
sleep 4
rvd_goes
stamp 7.3.exit
seen image null "a daemon that stays away is not waited for"
settled 45
rvd_comes
sleep 2.5
result "and once it is back, what was built without it is outdated" \
	"$(stale | grep -c '"/api/v1/image"')" 1
seen image 128 "and built again"
settled 45
sleep 4

# A page that saves field by field.
count=$(builds)
for i in 1 2 3 4 5; do
	stamp "8.$i.start"
	sleep 0.2
	stamp "8.$i.exit"
	sleep 1
done
result "no build between the writes of a series" "$(($(builds) - count))" 1
settled 45
result "and one after it" "$(($(builds) - count))$(stale)" 2

# A write that is announced before agentctl gets to it.
sleep 6
count=$(builds)
stamp 9.1.exit
while [ "$(builds)" = "$count" ]; do sleep 0.05; done
true >"$T/agent/coming"
sleep 3
result "an announced write stops a build" "$(($(builds) - count)) $(stale | grep -c '"/api/v1/config"')" "1 1"
stamp 9.2.start
sleep 0.3
stamp 9.2.exit
settled 45
result "and the next one is after it" "$(($(builds) - count))$(stale)" 2
sleep 6
count=$(builds)
true >"$T/agent/coming"
echo 41 >"$T/conf"
sleep 4
result "one that never starts holds a build up" "$(config)" 45
seen config 41 "for some seconds"
echo 45 >"$T/conf"
settled 45

# A change while the answers of agentctl are not to be had.
touch "$T/fail"
echo 47 >"$T/conf"
sleep 3
echo blue >"$T/theme"
echo 48 >"$T/conf"
seen theme blue "a change is seen while agentctl collect fails"
rm "$T/fail"
echo 45 >"$T/conf"
seen config 45 "and its answers are back soon after the next one"
settled 45
echo 1 >"$T/rss/rvd.pid"
sleep 3
settled 45
echo 1 >"$T/pid"
mv "$T/pid" "$T/rss/rvd.pid"
n=0
while [ -z "$(stale)" ] && [ "$n" -lt 50 ]; do
	sleep 0.1
	n=$((n + 1))
done
sleep 1
echo green >"$T/theme"
echo 49 >"$T/conf"
seen theme green "a change just after the streamer's restart is seen"
echo 45 >"$T/conf"
seen config 45 "and so is the next"

# A program that closes its output and stays.
printf '#!/bin/sh\necho 1\nexec >&-\nexec sleep 1000\n' >"$T/state.d/stays"
chmod 755 "$T/state.d/stays"
kill "$KEEPER"
wait "$KEEPER"
"$T/keeper" &
KEEPER=$!
settled 45
echo 46 >"$T/conf"
seen config 46 "a program that stays holds nothing up"
settled 46

echo 1 >"$T/lamp"
sleep 6
count=$(wc -l <"$T/lamps")
sleep 2
result "nothing runs while no page is open" "$(wc -l <"$T/lamps")" "$count"
count=$(wc -l <"$T/lamps")
echo 1 >"$T/pin"
sleep 0.5
result "what moves by itself is outdated by then" "$(stale)" '"lamp"'
sleep 1
result "and current soon after a page reads it" "$(stale)$(grep -o '{"lamp":1}' "$STATE")" '{"lamp":1}'

pkill -TERM -P "$KEEPER"
wait "$KEEPER"
KEEPER=
result "the file goes with the keeper" "$([ -e "$STATE" ] || echo gone)" gone

"$T/keeper-old" &
KEEPER=$!
seen unseen 1 "an answer nothing is watched for"
echo 2 >"$T/unseen"
seen unseen 2 "is built again when it is old"
echo red >"$T/theme"
seen theme red "and so is a program's"

echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
