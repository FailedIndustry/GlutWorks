#!/usr/bin/env python3
"""Names show what's ours: `gr` for what the team wrote or changed, `ix` for what it hasn't.

The unit is the name: a library, function or field under `ix.`, or a string-like name
starting `ix_` or `ix` and a capital (a net message, panel, font, hook or timer identifier,
convar, concommand, entity class, table, entity field). A name that the upstreams in
UPSTREAM.md don't have is ours. A name they have is ours once its definition here differs
from theirs, ignoring whitespace, comments and the renames themselves (`ix` to `gr`, and
Helix to Gears). Everything else keeps `ix`.

    harness/names.py rename [--root DIR]      move every name to its prefix (idempotent)
    harness/names.py explain NAME...          why a name is ours or upstream's, with the diff
    harness/names.py inventory [--json]       counts and lists by kind and provenance
    harness/names.py baseline                 rebuild harness/names-upstream.json from the pins
    harness/names.py rewrite BRANCH... --onto C [--to PREFIX | --in-place]
                                              rewrite branches' commits through `rename`; --in-place
                                              moves only local branches no checkout has out that
                                              match the branches they push to

`harness/gw lint` runs the same analysis: an `ix` name upstream doesn't have is an error, an
`ix` name whose definition now differs from upstream's is a warning. `rename` fixes both.
"""

import argparse
import difflib
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
MANIFEST = HERE / "names-upstream.json"

# Where our code lives, relative to a checkout. Documentation Lua (stubs for ldoc) is not code.
CODE_ROOTS = ("gears", "ixhl2rp", "harness/addon")
NOT_CODE = ("gears/docs/",)
# Text outside the Lua that names things and is renamed with it.
TEXT_FILES = ("AGENTS.md", "UPSTREAM.md", "README.md", "t3.json")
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

# A string-like name: ix_ then anything, or ix then a capital. The prefix alone (`ix`, `ix_`) is
# not a name.
STRING_NAME = re.compile(r"\b(ix|gr)(_[A-Za-z0-9_]+|[A-Z][A-Za-z0-9_]*)")
# Either, in free text; a chain's members are part of it, not names of their own.
TEXT_NAME = re.compile(r"(?<![\w.])(?:ix|gr)(?P<chain>(?:\.[A-Za-z_][A-Za-z0-9_]*)+)|\b(?:ix|gr)(?:_[A-Za-z0-9_]+|[A-Z][A-Za-z0-9_]*)")
# A string literal that starts names built by concatenation: "ix_station_" .. id
PREFIX_LITERAL = re.compile(r"(ix|gr)(_[A-Za-z0-9_]*|[A-Z][A-Za-z0-9_]*)")
# A dotted chain in text: ix.a.b.c
TEXT_CHAIN = re.compile(r"(?<![\w.])(ix|gr)((?:\.[A-Za-z_][A-Za-z0-9_]*)+)")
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
    """The ix form of a name in either form: gr.a -> ix.a, gr_a -> ix_a, grA -> ixA."""
    if name == "gr":
        return "ix"
    if name.startswith("gr") and len(name) > 2 and (name[2] in "._" or name[2].isupper()):
        return "ix" + name[2:]
    return name


def to_form(name, prefix):
    """The name (in either form) with the given prefix, "ix" or "gr"."""
    base = to_ix(name)
    return prefix + base[2:] if base.startswith("ix") else base


ENGINE_WORDS = (("gears", "helix"), ("Gears", "Helix"), ("GEARS", "HELIX"))


def neutral_name(text):
    """One identifier with the rename undone: the library root `gr` is `ix`."""
    return "ix" if text == "gr" else neutral(text)


def neutral(text):
    """Text with the renames undone, for comparing with upstream: gr back to ix, Gears to Helix."""
    text = re.sub(r"\bgr(?=[._]|[A-Z])", "ix", text)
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
        for t in self.toks[a:b]:
            if t.kind == "str":
                out.append(repr(neutral(string_body(t)[1])))
            elif t.kind == "op" or (t.kind == "kw" and t.text in OP_SYNONYMS):
                out.append(OP_SYNONYMS.get(t.text, t.text))
            elif t.kind in ("name", "kw"):
                out.append(neutral_name(t.text))
            else:
                out.append(t.text)
        return " ".join(out)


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
        self.prefixes = set()                # string literals used as name prefixes ("ix_station_" ..)
        self.dynamic = set()                 # chains used as values: indexed, iterated, passed, objects
        self.raw = defaultdict(list)         # name -> [source of each definition], for `explain`
        self.keyed = set()                   # T.Key named as T["Key"] or (T, "Key")

    def merge(self, other):
        for k, v in other.defs.items():
            self.defs[k].extend(v)
        for k, v in other.def_sites.items():
            self.def_sites[k].extend(v)
        self.tables |= other.tables
        self.present |= other.present
        self.methods |= other.methods
        self.prefixes |= other.prefixes
        self.dynamic |= other.dynamic
        self.keyed |= other.keyed
        for k, v in other.raw.items():
            self.raw[k].extend(v)


