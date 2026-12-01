"""Marks, shots and the session the packet reads, against session folders as T3 Code writes them; no game needed."""
import argparse
import contextlib
import io
import json
import os
from pathlib import Path
import runpy
import tempfile
import time
import unittest
from unittest.mock import patch


class SessionTests(unittest.TestCase):
    def setUp(self):
        harness = Path(__file__).resolve().parents[1]
        self.gw = runpy.run_path(str(harness / "gw"))["cmd_mark"].__globals__
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.out = Path(scratch.name)
        self.result = io.StringIO()
        patcher = patch.dict(self.gw, OUT=self.out, LIVE="", RESULT=self.result, JSON_MODE=True)
        patcher.start()
        self.addCleanup(patcher.stop)

    def session(self, sid, started, ready=True, live=False, **info):
        folder = self.out / "sessions" / sid
        folder.mkdir(parents=True)
        (folder / "session.json").write_text(json.dumps({
            "id": sid, "by": "agent", "net": "isolated", "claim": None, "head": None, "startedAt": started,
            "readyAt": started if ready else None, "endedAt": None if live else started, "recorded": True,
            "recording": "recording.mkv", "recordingStartedAt": time.time() - 10, "error": None, **info}))
        if live:
            self.gw["LIVE"] = str(folder)
        return folder

    def mark(self, note="it happened", **options):
        args = argparse.Namespace(note=note, last=None, from_=None, to=None, shot=False, region=None, claim=None, by=None)
        vars(args).update(options)
        with contextlib.redirect_stderr(io.StringIO()) as err:
            try:
                code = self.gw["cmd_mark"](args)
            except SystemExit as stop:
                code = stop.code
        return code, err.getvalue()

    def test_a_mark_is_placed_by_the_recording_start_t3_code_noted(self):
        folder = self.session("a", "2026-12-01T10:00:00+00:00", live=True, claim="trade-in-world")
        self.assertEqual(self.mark(last=3)[0], 0)
        mark = json.loads((folder / "marks.jsonl").read_text())
        self.assertEqual((mark["id"], mark["session"], mark["claim"]), ("m1", "a", "trade-in-world"))
        self.assertAlmostEqual(mark["endMs"], 10_000, delta=1_000)
        self.assertEqual(mark["endMs"] - mark["startMs"], 3_000)

    def test_marks_are_refused_without_a_recording(self):
        self.session("a", "2026-12-01T10:00:00+00:00", live=True, recorded=False)
        code, err = self.mark()
        self.assertEqual(code, 1)
        self.assertIn("not recorded", err)
        self.gw["LIVE"] = ""
        self.session("b", "2026-12-01T11:00:00+00:00", live=True, recordingStartedAt=None)
        code, err = self.mark()
        self.assertEqual(code, 1)
        self.assertIn("not started", err)

    def test_without_a_live_session_the_commands_say_to_start_one_from_t3_code(self):
        code, err = self.mark()
        self.assertEqual(code, 1)
        self.assertIn("start the session from T3 Code", err)
        for run in (lambda: self.gw["cmd_play_shot"](argparse.Namespace(name="x")), lambda: self.gw["xdo"]("key", "Escape")):
            with self.subTest(), contextlib.redirect_stderr(io.StringIO()) as err, self.assertRaises(SystemExit):
                run()
            self.assertIn("start the session from T3 Code", err.getvalue())

    def test_input_never_goes_to_a_display_that_is_not_the_session_s(self):
        self.session("a", "2026-12-01T10:00:00+00:00", live=True)
        with patch.dict(os.environ, DISPLAY=":0"), contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            self.gw["xdo"]("key", "Escape")

    def test_the_game_loads_the_played_checkout_s_addon_so_its_own_tours_are_there(self):
        harness = Path(__file__).resolve().parents[1]
        played = self.out / "played"
        (played / "harness/addon/gw_harness/lua/gw_harness/tours").mkdir(parents=True)
        (played / "gamemodes").mkdir()
        argv = self.gw["sandbox"](played, self.out / "layer", self.out / "data")
        mounted = argv[argv.index("/gw/ds/garrysmod/addons/gw_harness") - 1]
        self.assertEqual(mounted, str(played / "harness/addon/gw_harness"))
        # A checkout with no addon of its own gets this harness's.
        bare = self.out / "bare"
        bare.mkdir()
        self.assertEqual(self.gw["harness_addon"](bare), harness / "addon/gw_harness")

    def test_the_packet_reads_the_newest_session_that_became_ready(self):
        self.assertIsNone(self.gw["played_session"]())
        self.session("old", "2026-12-01T09:00:00+00:00")
        newest = self.session("new", "2026-12-01T10:00:00+00:00")
        self.session("failed", "2026-12-01T11:00:00+00:00", ready=False)
        self.assertEqual(self.gw["played_session"](), newest)
        live = self.session("live", "2026-12-01T08:00:00+00:00", live=True)
        self.assertEqual(self.gw["played_session"](), live)


if __name__ == "__main__":
    unittest.main()
