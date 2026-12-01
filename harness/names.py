#!/usr/bin/env python3
"""Every name is `gr`, and this says which of them we've changed from upstream.

A name is a library, function or field under the engine's table (`gr.char.New`), or a string-like
name: `gr_` and more, `gr` and a capital or digit, or `GR_` and more (a net message, panel, font,
hook or timer identifier, convar, console command, entity class, table, entity field). Upstream
(UPSTREAM.md's pins: Helix, the HL2RP schema, and each third-party plugin as it was imported)
spells them `ix`; here every one is `gr`, Helix's untouched ones included, so a name never moves
when we change its code. Which code is ours is this tool's to say, name by name: a name is ours
when no upstream has it, changed when one has it and its definition here differs (ignoring
whitespace, comments and the rename itself), and untouched otherwise.

    harness/names.py changed [--ours] [--json]   the upstream names we've changed, and where
    harness/names.py inventory [--json]          every name: ours, changed or untouched
    harness/names.py checklist [SYSTEM]          bring UPSTREAM.md's checklist of what's left of Helix
                                                 up to date; with a system, list what's left there
    harness/names.py explain NAME... [--diff]    why a name is ours, changed or untouched
    harness/names.py rename [--dry-run]          move every `ix` name to `gr` (idempotent)
    harness/names.py check [--json]              what rename would change, as lint findings
    harness/names.py baseline                    rebuild harness/names-upstream.json from the pins
    harness/names.py rewrite BRANCH... --onto C [--to PREFIX | --in-place]
                                                 rewrite branches' commits through `rename`;
                                                 --in-place moves only local branches no checkout
                                                 has out that match the branches they push to

`rename` also moves what was named for Helix's HL2RP schema to the server's own name: the schema's
folder `ixhl2rp/` is `glutworks/`, the crafting plugin `ixcraft` is `crafting`, and the datapad's
materials are under `materials/glutworks/`. A word, a path or a file under the old name moves.

`harness/gw lint` runs `check`: any `ix` name or old folder name in the code is an error, in the
docs a warning, and a figure in the checklist that the code no longer bears out is an error.
The prefix alone isn't a name (the word `ix`, or `ix_` with nothing after it): the carry that moves
saves to the new names uses it to find what was saved under the old ones.
"""

import argparse
import base64
import difflib
import fnmatch
import functools
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
from collections import Counter, defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
MANIFEST = HERE / "names-upstream.json"

# The schema's folder, and what it was before it took the server's name (the user, 2026-11-30): the
# gamemode's ID, the folder Helix's HL2RP schema came in.
SCHEMA, FORMER_SCHEMA = "glutworks", "ixhl2rp"
# Words that moved with it: the folder, and crafting's plugin ID (a plugin's ID is its folder).
FOLDER_WORDS = {FORMER_SCHEMA: SCHEMA, "ixcraft": "crafting"}
# In text, those words, and the datapad's materials (materials/ix/datapad/, Material("ix/datapad/x")).
FOLDER_TEXT = re.compile(r"\b(?:" + "|".join(FOLDER_WORDS) + r")\b|\bix(?=/datapad\b)")
# Paths that moved, applied in order to a path in the old layout, after any entity file's move.
FOLDER_MOVES = (
    (f"{FORMER_SCHEMA}/{FORMER_SCHEMA}.txt", f"{FORMER_SCHEMA}/{SCHEMA}.txt"),
    (f"{FORMER_SCHEMA}/plugins/ixcraft", f"{FORMER_SCHEMA}/plugins/crafting"),
    (f"{FORMER_SCHEMA}/content/materials/ix/datapad", f"{FORMER_SCHEMA}/content/materials/{SCHEMA}/datapad"),
    (FORMER_SCHEMA, SCHEMA),
)
# Helix's manual tells people to install upstream's schema, which keeps its folder.
FOLDERS_KEEP = ("gears/docs/",)
# The schema says what its saves were keyed by before (Schema.formerFolder, Schema.formerPlugins), for the carry
# that moves them: a line assigning one keeps the old names.
FORMER_LINE = re.compile(r"^[ \t]*(?:Schema|SCHEMA)\.former\w*[ \t]*=.*$", re.M)

# Where our code lives, relative to a checkout (the schema's old folder for a tree from before it
# moved). Documentation Lua (stubs for ldoc) is not code.
CODE_ROOTS = ("gears", SCHEMA, FORMER_SCHEMA, "harness/addon")
NOT_CODE = ("gears/docs/",)
# Text outside the Lua that names things and is renamed with it. luacheck's settings are Lua; the
# gamemode's file names its folder.
TEXT_FILES = ("AGENTS.md", "UPSTREAM.md", "README.md", "t3.json", "gears/.luacheckrc",
              f"{SCHEMA}/{SCHEMA}.txt", f"{FORMER_SCHEMA}/{FORMER_SCHEMA}.txt")
LUA_TEXT = (".lua", ".luacheckrc")
TEXT_ROOTS = ("docs", "harness", "gears/docs", ".claude/skills")
TEXT_SUFFIXES = {".md", ".json", ".py", ".sh", ".txt", ".lua", ".yml", ".toml", ""}
SKIP_TEXT = {"harness/names-upstream.json", "harness/names.py", "harness/gw"}

KEYWORDS = {
    "and", "break", "do", "else", "elseif", "end", "false", "for", "function", "goto", "if", "in",
    "local", "nil", "not", "or", "repeat", "return", "then", "true", "until", "while",
}
BINOPS = {"+", "-", "*", "/", "%", "^", "..", "==", "~=", "!=", "<", "<=", ">", ">=", "and", "or",
          "&&", "||"}
UNOPS = {"-", "not", "!", "#"}
OP_SYNONYMS = {"!=": "~=", "&&": "and", "||": "or", "!": "not"}

# A string-like name, in either spelling: ix_ then more, ix then a capital or digit, or IX_ then
# more. The prefix alone (`ix`, `ix_`) is not a name.
STRING_NAME = re.compile(r"\b(?:(?:ix|gr)(?:_[A-Za-z0-9_]+|[A-Z0-9][A-Za-z0-9_]*)|(?:IX|GR)_[A-Za-z0-9_]+)")
# Either, in free text; a chain's members are part of it, not names of their own. A chain after a
# slash is a file (materials/ix.png), not a name.
TEXT_NAME = re.compile(r"(?<![\w./])(?:ix|gr)(?P<chain>(?:\.[A-Za-z_][A-Za-z0-9_]*)+)|" + STRING_NAME.pattern)
# Where rename puts gr: the ix (or IX) that starts a name in text.
IX_START = re.compile(r"(?<![\w./])ix(?=\.[A-Za-z_])|\bix(?=_[A-Za-z0-9_]|[A-Z0-9])|\bIX(?=_[A-Za-z0-9_])")
# A string before `..` that starts a name or a console command line: "ix_station_" .. id,
# "ix" .. panel, "ix " .. arguments.
CONCAT_START = re.compile(r"ix(?=$|[_ A-Z0-9])")
CONCAT_END = re.compile(r"(?<=[^\w./])ix_$")
# A string before `..` that is a name's start ("ix_station_" .. id, "ixAct" .. id): not a name.
PREFIX_LITERAL = re.compile(r"(ix|gr)(_[A-Za-z0-9_]*|[A-Z0-9][A-Za-z0-9_]*)")
# A name lowercased, as net.Receivers and properties.List keep their keys: ixvendoropen.
LOWER_NAME = re.compile(r"(ix|gr)([a-z][a-z0-9_]*)")
# Calls that define a string-like name, and which argument names it.
DEFINERS = {
    ("net", "Receive"): 0, ("vgui", "Register"): 0, ("derma", "DefineControl"): 0,
    ("surface", "CreateFont"): 0, ("hook", "Add"): 1, ("timer", "Create"): 0,
    ("concommand", "Add"): 0, ("CreateConVar",): 0, ("CreateClientConVar",): 0,
    ("scripted_ents", "Register"): 1, ("weapons", "Register"): 1, ("CreateMaterial",): 0,
    ("GetRenderTarget",): 0, ("GetRenderTargetEx",): 0,
}
PANEL_DEFINERS = {("vgui", "Register"): 1, ("derma", "DefineControl"): 2}


# --------------------------------------------------------------------------------------------
# Prefix forms

def to_ix(name):
    """The ix form of a name in either form: gr.a -> ix.a, gr_a -> ix_a, grA -> ixA, GR_A -> IX_A."""
    if name == "gr":
        return "ix"
    if name.startswith("GR_"):
        return "IX" + name[2:]
    if name.startswith("gr") and len(name) > 2 and (name[2] in "._" or name[2].isupper() or name[2].isdigit()):
        return "ix" + name[2:]
    return name


def to_gr(name):
    """The gr form of a name in either form."""
    name = to_ix(name)
    if name.startswith("IX_"):
        return "GR" + name[2:]
    return "gr" + name[2:] if name.startswith("ix") else name


ENGINE_WORDS = (("gears", "helix"), ("Gears", "Helix"), ("GEARS", "HELIX"))

# Lowercased names (ixvendoropen) the tree has, by what follows the prefix; set by `read_tree`'s
# callers through `lowered_names`, so the rename and the comparison with upstream agree.
LOWERED = set()


def lowered_names(code):
    """What follows the prefix in each name the Lua spells with a capital or digit, lowercased:
    a lowercase word (ixvendoropen) is that name only where Garry's Mod lowercases keys."""
    found = set()
    for src in code.values():
        for m in re.finditer(r"\b(?:ix|gr)([A-Z0-9][A-Za-z0-9_]*)", src):
            found.add(m.group(1).lower())
    return found


def neutral_name(text):
    """One identifier with the rename undone: the library root `gr` is `ix`."""
    return "ix" if text == "gr" else neutral(text)