def _line(code, tok):
    return code.src.count("\n", 0, tok.s) + 1


def _plain_init(code, i, names):
    """End index (the closing }) when the statement at i is `T = T or {}` exactly, else None."""
    _, j = code.chain_at(i)
    if not code.is_op(j, "="):
        return None
    t = code.tok(j + 1)
    if t is None or t.kind != "name":
        return None
    names2, k = code.chain_at(j + 1)
    if names2 == names and code.is_kw(k, "or") and code.is_op(k + 1, "{") and code.is_op(k + 2, "}"):
        nxt = code.tok(k + 3)
        if not (nxt is not None and nxt.kind == "op" and nxt.text in ("..", ".", "[", ":", "(")):
            return k + 2
    return None


def twin_end(code, i, names):
    """When the statement at i is a gr table made beside the ix one (`gr.T = gr.T or {}` right
    after the statement that makes ix.T, or after another such twin), the index of its last
    token; else None."""
    if names[0] != "gr":
        return None
    end = _plain_init(code, i, names)
    if end is None:
        return None
    target = ["ix"] + names[1:]
    # walk back over the statements just before: twins, then the ix statement
    k = i
    while True:
        prev_start = _statement_before(code, k)
        if prev_start is None:
            return None
        pnames, _ = code.chain_at(prev_start)
        if pnames[0] == "gr" and _plain_init(code, prev_start, pnames) == k - 1:
            k = prev_start
            continue
        if pnames[0] == "ix" and len(pnames) <= len(target) and target[:len(pnames)] == pnames:
            return end
        return None


def _statement_before(code, i):
    """Start of the assignment statement that ends right before token i, if its target is a
    chain rooted at ix or gr."""
    for p in range(i - 1, -1, -1):
        t = code.toks[p]
        if t.kind == "name" and t.text in ("ix", "gr") and code.starts_chain(p):
            _, j = code.chain_at(p)
            if code.is_op(j, "=") and code.skip_expr(j + 1) == i:
                return p
    return None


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

    twins = set()
    members = set()      # tokens that are members of an ix chain, not names of their own
    self_init = {}       # RHS start -> target chain, for T = T or {...}
    for i, t in enumerate(toks):
        if i in members:
            continue
        if t.kind == "name" and t.text in ("ix", "gr") and code.starts_chain(i):
            names, j = code.chain_at(i)
            members.update(range(i + 1, j))
            tend = twin_end(code, i, names)
            if tend is not None:
                twins.update(range(i, tend + 1))
                members.update(range(i, tend + 1))
                continue
            names = [to_ix(names[0])] + names[1:]
            for k in range(2, len(names) + 1):
                facts.present.add(".".join(names[:k]))
            chain = ".".join(names)
            prev = code.tok(i - 1)
            if prev is not None and prev.kind == "kw" and prev.text == "function" and len(names) >= 2:
                end = code.match.get(i - 1, len(toks) - 1)
                if code.is_op(j, ":"):
                    facts.methods.add(chain)
                    facts.dynamic.add(chain)
                    continue
                facts.defs[chain].append(code.norm(i - 1, end + 1))
                facts.def_sites[chain].append((path, _line(code, t)))
                facts.raw[chain].append(code.text(i - 1, end))
                continue
            _value_use(code, i, j, chain, self_init, facts)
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
                if tnames[0] != "ix" or ta in twins:
                    continue
                tchain = ".".join(tnames)
                if n >= len(exprs):
                    rhs, raw = "nil", "nil"
                    a = b = None
                else:
                    a, b = exprs[n]
                    rhs = code.norm(a, b)
                    raw = code.text(a, max(a, b - 1))
                    self_init[a] = tchain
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
                continue                         # "ix_station_" .. id: a prefix, below
            for m in TEXT_NAME.finditer(body):
                if m.group("chain"):
                    parts = ["ix"] + m.group("chain")[1:].split(".")
                    for k in range(2, len(parts) + 1):
                        facts.present.add(".".join(parts[:k]))
                else:
                    facts.present.add(to_ix(m.group()))
    # String literals followed by `..` that end in a name prefix ("ix_station_" .. id).
    for i, t in enumerate(toks):
        if t.kind == "str" and code.is_op(i + 1, ".."):
            body = string_body(t)[1]
            if PREFIX_LITERAL.fullmatch(body):
                facts.prefixes.add(to_ix(body))
    _string_definitions(code, facts)
    return facts, code


def keyed_member(code, j):
    """The string key after a table at j, for T["Key"] and the harness's Replace(x, T, "Key", f):
    both name T.Key. (key, index after it) or (None, j)."""
    if code.is_op(j, "[") and code.tok(j + 1) is not None and code.tok(j + 1).kind == "str" and code.is_op(j + 2, "]"):
        key = string_body(code.tok(j + 1))[1]
        if _NAME.fullmatch(key):
            return key, j + 3
    if code.is_op(j, ",") and code.tok(j + 1) is not None and code.tok(j + 1).kind == "str":
        key = string_body(code.tok(j + 1))[1]
        if _NAME.fullmatch(key) and code.is_op(j + 2, (",")) or _NAME.fullmatch(key) and code.is_op(j + 2, ")"):
            return key, j + 2
    return None, j


