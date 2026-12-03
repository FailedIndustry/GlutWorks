"""Room for the game client: `session run` asks gmod-room before it starts one, where gmod-room is
installed, and runs as it always has where it isn't. A stand-in gmod-room on PATH answers as the
real one does (exit codes, --json answers, holds kept while their process runs), and a stand-in
sandbox stands for bwrap: a leader that waits on a session script leading its own session, which
runs a process named `gmod`."""
import argparse
import contextlib
import io
import json
import os
from pathlib import Path
import runpy
import shutil
import signal
import subprocess
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

HARNESS = Path(__file__).resolve().parents[1]
BARE_PATH = "/usr/bin:/bin"  # no ~/.local/bin, where this machine's real gmod-room lives

# The stand-in: holds in $ROOM_DIR/holds.json; $ROOM_DIR/refuse holds how many more checks find no
# room ("always" for every one); $ROOM_DIR/exit makes every check exit with that code.
STANDIN = r'''#!/usr/bin/env python3
import json, os, secrets, sys
from pathlib import Path
state = Path(os.environ["ROOM_DIR"])
holds_file = state / "holds.json"
def alive(pid):
    try:
        return Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()[0] != "Z"
    except OSError:
        return False
holds = [h for h in json.loads(holds_file.read_text() if holds_file.exists() else "[]")
         if alive(h["bound"] or h["caller"])]
with open(state / "calls.jsonl", "a") as log:
    log.write(json.dumps(sys.argv[1:]) + "\n")
verb, args = sys.argv[1], sys.argv[2:]
code = 0
if verb == "check":
    forced = (state / "exit").read_text().strip() if (state / "exit").exists() else ""
    if forced:
        print("gmod-room: told to fail", file=sys.stderr)
        sys.exit(int(forced))
    refuse = (state / "refuse").read_text().strip() if (state / "refuse").exists() else "0"
    if refuse == "always" or int(refuse) > 0:
        if refuse != "always":
            (state / "refuse").write_text(str(int(refuse) - 1))
        why = ["The iGPU: 4 clients on it or starting there, and at most 4 draw there at once.",
               "RAM: 9.0 GB available; this start takes up to 2.0 GB. Garry's Mod holds:",
               "    2.2 GB  GlutWorks' harness, pid 1"]
        print(json.dumps({"ok": False, "hold": None, "why": why, "warn": []}))
        code = 1
    else:
        hold = secrets.token_hex(4)
        holds.append({"id": hold, "args": args, "caller": os.getppid(), "bound": None})
        print(json.dumps({"ok": True, "hold": hold, "why": [], "warn": []}))
elif verb == "bind":
    found = next((h for h in holds if h["id"] == args[0]), None)
    if found and alive(args[1]):
        found["bound"] = int(args[1])
    else:
        print(f"gmod-room: no hold {args[0]}", file=sys.stderr)
        code = 1
elif verb == "release":
    found = next((h for h in holds if h["id"] == args[0]), None)
    if found:
        holds.remove(found)
    else:
        code = 1
elif verb == "show":
    print(json.dumps({"holds": holds}))
holds_file.write_text(json.dumps(holds))
sys.exit(code)
'''

# The session script, as session.sh runs: the game (a `sleep` named gmod) as its child, the phase
# written where `gw` reads it, and gone when the game exits. $FAKE_FAIL fails the start instead.
SESSION = r'''
OUT=$1
"$FAKE_BIN/gmod" "${FAKE_GAME_SECONDS:-60}" &
GAME=$!
until [ "$(cat /proc/$GAME/comm 2>/dev/null)" = gmod ]; do sleep 0.01; done
if [ -n "${FAKE_FAIL:-}" ]; then echo "failed: told to" > "$OUT/phase"; kill $GAME; exit 1; fi
echo running > "$OUT/phase"
wait $GAME
'''


def alive(pid):
    try:
        return Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()[0] != "Z"
    except OSError:
        return False


def parent(pid):
    return int(Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()[1])


