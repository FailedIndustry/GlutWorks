#!/bin/bash
# Runs INSIDE the sandbox (started by `harness/gw session run`) on the desktop T3 Code gives,
# whose X11 socket is bound in as $DISPLAY. Starts the dedicated server when asked, the
# inside end of the Steam relay, and the game client, and exits when the client does.
# Progress goes to /gw/out/phase, which `gw` reports; a failure leaves "failed: <why>" there.
set -u

OUT=/gw/out
phase() { echo "$1" > "$OUT/phase"; echo "[session] $1"; }
wait_for() { # wait_for <seconds> <glob>
	for _ in $(seq $(($1 * 10))); do compgen -G "$2" > /dev/null && return 0; sleep 0.1; done
	return 1
}

# Without a PID namespace (the real client shares the host's, for Steam) the game outlives
# this script when bwrap kills it; this empties the script's process group once it is gone.
( while kill -0 $$ 2>/dev/null; do sleep 1; done; kill -KILL 0 ) &
WATCHDOG=$!
stop() { kill $(jobs -p | grep -vx "$WATCHDOG") 2>/dev/null; }
trap 'stop; exit 0' TERM INT

if [ -n "${GW_SERVER:-}" ]; then
	phase server
	(cd /gw/ds && LD_LIBRARY_PATH=.:bin/linux64:linux64 exec $GW_SERVER) > "$OUT/server.log" 2>&1 &
	SERVER=$!
	for _ in $(seq 900); do
		grep -qs "gw_harness ready" "$OUT/server.log" /gw/ds/garrysmod/console.log && break
		kill -0 "$SERVER" 2>/dev/null || { phase "failed: the dedicated server exited during startup; see server.log"; exit 1; }
		sleep 0.1
	done
fi

if [ -n "${GW_STEAM_PORT:-}" ]; then
	wait_for 5 /gw/ipc/steam.sock || { phase "failed: the Steam relay did not start"; exit 1; }
	python3 /gw/portproxy.py sandbox /gw/ipc/steam.sock "$GW_STEAM_PORT" &
fi

phase client
bash -c "$GW_CLIENT" > "$OUT/client.log" 2>&1 &
CLIENT=$!

# The 32-bit client opens a "SetLocale failed" warning box on current glibc and waits for
# OK before it goes on. The box is an X window titled "Warning" at the top left; click OK.
(
	for _ in $(seq 240); do
		if xdotool search --name '^Warning$' > /dev/null 2>&1; then
			xdotool mousemove 142 102 click 1
			sleep 1
			xdotool search --name '^Warning$' > /dev/null 2>&1 || break
		fi
		sleep 0.25
	done
) &

phase running
wait "$CLIENT"
echo "[session] the client exited"
stop
exit 0