def _value_use(code, i, j, chain, self_init, facts):
    """Records the chain as used as a value that keeps a table whole (its members can't move to
    a gr table beside it): indexed by a computed key, used as an object (T:m()), passed to a
    call, assigned or returned. A test of it (if (T), T and T.f) is no such use, nor is
    T["Key"] or Replace(x, T, "Key", f), which name T.Key."""
    nxt, prev = code.tok(j), code.tok(i - 1)
    key, _ = keyed_member(code, j)
    if key is not None:
        facts.keyed.add(chain + "." + key)
        if code.is_op(j, "["):
            return
    if nxt is not None and (nxt.kind == "str" or nxt.kind == "op" and nxt.text in ("(", "{")):
        return                                   # called
    if nxt is not None and nxt.kind == "op" and nxt.text == "=" and code.starts_chain(i):
        return                                   # assigned
    if nxt is not None and nxt.kind == "op" and nxt.text == ",":
        k = j
        while code.is_op(k, ","):
            k = code.skip_suffixed(k + 1)
        if code.is_op(k, "=") and prev is not None and not (prev.kind == "op" and prev.text in ("(", ",", "=", "{")) \
                and not (prev.kind == "kw" and prev.text in ("return", "in", "local")):
            return                               # a, b = ...: a target
    if self_init.get(i) == chain and code.is_kw(j, "or"):
        return                                   # T = T or {...}
    if nxt is not None and (nxt.kind == "op" and nxt.text in ("[", ":")):
        facts.dynamic.add(chain)
        return
    if key is not None:
        return                                   # Replace(x, T, "Key", f)
    if code.is_kw(j, "and"):
        return                                   # x = T and T.f: T is only tested
    if prev is None:
        return
    if prev.kind == "op" and prev.text == "(":
        before = code.tok(i - 2)
        if before is not None and (before.kind in ("name", "str") or before.kind == "op" and before.text in (")", "]")):
            facts.dynamic.add(chain)             # passed to a call
        return
    if prev.kind == "op" and prev.text in (",", "=", "{") or prev.kind == "kw" and prev.text in ("return", "in"):
        facts.dynamic.add(chain)                 # passed, assigned or returned


def _assignment_targets(code, i, j):
    """When the chain at i..j is an assignment target, ([(index, names)], index of =)."""
    if code.is_op(j, "=") :
        names, _ = code.chain_at(i)
        return [(i, [to_ix(names[0])] + names[1:])], j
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
        tlist.append((k, [to_ix(names[0])] + names[1:] if ce == e else ["?"]))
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
    """(commit, path) where the plugin first entered this repository."""
    for path in (f"ixhl2rp/plugins/{plugin}", f"ixhl2rp/plugins/{plugin}.lua"):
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
            inner = rel[sub.end():] if sub.end() < len(rel) else Path(rel).name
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
    """The manifest: for each upstream source, the names it has and its definitions' digests."""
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
    manifest = {"sources": {}, "names": {}, "tables": set(), "prefixes": set(), "dynamic": set()}
    names = defaultdict(lambda: {"in": [], "defs": []})
    for key, (label, facts) in sources.items():
        manifest["sources"][key] = label
        for name in facts.present | set(facts.defs):
            entry = names[name]
            entry["in"].append(key)
            entry["defs"].extend(digest(d) for d in facts.defs.get(name, []))
        manifest["tables"] |= facts.tables
        manifest["prefixes"] |= facts.prefixes
        manifest["dynamic"] |= facts.dynamic
    manifest["names"] = {k: {"in": v["in"], "defs": sorted(v["defs"])} for k, v in sorted(names.items())}
    for key in ("tables", "prefixes", "dynamic"):
        manifest[key] = sorted(manifest[key])
    return manifest, sources


def load_manifest():
    if not MANIFEST.is_file():
        sys.exit(f"names: {MANIFEST.relative_to(REPO)} is missing; run `harness/names.py baseline`")
    data = json.loads(MANIFEST.read_text())
    for key in ("tables", "prefixes", "dynamic"):
        data[key] = set(data[key])
    return data


# --------------------------------------------------------------------------------------------
# Provenance

OURS, MODIFIED, UPSTREAM = "ours", "modified", "upstream"