def neutral_lowered(text):
    """A lowercased name with the rename undone (grvendoropen -> ixvendoropen)."""
    m = LOWER_NAME.fullmatch(text)
    return "ix" + m.group(2) if m and m.group(1) == "gr" and m.group(2) in LOWERED else text


def neutral_string(body):
    """A string's content with the rename undone: as text, and "gr" alone or before a command's
    arguments ("gr " .. arguments) back to "ix"."""
    if body == "gr" or body.startswith("gr "):
        return "ix" + body[2:]
    return neutral_lowered(neutral(body))


@functools.lru_cache(maxsize=None)
def neutral(text):
    """Text with the renames undone, for comparing with upstream: gr back to ix, Gears to Helix."""
    text = re.sub(r"\bgr(?=[._A-Z0-9])", "ix", text)
    text = re.sub(r"\bGR(?=_[A-Za-z0-9_])", "IX", text)
    for ours, theirs in ENGINE_WORDS:
        text = text.replace(ours, theirs)
    return text


# --------------------------------------------------------------------------------------------
# Lexer for Garry's Mod Lua (Lua 5.1 plus //, /* */, !=, &&, ||, !, continue)

class Tok:
    __slots__ = ("kind", "s", "e", "text")

    def __init__(self, kind, s, e, text):
        self.kind, self.s, self.e, self.text = kind, s, e, text

    def __repr__(self):
        return f"Tok({self.kind},{self.text!r}@{self.s})"


_NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
_NUMBER = re.compile(r"0[xX][0-9a-fA-F]*(?:\.[0-9a-fA-F]*)?(?:[pP][+-]?\d+)?|(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?")
_SPACE = re.compile(r"\s+")
_OPS3 = ("...",)
_OPS2 = ("..", "==", "~=", "!=", "<=", ">=", "&&", "||", "::", "<<", ">>")
_LONG_OPEN = re.compile(r"\[(=*)\[")


@functools.lru_cache(maxsize=None)
def lex(src):
    """Tokens of src, whitespace dropped, comments kept (kind "comment"). Never raises: an
    unterminated string or comment runs to the end of the file."""
    toks, i, n = [], 0, len(src)
    append = toks.append
    while i < n:
        c = src[i]
        if c in " \t\r\n\f\v":
            i = _SPACE.match(src, i).end()
            continue
        if c == "-" and src.startswith("--", i):
            m = _LONG_OPEN.match(src, i + 2)
            if m:
                close = "]" + m.group(1) + "]"
                j = src.find(close, m.end())
                j = n if j < 0 else j + len(close)
            else:
                j = src.find("\n", i)
                j = n if j < 0 else j
            append(Tok("comment", i, j, src[i:j]))
            i = j
            continue
        if c == "/" and src.startswith("//", i):
            j = src.find("\n", i)
            j = n if j < 0 else j
            append(Tok("comment", i, j, src[i:j]))
            i = j
            continue
        if c == "/" and src.startswith("/*", i):
            j = src.find("*/", i + 2)
            j = n if j < 0 else j + 2
            append(Tok("comment", i, j, src[i:j]))
            i = j
            continue
        if c == '"' or c == "'":
            j = i + 1
            while j < n:
                d = src[j]
                if d == "\\":
                    j += 2
                    continue
                if d == c or d == "\n":
                    break
                j += 1
            j = min(j + 1, n)
            append(Tok("str", i, j, src[i:j]))
            i = j
            continue
        if c == "[":
            m = _LONG_OPEN.match(src, i)
            if m:
                close = "]" + m.group(1) + "]"
                j = src.find(close, m.end())
                j = n if j < 0 else j + len(close)
                append(Tok("str", i, j, src[i:j]))
                i = j
                continue
        if c.isalpha() or c == "_":
            m = _NAME.match(src, i)
            word = m.group()
            append(Tok("kw" if word in KEYWORDS else "name", i, m.end(), word))
            i = m.end()
            continue
        if c.isdigit() or (c == "." and i + 1 < n and src[i + 1].isdigit()):
            m = _NUMBER.match(src, i)
            j = m.end()
            # suffixes and stray letters stick to the number, as Lua reads them
            while j < n and (src[j].isalnum() or src[j] == "_"):
                j += 1
            append(Tok("num", i, j, src[i:j]))
            i = j
            continue
        if src.startswith("...", i):
            append(Tok("op", i, i + 3, "..."))
            i += 3
            continue
        two = src[i:i + 2]
        if two in _OPS2:
            append(Tok("op", i, i + 2, two))
            i += 2
            continue
        append(Tok("op", i, i + 1, c))
        i += 1
    return toks


def string_body(tok):
    """(offset, content) of a string token's content within the token text."""
    t = tok.text
    if t.startswith("["):
        m = _LONG_OPEN.match(t)
        k = m.end()
        return k, t[k:len(t) - (len(m.group(1)) + 2) if t.endswith("]" + m.group(1) + "]") else len(t)]
    end = len(t) - 1 if len(t) > 1 and t[-1] == t[0] else len(t)
    return 1, t[1:end]


# --------------------------------------------------------------------------------------------
# Structure: blocks, expressions, statements

class Code:
    """One Lua file: its tokens (comments apart), function nesting and the names it defines."""

    def __init__(self, path, src):
        self.path, self.src = path, src
        self.all = lex(src)
        self.toks = [t for t in self.all if t.kind != "comment"]
        self.comments = [t for t in self.all if t.kind == "comment"]
        self._depth()

    # Every token's function depth, and each block opener's matching closer.
    def _depth(self):
        toks = self.toks
        self.fdepth = [0] * len(toks)
        self.match = {}
        stack, fd = [], 0
        for i, t in enumerate(toks):
            self.fdepth[i] = fd
            if t.kind != "kw":
                continue
            w = t.text
            if w in ("function", "do", "if", "repeat"):
                stack.append((w, i))
                if w == "function":
                    fd += 1
            elif w in ("end", "until"):
                if stack:
                    w0, j = stack.pop()
                    self.match[j] = i
                    if w0 == "function":
                        fd -= 1
                        self.fdepth[i] = fd

    def tok(self, i):
        return self.toks[i] if 0 <= i < len(self.toks) else None

    def is_op(self, i, text):
        t = self.tok(i)
        return t is not None and t.kind == "op" and t.text == text

    def is_kw(self, i, text):
        t = self.tok(i)
        return t is not None and t.kind == "kw" and t.text == text

    def close_bracket(self, i):
        """Index of the bracket closing the one at i."""
        pairs = {"(": ")", "[": "]", "{": "}"}
        open_, close = self.toks[i].text, pairs[self.toks[i].text]
        depth = 0
        for j in range(i, len(self.toks)):
            t = self.toks[j]
            if t.kind == "op":
                if t.text == open_:
                    depth += 1
                elif t.text == close:
                    depth -= 1
                    if depth == 0:
                        return j
            elif t.kind == "kw" and t.text == "function" and j in self.match:
                pass
        return len(self.toks) - 1

    def skip_suffixed(self, i):
        """Index after a suffixed expression (Name or (exp), then .x [e] :m(args) (args) {..} "s")."""
        t = self.tok(i)
        if t is None:
            return i
        if t.kind == "name":
            i += 1
        elif self.is_op(i, "("):
            i = self.close_bracket(i) + 1
        else:
            return i
        while True:
            t = self.tok(i)
            if t is None:
                return i
            if t.kind == "op" and t.text == "." and self.tok(i + 1) and self.tok(i + 1).kind == "name":
                i += 2
            elif t.kind == "op" and t.text == "[" and not (self.tok(i + 1) and self.tok(i + 1).kind == "op" and self.tok(i + 1).text in ("[", "=")):
                i = self.close_bracket(i) + 1
            elif t.kind == "op" and t.text == ":":
                i += 2
                i = self.skip_args(i)
            elif t.kind == "op" and t.text in ("(", "{") or t.kind == "str":
                i = self.skip_args(i)
            else:
                return i

    def skip_args(self, i):
        t = self.tok(i)
        if t is None:
            return i
        if t.kind == "str":
            return i + 1
        if t.kind == "op" and t.text in ("(", "{"):
            return self.close_bracket(i) + 1
        return i

    def skip_simple(self, i):
        t = self.tok(i)
        if t is None:
            return i
        if t.kind in ("num", "str") or (t.kind == "kw" and t.text in ("nil", "true", "false")) \
                or (t.kind == "op" and t.text == "..."):
            return i + 1
        if t.kind == "kw" and t.text == "function":
            return self.match.get(i, len(self.toks) - 1) + 1
        if t.kind == "op" and t.text == "{":
            return self.close_bracket(i) + 1
        return self.skip_suffixed(i)

    def skip_expr(self, i):
        """Index after the expression starting at i."""
        while True:
            t = self.tok(i)
            while t is not None and (t.kind in ("op", "kw")) and t.text in UNOPS:
                i += 1
                t = self.tok(i)
            j = self.skip_simple(i)
            if j == i:
                return i
            i = j
            t = self.tok(i)
            if t is not None and t.kind in ("op", "kw") and t.text in BINOPS:
                i += 1
                continue
            return i

    def chain_at(self, i):
        """(names, end) for a dotted chain of names starting at i: ix . a . b -> ([ix,a,b], index after)."""
        names = [self.toks[i].text]
        j = i + 1
        while self.is_op(j, ".") and self.tok(j + 1) is not None and self.tok(j + 1).kind == "name":
            names.append(self.toks[j + 1].text)
            j += 2
        return names, j

    def starts_chain(self, i):
        """Is the name at i the root of a chain (not after . or :)?"""
        t = self.tok(i - 1)
        return not (t is not None and t.kind == "op" and t.text in (".", ":"))

    def text(self, a, b):
        """Source from token a to token b inclusive."""
        return self.src[self.toks[a].s:self.toks[b].e]

    def norm(self, a, b):
        """Tokens a..b-1 as comparable text: comments and whitespace gone, renames undone,
        operator synonyms folded, strings by content."""
        out = []
        for k in range(a, min(b, len(self.toks))):
            t = self.toks[k]
            if t.kind == "str":
                out.append(repr(neutral_string(string_body(t)[1])))
            elif t.kind == "op" or (t.kind == "kw" and t.text in OP_SYNONYMS):
                out.append(OP_SYNONYMS.get(t.text, t.text))
            elif t.kind == "name" and self.is_op(k - 1, "."):
                out.append(neutral_lowered(neutral_name(t.text)))
            elif t.kind in ("name", "kw"):
                out.append(neutral_name(t.text))
            else:
                out.append(t.text)
        return " ".join(out)


