"""UPSTREAM.md's checklist of what's left of Helix can't go stale quietly: on a copy of this checkout's engine,
each way it could is a lint error, and `names.py checklist` clears it. No game needed."""
import contextlib
import io
from pathlib import Path
import shutil
import sys
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "harness"))
import names


class ChecklistTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        shutil.copytree(REPO / "gears", self.root / "gears")
        shutil.copy(REPO / "UPSTREAM.md", self.root)
        self.assertEqual(self.names("check"), (0, []))

    def names(self, *args):
        """(exit status, lines printed) of a names.py command on the copy."""
        printed = io.StringIO()
        with contextlib.redirect_stdout(printed):
            status = names.main([*args, "--root", str(self.root)])
        return status, printed.getvalue().splitlines()

    def edit(self, path, old, new):
        text = (self.root / path).read_text()
        self.assertEqual(text.count(old), 1, f"{old!r} in {path}")
        (self.root / path).write_text(text.replace(old, new))

    def row(self, title):
        """[Helix's names, changed, ours, Helix's lines left, our lines] of a system."""
        line = next(l for l in (self.root / "UPSTREAM.md").read_text().splitlines() if f" | {title} | " in l)
        return [cell.strip() for cell in line.split("|")[3:-2]]

    def assertStale(self, *said):
        """The check fails, naming each of said, until the checklist is filled in."""
        status, lines = self.names("check")
        self.assertEqual(status, 1)
        for text in said:
            self.assertTrue(any(text in line for line in lines), f"{text!r} in {lines}")
        self.names("checklist")
        self.assertEqual(self.names("check"), (0, []))

    def test_a_name_changing_kind(self):
        before = self.row("Logs")
        self.edit("gears/gamemode/core/libs/sh_log.lua", "function gr.log.AddType(", "function gr.log.AddType(why, ")
        self.assertStale("out of date on Logs: Helix's names")
        after = self.row("Logs")
        self.assertEqual([int(after[0]) - int(before[0]), int(after[1]) - int(before[1]), after[2]], [-1, 1, before[2]])
        self.assertEqual(after[4], "1")

    def test_a_system_replaced(self):
        (self.root / "gears/gamemode/core/libs/sh_log.lua").write_text("gr.record = {}\n")
        (self.root / "gears/plugins/logging.lua").unlink()
        self.assertStale("out of date on Logs")
        self.assertIn("| ☑ | Logs | 0 | 0 | 1 | 0 of ", (self.root / "UPSTREAM.md").read_text())

    def test_the_rename_and_comments_are_not_changes(self):
        path = self.root / "gears/gamemode/core/libs/sh_log.lua"
        path.write_text("-- ours now\n\n" + path.read_text().replace("\t", "  "))
        self.assertEqual(self.names("check"), (0, []))

    def test_a_file_in_no_system(self):
        (self.root / "gears/plugins/new.lua").write_text("PLUGIN.name = 'New'\n")
        status, lines = self.names("check")
        self.assertEqual((status, [line.split(":")[0] for line in lines]), (1, ["gears/plugins/new.lua"]))
        self.edit("UPSTREAM.md", "`plugins/logging.lua`", "`plugins/logging.lua` `plugins/new.lua`")
        self.assertStale("out of date on Logs")

    def test_the_checklist_gone(self):
        (self.root / "UPSTREAM.md").write_text("# Vendored upstream code\n")
        self.assertEqual(self.names("check")[0], 1)


if __name__ == "__main__":
    unittest.main()
