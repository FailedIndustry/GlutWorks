"""Fast regression tests for PR packet authoring and delivery; no game or forge needed."""
import argparse
import contextlib
import io
import json
import os
import re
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

    def test_packet_strings_name_no_ip_address(self):
        """The packet goes to a public ref and to T3: an address in what the playtester or the
        claims wrote becomes [IP], wherever it sits in a string; hashes and versions stay."""
        out = self.root / "out"
        session = out / "sessions/s1"  # the played session's folder, as T3 Code names it
        self.gw.update(OUT=out, LIVE=str(session))
        session.mkdir(parents=True)
        head = self.git("rev-parse", "HEAD")
        (session / "playtest.json").write_text(json.dumps({
            "head": head, "verdict": "blocked", "highlights": [],
            "blockers": ["inspect | the client joined 192.168.1.20:27015 and stalled"],
            "notes": ["status printed\n10.0.0.5 and 2001:db8::7, build 1.2.3"]}))
        self.args.claims.write_text(json.dumps({"summary": "Seen from 172.16.4.2.", "claims": [
            {"title": "Inspect", "statement": "Examine the item.", "paths": ["ixhl2rp/game.lua"], "tour": False}]}))
        args = argparse.Namespace(claims=self.args.claims, base="HEAD^", pr_repo="Owner/Repo", pr_branch="feature")

        packet = self.gw["build_packet"](args)
        written = (self.packet / "packet.json").read_text()
        self.assertEqual(json.loads(written), packet)
        for address in ("192.168.1.20", "10.0.0.5", "2001:db8::7", "172.16.4.2"):
            self.assertNotIn(address, written)
        self.assertEqual(packet["claims"][0]["observed"], "the client joined [IP]:27015 and stalled")
        self.assertEqual(packet["notes"][0]["text"], "status printed\n[IP] and [IP], build 1.2.3")
        self.assertEqual(packet["summary"], "Seen from [IP].")
        self.assertEqual(packet["revision"]["head"], head)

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