def display_lines(raw):
    """A piece of Lua as lines of tokens: no comments or spacing, renames undone."""
    lines, line, pos = defaultdict(list), 0, 0
    for t in lex(raw):
        if t.kind == "comment":
            continue
        line += raw.count("\n", pos, t.s)
        pos = t.s
        if t.kind == "str":
            off, body = string_body(t)
            lines[line].append(t.text[:off] + neutral_string(body) + t.text[off + len(body):])
        elif t.kind in ("op", "kw") and t.text in OP_SYNONYMS:
            lines[line].append(OP_SYNONYMS[t.text])
        else:
            lines[line].append(neutral_lowered(neutral_name(t.text)))
    return [" ".join(v) for _, v in sorted(lines.items())]


# A line of code that says nothing by itself: `end`, `} else {`, `return`.
FILLER = re.compile(r"(?:\b(?:break|do|else|end|return|then)\b|\W)*")


def line_digests(src):
    """A digest of each line of code, 4 characters long, renames undone; comments, blank lines and
    lines of only brackets and `end`s left out."""
    return [base64.b64encode(hashlib.sha1(line.encode()).digest()[:3]).decode()
            for line in display_lines(src) if not FILLER.fullmatch(line)]


# --------------------------------------------------------------------------------------------
# What one file defines and mentions

class Facts:
    """Names a body of code defines and mentions, in ix form."""

    def __init__(self):
        self.defs = defaultdict(list)        # name -> [normalized definition]
        self.def_sites = defaultdict(list)   # name -> [(path, line)]
        self.tables = set()                  # dotted chains made as tables (namespaces)
        self.present = set()                 # names mentioned in code or strings
        self.methods = set()                 # chains with colon methods defined on them
        self.raw = defaultdict(list)         # name -> [source of each definition], for `explain`

    def merge(self, other):
        for k, v in other.defs.items():
            self.defs[k].extend(v)
        for k, v in other.def_sites.items():
            self.def_sites[k].extend(v)
        self.tables |= other.tables
        self.present |= other.present
        self.methods |= other.methods
        for k, v in other.raw.items():
            self.raw[k].extend(v)


def _line(code, tok):
    return code.src.count("\n", 0, tok.s) + 1


def analyse(path, src):
    """(Facts, Code) for one Lua file."""
    code = Code(path, src)
    facts = Facts()
    toks = code.toks
    local_funcs = {}
    for i, t in enumerate(toks):
        if t.kind == "kw" and t.text == "function" and code.is_kw(i - 1, "local") and code.tok(i + 1) and code.tok(i + 1).kind == "name":
            local_funcs[toks[i + 1].text] = (i, code.match.get(i, len(toks) - 1))
        elif t.kind == "name" and code.is_op(i + 1, "=") and code.is_kw(i + 2, "function") and code.is_kw(i - 1, "local"):
            local_funcs[t.text] = (i + 2, code.match.get(i + 2, len(toks) - 1))

    members = set()      # tokens that are members of an ix chain, not names of their own
    for i, t in enumerate(toks):
        if i in members:
            continue
        if t.kind == "name" and t.text in ("ix", "gr") and code.starts_chain(i):
            names, j = code.chain_at(i)
            members.update(range(i + 1, j))
            names = [to_ix(n) for n in names]
            for k in range(2, len(names) + 1):
                facts.present.add(".".join(names[:k]))
            chain = ".".join(names)
            prev = code.tok(i - 1)
            if prev is not None and prev.kind == "kw" and prev.text == "function" and len(names) >= 2:
                end = code.match.get(i - 1, len(toks) - 1)
                if code.is_op(j, ":"):
                    facts.methods.add(chain)
                    continue
                facts.defs[chain].append(code.norm(i - 1, end + 1))
                facts.def_sites[chain].append((path, _line(code, t)))
                facts.raw[chain].append(code.text(i - 1, end))
                continue
            targets = _assignment_targets(code, i, j)
            if targets is None:
                continue
            tlist, eq = targets
            exprs, k = [], eq + 1
            while True:
                e = code.skip_expr(k)
                exprs.append((k, e))
                if code.is_op(e, ","):
                    k = e + 1
                    continue
                break
            for n, (ta, tnames) in enumerate(tlist):
                if tnames[0] != "ix":
                    continue
                tchain = ".".join(tnames)
                if n >= len(exprs):
                    rhs, raw = "nil", "nil"
                    a = b = None
                else:
                    a, b = exprs[n]
                    rhs = code.norm(a, b)
                    raw = code.text(a, max(a, b - 1))
                is_func = a is not None and code.is_kw(a, "function")
                if a is not None and b == a + 1 and toks[a].kind == "name" and toks[a].text in local_funcs:
                    fa, fb = local_funcs[toks[a].text]
                    rhs += " := " + code.norm(fa, fb + 1)
                    raw += "\n-- " + toks[a].text + ":\n" + code.text(fa, fb)
                    is_func = True
                if a is not None and _makes_table(code, a, b, tnames):
                    facts.tables.add(tchain)
                    _constructor_tables(code, a, b, tchain, facts)
                if code.fdepth[ta] == 0 or is_func:
                    facts.defs[tchain].append(rhs)
                    facts.def_sites[tchain].append((path, _line(code, toks[ta])))
                    facts.raw[tchain].append(code.text(ta, eq) + " " + raw)
        elif t.kind == "name" and STRING_NAME.fullmatch(t.text):
            facts.present.add(to_ix(t.text))
        elif t.kind == "str":
            off, body = string_body(t)
            if code.is_op(i + 1, "..") and PREFIX_LITERAL.fullmatch(body):
                continue                         # "ix_station_" .. id: a prefix, not a name
            for m in TEXT_NAME.finditer(body):
                if m.group("chain"):
                    parts = ["ix"] + [to_ix(p) for p in m.group("chain")[1:].split(".")]
                    for k in range(2, len(parts) + 1):
                        facts.present.add(".".join(parts[:k]))
                else:
                    facts.present.add(to_ix(m.group()))
    _string_definitions(code, facts)
    return facts, code


def _assignment_targets(code, i, j):
    """When the chain at i..j is an assignment target, ([(index, names)], index of =)."""
    if code.is_op(j, "=") :
        names, _ = code.chain_at(i)
        return [(i, [to_ix(n) for n in names])], j
    if not code.is_op(j, ","):
        return None
    # a, b, c = ... : every target a suffixed expression
    prev = code.tok(i - 1)
    if prev is not None and (prev.kind == "kw" and prev.text in ("local", "for", "in", "return")
                             or prev.kind == "op" and prev.text in (",", "(", "{", "=", "[")):
        return None
    tlist = []
    k = i
    while True:
        t = code.tok(k)
        if t is None or t.kind != "name":
            return None
        e = code.skip_suffixed(k)
        names, ce = code.chain_at(k)
        tlist.append((k, [to_ix(n) for n in names] if ce == e else ["?"]))
        if code.is_op(e, ","):
            k = e + 1
            continue
        if code.is_op(e, "="):
            return tlist, e
        return None


def _makes_table(code, a, b, tnames):
    """Is the expression a..b a table: {..}, or X or {..}?"""
    if code.is_op(a, "{") and code.close_bracket(a) == b - 1:
        return True
    if b - a >= 3 and code.is_op(b - 1, "}"):
        # ... or { ... }
        k = b - 1
        depth = 0
        while k > a:
            t = code.toks[k]
            if t.kind == "op" and t.text == "}":
                depth += 1
            elif t.kind == "op" and t.text == "{":
                depth -= 1
                if depth == 0:
                    break
            k -= 1
        return code.is_kw(k - 1, "or")
    return False


def _constructor_tables(code, a, b, chain, facts):
    """Fields of a table constructor that are themselves tables: ix = ix or {util = {}} makes ix.util."""
    k = a
    while k < b and not code.is_op(k, "{"):
        k += 1
    if k >= b:
        return
    end = code.close_bracket(k)
    i = k + 1
    while i < end:
        t = code.toks[i]
        if t.kind == "name" and code.is_op(i + 1, "=") and code.is_op(i + 2, "{"):
            close = code.close_bracket(i + 2)
            facts.tables.add(chain + "." + t.text)
            _constructor_tables(code, i + 2, close + 1, chain + "." + t.text, facts)
            i = close + 1
            continue
        if t.kind == "op" and t.text in ("{", "(", "["):
            i = code.close_bracket(i) + 1
            continue
        if t.kind == "kw" and t.text == "function":
            i = code.match.get(i, end) + 1
            continue
        i += 1


def _call_args(code, open_):
    """[(start, end)] of the arguments of the call whose ( is at open_."""
    close = code.close_bracket(open_)
    args, k = [], open_ + 1
    while k < close:
        e = code.skip_expr(k)
        if e == k:
            e = k + 1
        args.append((k, e))
        k = e + 1 if code.is_op(e, ",") else e
        if e >= close:
            break
    return args, close


