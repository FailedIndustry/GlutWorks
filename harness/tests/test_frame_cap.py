"""The play session's frame cap: who gets which, and what overrides it; no game needed."""
import argparse
import os
from pathlib import Path
import runpy
import unittest
from unittest.mock import patch


class FrameCapTests(unittest.TestCase):
    def setUp(self):
        harness = Path(__file__).resolve().parents[1]
        self.frame_cap = runpy.run_path(str(harness / "gw"))["frame_cap"]

    def cap(self, by="agent", record=True, env=None, **options):
        args = argparse.Namespace(fps=30, fps_max=None)
        vars(args).update(options)
        environ = {k: v for k, v in os.environ.items() if k != "GMOD_FPS_MAX"}
        if env is not None:
            environ["GMOD_FPS_MAX"] = env
        with patch.dict(os.environ, environ, clear=True):
            return self.frame_cap(args, by, record)

    def test_agents_are_capped_at_30(self):
        self.assertEqual(self.cap(), 30)
        self.assertEqual(self.cap(record=False), 30)

    def test_a_persons_session_is_uncapped_whatever_the_environment(self):
        self.assertEqual(self.cap(by="person"), 0)
        self.assertEqual(self.cap(by="person", env="30"), 0)
        self.assertEqual(self.cap(by="person", fps_max=60), 60)

    def test_the_environment_sets_the_agents_default_and_the_flag_wins(self):
        self.assertEqual(self.cap(env="45"), 45)
        self.assertEqual(self.cap(env="0"), 0)
        self.assertEqual(self.cap(env="45", fps_max=90), 90)
        self.assertEqual(self.cap(env="45", fps_max=0), 0)

    def test_a_recording_keeps_its_rate(self):
        self.assertEqual(self.cap(fps=60), 60)
        self.assertEqual(self.cap(fps=60, fps_max=20), 60)
        self.assertEqual(self.cap(fps=60, record=False), 30)
        self.assertEqual(self.cap(fps=60, fps_max=0), 0)

    def test_bad_values_are_refused(self):
        for options in ({"env": "fast"}, {"env": "-5"}, {"fps_max": -1}):
            with self.subTest(**options), self.assertRaises(SystemExit):
                self.cap(**options)


if __name__ == "__main__":
    unittest.main()