class Provenance:
    """The decision for every name our code mentions.

    `kind[name]` is how it came to be: ours (upstream doesn't have it), modified (its definition
    here differs from upstream's) or upstream. `final[name]` is the prefix it carries, "gr" for
    ours and modified, "ix" otherwise, except where a table holds it back (`held`): a member of
    an upstream table that is read by key or used as an object can't move to a gr table beside
    it, and a table that still holds upstream names keeps ix whatever its own definition.
    """

    def __init__(self, ours, manifest):
        self.ours, self.base = ours, manifest
        self.tables = ours.tables | manifest["tables"]
        self.dynamic = ours.dynamic | manifest["dynamic"]
        self.kind, self.final, self.held = {}, {}, {}
        universe = set(ours.present) | set(ours.defs)
        dotted = sorted((n for n in universe if "." in n), key=lambda n: (n.count("."), n))
        for name in sorted(n for n in universe if "." not in n):
            if name != "ix":
                self.kind[name] = self._decide(name)
        for name in dotted:
            if self._is_name(name):
                self.kind[name] = self._decide(name)
        for name, kind in self.kind.items():
            self.final[name] = "ix" if kind == UPSTREAM else "gr"
        self._hold()

    def defined(self, chain):
        entry = self.base["names"].get(chain)
        return bool(self.ours.defs.get(chain)) or bool(entry and entry["defs"]) or chain in self.tables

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
        entry = self.base["names"].get(name)
        if entry is None and name in self.base["tables"]:
            entry = {"defs": []}                 # a table upstream makes inside another's {..}
        if entry is None:
            return OURS
        ours = sorted(digest(d) for d in self.ours.defs.get(name, []))
        if not ours and entry["defs"]:
            return UPSTREAM                      # we removed it: what still says it means upstream's
        if ours != entry["defs"]:
            return MODIFIED
        return UPSTREAM

    def parent(self, name):
        return name.rsplit(".", 1)[0] if "." in name else None

    def _hold(self):
        dotted = sorted((n for n in self.kind if "." in n), key=lambda n: -n.count("."))
        # a table that holds upstream names keeps ix (deepest first, so it propagates up)
        for name in dotted:
            if self.final[name] == "ix":
                p = self.parent(name)
                while p and p != "ix" and p in self.final:
                    if self.final[p] == "gr":
                        self.final[p] = "ix"
                        self.held[p] = f"holds {name}, which is upstream's"
                    p = self.parent(p)
        # a moved name under an upstream table read by key stays ix (shallowest first)
        for name in sorted(dotted, key=lambda n: n.count(".")):
            if self.final[name] != "gr":
                continue
            # any table above that stays ix and is read by key reaches this one through it
            p = self.parent(name)
            while p and p != "ix":
                if self.final.get(p, "ix") == "ix" and p in self.dynamic:
                    self.final[name] = "ix"
                    self.held[name] = f"{p} is read by key or used as an object, so it can't be split"
                    break
                p = self.parent(p)

    @property
    def decisions(self):
        return self.final

    def prefix_of(self, name):
        return self.final.get(name, "ix")

    def resolve_chain(self, parts):
        """The longest name a dotted chain (ix form) starts with, or None."""
        for k in range(len(parts), 1, -1):
            chain = ".".join(parts[:k])
            if chain in self.final:
                return chain
        return None

    def family(self, prefix):
        """(target prefix or None when mixed, members) for a name prefix like ix_station_."""
        in_base = prefix in self.base["prefixes"] or prefix in self.base["names"]
        if not prefix.endswith("_"):
            # a stem with an id after it ("ixAct" .. steamID): a name of its own
            return ("ix" if in_base else "gr"), []
        members = [n for n in self.final if "." not in n and n.startswith(prefix) and n != prefix]
        targets = {self.final[n] for n in members}
        if not members:
            return ("ix" if in_base else "gr"), members
        if len(targets) == 1:
            return targets.pop(), members
        return None, members

    def twins_needed(self):
        """Tables (ix form, "ix" for the root) that keep ix and hold a gr name directly: each
        needs a gr table beside it."""
        need = set()
        for name, prefix in self.final.items():
            if prefix == "gr" and "." in name:
                p = self.parent(name)
                if p == "ix" or self.final.get(p) == "ix":
                    while p:
                        need.add(p)
                        p = self.parent(p)
        return need


def our_facts(root):
    return facts_for(tree_files(root))


# --------------------------------------------------------------------------------------------
# Rename

class Edits:
    def __init__(self, src):
        self.src, self.edits = src, []

    def replace(self, s, e, text):
        if self.src[s:e] != text:
            self.edits.append((s, e, text))

    def insert(self, at, text):
        self.edits.append((at, at, text))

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


def rename_text(text, prov, conflicts, where):
    """Names in free text (comments, strings, docs) moved to their prefix."""
    def one(m):
        if m.group("chain"):
            parts = ["ix"] + m.group("chain")[1:].split(".")
            name = prov.resolve_chain(parts)
            return prov.prefix_of(name) + m.group("chain") if name else m.group(0)
        name = to_ix(m.group(0))
        return prov.prefix_of(name) + m.group(0)[2:] if name in prov.final else m.group(0)
    # "an ixFoo" reads "a grFoo"
    return AN_GR.sub(r"\1\2", TEXT_NAME.sub(one, text))