def _string_definitions(code, facts):
    toks = code.toks
    for i, t in enumerate(toks):
        if t.kind != "name" or not code.starts_chain(i):
            continue
        names, j = code.chain_at(i)
        key = tuple(names)
        if key not in DEFINERS or not code.is_op(j, "("):
            continue
        args, close = _call_args(code, j)
        pos = DEFINERS[key]
        if pos >= len(args):
            continue
        a, b = args[pos]
        if b != a + 1 or toks[a].kind != "str":
            continue
        body = string_body(toks[a])[1]
        if not STRING_NAME.fullmatch(body):
            continue
        name = to_ix(body)
        text, first = code.norm(i, close + 1), i
        if key in PANEL_DEFINERS and PANEL_DEFINERS[key] < len(args):
            pa, pb = args[PANEL_DEFINERS[key]]
            if pb == pa + 1 and toks[pa].kind == "name":
                first = _panel_segment(code, i, toks[pa].text)
                text = code.norm(first, i) + " ;; " + text
        facts.defs[name].append(text)
        facts.def_sites[name].append((code.path, _line(code, t)))
        facts.raw[name].append(code.text(first, close))


def _panel_segment(code, call, var):
    """Where the panel table's definition starts: the last `[local] VAR = ` before the call, or
    the end of the previous registration."""
    toks = code.toks
    start = 0
    for k in range(call - 1, -1, -1):
        t = toks[k]
        if t.kind == "name" and t.text == var and code.is_op(k + 1, "=") and code.starts_chain(k) and code.fdepth[k] == 0:
            start = k - 1 if code.is_kw(k - 1, "local") else k
            break
        if t.kind == "name" and code.is_op(k + 1, "(") and t.text in ("Register", "DefineControl") and code.is_op(k - 1, "."):
            if k != call + 2 and k < call:
                start = code.close_bracket(k + 1) + 1
                break
    return min(start, call)


# --------------------------------------------------------------------------------------------
# Entity classes: named by their file or folder under entities/{entities,weapons,effects}

ENTITY_DIR = re.compile(r"(?:^|/)entities/(entities|weapons|effects)/([^/]+?)(?:\.lua)?(?:/|$)")


def entity_class(rel):
    m = ENTITY_DIR.search(rel)
    return m.group(2) if m else None


# --------------------------------------------------------------------------------------------
# Trees: a checkout, a git commit, or an upstream clone, read as {relative path: text}

def read_text_bytes(raw):
    """Text for analysis and renaming. A file that isn't UTF-8 is read byte for byte (latin-1),
    so writing it back the same way changes only what was renamed."""
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError:
        return raw.decode("latin-1")


def encode_like(raw, text):
    """text in the encoding raw was read with."""
    try:
        raw.decode("utf-8")
        return text.encode("utf-8")
    except UnicodeDecodeError:
        return text.encode("latin-1")


def is_code(rel):
    return rel.endswith(".lua") and rel.startswith(tuple(r + "/" for r in CODE_ROOTS)) \
        and not rel.startswith(NOT_CODE) and "/.git/" not in rel


def is_text(rel):
    """Files outside the code whose names follow the code: docs, the harness, notes."""
    if rel in TEXT_FILES:
        return True
    if not rel.startswith(tuple(r + "/" for r in TEXT_ROOTS)) or rel in SKIP_TEXT:
        return False
    if is_code(rel) or "/.git/" in rel or "__pycache__" in rel:
        return False
    return Path(rel).suffix in TEXT_SUFFIXES


def tree_files(root, roots=CODE_ROOTS):
    """{relative path: text} for the .lua files under root's code roots."""
    out = {}
    root = Path(root)
    for sub in roots:
        base = root / sub
        if not base.is_dir():
            continue
        for p in sorted(base.rglob("*.lua")):
            rel = p.relative_to(root).as_posix()
            if is_code(rel):
                out[rel] = read_text_bytes(p.read_bytes())
    return out


def git(*args, cwd=REPO, check=True, binary=False, env=None):
    done = subprocess.run(["git", *args], cwd=cwd, capture_output=True, env=env)
    if check and done.returncode:
        raise RuntimeError(f"git {' '.join(args)}: {done.stderr.decode(errors='replace').strip()}")
    return done.stdout if binary else done.stdout.decode(errors="replace")


def git_tree_files(repo, commit, prefix=""):
    """{path relative to prefix: text} for the .lua files of commit under prefix."""
    out = {}
    listing = git("ls-tree", "-r", "-z", "--format=%(objectname) %(path)", commit, "--", prefix or ".", cwd=repo)
    blobs = []
    for entry in listing.split("\0"):
        if not entry:
            continue
        sha, path = entry.split(" ", 1)
        if path.endswith(".lua"):
            blobs.append((sha, path))
    if not blobs:
        return out
    # one cat-file for all of them
    proc = subprocess.run(["git", "cat-file", "--batch"], cwd=repo, capture_output=True,
                          input="".join(f"{sha}\n" for sha, _ in blobs).encode())
    data, pos = proc.stdout, 0
    for sha, path in blobs:
        header_end = data.index(b"\n", pos)
        size = int(data[pos:header_end].split()[2])
        body = data[header_end + 1:header_end + 1 + size]
        pos = header_end + 1 + size + 1
        rel = path[len(prefix):].lstrip("/") if prefix else path
        out[rel] = read_text_bytes(body)
    return out


# --------------------------------------------------------------------------------------------
# Upstream: the baselines a name is compared with

def upstream_pins():
    """(helix commit, hl2rp commit) from UPSTREAM.md."""
    text = (REPO / "UPSTREAM.md").read_text()
    helix = re.search(r"nebulouscloud/helix \| `([0-9a-f]{7,40})`", text)
    hl2rp = re.search(r"nebulouscloud/helix-hl2rp \| forked from `([0-9a-f]{7,40})`", text)
    if not helix or not hl2rp:
        sys.exit("names: UPSTREAM.md does not name the Helix and HL2RP pins")
    return helix.group(1), hl2rp.group(1)


def third_party_plugins(root=REPO):
    """Plugin IDs docs/plugins.md marks third-party."""
    out = []
    doc = Path(root) / "docs/plugins.md"
    if not doc.is_file():
        return out
    for line in doc.read_text().splitlines():
        cells = line.split("|")
        if line.lstrip().startswith("|") and len(cells) > 3 and "third-party" in cells[3]:
            m = re.search(r"`([^`]+)`", cells[1])
            if m:
                out.append(m.group(1))
    return out


def plugin_import(plugin):
    """(commit, path) where the plugin first entered this repository, under the folder and ID it had
    then."""
    former = {new: old for old, new in FOLDER_WORDS.items()}.get(plugin, plugin)
    for path in (f"{FORMER_SCHEMA}/plugins/{former}", f"{FORMER_SCHEMA}/plugins/{former}.lua",
                 f"{SCHEMA}/plugins/{plugin}", f"{SCHEMA}/plugins/{plugin}.lua"):
        out = git("log", "--full-history", "--diff-filter=A", "--format=%H", "--", path, check=False).split()
        if out:
            return out[-1], path
    return None, None


# The harness's checks replace engine functions with test doubles while they run; those
# don't change the game, so they define nothing. What the harness mentions still counts.
TESTS = ("harness/",)


def facts_for(files, rel_prefix=""):
    """Merged Facts for {path: text}, with entity classes as definitions."""
    facts = Facts()
    entity_parts = defaultdict(list)
    for rel, src in sorted(files.items()):
        f, code = analyse(rel_prefix + rel, src)
        if rel.startswith(TESTS):
            f.defs.clear()
            f.def_sites.clear()
            f.raw.clear()
        facts.merge(f)
        cls = entity_class(rel)
        if cls and STRING_NAME.fullmatch(cls):
            sub = ENTITY_DIR.search(rel)
            inner = rel[sub.end():] if sub.end() < len(rel) else neutral(Path(rel).name)
            entity_parts[to_ix(cls)].append((f"[{inner}] " + code.norm(0, len(code.toks)), rel_prefix + rel, src))
    for cls, parts in entity_parts.items():
        parts.sort()
        facts.present.add(cls)
        facts.defs[cls].append(" || ".join(p[0] for p in parts))
        facts.def_sites[cls].extend((p[1], 1) for p in parts)
        facts.raw[cls].append("\n".join(f"-- file {p[1]}\n{p[2]}" for p in parts))
    return facts


def digest(text):
    return hashlib.sha1(text.encode()).hexdigest()[:16]


def build_baseline(helix_repo, hl2rp_repo):
    """The manifest: each upstream name's definitions' digests, by the source that has it, and the digests
    of each of Helix's files' lines of code (line_digests), under the name the file has here."""
    helix_pin, hl2rp_pin = upstream_pins()
    sources = {}
    helix_files = {k: v for k, v in git_tree_files(helix_repo, helix_pin).items() if not k.startswith("docs/")}
    sources["helix"] = (f"nebulouscloud/helix {helix_pin}", facts_for(helix_files, "helix:"))
    # its plugins (writing) came in as third-party plugins, compared below as they were imported
    hl2rp_files = {k: v for k, v in git_tree_files(hl2rp_repo, hl2rp_pin).items() if not k.startswith("plugins/")}
    sources["hl2rp"] = (f"nebulouscloud/helix-hl2rp {hl2rp_pin}", facts_for(hl2rp_files, "hl2rp:"))
    for plugin in third_party_plugins():
        commit, path = plugin_import(plugin)
        if not commit:
            continue
        files = git_tree_files(REPO, commit, path if not path.endswith(".lua") else "")
        if path.endswith(".lua"):
            files = {k: v for k, v in files.items() if k == path}
        sources[f"plugin:{plugin}"] = (f"{path} at {commit[:10]}", facts_for(files, f"{plugin}:"))
    manifest = {"sources": {}, "names": defaultdict(dict), "tables": set(), "helix_lines": {}}
    for key, (label, facts) in sources.items():
        manifest["sources"][key] = label
        for name in facts.present | set(facts.defs):
            manifest["names"][name][key] = sorted(digest(d) for d in facts.defs.get(name, []))
        manifest["tables"] |= facts.tables
    manifest["tables"] = sorted(manifest["tables"])
    moves = entity_moves(helix_files)
    manifest["helix_lines"] = {moved_path(rel, moves): "".join(line_digests(src)) for rel, src in helix_files.items()}
    return manifest, sources