class SharedPacketTests(unittest.TestCase):
    """The packet's trip through git: publish pushes it to refs/packets/<head> on origin, and
    `packet pull` in another clone fetches it, checks it, and writes the same bytes. A bare
    repository stands in for GitHub, and answers the GraphQL lookups of packet commits by id."""

    def setUp(self):
        harness = Path(__file__).resolve().parents[1]
        self.gw = runpy.run_path(str(harness / "gw"))["cmd_finalize"].__globals__
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.remote = self.root / "remote.git"
        self.run_git(self.root, "init", "-q", "--bare", str(self.remote))
        self.author, self.reader = self.clone("author"), self.clone("reader")
        self.head = self.run_git(self.author, "rev-parse", "HEAD")
        self.pr = {"repository": "Owner/Repo", "headRefName": "feature", "headRefOid": self.head}
        self.looked_up, self.unknown_to_github = [], set()
        patcher = patch.dict(self.gw, gh_graphql=self.graphql, pull_request=lambda number: self.pr,
                             t3_cli=lambda: None, RESULT=io.StringIO(), JSON_MODE=True)
        patcher.start()
        self.addCleanup(patcher.stop)

    def run_git(self, where, *args, env=None):
        return subprocess.check_output(["git", "-c", "user.name=Test", "-c", "user.email=test@example.org",
                                        "-C", str(where), *args], text=True, env=env).strip()

    def clone(self, name):
        repo = self.root / name
        self.run_git(self.root, "init", "-q", str(repo))
        for key, value in (("user.name", "Test"), ("user.email", "test@example.org")):
            self.run_git(repo, "config", key, value)
        self.run_git(repo, "remote", "add", "origin", str(self.remote))
        self.run_git(repo, "commit", "-qm", "base", "--allow-empty", env={**os.environ, "GIT_AUTHOR_DATE": "2026-11-01T00:00:00Z",
                                                                        "GIT_COMMITTER_DATE": "2026-11-01T00:00:00Z"})
        return repo

    def use(self, repo):
        """Point the harness at one clone, its output in <clone>/.gw as by default."""
        self.gw.update(REPO=repo, OUT=repo / ".gw", PACKET=repo / ".gw/packet")

    def graphql(self, query, **variables):
        """GitHub's GraphQL, as the bare repository would answer each `cN: object(oid: ...)` lookup."""
        self.assertEqual(variables, {"owner": "Owner", "name": "Repo"})
        answer = {}
        for alias, oid in re.findall(r'(c\d+): object\(oid: "([0-9a-f]{40})"\)', query):
            self.looked_up.append(oid)
            done = subprocess.run(["git", "-C", str(self.remote), "log", "-1", "--format=%cI%x00%B", oid],
                                  capture_output=True, text=True)
            date, _, message = done.stdout.partition("\0")
            answer[alias] = None if done.returncode or oid in self.unknown_to_github else {"committedDate": date, "message": message}
        return {"repository": answer}

    def write_packet(self, head=None, recorded="2026-11-28T19:59:12Z", branch="feature", clone=None):
        """A clone's .gw/packet (the author's unless named): two media files, evidence on a claim and on a note."""
        clone = clone or self.author
        self.use(clone)
        packet_dir = clone / ".gw/packet"
        rmtree = self.gw["rmtree"]
        rmtree(packet_dir)
        (packet_dir / "media").mkdir(parents=True)
        media = []
        for ext, content in ((".jpg", b"\xff\xd8 a screenshot " + recorded.encode()), (".mp4", os.urandom(4096))):
            digest = self.gw["sha256_of"](self.write(self.root / f"tmp{ext}", content))
            (packet_dir / "media" / (digest + ext)).write_bytes(content)
            media.append({"id": "sha256:" + digest, "file": f"media/{digest}{ext}", "bytes": len(content),
                          "type": "image/jpeg" if ext == ".jpg" else "video/mp4"})
        packet = {"schema": 1, "change": {"repository": "Owner/Repo", "branch": branch, "base": "main", "pullRequest": 63},
                  "revision": {"base": self.head, "head": head or self.head, "recordedAt": recorded},
                  "status": {"verdict": "pass"},
                  "claims": [{"id": "trade", "title": "Trade", "statement": "Trade in the world.", "result": "seen",
                              "playable": True, "paths": ["ixhl2rp/"],
                              "evidence": [{"id": "trade-shot", "kind": "image", "media": media[0]["id"]}]}],
                  "blockers": [], "notes": [{"text": "A note", "evidence": [{"id": "n", "kind": "clip", "media": media[1]["id"]}]}],
                  "media": media}
        (packet_dir / "packet.json").write_text(json.dumps(packet, indent=1))
        return packet

    @staticmethod
    @contextlib.contextmanager
    def quiet():
        """Keeps the harness's progress lines out of the test's output."""
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            yield

    @staticmethod
    def write(path, content):
        path.write_bytes(content)
        return path

    def files(self, packet_dir):
        return {str(path.relative_to(packet_dir)): path.read_bytes() for path in sorted(packet_dir.rglob("*")) if path.is_file()}

    def pull(self):
        self.use(self.reader)
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()) as err:
            try:
                code = self.gw["cmd_packet_pull"](argparse.Namespace(pr=63))
            except SystemExit as stop:
                code = stop.code
        return code, err.getvalue()

    def test_round_trip_brings_the_same_bytes_and_checks_them(self):
        packet = self.write_packet()
        sent = self.files(self.author / ".gw/packet")
        with self.quiet():
            self.assertIsNone(self.gw["share_packet"](packet))
        ref = "refs/packets/" + self.head
        commit = self.run_git(self.remote, "rev-parse", ref)
        self.assertEqual(self.run_git(self.author, "rev-parse", ref), commit, "publish keeps the ref locally too")
        self.assertEqual(self.run_git(self.remote, "rev-list", "--parents", "-n1", commit), commit, "parentless")
        self.assertEqual(sorted(self.run_git(self.remote, "ls-tree", "-r", "--name-only", commit).splitlines()), sorted(sent))
        self.assertIn("Packet-Branch: feature", self.run_git(self.remote, "log", "-1", "--format=%B", commit))
        self.use(self.author)
        with self.quiet():
            self.assertIsNone(self.gw["share_packet"](packet))
        self.assertEqual(self.run_git(self.remote, "rev-parse", ref), commit, "the same packet is the same commit")

        code, err = self.pull()
        self.assertEqual(code, 0, err)
        self.assertEqual(self.files(self.reader / ".gw/packet"), sent)
        self.assertEqual(self.run_git(self.reader, "rev-parse", ref), commit, "pull keeps the ref locally")
        answer = json.loads(self.gw["RESULT"].getvalue())
        self.assertEqual((answer["head"], answer["seen"], answer["playable"], answer["media"], answer["submitted"]),
                         (self.head, 1, 1, 2, False))
        self.assertIn("no t3", err)

        # With a T3 CLI, pull hands the checked packet to it and reads its receipt.
        t3 = self.write(self.root / "t3", ("#!/bin/sh\necho \"$@\" > %s\necho '%s'\n" % (
            self.root / "t3-args", json.dumps({"change": {"host": "github.com", "pullRequest": 63, "head": self.head,
                                                          "branch": "feature", "repository": "owner/repo",
                                                          "claims": {"seen": 1}}}))).encode())
        t3.chmod(0o755)
        with patch.dict(self.gw, t3_cli=lambda: str(t3)):
            code, err = self.pull()
        self.assertEqual(code, 0, err)
        self.assertIn("packet submit --json", (self.root / "t3-args").read_text())
        self.assertIn("stored at", err)

    def test_pull_refuses_a_packet_that_fails_its_check(self):
        packet = self.write_packet()
        with self.quiet():
            self.gw["share_packet"](packet)
        self.assertEqual(self.pull()[0], 0)
        good = self.files(self.reader / ".gw/packet")
        ref = "refs/packets/" + self.head

        def push_tree(entries):
            tree = subprocess.run(["git", "-C", str(self.author), "mktree"], input=entries, text=True,
                                  capture_output=True, check=True).stdout.strip()
            commit = self.run_git(self.author, "commit-tree", tree, "-m", "tampered")
            self.run_git(self.author, "push", "-q", "origin", f"+{commit}:{ref}")

        listing = self.run_git(self.author, "ls-tree", ref)
        media_tree = self.run_git(self.author, "rev-parse", f"{ref}:media")
        blobs = self.run_git(self.author, "ls-tree", media_tree).splitlines()
        other = subprocess.run(["git", "-C", str(self.author), "hash-object", "-w", "--stdin"], input="not the video",
                               text=True, capture_output=True, check=True).stdout.strip()
        mode, kind, _, name = blobs[1].split(None, 3)
        bad_media = subprocess.run(["git", "-C", str(self.author), "mktree"], input=f"{blobs[0]}\n{mode} {kind} {other}\t{name}\n",
                                   text=True, capture_output=True, check=True).stdout.strip()
        packet_line = next(line for line in listing.splitlines() if line.endswith("\tpacket.json"))
        cases = {
            "a file whose bytes differ": f"{packet_line}\n040000 tree {bad_media}\tmedia\n",
            "a file packet.json does not list": f"{packet_line}\n040000 tree {media_tree}\tmedia\n100644 blob {other}\tREADME\n",
        }
        for case, entries in cases.items():
            with self.subTest(case):
                push_tree(entries)
                code, err = self.pull()
                self.assertEqual(code, 1, err)
                self.assertIn("so it was not used" if "differ" in case else "holds what a packet cannot", err)
                self.assertEqual(self.files(self.reader / ".gw/packet"), good, "the packet already there stays")
                self.assertNotIn(ref, self.run_git(self.reader, "for-each-ref", "refs/packets/"))

        # A packet for another pull request at the same head is not this one's.
        with self.quiet():
            self.gw["share_packet"](self.write_packet())
        self.pr = {**self.pr, "headRefName": "other"}
        code, err = self.pull()
        self.assertEqual(code, 1)
        self.assertIn("not Owner/Repo#63 on other", err)

    def test_publish_keeps_each_change_s_newest_packets(self):
        heads = [f"{index:040x}" for index in range(1, 8)]

        def refs(where):
            return {line.rsplit("/", 1)[1] for line in self.run_git(where, "for-each-ref", "--format=%(refname)",
                                                                    "refs/packets/").splitlines()}

        def publish(index, clone=None):
            return self.gw["share_packet"](self.write_packet(head=heads[index], recorded=f"2026-11-28T1{index}:00:00Z", clone=clone))

        # The author publishes three packets of one change and one of another; a second machine
        # publishes two more of the first change; then the author publishes one more.
        with patch.dict(self.gw, PACKET_KEEP=3), self.quiet():
            self.gw["share_packet"](self.write_packet(head="f" * 40, branch="elsewhere"))
            for index in range(3):
                self.assertIsNone(publish(index))
            for index in (3, 4):
                self.assertIsNone(publish(index, clone=self.reader))
            self.looked_up.clear()
            self.assertIsNone(publish(5))
        self.assertEqual(refs(self.remote), set(heads[3:6]) | {"f" * 40}, "the newest three, and the other change's")
        self.assertEqual(refs(self.author), {heads[5], "f" * 40}, "pruned here too; the other machine's were never here")
        from_github = {self.run_git(self.remote, "rev-parse", "refs/packets/" + heads[index]) for index in (3, 4)}
        self.assertEqual(set(self.looked_up), from_github, "only commits this clone lacks are looked up on GitHub")

        # A packet whose commit GitHub cannot find is kept, and publish says so.
        self.unknown_to_github = {self.run_git(self.remote, "rev-parse", "refs/packets/" + heads[3])}
        with patch.dict(self.gw, PACKET_KEEP=3), contextlib.redirect_stdout(io.StringIO()), \
                contextlib.redirect_stderr(io.StringIO()) as err:
            self.assertIsNone(publish(6))
        self.assertIn("1 packet ref(s) on origin point at a commit neither", err.getvalue())
        self.assertEqual(refs(self.remote), set(heads[3:7]) | {"f" * 40})

if __name__ == "__main__":
    unittest.main()
