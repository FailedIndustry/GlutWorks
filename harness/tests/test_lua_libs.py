"""The gamemode's pure Lua libraries, run in plain LuaJIT through a small GMod shim; no game needed.

Each harness/tests/lua/test_*.lua is one test case here. They are skipped when LuaJIT is not installed.
"""
from pathlib import Path
import shutil
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[2]
LUA = ROOT / "harness" / "tests" / "lua"


def _make(path):
    def test(self):
        luajit = shutil.which("luajit")
        if not luajit:
            self.skipTest("luajit is not installed")
        result = subprocess.run([luajit, str(LUA / "run.lua"), str(path.relative_to(ROOT))], cwd=ROOT,
                                capture_output=True, text=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
    return test


class LuaLibraryTests(unittest.TestCase):
    pass


for _path in sorted(LUA.glob("test_*.lua")):
    setattr(LuaLibraryTests, "test_" + _path.stem[5:], _make(_path))