AN_GR = re.compile(r"\b([Aa])n(\s+[`\"']?gr(?=[._A-Z]))")


LOWER_NAME = re.compile(r"(ix|gr)[a-z][a-z0-9]*")


def lowered_name(prov, body):
    """The name a lowercased string spells ("ixstacksplit" for ixStackSplit: net.Receivers and
    properties.List keep their keys lowercased), when exactly one name lowercases to it."""
    table = getattr(prov, "_lowered", None)
    if table is None:
        table = {}
        for n in prov.final:
            if "." not in n and n[2:3].isupper():
                key = n[2:].lower()
                table[key] = None if key in table else n
        prov._lowered = table
    return table.get(body[2:])


def rename_lua(path, src, prov, conflicts, placed=None):
    """The file with every name at its prefix, and a gr table beside each ix table that holds
    moved names, made where the ix one is made. `placed` collects the twins made."""
    code = Code(path, src)
    ed = Edits(src)
    toks = code.toks
    need = prov.twins_needed()
    members = set()
    twins_here = []
    for i, t in enumerate(toks):
        if i in members:
            continue
        if t.kind == "name" and t.text in ("ix", "gr") and code.starts_chain(i):
            names, j = code.chain_at(i)
            members.update(range(i + 1, j))
            tend = twin_end(code, i, names)
            if tend is not None:
                members.update(range(i, tend + 1))
                s0, e0 = t.s, toks[tend].e
                line_start = src.rfind("\n", 0, s0) + 1
                nl = src.find("\n", e0)
                if src[line_start:s0].strip() == "" and (nl < 0 or src[e0:nl].strip() == ""):
                    ed.replace(line_start, len(src) if nl < 0 else nl + 1, "")
                else:
                    ed.replace(s0, e0, "")
                continue
            parts = ["ix"] + names[1:]
            # tables this statement makes, for the gr tables beside them
            if names[0] == "ix" and code.is_op(j, "=") and code.fdepth[i] == 0 and code.starts_chain(i):
                e = code.skip_expr(j + 1)
                made = [".".join(parts)] if _makes_table(code, j + 1, e, parts) else []
                if made:
                    sub = Facts()
                    _constructor_tables(code, j + 1, e, made[0], sub)
                    made += sorted(sub.tables, key=lambda c: (c.count("."), c))
                made = [m for m in made if m in need]
                if made:
                    twins_here.append((e, i, made))
            key, _ = keyed_member(code, j)
            name = prov.resolve_chain(parts + [key]) if key else None
            name = name or prov.resolve_chain(parts)
            if name is None:
                if names[0] == "gr" and len(names) > 1:
                    conflicts.append(f"{path}:{_line(code, t)}: gr.{'.'.join(names[1:])} names nothing of ours; left as it is")
                continue
            ed.replace(t.s, t.e, prov.prefix_of(name))
        elif t.kind == "name" and STRING_NAME.fullmatch(t.text):
            name = to_ix(t.text)
            if name in prov.final:
                ed.replace(t.s, t.e, prov.prefix_of(name) + t.text[2:])
        elif t.kind == "name" and code.is_op(i - 1, ".") and LOWER_NAME.fullmatch(t.text) \
                and lowered_name(prov, t.text):
            # net.Receivers.ixeditmynotes
            ed.replace(t.s, t.e, prov.prefix_of(lowered_name(prov, t.text)) + t.text[2:])
        elif t.kind == "str":
            off, body = string_body(t)
            if code.is_op(i + 1, "..") and PREFIX_LITERAL.fullmatch(body):
                target, fam = prov.family(to_ix(body))
                if target is None:
                    conflicts.append(f"{path}:{_line(code, t)}: \"{body}\" .. builds names that go both ways: "
                                     + ", ".join(sorted(fam)[:8]) + "; left as it is")
                    continue
                new = target + body[2:]
            elif LOWER_NAME.fullmatch(body) and lowered_name(prov, body):
                new = prov.prefix_of(lowered_name(prov, body)) + body[2:]
            else:
                new = rename_text(body, prov, conflicts, path)
            if new != body:
                ed.replace(t.s + off, t.s + off + len(body), new)
    for e, i, made in twins_here:
        last = toks[e - 1]
        line_start = src.rfind("\n", 0, toks[i].s) + 1
        indent = src[line_start:toks[i].s]
        if indent.strip():
            indent = ""
        for chain in made:
            twin = "gr" + chain[2:]
            ed.insert(last.e, f"\n{indent}{twin} = {twin} or {{}}")
            if placed is not None:
                placed.add(chain)
    for t in code.comments:
        new = rename_text(t.text, prov, conflicts, path)
        if new != t.text:
            ed.replace(t.s, t.e, new)
    return ed.apply()