def load_manifest():
    if not MANIFEST.is_file():
        sys.exit(f"names: {MANIFEST.relative_to(REPO)} is missing; run `harness/names.py baseline`")
    data = json.loads(MANIFEST.read_text())
    data["tables"] = set(data["tables"])
    return data


# --------------------------------------------------------------------------------------------
# Provenance: which names are ours, which upstream names we've changed, and which we haven't

OURS, CHANGED, UNTOUCHED = "ours", "changed", "untouched"


class Provenance:
    """Where every name our code mentions came from. `kind[name]` (ix form) is ours when no
    upstream has it, changed when one has it and its definition here differs from theirs (or is
    gone: `removed`), and untouched otherwise."""

    def __init__(self, ours, manifest):
        self.ours, self.base = ours, manifest
        self.tables = ours.tables | manifest["tables"]
        self.kind, self.removed = {}, set()
        universe = set(ours.present) | set(ours.defs)
        dotted = sorted((n for n in universe if "." in n), key=lambda n: (n.count("."), n))
        for name in sorted(n for n in universe if "." not in n):
            if name != "ix":
                self.kind[name] = self._decide(name)
        for name in dotted:
            if self._is_name(name):
                self.kind[name] = self._decide(name)

    def upstream_defs(self, name):
        """The digests of upstream's definitions of a name, or None when no upstream has it."""
        entry = self.base["names"].get(name)
        if entry is None:
            return [] if name in self.base["tables"] else None     # a table made inside another's {..}
        return sorted(d for defs in entry.values() for d in defs)

    def defined(self, chain):
        return bool(self.ours.defs.get(chain) or self.upstream_defs(chain)) or chain in self.tables

    def _is_name(self, chain):
        """A dotted chain is a name when it is defined (a function, or assigned outside a
        function) and every chain above it is a name made as a table."""
        if not self.defined(chain):
            return False
        parts = chain.split(".")
        for k in range(2, len(parts)):
            parent = ".".join(parts[:k])
            if parent not in self.tables or parent not in self.kind:
                return False
        return True

    def _decide(self, name):
        theirs = self.upstream_defs(name)
        if theirs is None:
            return OURS
        ours = sorted(digest(d) for d in self.ours.defs.get(name, []))
        if theirs and not ours:
            self.removed.add(name)               # upstream defines it; we no longer do
        return CHANGED if ours != theirs else UNTOUCHED

    def sources(self, name):
        """The upstream sources (manifest keys) that have the name."""
        return list(self.base["names"].get(name, ()))


def our_facts(root):
    """Facts for a checkout's code, the lowercased names it has set for the comparison."""
    global LOWERED
    files = tree_files(root)
    LOWERED = lowered_names(files)
    return facts_for(files)


# --------------------------------------------------------------------------------------------
# Rename: every ix name to gr

class Edits:
    def __init__(self, src):
        self.src, self.edits = src, []

    def replace(self, s, e, text):
        if self.src[s:e] != text:
            self.edits.append((s, e, text))

    def apply(self):
        out, pos = [], 0
        for s, e, text in sorted(self.edits, key=lambda x: (x[0], x[1])):
            if s < pos:
                continue
            out.append(self.src[pos:s])
            out.append(text)
            pos = e
        out.append(self.src[pos:])
        return "".join(out)


AN_GR = re.compile(r"\b([Aa])n(\s+[`\"']?gr(?=[._A-Z0-9]))")


def folder_text(text):
    """The schema's folder, crafting's ID and the datapad's materials at their new names."""
    return FOLDER_TEXT.sub(lambda m: FOLDER_WORDS.get(m.group(), SCHEMA), text)


def rename_text(text, folders=True):
    """Names in free text (comments, strings, docs) at gr: chains (ix.char.New), ix_ and ix names
    (ix_container, ixStackSplit, ix3D2DFont) and IX_ ones. The word ix alone, and a path
    (materials/ix/...), stay; "an ixFoo" reads "a grFoo". With `folders`, the old folder names
    move too (folder_text)."""
    text = AN_GR.sub(r"\1\2", IX_START.sub(lambda m: "gr" if m.group() == "ix" else "GR", text))
    return folder_text(text) if folders else text


def lowered_ix(word):
    """Is the word a lowercased name spelled ix (ixvendoropen)?"""
    m = LOWER_NAME.fullmatch(word)
    return bool(m) and m.group(1) == "ix" and m.group(2) in LOWERED


def rename_string(body, concat, folders=True):
    """A Lua string's content with every name at gr. "ix" alone is the engine's table (luacheck's
    globals), its console command or a name's start; so is the start of any string a name or a
    command line is built from ("ix_station_" .. id, "ix " .. arguments), and a word the string
    ends in that the next part finishes ("sbox_persist ix_" .. folder). A lowercased name
    (ixvendoropen) is renamed when it is the whole string. With `folders`, the old folder names
    move too."""
    if body == "ix":
        return "gr"
    if concat and CONCAT_START.match(body):
        body = "gr" + body[2:]
    if concat:
        body = CONCAT_END.sub("gr_", body)
    if lowered_ix(body):
        return "gr" + body[2:]
    return rename_text(body, folders)


def rename_lua(path, src):
    """The Lua file with every name at gr: identifiers (ix, ix_x, ixX, IX_X, and a lowercased name
    after a dot, net.Receivers.ixvendoropen), strings and comments."""
    code = Code(path, src)
    ed = Edits(src)
    toks = code.toks
    kept = [(m.start(), m.end()) for m in FORMER_LINE.finditer(src)]
    for i, t in enumerate(toks):
        folders = not any(a <= t.s < b for a, b in kept)
        if t.kind == "name":
            if t.text == "ix" or t.text[:2] in ("ix", "IX") and STRING_NAME.fullmatch(t.text) \
                    or code.is_op(i - 1, ".") and lowered_ix(t.text):
                ed.replace(t.s, t.s + 2, "GR" if t.text[0] == "I" else "gr")
            elif t.text in FOLDER_WORDS and folders:
                ed.replace(t.s, t.e, FOLDER_WORDS[t.text])
        elif t.kind == "str":
            off, body = string_body(t)
            new = rename_string(body, code.is_op(i + 1, ".."), folders)
            if new != body:
                ed.replace(t.s + off, t.s + off + len(body), new)
    for t in code.comments:
        new = rename_text(t.text)
        if new != t.text:
            ed.replace(t.s, t.e, new)
    return ed.apply()


def entity_moves(paths):
    """(old, new) path pairs for entity files and folders named for an ix class."""
    moves = []
    for rel in sorted(paths):
        m = ENTITY_DIR.search(rel)
        if not m or not m.group(2).startswith("ix") or not STRING_NAME.fullmatch(m.group(2)):
            continue
        cls = m.group(2)
        suffix = ".lua" if rel[m.end(2):].startswith(".lua") else ""
        pair = (rel[:m.start(2)] + cls + suffix, rel[:m.start(2)] + "gr" + cls[2:] + suffix)
        if pair not in moves:
            moves.append(pair)
    return moves


def moved_path(rel, moves):
    """Where a path is after the moves, each applied in turn."""
    for old, new in moves:
        if rel == old or rel.startswith(old + "/"):
            rel = new + rel[len(old):]
    return rel


def rename_files(code, texts):
    """Every name at gr over a tree given as {path: text}: the Lua code and the text beside it.
    Returns ({path: new text} for what changed, the moves: each entity file's, then the folders',
    to apply in order with moved_path)."""
    global LOWERED
    LOWERED = lowered_names(code)
    out = {}
    for rel, src in list(code.items()) + list(texts.items()):
        if rel.endswith(LUA_TEXT):
            new = rename_lua(rel, src)
        else:
            new = rename_text(src, folders=not rel.startswith(FOLDERS_KEEP))
        if new != src:
            out[rel] = new
    return out, entity_moves(code) + list(FOLDER_MOVES)


def move_on_disk(root, old, new):
    """Moves a file or folder in a checkout; into a folder already there, entry by entry. Folders a
    move empties are removed."""
    src, dst = root / old, root / new
    if not src.exists() and not src.is_symlink():
        return
    if dst.is_dir() and src.is_dir() and not src.is_symlink():
        for child in sorted(src.iterdir()):
            move_on_disk(root, f"{old}/{child.name}", f"{new}/{child.name}")
        # the last child's move has pruned src already, unless nothing in it moved (an empty folder)
        prune_empty(root, src)
        return
    if dst.exists() or dst.is_symlink():
        sys.exit(f"names: can't move {old} to {new}: something is there already")
    dst.parent.mkdir(parents=True, exist_ok=True)
    os.replace(src, dst)
    prune_empty(root, src.parent)


def prune_empty(root, folder):
    """Removes a folder a move has emptied, and each one above it left empty, up to the checkout's root."""
    while folder != root and folder.is_dir() and not folder.is_symlink() and not any(folder.iterdir()):
        folder.rmdir()
        folder = folder.parent


def read_tree(root):
    """(bytes, code, text) of the files in a checkout that rename reads: {path: bytes} of all of them,
    {path: text} of the Lua code, {path: text} of the rest that follows it."""
    root = Path(root)
    raw = {}
    candidates = [root / f for f in TEXT_FILES]
    for sub in CODE_ROOTS + TEXT_ROOTS:
        if (root / sub).is_dir():
            candidates += sorted((root / sub).rglob("*"))
    for p in candidates:
        rel = p.relative_to(root).as_posix()
        if p.is_file() and (is_code(rel) or is_text(rel)):
            raw[rel] = p.read_bytes()
    return raw, *split_tree(raw)


