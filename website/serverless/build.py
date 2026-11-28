"""Build the one-command template using the Python standard library."""
import base64
import gzip
import hashlib
import html
import json
import re
import textwrap
from pathlib import Path

src = Path(__file__).resolve().parent
root = src.parents[1]


def page(name):
    raw = (src.parent / "content" / (name + ".md")).read_text()
    raw = raw.replace("{{connect}}", "The game server address will appear here when the server opens.")
    raw = html.escape(raw)
    raw = re.sub(r"\*\*(.*?)\*\*", r"<strong>\1</strong>", raw)
    raw = re.sub(r"`([^`]+)`", r"<code>\1</code>", raw)
    raw = re.sub(r"\[([^\]]+)\]\((/[a-z0-9/-]+)\)", r'<a href="\2">\1</a>', raw)
    for old, new in {"announcements": "announcements", "player-help": "help",
                     "community-events": "community", "city-bulletin": "bulletin"}.items():
        raw = raw.replace(f'href="/c/{old}"', f'href="/board?id={new}"')
    return "\n".join("<h2>" + p[3:] + "</h2>" if p.startswith("## ") else "<p>" + p + "</p>"
                     for p in raw.strip().split("\n\n"))


files = {name: [mime, (src / name).read_text()] for name, mime in {
    "index.html": "text/html; charset=utf-8", "forum.css": "text/css", "forum.js": "text/javascript"}.items()}
# Publish immutable asset names so a cached document always loads its matching UI.
for asset in ("forum.css", "forum.js"):
    mime, contents = files.pop(asset)
    digest = hashlib.sha256(contents.encode()).hexdigest()[:12]
    versioned = asset.replace(".", f"-{digest}.", 1)
    files[versioned] = [mime, contents]
    files["index.html"][1] = files["index.html"][1].replace("/" + asset, "/" + versioned)
addons = [{"id": r["id"], "title": r["title"]} for r in json.loads((root / "harness/addons.json").read_text()) if r["required"]]
files["config.json"] = ["application/json", json.dumps({"addons": addons, "pages": {"play": page("start"), "handbook": page("handbook")}})]
bundle = base64.b64encode(gzip.compress(json.dumps(files).encode(), mtime=0)).decode()
install = (src / "install.py").read_text().replace("__BUNDLE__", bundle)
template = (src / "stack.yaml.in").read_text().replace("__API__", textwrap.indent((src / "api.py").read_text(), " " * 10))
template = template.replace("__INSTALL__", textwrap.indent(install, " " * 10)).replace("__REV__", hashlib.sha256(install.encode()).hexdigest())
if len(template.encode()) > 51200:
    raise SystemExit("Template exceeds the direct CloudFormation body limit")
(root / "infrastructure/serverless-forum.yaml").write_text(template)
print(f"Forum template: {len(template.encode())} bytes, {len(addons)} required addons")