def entity_moves(paths, prov):
    """(old, new) path pairs for entity files and folders whose class moves."""
    moves = []
    for rel in sorted(paths):
        m = ENTITY_DIR.search(rel)
        if not m or not STRING_NAME.fullmatch(m.group(2)):
            continue
        cls = m.group(2)
        target = prov.prefix_of(to_ix(cls)) + cls[2:]
        if target != cls:
            suffix = ".lua" if rel[m.end(2):].startswith(".lua") else ""
            pair = (rel[:m.start(2)] + cls + suffix, rel[:m.start(2)] + target + suffix)
            if pair not in moves:
                moves.append(pair)
    return moves


def moved_path(rel, moves):
    for old, new in moves:
        if rel == old or rel.startswith(old + "/"):
            return new + rel[len(old):]
    return rel


def rename_files(code, texts, manifest):
    """Every name at its prefix, over a tree given as {path: text}: the code that decides and
    the text that follows it. Returns ({path: new text} for what changed, entity moves,
    conflicts, provenance)."""
    prov = Provenance(facts_for(code), manifest)
    out, conflicts, placed = {}, [], set()
    for rel, src in code.items():
        new = rename_lua(rel, src, prov, conflicts, placed)
        if new != src:
            out[rel] = new
    for rel, src in texts.items():
        new = rename_lua(rel, src, prov, conflicts) if rel.endswith(".lua") else rename_text(src, prov, conflicts, rel)
        if new != src:
            out[rel] = new
    for chain in sorted(prov.twins_needed() - placed):
        conflicts.append(f"{chain} holds moved names but is made nowhere a gr table can be made beside it")
    return out, entity_moves(code, prov), conflicts, prov


def read_tree(root):
    """(bytes, code, text) of the files in a checkout that rename reads: {path: bytes} of all of them,
    {path: text} of the Lua that decides, {path: text} of the rest that follows it."""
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
    code = {rel: read_text_bytes(b) for rel, b in raw.items() if is_code(rel)}
    texts = {}
    for rel, b in raw.items():
        if not is_code(rel):
            try:
                texts[rel] = b.decode("utf-8")
            except UnicodeDecodeError:
                pass
    return raw, code, texts


def rename_tree(root, manifest, dry=False):
    """Moves every name in a checkout to its prefix. Returns (changed files, moves, conflicts, prov)."""
    root = Path(root)
    raw, code, texts = read_tree(root)
    out, moves, conflicts, prov = rename_files(code, texts, manifest)
    if not dry:
        for rel, text in out.items():
            (root / rel).write_bytes(encode_like(raw[rel], text))
        for old, new in moves:
            if (root / old).exists():
                (root / new).parent.mkdir(parents=True, exist_ok=True)
                os.replace(root / old, root / new)
    return sorted(out), moves, conflicts, prov


# --------------------------------------------------------------------------------------------
# Checking a tree: what rename would change, as lint findings

CHANGED_WORD = re.compile(r"(?:ix|gr)\w*(?:\.\w+)*")
TWIN_LINE = re.compile(r"\s*(gr(?:\.\w+)*) = \1 or \{\}\s*")


def _word_name(prov, word):
    """The name (ix form) a word at a changed spot stands for, or None."""
    head, *rest = word.split(".")
    if head in ("ix", "gr"):
        return prov.resolve_chain(["ix"] + rest)
    if LOWER_NAME.fullmatch(head) and lowered_name(prov, head):
        return lowered_name(prov, head)
    name = to_ix(head)
    if name in prov.kind:
        return name
    if name.endswith("_"):
        _, members = prov.family(name)
        return members[0] if members else None
    return None


def _finding(prov, path, line, word, to, there=None):
    """One lint finding for a word rename would move to the prefix `to`."""
    kind = prov.kind.get(_word_name(prov, word))
    there = there or "call it " + to + word[2:]
    if to == "ix":
        severity, why = "error", f"{word} is upstream's and unchanged here"
    elif kind == MODIFIED:
        severity, why = "warning", f"{word} differs from upstream's, so it is ours now"
    else:
        severity, why = "error", f"{word} is ours, a name no upstream has"
    return {"path": path, "line": line, "severity": severity, "message": f"{why}: {there} (harness/names.py rename)"}


def _line_findings(prov, path, number, old, new):
    """Findings for one line rename changes: each word whose prefix it swaps."""
    found, seen = [], set()
    for tag, i1, i2, j1, j2 in difflib.SequenceMatcher(None, old, new, autojunk=False).get_opcodes():
        if tag != "replace":
            continue
        p = i1
        while p > 0 and (old[p - 1].isalnum() or old[p - 1] == "_"):
            p -= 1
        m = CHANGED_WORD.match(old, p)
        if not m or m.group(0) in seen:
            continue
        seen.add(m.group(0))
        found.append(_finding(prov, path, number, m.group(0), "ix" if m.group(0).startswith("gr") else "gr"))
    return found