class RoomCase(unittest.TestCase):
    def setUp(self):
        self.gw = runpy.run_path(str(HARNESS / "gw"))["take_room"].__globals__  # the live globals, not run_path's copy
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.room = self.tmp / "room"
        self.room.mkdir()
        self.bin = self.tmp / "bin"
        self.bin.mkdir()
        self.folder = self.tmp / "gw/sessions/s1"
        self.folder.mkdir(parents=True)
        env = patch.dict(os.environ, {"PATH": BARE_PATH, "ROOM_DIR": str(self.room)})
        env.start()
        self.addCleanup(env.stop)
        self.result = io.StringIO()
        self.gw.update(ROOM_POLL=0.05, OUT=self.tmp / "gw", JSON_MODE=True, LINES=True, RESULT=self.result)

    def install(self):
        """Puts the stand-in gmod-room on PATH."""
        tool = self.bin / "gmod-room"
        tool.write_text(STANDIN)
        tool.chmod(0o755)
        os.environ["PATH"] = f"{self.bin}:{BARE_PATH}"

    def calls(self, verb=None):
        lines = (self.room / "calls.jsonl").read_text().splitlines() if (self.room / "calls.jsonl").exists() else []
        return [c for c in map(json.loads, lines) if verb in (None, c[0])]

    def holds(self):
        """The holds gmod-room still keeps (as `show` would list them)."""
        return json.loads(subprocess.run([str(self.bin / "gmod-room"), "show"], capture_output=True, text=True,
                                         check=True).stdout)["holds"]

    def lines(self):
        """What `session run` printed on standard output, one JSON object a line."""
        return [json.loads(line) for line in self.result.getvalue().splitlines()]

    def take(self, by="agent", uncapped=False, wait=0):
        """take_room's hold, or its exit code, and what it said on standard error."""
        said = io.StringIO()
        with contextlib.redirect_stderr(said):
            try:
                return self.gw["take_room"](by, uncapped, wait, self.folder), said.getvalue()
            except SystemExit as stop:
                return stop.code, said.getvalue()


class TakeRoomTests(RoomCase):
    def test_room_takes_a_hold_for_the_sessions_client_on_the_igpu(self):
        self.install()
        hold, said = self.take()
        self.assertRegex(hold, r"^[0-9a-f]{8}$")
        self.assertEqual((said, self.lines()), ("", []))
        (check,) = self.calls("check")
        self.assertEqual(check[check.index("--by") + 1], "glutworks-harness")
        self.assertEqual(check[check.index("--gpu") + 1], "igpu")
        self.assertEqual(check[check.index("--what") + 1], f"an agent's session, {self.folder}")
        self.assertNotIn("--uncapped", check)
        self.assertEqual([h["id"] for h in self.holds()], [hold])

    def test_a_client_with_no_frame_cap_is_counted_uncapped(self):
        self.install()
        self.take(by="person", uncapped=True)
        (check,) = self.calls("check")
        self.assertIn("--uncapped", check)
        self.assertTrue(check[check.index("--what") + 1].startswith("a person's session, "))

    def test_no_room_is_a_phase_with_the_reasons_then_the_wait_until_there_is(self):
        self.install()
        (self.room / "refuse").write_text("3")
        hold, said = self.take(wait=30)
        self.assertRegex(hold, r"^[0-9a-f]{8}$")
        self.assertEqual(len(self.calls("check")), 4)
        self.assertIn("no room on this machine for the game client yet; waiting up to 30 s", said)
        self.assertIn("    2.2 GB  GlutWorks' harness, pid 1", said)
        self.assertEqual(said.count("The iGPU: 4 clients"), 1, "the same reasons are said once")
        self.assertIn("room for the game now, after", said)
        waiting, preparing = self.lines()
        self.assertEqual(waiting["phase"], "Waiting for room on this machine")
        self.assertEqual(waiting["room"]["why"][0], "The iGPU: 4 clients on it or starting there, and at most 4 draw there at once.")
        self.assertEqual(preparing, {"phase": "Preparing the sandbox"}, "back to what it was doing")

    def test_no_room_within_the_wait_fails_with_gmod_rooms_answer(self):
        self.install()
        (self.room / "refuse").write_text("always")
        began = time.monotonic()
        code, said = self.take(wait=0.4)
        self.assertEqual(code, 1)
        self.assertGreaterEqual(time.monotonic() - began, 0.4)
        self.assertLess(time.monotonic() - began, 5)
        self.assertGreater(len(self.calls("check")), 2)
        self.assertIn("error: no room on this machine for the game client in 0 s. gmod-room says:", said)
        self.assertIn("RAM: 9.0 GB available", said.split("error:")[1])
        waiting, error = self.lines()
        self.assertEqual(waiting["phase"], "Waiting for room on this machine")
        self.assertIn("no room on this machine", error["error"])
        self.assertEqual(error["room"]["why"][1], "RAM: 9.0 GB available; this start takes up to 2.0 GB. Garry's Mod holds:")
        self.assertEqual(self.holds(), [])

    def test_wait_zero_asks_once_and_says_how_to_wait(self):
        self.install()
        (self.room / "refuse").write_text("always")
        code, _ = self.take(by="person", wait=0)
        self.assertEqual(code, 1)
        self.assertEqual(len(self.calls("check")), 1)
        (error,) = self.lines()
        self.assertIn("--room-wait SECONDS", error["error"])
        self.assertFalse(error["room"]["ok"])

    def test_a_busy_lock_is_no_room_yet_and_a_broken_gmod_room_stops_the_start(self):
        self.install()
        (self.room / "exit").write_text("3")
        code, said = self.take(wait=0.2)
        self.assertEqual(code, 1)
        self.assertIn("gmod-room: told to fail", said)
        self.assertGreater(len(self.calls("check")), 1, "asked again")
        (self.room / "exit").write_text("2")
        code, said = self.take(wait=30)
        self.assertEqual(code, 1)
        self.assertIn("gmod-room check failed (exit 2): gmod-room: told to fail", said)

    def test_without_gmod_room_nothing_is_asked_or_said(self):
        self.assertIsNone(shutil.which("gmod-room"))
        hold, said = self.take(wait=30)
        self.assertIsNone(hold)
        self.assertEqual((said, self.lines()), ("", []))
        self.gw["bind_room"](None, os.getpid())
        self.gw["release_room"](None)
        self.assertEqual(self.calls(), [])

    def test_the_wait_is_none_for_a_person_and_half_an_hour_for_an_agent(self):
        with self.assertRaises(SystemExit), contextlib.redirect_stderr(io.StringIO()):
            self.gw["room_wait"](argparse.Namespace(room_wait=-1), "agent")
        self.assertEqual(self.gw["room_wait"](argparse.Namespace(room_wait=None), "agent"), 1800)
        self.assertEqual(self.gw["room_wait"](argparse.Namespace(room_wait=None), "person"), 0)
        self.assertEqual(self.gw["room_wait"](argparse.Namespace(room_wait=60), "person"), 60)


