"""The sandbox has no sound device."""
import ctypes.util
from pathlib import Path
import runpy
import shutil
import subprocess
import tempfile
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


if __name__ == "__main__":
    unittest.main()