def split_tree(raw):
    """({path: text} of the Lua code, {path: text} of the text) from {path: bytes}. Text that isn't
    UTF-8 is left out; the code is read byte for byte if it must be."""
    code = {rel: read_text_bytes(b) for rel, b in raw.items() if is_code(rel)}
    texts = {}
    for rel, b in raw.items():
        if not is_code(rel):
            try:
                texts[rel] = b.decode("utf-8")
            except UnicodeDecodeError:
                pass
    return code, texts


def rename_tree(root, dry=False):
    """Moves every name in a checkout to gr. Returns (changed files, entity moves)."""
    root = Path(root)
    raw, code, texts = read_tree(root)
    out, moves = rename_files(code, texts)
    moves = [(old, new) for old, new in moves if (root / old).exists()]
    if not dry:
        for rel, text in out.items():
            (root / rel).write_bytes(encode_like(raw[rel], text))
        for old, new in moves:
            move_on_disk(root, old, new)
    return sorted(out), moves


# --------------------------------------------------------------------------------------------
# The checklist: how much of gears/ is still Helix's, by system (UPSTREAM.md)

CHECKLIST_FILE = "UPSTREAM.md"
CHECKLIST_ROW = re.compile(r"^\| [☐☑] \| (?P<title>[^|]+) \|.*\| (?P<where>[^|]+) \|$", re.M)


CHECKLIST_FIGURES = ("Helix's names", "changed names", "our names", "Helix's lines", "our lines")


def in_where(rel, pattern):
    """Is a file of gears/ one a row's Where names: a folder (`plugins/doors/`), or a file by the end
    of its path (`libs/sh_plugin.lua`, `cl_char*.lua`)?"""
    return fnmatch.fnmatchcase("/" + rel, "*/" + pattern + ("*" if pattern.endswith("/") else ""))


class Checklist:
    """UPSTREAM.md's checklist against the code in gears/. Its rows' systems and files are written by
    hand; the figures come from here. Only gears/ is read, against Helix alone, so nothing a plugin
    does moves a figure: a panel a plugin of ours puts its own in place of is Helix's until it's gone
    from gears/."""

    def __init__(self, text, code, manifest):
        self.text = text
        self.here = {rel[len("gears/"):]: src for rel, src in code.items() if rel.startswith("gears/")}
        self.helix = {rel: re.findall("....", lines) for rel, lines in manifest["helix_lines"].items()}
        whole, self.home = Facts(), {}                       # name -> the file that makes it
        for rel, src in sorted(self.here.items()):
            facts = facts_for({rel: src})
            whole.merge(facts)
            for name in [*facts.defs, *facts.tables]:
                self.home.setdefault(name, rel)
        helix_names = {n: {"helix": by["helix"]} for n, by in manifest["names"].items() if "helix" in by}
        self.kind = Provenance(whole, {**manifest, "names": helix_names}).kind
        self.files = {}                                      # system -> its files, Helix's gone from here included
        for m in CHECKLIST_ROW.finditer(text):
            where = re.findall(r"`([^`]+)`", m["where"])
            self.files[m["title"]] = sorted(rel for rel in set(self.here) | set(self.helix)
                                            if any(in_where(rel, p) for p in where))

    def names(self, title):
        """{kind: [names]} of the names made in the system's files."""
        out = {UNTOUCHED: [], CHANGED: [], OURS: []}
        for name, kind in sorted(self.kind.items()):
            if self.home.get(name) in self.files[title]:
                out[kind].append(to_gr(name))
        return out

    def lines(self, files):
        """(Helix's lines still here, how many it had, lines of ours) over some files."""
        theirs = Counter(d for rel in files for d in self.helix.get(rel, ()))
        here = Counter(d for rel in files if rel in self.here for d in line_digests(self.here[rel]))
        left = (theirs & here).total()
        return left, theirs.total(), here.total() - left

    def filled(self):
        """The text with every figure as the code has it."""
        def row(m):
            title = m["title"]
            names = self.names(title)
            left, had, lines = self.lines(self.files[title])
            untouched, changed, ours = (len(names[kind]) for kind in (UNTOUCHED, CHANGED, OURS))
            box = "☐" if left or names[UNTOUCHED] or names[CHANGED] else "☑"
            return f"| {box} | {title} | {untouched} | {changed} | {ours} | {left:,} of {had:,} | {lines:,} | {m['where']} |"

        return CHECKLIST_ROW.sub(row, self.text)

    def findings(self):
        """What's wrong with it, as lint findings: a figure the code doesn't bear out, a file of gears/
        in no system or in two."""
        def finding(path, line, message):
            return {"path": path, "line": line, "severity": "error", "message": message}

        if not self.files:
            return [finding(CHECKLIST_FILE, 1, "the checklist of what's left of Helix is gone (names.py reads its rows)")]
        out = []
        for k, (old, new) in enumerate(zip(self.text.split("\n"), self.filled().split("\n"))):
            if old != new:
                was, now = ([c.strip("* ") for c in row.split("|")] for row in (old, new))
                moved = "; ".join(f"{said} {a}, now {b}" for said, a, b in zip(CHECKLIST_FIGURES, was[3:], now[3:]) if a != b)
                out.append(finding(CHECKLIST_FILE, k + 1, f"what's left of Helix is out of date on {now[2]}: "
                                                          f"{moved or 'its tick'} (harness/names.py checklist)"))
        for rel in sorted(self.here):
            systems = [title for title, files in self.files.items() if rel in files]
            if len(systems) != 1:
                out.append(finding("gears/" + rel, 1, (f"in {len(systems)} systems of" if systems else "in no system of")
                                   + f" {CHECKLIST_FILE}'s checklist: name it in one row's Where"))
        return out


# --------------------------------------------------------------------------------------------
# Checking a tree: what rename would change, as lint findings

CHANGED_WORD = re.compile(r"(?:ix|IX|gr|GR)\w*(?:\.\w+)*")


def _line_findings(path, number, old, new, severity):
    """Findings for one line rename changes: each ix word it moves to gr."""
    found, seen = [], set()
    for tag, i1, i2, j1, j2 in difflib.SequenceMatcher(None, old, new, autojunk=False).get_opcodes():
        if tag == "equal":
            continue
        p = i1
        while p > 0 and (old[p - 1].isalnum() or old[p - 1] == "_"):
            p -= 1
        m = CHANGED_WORD.match(old, p)
        if not m or m.group(0) in seen:
            continue
        seen.add(m.group(0))
        word = m.group(0)
        folder = FOLDER_TEXT.match(old, p)
        if folder:
            said = f"{folder.group()}/datapad" if folder.group() == "ix" else folder.group()
            found.append({"path": path, "line": number, "severity": severity,
                          "message": f"{said} is the old name: it's {folder_text(said)} since the schema took the "
                                     "server's name (harness/names.py rename)"})
            continue
        said = '"ix" (the table or the console command)' if word == "ix" else word
        found.append({"path": path, "line": number, "severity": severity,
                      "message": f"{said} is spelled ix: every name is gr, so {to_gr(word) if word != 'ix' else 'gr'}"
                                 " (harness/names.py rename)"})
    return found or [{"path": path, "line": number, "severity": severity,
                      "message": "names here aren't spelled gr (harness/names.py rename moves them)"}]


def check_tree(root):
    """What `rename` would change in a checkout, as lint findings ({path, line, severity,
    message}): an error for each ix name in the code (an entity file named for one included), a
    warning for each in the docs. Then what's wrong with the checklist."""
    _, code, texts = read_tree(root)
    out, moves = rename_files(code, texts)
    findings = []
    for rel in sorted(out):
        a, b = code.get(rel, texts.get(rel)).split("\n"), out[rel].split("\n")
        severity = "error" if rel.endswith(LUA_TEXT) else "warning"
        for k, (old, new) in enumerate(zip(a, b)):
            if old != new:
                findings += _line_findings(rel, k + 1, old, new, severity)
    for old, new in moves:
        entity = ENTITY_DIR.search(old)
        if entity and (old, new) not in FOLDER_MOVES:
            findings.append({"path": old, "line": 1, "severity": "error",
                             "message": f"{entity.group(2)} is spelled ix: every name is gr, so its file is {new} "
                                        "(harness/names.py rename)"})
        elif (Path(root) / old).exists():
            findings.append({"path": old, "line": 1, "severity": "error",
                             "message": f"{old} is the old name: it's {moved_path(old, FOLDER_MOVES)} since the schema "
                                        "took the server's name (harness/names.py rename)"})
    return findings + Checklist(texts.get(CHECKLIST_FILE, ""), code, load_manifest()).findings()


# --------------------------------------------------------------------------------------------
# Rewriting a branch: each commit through `rename`, onto a commit that has it