def check_tree(root, manifest):
    """What `rename` would change in a checkout, as lint findings ({path, line, severity, message}):
    an error for a name of ours spelled ix or an untouched upstream name spelled gr, a warning for an
    upstream name we changed that still says ix, and warnings for docs that disagree with the code."""
    _, code, texts = read_tree(root)
    out, moves, conflicts, prov = rename_files(code, texts, manifest)
    findings = []
    for rel in sorted(out):
        a, b = code.get(rel, texts.get(rel)).split("\n"), out[rel].split("\n")
        lua = rel.endswith(".lua")
        for tag, i1, i2, j1, j2 in difflib.SequenceMatcher(None, a, b, autojunk=False).get_opcodes():
            if tag == "equal":
                continue
            if tag == "insert" and all(TWIN_LINE.fullmatch(l) for l in b[j1:j2]):
                for l in b[j1:j2]:
                    twin = TWIN_LINE.fullmatch(l).group(1)
                    findings.append({"path": rel, "line": max(i1, 1), "severity": "error",
                                     "message": f"ix{twin[2:]} holds names of ours: add `{twin} = {twin} or {{}}` "
                                                "after it (harness/names.py rename)"})
                continue
            if tag == "replace" and i2 - i1 == j2 - j1:
                for k in range(i2 - i1):
                    for f in _line_findings(prov, rel, i1 + k + 1, a[i1 + k], b[j1 + k]):
                        if not lua:
                            f["severity"] = "warning"
                        findings.append(f)
                continue
            findings.append({"path": rel, "line": i1 + 1, "severity": "error" if lua else "warning",
                             "message": "names here aren't at their prefix (harness/names.py rename moves them)"})
    for old, new in moves:
        m = ENTITY_DIR.search(old)
        findings.append(_finding(prov, old, 1, m.group(2), new[m.start(2):m.start(2) + 2], f"its file is {new}"))
    for c in conflicts:
        m = re.match(r"([^:]+):(\d+): (.*)", c)
        findings.append({"path": m.group(1), "line": int(m.group(2)), "severity": "warning", "message": m.group(3)}
                        if m else {"path": ".", "line": 1, "severity": "warning", "message": c})
    return findings


# --------------------------------------------------------------------------------------------
# Rewriting a branch: each commit through `rename`, onto a commit that has it

class GitTrees:
    """Renamed trees of a repository's commits, built from its objects without a checkout."""

    def __init__(self, repo, manifest):
        self.repo, self.manifest = str(repo), manifest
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
        """(tree sha with every name at its prefix, conflicts) for a commit or tree."""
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
        code = {rel: read_text_bytes(b) for rel, b in raw.items() if is_code(rel)}
        texts = {}
        for rel, b in raw.items():
            if not is_code(rel):
                try:
                    texts[rel] = b.decode("utf-8")
                except UnicodeDecodeError:
                    pass
        out, moves, conflicts, _ = rename_files(code, texts, self.manifest)
        if not out and not moves:
            self.renamed[tree] = (tree, conflicts)
            return self.renamed[tree]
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
        self.renamed[tree] = (new_tree, conflicts)
        self.renamed[new_tree] = (new_tree, [])
        return self.renamed[tree]


def rewrite(repo, branches, onto, manifest, log=print):
    """Rewrites each branch's commits (every commit it has that onto lacks, merges included, parents
    first) through `rename`, onto `onto`: commit C becomes rename(merge of rename(C's first parent) ->
    rename(C) into the rewritten first parent, or onto when onto has that parent). C's other parents
    become their rewritten copies; one onto already has is dropped. So a stack kept by merging each
    layer into the one above keeps that shape, and a commit several branches share is rewritten once.
    Returns {branch: new tip} and {branch: conflicts}; nothing is moved."""
    trees = GitTrees(repo, manifest)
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
            r_prev, _ = trees.rename(first)
            r_c, conflicts = trees.rename(c)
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
            final, more = trees.rename(lines[0])
            if conflicts or more:
                problems.setdefault(branch, []).extend(f"{c[:10]}: {x}" for x in conflicts + more)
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
    if "." in name:
        return "dotted"
    if name.startswith("ix_"):
        return "ix_"
    return "ixName"


def cmd_inventory(args):
    manifest = load_manifest()
    facts = our_facts(args.root)
    prov = Provenance(facts, manifest)
    if args.json:
        print(json.dumps({n: {"kind": prov.kind[n], "prefix": prov.final[n], **({"held": prov.held[n]} if n in prov.held else {})}
                          for n in sorted(prov.kind)}, indent=1))
        return 0
    counts = defaultdict(lambda: defaultdict(int))
    for name, kind in prov.kind.items():
        counts[kind_of(name)][kind] += 1
        counts[kind_of(name)]["held"] += name in prov.held
        counts["all"][kind] += 1
        counts["all"]["held"] += name in prov.held
    print(f"{'':8} {'ours':>6} {'modified':>9} {'upstream':>9}  {'held at ix':>10}")
    for kind in ("dotted", "ixName", "ix_", "all"):
        c = counts[kind]
        print(f"{kind:8} {c[OURS]:6} {c[MODIFIED]:9} {c[UPSTREAM]:9}  {c['held']:10}")
    return 0