@unittest.skipUnless(shutil.which("setsid"), "needs setsid")
class SessionRoomTests(RoomCase):
    """`session run` around the stand-in sandbox: the hold taken, bound to the sandbox and then to
    the game, and given back however the session ends; nothing touched when there's no room; not
    asked for at all without gmod-room or without a game client."""

    def setUp(self):
        super().setUp()
        for sig in (signal.SIGTERM, signal.SIGINT):  # session run sets its own and leaves them ignored
            self.addCleanup(signal.signal, sig, signal.getsignal(sig))
        client = self.tmp / "client"
        (client / "garrysmod").mkdir(parents=True)
        self.gw.update(PLAY=self.tmp / "play", LIVE=str(self.folder), need_install=lambda: None,
                       find_client=lambda: client, rpc=lambda *a, **k: {"connected": True})
        (self.bin / "gmod").symlink_to(shutil.which("sleep"))
        (self.bin / "xdotool").write_text("#!/bin/sh\necho 1\n")  # a stand-in client's window is up at once
        (self.bin / "xdotool").chmod(0o755)
        script = self.tmp / "session.sh"
        script.write_text(SESSION)
        # bwrap's shape: the process started leads its own session and waits on a child that leads
        # another (bwrap --new-session), the session script, whose group the game is in.
        self.gw["sandbox"] = lambda *a, **k: ["setsid", "-w", "bash", str(script), str(self.folder)]
        os.environ.update(FAKE_BIN=str(self.bin), DISPLAY=str(self.tmp / "X0"), FAKE_GAME_SECONDS="60")
        self.at_ready = None
        emit = self.gw["emit"]

        def watch(document):
            emit(document)
            if document.get("ready") and self.at_ready:
                self.at_ready()
        self.gw["emit"] = watch

    def run_session(self, **options):
        """cmd_session_run's exit code, and what it said on standard error."""
        args = argparse.Namespace(by="agent", net="direct", claim=None, map="gm_construct", fps_max=None,
                                  timeout=20, client_cmd=None, room_wait=0)
        vars(args).update(options)
        said = io.StringIO()
        with contextlib.redirect_stderr(said):
            try:
                return self.gw["cmd_session_run"](args), said.getvalue()
            except SystemExit as stop:
                return stop.code, said.getvalue()

    def game(self):
        return next(int(p) for p in os.listdir("/proc") if p.isdigit()
                    and Path(f"/proc/{p}/comm").read_text().strip() == "gmod" and parent(int(p)) and
                    alive(p) and str(self.folder) in Path(f"/proc/{parent(int(p))}/cmdline").read_text())

    def stop_soon(self):
        threading.Timer(0.3, os.kill, (os.getpid(), signal.SIGTERM)).start()

    def test_the_hold_is_the_sandboxs_then_the_games_and_given_back_when_the_game_exits(self):
        self.install()
        os.environ["FAKE_GAME_SECONDS"] = "1"
        seen = {}

        def at_ready():
            seen["game"] = self.game()
            seen["sandbox"] = parent(parent(seen["game"]))
            seen["holds"] = self.holds()
            seen["binds"] = self.calls("bind")
        self.at_ready = at_ready
        code, said = self.run_session()
        self.assertEqual(code, 0, said)
        (hold,) = seen["holds"]
        self.assertIn(f"gmod-room hold {hold['id']}", said)
        sandbox, game = seen["binds"]
        self.assertEqual(sandbox, ["bind", hold["id"], str(seen["sandbox"])], "bwrap's at once")
        self.assertEqual(game, ["bind", hold["id"], str(seen["game"])], "then the game's own")
        self.assertEqual(hold["bound"], seen["game"])
        self.assertEqual(self.holds(), [])
        self.assertEqual(self.calls("release"), [["release", hold["id"]]])
        self.assertEqual([line.get("phase") for line in self.lines()], ["Preparing the sandbox", "Loading the map", None],
                         "no phase of its own when there's room")

    def test_a_stopped_session_gives_its_room_back(self):
        self.install()
        seen = {}

        def at_ready():
            seen["game"] = self.game()
            self.stop_soon()
        self.at_ready = at_ready
        code, said = self.run_session()
        self.assertEqual(code, 0, said)
        self.assertIn("stopping", said)
        self.assertFalse(alive(seen["game"]))
        self.assertEqual(self.holds(), [])
        self.assertEqual(len(self.calls("release")), 1)

    def test_a_failed_start_releases_its_hold(self):
        self.install()
        os.environ["FAKE_FAIL"] = "1"
        self.addCleanup(os.environ.pop, "FAKE_FAIL")
        code, said = self.run_session()
        self.assertEqual(code, 1, said)
        self.assertIn("told to (logs in", self.lines()[-1]["error"])
        (bind,) = self.calls("bind")
        self.assertEqual(self.calls("release"), [["release", bind[1]]], "the hold it took and bound")
        self.assertEqual(self.holds(), [])

    def test_no_room_leaves_the_sandbox_as_it_was(self):
        self.install()
        (self.room / "refuse").write_text("always")
        kept = self.tmp / "play/upper/kept"
        kept.parent.mkdir(parents=True)
        kept.touch()
        code, said = self.run_session()
        self.assertEqual(code, 1)
        self.assertTrue(kept.exists())
        self.assertEqual(self.calls("bind"), [], "nothing was started")
        preparing, error = self.lines()
        self.assertEqual(preparing, {"phase": "Preparing the sandbox"})
        self.assertEqual(error["room"]["why"][0], "The iGPU: 4 clients on it or starting there, and at most 4 draw there at once.")

    def test_waiting_for_room_then_running(self):
        self.install()
        (self.room / "refuse").write_text("2")
        os.environ["FAKE_GAME_SECONDS"] = "0.5"
        code, said = self.run_session(room_wait=30)
        self.assertEqual(code, 0, said)
        self.assertEqual([line.get("phase") for line in self.lines()],
                         ["Preparing the sandbox", "Waiting for room on this machine", "Preparing the sandbox",
                          "Loading the map", None])
        self.assertEqual(self.lines()[-1], {"ready": True})

    def test_a_persons_session_is_counted_uncapped(self):
        self.install()
        os.environ["FAKE_GAME_SECONDS"] = "0.5"
        code, said = self.run_session(by="person", room_wait=None)
        self.assertEqual(code, 0, said)
        (check,) = self.calls("check")
        self.assertIn("--uncapped", check)
        self.assertEqual(check[check.index("--what") + 1], f"a person's session, {self.folder}")
        os.environ["FAKE_GAME_SECONDS"] = "0.5"
        self.run_session(by="person", fps_max=30, room_wait=None)
        self.assertNotIn("--uncapped", self.calls("check")[1])

    def test_without_gmod_room_the_session_runs_as_before(self):
        os.environ["FAKE_GAME_SECONDS"] = "0.5"
        code, said = self.run_session()
        self.assertEqual(code, 0, said)
        self.assertNotIn("room", said + self.result.getvalue())
        self.assertEqual(self.calls(), [])

    def test_a_stand_in_client_command_takes_no_room(self):
        self.install()
        os.environ["FAKE_GAME_SECONDS"] = "0.5"
        code, said = self.run_session(client_cmd="sleep 3600")
        self.assertEqual(code, 0, said)
        self.assertEqual(self.calls(), [])


if __name__ == "__main__":
    unittest.main()