class GitTrees:
    """Renamed trees of a repository's commits, built from its objects without a checkout."""

    def __init__(self, repo):
        self.repo = str(repo)
        self.renamed = {}

    def git(self, *args, **kw):
        return git(*args, cwd=self.repo, **kw).strip()

    def blobs(self, shas):
        if not shas:
            return {}
        proc = subprocess.run(["git", "cat-file", "--batch"], cwd=self.repo, capture_output=True,
                              input="".join(f"{sha}\n" for sha in shas).encode())
        data, pos, out = proc.stdout, 0, {}
        for sha in shas:
            header_end = data.index(b"\n", pos)
            size = int(data[pos:header_end].split()[2])
            out[sha] = data[header_end + 1:header_end + 1 + size]
            pos = header_end + 1 + size + 1
        return out

    def write_blobs(self, contents):
        """{path: bytes} written as blobs: {path: sha}."""
        with tempfile.TemporaryDirectory() as tmp:
            order = []
            for n, (rel, data) in enumerate(contents.items()):
                f = Path(tmp) / str(n)
                f.write_bytes(data)
                order.append((rel, f))
            shas = subprocess.run(
                ["git", "hash-object", "-w", "--no-filters", "--stdin-paths"], cwd=self.repo,
                capture_output=True, check=True,
                input="".join(f"{f}\n" for _, f in order).encode()).stdout.decode().split()
        return {rel: sha for (rel, _), sha in zip(order, shas)}

    def rename(self, treeish):
        """The sha of a commit's or tree's tree with every name at gr."""
        tree = self.git("rev-parse", f"{treeish}^{{tree}}")
        if tree in self.renamed:
            return self.renamed[tree]
        listing = self.git("ls-tree", "-r", "-z", "--format=%(objectmode) %(objecttype) %(objectname)\t%(path)", tree)
        entries = {}
        for entry in listing.split("\0"):
            if entry:
                meta, path = entry.split("\t", 1)
                entries[path] = meta.split(" ")
        wanted = {rel: e[2] for rel, e in entries.items() if e[1] == "blob" and (is_code(rel) or is_text(rel))}
        data = self.blobs(sorted(set(wanted.values())))
        raw = {rel: data[sha] for rel, sha in wanted.items()}
        code, texts = split_tree(raw)
        out, moves = rename_files(code, texts)
        doc = out.get(CHECKLIST_FILE, texts.get(CHECKLIST_FILE, ""))
        if CHECKLIST_ROW.search(doc):            # a rewritten commit's checklist says what its code does
            moved = {moved_path(rel, moves): out.get(rel, src) for rel, src in code.items()}
            filled = Checklist(doc, moved, load_manifest()).filled()
            if filled != doc:
                out[CHECKLIST_FILE] = filled
        if not out and all(moved_path(rel, moves) == rel for rel in entries):
            self.renamed[tree] = tree
            return tree
        new_shas = self.write_blobs({rel: encode_like(raw[rel], text) for rel, text in out.items()})
        lines = []
        for rel, (mode, kind, sha) in entries.items():
            lines.append(f"{mode} {new_shas.get(rel, sha)}\t{moved_path(rel, moves)}")
        with tempfile.TemporaryDirectory() as tmp:
            env = dict(os.environ, GIT_INDEX_FILE=str(Path(tmp) / "index"))
            subprocess.run(["git", "update-index", "--add", "--index-info"], cwd=self.repo, env=env, check=True,
                           input="".join(l + "\n" for l in lines).encode())
            new_tree = subprocess.run(["git", "write-tree"], cwd=self.repo, env=env, check=True,
                                      capture_output=True).stdout.decode().strip()
        self.renamed[tree] = new_tree
        self.renamed[new_tree] = new_tree
        return new_tree


def rewrite(repo, branches, onto, log=print):
    """Rewrites each branch's commits (every commit it has that onto lacks, merges included, parents
    first) through `rename`, onto `onto`: commit C becomes rename(merge of rename(C's first parent) ->
    rename(C) into the rewritten first parent, or onto when onto has that parent). C's other parents
    become their rewritten copies; one onto already has is dropped. So a stack kept by merging each
    layer into the one above keeps that shape, and a commit several branches share is rewritten once.
    Returns {branch: new tip} and {branch: problems}; nothing is moved."""
    trees = GitTrees(repo)
    g = trees.git
    onto = g("rev-parse", "--verify", f"{onto}^{{commit}}")
    done, failed, tips, problems = {}, {}, {}, {}
    for branch in branches:
        tip = g("rev-parse", "--verify", f"{branch}^{{commit}}")
        rows = [row.split() for row in g("rev-list", "--topo-order", "--reverse", "--parents", f"{onto}..{tip}").split("\n") if row]
        for c, *parents in rows:
            if c in done or c in failed:
                continue
            blocked = next((failed[p] for p in parents if p in failed), None)
            if blocked:
                failed[c] = blocked
                continue
            first = parents[0]
            new_parents = [done.get(first, onto)] + [done[p] for p in parents[1:] if p in done]
            new_parents = list(dict.fromkeys(new_parents))
            r_prev = trees.rename(first)
            r_c = trees.rename(c)
            merged = subprocess.run(["git", "merge-tree", "--write-tree", "--name-only", "--no-messages",
                                     f"--merge-base={r_prev}", new_parents[0], _commit_of(trees, r_c)],
                                    cwd=repo, capture_output=True, text=True)
            lines = merged.stdout.split("\n")
            if merged.returncode not in (0, 1):
                raise RuntimeError(f"merge-tree for {c[:10]}: {merged.stderr.strip()}")
            if merged.returncode == 1:
                files = [l for l in lines[1:] if l]
                failed[c] = f"{c[:10]} {g('log', '-1', '--format=%s', c)}: conflicts in " + ", ".join(files)
                continue
            final = trees.rename(lines[0])
            env = dict(os.environ)
            fmt = g("log", "-1", "--format=%an%x00%ae%x00%aI", c).split("\0")
            env.update(GIT_AUTHOR_NAME=fmt[0], GIT_AUTHOR_EMAIL=fmt[1], GIT_AUTHOR_DATE=fmt[2])
            message = git("log", "-1", "--format=%B", c, cwd=repo)
            args = ["git", "commit-tree", final] + [x for p in new_parents for x in ("-p", p)]
            done[c] = subprocess.run(args, cwd=repo, env=env, check=True, capture_output=True,
                                     input=message.encode()).stdout.decode().strip()
        if tip in done:
            tips[branch] = done[tip]
            merges = sum(len(parents) > 1 for _, *parents in rows)
            log(f"{branch}: {len(rows)} commit(s)" + (f", {merges} of them merges," if merges else "")
                + f" -> {done[tip][:10]}")
        else:
            problems.setdefault(branch, []).append(failed.get(tip, "not rewritten"))
            log(f"{branch}: stopped at {failed.get(tip, 'not rewritten')}")
    return tips, problems


def _commit_of(trees, tree):
    """A parentless commit holding tree, for merge-tree's sides."""
    env = dict(os.environ, GIT_AUTHOR_NAME="names", GIT_AUTHOR_EMAIL="names@localhost",
               GIT_COMMITTER_NAME="names", GIT_COMMITTER_EMAIL="names@localhost",
               GIT_AUTHOR_DATE="2000-01-01T00:00:00Z", GIT_COMMITTER_DATE="2000-01-01T00:00:00Z")
    return subprocess.run(["git", "commit-tree", tree], cwd=trees.repo, env=env, check=True, capture_output=True,
                          input=b"renamed\n").stdout.decode().strip()


# --------------------------------------------------------------------------------------------
# Commands

def kind_of(name):
    """A name's shape, in its gr spelling."""
    if "." in name:
        return "gr.x"
    if name.startswith("IX_"):
        return "GR_x"
    if name.startswith("ix_"):
        return "gr_x"
    return "grX"


SOURCE_ORDER = {"helix": 0, "hl2rp": 1}


def source_title(manifest, key):
    label = manifest["sources"].get(key, key)
    if key == "helix":
        return f"Helix ({label})"
    if key == "hl2rp":
        return f"The HL2RP schema ({label})"
    return f"Plugin {key.split(':', 1)[1]} ({label})"


def cmd_changed(args):
    """The upstream names we've changed, by upstream, each with where it is defined here."""
    manifest = load_manifest()
    facts = our_facts(args.root)
    prov = Provenance(facts, manifest)
    wanted = {n for n, k in prov.kind.items() if k == CHANGED or args.ours and k == OURS}
    if args.json:
        print(json.dumps({to_gr(n): {"kind": prov.kind[n], "upstream": prov.sources(n),
                                     "here": [f"{p}:{l}" for p, l in facts.def_sites.get(n, [])],
                                     **({"removed": True} if n in prov.removed else {})}
                          for n in sorted(wanted)}, indent=1))
        return 0
    groups = defaultdict(list)
    for name in wanted:
        sources = prov.sources(name)
        groups[sources[0] if sources else "ours"].append(name)
    for key in sorted(groups, key=lambda k: (k == "ours", SOURCE_ORDER.get(k, 2), k)):
        title = "Ours: names no upstream has" if key == "ours" else source_title(manifest, key)
        print(f"{title}: {len(groups[key])}")
        for name in sorted(groups[key], key=lambda n: (kind_of(n), to_gr(n).lower())):
            sites = facts.def_sites.get(name, [])
            where = "no longer defined here" if name in prov.removed else \
                f"{sites[0][0]}:{sites[0][1]}" + (f" (+{len(sites) - 1})" if len(sites) > 1 else "") if sites else ""
            print(f"  {to_gr(name):48} {where}")
    counts = defaultdict(int)
    for kind in prov.kind.values():
        counts[kind] += 1
    upstream = counts[CHANGED] + counts[UNTOUCHED]
    print(f"names: {counts[CHANGED]} of the {upstream} upstream names here changed, {counts[UNTOUCHED]} untouched; "
          f"{counts[OURS]} names are ours" + ("" if args.ours else " (--ours lists them)")
          + "; `harness/names.py explain <name> --diff` shows how one differs")
    return 0


def cmd_inventory(args):
    manifest = load_manifest()
    facts = our_facts(args.root)
    prov = Provenance(facts, manifest)
    if args.json:
        print(json.dumps({to_gr(n): {"kind": prov.kind[n], "upstream": prov.sources(n)}
                          for n in sorted(prov.kind)}, indent=1))
        return 0
    counts = defaultdict(lambda: defaultdict(int))
    for name, kind in prov.kind.items():
        counts[kind_of(name)][kind] += 1
        counts["all"][kind] += 1
    print(f"{'':6} {'ours':>6} {'changed':>8} {'untouched':>10}")
    for kind in ("gr.x", "grX", "gr_x", "GR_x", "all"):
        c = counts[kind]
        print(f"{kind:6} {c[OURS]:6} {c[CHANGED]:8} {c[UNTOUCHED]:10}")
    return 0