def cmd_rename(args):
    manifest = load_manifest()
    changed, moves, conflicts, prov = rename_tree(args.root, manifest, dry=args.dry_run)
    for line in conflicts:
        print(line)
    for old, new in moves:
        print(f"move {old} -> {new}")
    print(f"names: {len(changed)} file(s) {'would change' if args.dry_run else 'changed'}, "
          f"{len(moves)} entity file(s) moved, {len(conflicts)} left for a person")
    return 0


def display_lines(raw):
    """A definition as lines of tokens: no comments or spacing, renames undone."""
    code = Code("", raw)
    lines = defaultdict(list)
    for t in code.toks:
        line = raw.count("\n", 0, t.s)
        if t.kind == "str":
            lines[line].append(neutral(t.text))
        elif t.kind in ("op", "kw") and t.text in OP_SYNONYMS:
            lines[line].append(OP_SYNONYMS[t.text])
        else:
            lines[line].append(neutral_name(t.text))
    return [" ".join(v) for _, v in sorted(lines.items())]


def upstream_clones(cache):
    cache = Path(cache).expanduser()
    helix, hl2rp = cache / "helix", cache / "helix-hl2rp"
    for path, url in ((helix, "https://github.com/nebulouscloud/helix"),
                      (hl2rp, "https://github.com/nebulouscloud/helix-hl2rp")):
        if not path.is_dir():
            subprocess.run(["git", "clone", "-q", url, str(path)], check=True)
    return helix, hl2rp


def cmd_explain(args):
    import difflib
    manifest = load_manifest()
    facts = our_facts(args.root)
    prov = Provenance(facts, manifest)
    _, sources = build_baseline(*upstream_clones(args.cache))
    for asked in args.names:
        name = to_ix(asked)
        if name not in prov.kind:
            parts = name.split(".")
            found = prov.resolve_chain(parts) if "." in name else None
            print(f"{asked}: not a name here" + (f"; it is part of {found}" if found else ""))
            continue
        kind, final = prov.kind[name], prov.final[name]
        print(f"== {to_form(name, final)}: {kind}" + (f", held at ix: {prov.held[name]}" if name in prov.held else ""))
        theirs = []
        for key, (label, f) in sources.items():
            if name in f.present or name in f.defs:
                print(f"   upstream: {label}" + (f" ({len(f.defs[name])} definition(s))" if f.defs.get(name) else ", mentioned only"))
                theirs += [(f"{label} {site[0]}:{site[1]}", raw) for site, raw in zip(f.def_sites.get(name, []), f.raw.get(name, []))]
        ours = list(zip(facts.def_sites.get(name, []), facts.raw.get(name, [])))
        for site, _ in ours:
            print(f"   ours: {site[0]}:{site[1]}")
        if kind != MODIFIED or not args.diff:
            continue
        a = [line for _, raw in theirs for line in display_lines(raw) + ["--"]]
        b = [line for _, raw in ours for line in display_lines(raw) + ["--"]]
        diff = list(difflib.unified_diff(a, b, "upstream", "ours", n=2, lineterm=""))
        print("\n".join("   " + line for line in diff[:args.lines]))
        if len(diff) > args.lines:
            print(f"   ... {len(diff) - args.lines} more diff lines")
    return 0


def cmd_check(args):
    findings = check_tree(Path(args.root), load_manifest())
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
    manifest = load_manifest()
    tips, problems = rewrite(REPO, args.branches, args.onto, manifest)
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
    cache = Path(args.cache).expanduser()
    helix, hl2rp = cache / "helix", cache / "helix-hl2rp"
    for path, url in ((helix, "https://github.com/nebulouscloud/helix"),
                      (hl2rp, "https://github.com/nebulouscloud/helix-hl2rp")):
        if not path.is_dir():
            subprocess.run(["git", "clone", "-q", url, str(path)], check=True)
    manifest, _ = build_baseline(helix, hl2rp)
    MANIFEST.write_text(json.dumps(manifest, indent=0, sort_keys=True) + "\n")
    print(f"names: {len(manifest['names'])} upstream names from {len(manifest['sources'])} sources "
          f"-> {MANIFEST.relative_to(REPO)}")
    return 0


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = p.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("rename")
    s.add_argument("--root", default=str(REPO))
    s.add_argument("--dry-run", action="store_true")
    s.set_defaults(func=cmd_rename)
    s = sub.add_parser("inventory")
    s.add_argument("--root", default=str(REPO))
    s.add_argument("--json", action="store_true")
    s.set_defaults(func=cmd_inventory)
    s = sub.add_parser("explain")
    s.add_argument("names", nargs="+")
    s.add_argument("--root", default=str(REPO))
    s.add_argument("--cache", default="~/.cache/gr-namespace")
    s.add_argument("--diff", action="store_true", help="show how a modified name differs")
    s.add_argument("--lines", type=int, default=40)
    s.set_defaults(func=cmd_explain)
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
