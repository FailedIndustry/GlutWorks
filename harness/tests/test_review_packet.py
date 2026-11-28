"""Fast regression tests for PR packet authoring and delivery; no game or forge needed."""
import argparse
import contextlib
import io
import json
import os
from pathlib import Path
import runpy
import subprocess
import tempfile
import unittest
from unittest.mock import patch


class ReviewPacketTests(unittest.TestCase):
    def setUp(self):
        harness = Path(__file__).resolve().parents[1]
        self.gw = runpy.run_path(str(harness / "gw"))["cmd_finalize"].__globals__
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.repo = self.root / "repo"
        self.repo.mkdir()
        self.packet = self.root / "out/packet"
        (self.packet / "media").mkdir(parents=True)
        self.gw.update(REPO=self.repo, PACKET=self.packet)

        self.git("init", "-q")
        self.git("commit", "-qm", "base", "--allow-empty")
        (self.repo / "ixhl2rp").mkdir()
        (self.repo / "ixhl2rp/game.lua").touch()
        self.git("add", ".")
        self.git("commit", "-qm", "game")
        self.args = argparse.Namespace(pr=63, dry_run=False, retry_delivery=True, claims=self.root / "claims.json")

    def git(self, *args):
        return subprocess.check_output(["git", "-c", "user.name=Test", "-c", "user.email=test@example.org",
                                        "-C", str(self.repo), *args], text=True).strip()

    def test_game_claim_identifies_missing_tour_before_boot(self):
        claim = {"title": "Inspect", "statement": "Examine the item.", "paths": ["ixhl2rp/game.lua"]}
        def check():
            self.args.claims.write_text(json.dumps({"claims": [claim]}))
            claims = self.gw["load_claims"](self.args)["claims"]
            self.gw["check_pr_claims"](claims, "HEAD^")
        for fields, error in [({}, "no player-visible outcome"), ({"tour": "inspect"}, "inspect.lua")]:
            claim.update(fields)
            with contextlib.redirect_stderr(io.StringIO()) as output, self.assertRaises(SystemExit):
                check()
            self.assertIn(error, output.getvalue())
        claim["tour"] = False
        check()

    def test_failed_submit_keeps_manifest_and_retry_checks_revision(self):
        head = self.git("rev-parse", "HEAD")
        repo = "owner/repo"
        pr = {"repository": repo, "headRefOid": head, "headRefName": "feature"}
        packet = {"change": {"repository": repo, "branch": "feature", "pullRequest": 63},
                  "revision": {"head": head}, "status": {"verdict": "pass"}, "claims": []}
        manifest = self.packet / "packet.json"
        original = json.dumps(packet)
        manifest.write_text(original)

        # The external output folder must resolve to the PR's forge when T3 opens it.
        with self.gw["intake_folder"](repo) as folder:
            self.assertEqual(self.git("-C", str(folder), "remote", "get-url", "origin"), "https://github.com/owner/repo")
            self.assertEqual((folder / "packet.json").read_text(), original)

        with patch.dict(self.gw, pr_revision=lambda args: pr), patch.dict(os.environ, T3CODE_CLI_PATH="/bin/false"):
            with contextlib.redirect_stderr(io.StringIO()) as output, self.assertRaises(SystemExit):
                self.gw["cmd_finalize"](self.args)
            self.assertIn("--retry-delivery", output.getvalue())
            self.assertEqual(manifest.read_text(), original)
            pr["headRefOid"] = "0" * 40
            with contextlib.redirect_stderr(io.StringIO()) as output, self.assertRaises(SystemExit):
                self.gw["cmd_finalize"](self.args)
            self.assertIn("current head", output.getvalue())


if __name__ == "__main__":
    unittest.main()
