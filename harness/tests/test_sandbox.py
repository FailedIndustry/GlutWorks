"""The sandbox has no sound device, and a session stopped before `session run` found its process
group still leaves no game behind."""
import ctypes.util
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import tempfile
import time
import unittest

HARNESS = Path(__file__).resolve().parents[1]


class SandboxTests(unittest.TestCase):
    def setUp(self):
        self.gw = runpy.run_path(str(HARNESS / "gw"))["sandbox"].__globals__  # the live globals, not run_path's copy
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(self.gw["rmtree"], self.tmp)

    def argv(self, src=None, **options):
        return self.gw["sandbox"](src or self.gw["REPO"], self.tmp / "layer", self.tmp / "data", **options)

    def needs_install(self):
        if not shutil.which("bwrap"):
            self.skipTest("needs bwrap")
        if not (self.gw["DS"] / "bin/linux64/srcds").exists():
            self.skipTest("needs the dedicated server install (`harness/gw setup`)")

    def test_alsa_reads_a_configuration_with_no_device(self):
        argv = self.argv()
        path = argv[argv.index("ALSA_CONFIG_PATH") + 1]
        source = Path(argv[argv.index(path) - 1])
        self.assertEqual(argv[argv.index(path) - 2], "--ro-bind")
        self.assertEqual(source, HARNESS / "alsa.conf")
        lines = [line.strip() for line in source.read_text().splitlines()]
        self.assertEqual([line for line in lines if line and not line.startswith("#")], [])

    def test_the_configuration_is_this_harnesss_even_for_a_checkout_without_one(self):
        older = self.tmp / "older-checkout"  # a checkout from before alsa.conf, as T3 Code may name one to play
        (older / "harness").mkdir(parents=True)
        argv = self.argv(older)
        source = Path(argv[argv.index("/gw/alsa.conf") - 1])
        self.assertEqual(source, HARNESS / "alsa.conf")
        self.assertTrue(source.is_file())

    @unittest.skipUnless(ctypes.util.find_library("asound"), "needs libasound")
    def test_inside_the_sandbox_opening_the_default_device_fails_at_once(self):
        self.needs_install()
        probe = ("import ctypes, time; lib = ctypes.CDLL('libasound.so.2'); pcm = ctypes.c_void_p(); "
                 "t = time.monotonic(); rc = lib.snd_pcm_open(ctypes.byref(pcm), b'default', 0, 0); "
                 "print(rc, time.monotonic() - t)")
        done = subprocess.run(self.argv() + ["python3", "-I", "-c", probe], capture_output=True, text=True, timeout=20)
        rc, took = done.stdout.split()
        self.assertEqual(int(rc), -2, done.stderr)  # -ENOENT: "Unknown PCM default"
        self.assertLess(float(took), 0.5)

    def test_a_stop_before_the_group_is_known_leaves_no_game_behind(self):
        # The game client's sandbox keeps the host's pid namespace (Steam needs it), so stopping
        # bwrap ends session.sh but not what session.sh started. A SIGTERM before the start loop
        # found the group reaches end_session with none: it must find it itself.
        self.needs_install()
        client = self.gw["find_client"]()
        if not client:
            self.skipTest("needs the Garry's Mod client install")
        self.gw["PLAY"] = self.tmp / "play"
        folder, ipc, display = self.tmp / "session", self.tmp / "play/ipc", self.tmp / "display"
        for path in (folder, ipc):
            path.mkdir(parents=True)
        display.touch()  # never drawn on: the stand-in opens no window
        marker = f"gw-test-standin-{os.getpid()}"
        alive = lambda: subprocess.run(["pgrep", "-f", marker], capture_output=True, text=True).stdout.split()
        self.addCleanup(lambda: [os.kill(int(pid), 9) for pid in alive()])
        env = {key: value for key, value in os.environ.items() if key not in ("GW_SERVER", "GW_STEAM_PORT")}
        env["GW_CLIENT"] = f"trap '' TERM; exec -a {marker} sleep 60"  # ignores SIGTERM, as a game hung on its main thread does
        argv = self.argv(play={"out": folder, "client": client, "ipc": ipc, "display": str(display)})
        with open(folder / "session.log", "wb") as log:
            proc = subprocess.Popen(argv + ["/gw/session.sh"], env=env, stdin=subprocess.DEVNULL, stdout=log,
                                    stderr=subprocess.STDOUT, start_new_session=True)
        self.addCleanup(proc.wait)
        for _ in range(100):
            if alive():
                break
            time.sleep(0.05)
        self.assertTrue(alive(), "the stand-in started")
        self.gw["end_session"](proc, None, None, folder)
        time.sleep(0.1)
        self.assertEqual(alive(), [], "the stand-in is gone once the session has ended")


if __name__ == "__main__":
    unittest.main()