def cmd_checklist(args):
    """Fills UPSTREAM.md's checklist in from the code; with a system, lists what's left there."""
    _, code, texts = read_tree(args.root)
    checklist = Checklist(texts[CHECKLIST_FILE], code, load_manifest())
    if not args.system:
        filled = checklist.filled()
        changed = sum(a != b for a, b in zip(checklist.text.split("\n"), filled.split("\n")))
        (Path(args.root) / CHECKLIST_FILE).write_text(filled)
        # the total is only printed: a row of it in the file would conflict between any two branches that touch gears/
        left, had, _ = (sum(n) for n in zip(*(checklist.lines(files) for files in checklist.files.values())))
        print(f"names: {changed} row(s) of {CHECKLIST_FILE}'s checklist brought up to date; in all of gears/, "
              f"{left:,} of Helix's {had:,} lines of code are left")
        return 0
    titles = [title for title in checklist.files if args.system.lower() in title.lower()]
    if not titles:
        print(f"no system called {args.system}; they are: " + "; ".join(checklist.files))
        return 1
    for title in titles:
        files = checklist.files[title]
        print("{}: {:,} of Helix's {:,} lines of code are still here, beside {:,} of ours"
              .format(title, *checklist.lines(files)))
        for rel in files:
            print("  {:58} {:5,} of {:5,}   {:4,} ours".format("gears/" + rel, *checklist.lines([rel])))
        for kind, names in checklist.names(title).items():
            said = "still Helix's" if kind == UNTOUCHED else kind
            print(f"  names {said} ({len(names)}): " + (", ".join(names) or "none"))
    return 0


def cmd_rename(args):
    changed, moves = rename_tree(args.root, dry=args.dry_run)
    for old, new in moves:
        print(f"move {old} -> {new}")
    print(f"names: {len(changed)} file(s) {'would change' if args.dry_run else 'changed'}, "
          f"{len(moves)} file(s) or folder(s) {'would move' if args.dry_run else 'moved'}")
    return 0


def upstream_clones(cache):
    cache = Path(cache).expanduser()
    helix, hl2rp = cache / "helix", cache / "helix-hl2rp"
    for path, url in ((helix, "https://github.com/nebulouscloud/helix"),
                      (hl2rp, "https://github.com/nebulouscloud/helix-hl2rp")):
        if not path.is_dir():
            subprocess.run(["git", "clone", "-q", url, str(path)], check=True)
    return helix, hl2rp


def cmd_explain(args):
    manifest = load_manifest()
    facts = our_facts(args.root)
    prov = Provenance(facts, manifest)
    _, sources = build_baseline(*upstream_clones(args.cache))
    for asked in args.names:
        name = to_ix(asked)
        if name not in prov.kind:
            parts = name.split(".")
            found = next((".".join(parts[:k]) for k in range(len(parts) - 1, 1, -1) if ".".join(parts[:k]) in prov.kind), None)
            print(f"{asked}: not a name here" + (f"; it is part of {to_gr(found)}" if found else ""))
            continue
        kind = prov.kind[name]
        print(f"== {to_gr(name)}: {kind}" + (", no longer defined here" if name in prov.removed else ""))
        theirs = []
        for key, (label, f) in sources.items():
            if name in f.present or name in f.defs:
                print(f"   upstream: {label}, as {name}" + (f" ({len(f.defs[name])} definition(s))" if f.defs.get(name) else ", mentioned only"))
                theirs += [(f"{label} {site[0]}:{site[1]}", raw) for site, raw in zip(f.def_sites.get(name, []), f.raw.get(name, []))]
        ours = list(zip(facts.def_sites.get(name, []), facts.raw.get(name, [])))
        for site, _ in ours:
            print(f"   here: {site[0]}:{site[1]}")
        if kind != CHANGED or not args.diff:
            continue
        a = [line for _, raw in theirs for line in display_lines(raw) + ["--"]]
        b = [line for _, raw in ours for line in display_lines(raw) + ["--"]]
        diff = list(difflib.unified_diff(a, b, "upstream", "here", n=2, lineterm=""))
        print("\n".join("   " + line for line in diff[:args.lines]))
        if len(diff) > args.lines:
            print(f"   ... {len(diff) - args.lines} more diff lines")
    return 0


def cmd_check(args):
    findings = check_tree(Path(args.root))
    if args.json:
        print(json.dumps(findings))
    else:
        for f in findings:
            print(f"{f['path']}:{f['line']}: {f['severity']}: {f['message']}")
    return 1 if any(f["severity"] == "error" for f in findings) else 0


def in_place_refusals(branches):
    """Why --in-place may not move each branch. It moves a local branch that no checkout has out, and only one
    that matches the branch it pushes to: the force-push that follows a rewrite then replaces only the commits
    the rewrite copied, never ones a stale local branch lacks."""
    checked_out, path = {}, None
    for line in git("worktree", "list", "--porcelain").split("\n"):
        if line.startswith("worktree "):
            path = line[len("worktree "):]
        elif line.startswith("branch "):
            checked_out[line[len("branch "):]] = path
    refusals = []
    for branch in branches:
        ref = f"refs/heads/{branch}"
        local = git("rev-parse", "--verify", "--quiet", f"{ref}^{{commit}}", check=False).strip()
        if not local:
            refusals.append(f"{branch}: no local branch by that name; name the local branch (not origin/...)")
            continue
        if ref in checked_out:
            refusals.append(f"{branch}: checked out in {checked_out[ref]}; switch that checkout away first "
                            "(git switch --detach)")
            continue
        upstream = git("rev-parse", "--verify", "--quiet", "--symbolic-full-name", f"{ref}@{{upstream}}",
                       check=False).strip()
        if not upstream and git("rev-parse", "--verify", "--quiet", f"refs/remotes/origin/{branch}",
                                check=False).strip():
            upstream = f"refs/remotes/origin/{branch}"
        if not upstream:
            continue
        ahead, behind = git("rev-list", "--left-right", "--count", f"{ref}...{upstream}").split()
        if ahead != "0" or behind != "0":
            name = upstream.removeprefix("refs/remotes/")
            refusals.append(f"{branch}: {ahead} commit(s) not on {name} and {behind} on it not here; push or pull "
                            "first, so the force-push after the rewrite replaces only what it rewrote")
    return refusals


def cmd_rewrite(args):
    if args.in_place:
        refusals = in_place_refusals(args.branches)
        if refusals:
            for line in refusals:
                print(line)
            print("nothing rewritten")
            return 1
    tips, problems = rewrite(REPO, args.branches, args.onto)
    for branch, lines in problems.items():
        for line in lines:
            print(f"{branch}: {line}")
    for branch, new in tips.items():
        if args.to:
            ref = f"refs/heads/{args.to}{branch.split('/', 1)[1] if branch.startswith('origin/') else branch}"
            git("update-ref", ref, new, "")
            print(f"{branch} -> {ref[len('refs/heads/'):]} at {new[:10]}")
        elif args.in_place:
            old = git("rev-parse", branch).strip()
            git("update-ref", f"refs/heads/{branch}", new, old)
            print(f"{branch} moved to {new[:10]} (was {old[:10]})")
        else:
            print(f"{branch} -> {new}")
    return 1 if any(b not in tips for b in args.branches) else 0


def cmd_baseline(args):
    our_facts(REPO)              # the lowercased names, as the comparison reads them
    manifest, _ = build_baseline(*upstream_clones(args.cache))
    MANIFEST.write_text(json.dumps(manifest, indent=0, sort_keys=True) + "\n")
    print(f"names: {len(manifest['names'])} upstream names from {len(manifest['sources'])} sources "
          f"-> {MANIFEST.relative_to(REPO)}")
    return 0


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = p.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("changed", help="the upstream names we've changed, and where each is defined here")
    s.add_argument("--root", default=str(REPO))
    s.add_argument("--ours", action="store_true", help="also list the names no upstream has")
    s.add_argument("--json", action="store_true")
    s.set_defaults(func=cmd_changed)
    s = sub.add_parser("inventory", help="every name: ours, changed or untouched")
    s.add_argument("--root", default=str(REPO))
    s.add_argument("--json", action="store_true")
    s.set_defaults(func=cmd_inventory)
    s = sub.add_parser("checklist", help="bring UPSTREAM.md's checklist up to date, or list what's left in a system")
    s.add_argument("system", nargs="?", help="a system's title there, or part of it")
    s.add_argument("--root", default=str(REPO))
    s.set_defaults(func=cmd_checklist)
    s = sub.add_parser("explain", help="why a name is ours, changed or untouched")
    s.add_argument("names", nargs="+", help="names, spelled gr or ix")
    s.add_argument("--root", default=str(REPO))
    s.add_argument("--cache", default="~/.cache/gr-namespace")
    s.add_argument("--diff", action="store_true", help="show how a changed name differs from upstream's")
    s.add_argument("--lines", type=int, default=40)
    s.set_defaults(func=cmd_explain)
    s = sub.add_parser("rename", help="move every ix name to gr")
    s.add_argument("--root", default=str(REPO))
    s.add_argument("--dry-run", action="store_true")
    s.set_defaults(func=cmd_rename)
    s = sub.add_parser("check", help="what rename would change, as lint findings (harness/gw lint runs it)")
    s.add_argument("--root", default=str(REPO))
    s.add_argument("--json", action="store_true")
    s.set_defaults(func=cmd_check)
    s = sub.add_parser("rewrite", help="rewrite branches' commits through rename, onto a commit that has it")
    s.add_argument("branches", nargs="+", help="the branches of one stack, or unrelated ones")
    s.add_argument("--onto", required=True, help="the commit with the rename (main, once it has merged)")
    where = s.add_mutually_exclusive_group()
    where.add_argument("--to", metavar="PREFIX", help="make new branches PREFIX<branch>, leaving the originals")
    where.add_argument("--in-place", action="store_true", help="move each local branch to its rewrite")
    s.set_defaults(func=cmd_rewrite)
    s = sub.add_parser("baseline")
    s.add_argument("--cache", default="~/.cache/gr-namespace")
    s.set_defaults(func=cmd_baseline)
    args = p.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
