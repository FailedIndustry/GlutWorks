"""Generate SRCDS and Gears settings from the same manifest the forum publishes."""
import argparse
import json
import os
import re
from pathlib import Path
from urllib.parse import urlparse

parser = argparse.ArgumentParser()
parser.add_argument("game", type=Path, help="garrysmod directory of a stopped server")
parser.add_argument("play_url")
args = parser.parse_args()
url = urlparse(args.play_url)
if url.scheme not in ("https", "http") or not url.hostname:
    parser.error("a full forum URL is required")

manifest = Path(__file__).resolve().parents[1] / "harness/addons.json"
ids = [item["id"] for item in json.loads(manifest.read_text()) if item["required"]]
if not ids or len(set(ids)) != len(ids) or not all(re.fullmatch(r"[0-9]+", wid) for wid in ids):
    raise ValueError("required Workshop IDs must be unique decimal strings")

def write(relative, contents):
    path = args.game / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(".gw-tmp")
    temporary.write_text(contents)
    os.replace(temporary, path)

server_ids = [f'  "{index}" {{ "wsid" "{wid}" }}' for index, wid in enumerate(ids, 1)]
write("cfg/srcds_workshop_ids.txt", '\n'.join(['"glutworks"', "{", *server_ids, "}", ""]))
write("lua/autorun/server/glutworks_workshop.lua",
      ''.join(f'resource.AddWorkshop("{wid}")\n' for wid in ids))
relative = "data/gears/glutworks/config.txt"
# The engine saved under data/helix until it was renamed (Helix to Gears, 2026-11), and the schema's folder was
# ixhl2rp until it took the server's name. The engine carries both over when it next starts, keeping the file written
# here (written just before, so the newest), so the settings start from the first of these that exists.
existing = next((args.game / path for path in (relative, "data/gears/ixhl2rp/config.txt", "data/helix/ixhl2rp/config.txt")
                 if (args.game / path).exists()), args.game / relative)
settings = json.loads(existing.read_text()) if existing.exists() else [{}]
if not isinstance(settings, list) or len(settings) != 1:
    raise ValueError(f"unexpected Gears config format in {existing}")
if settings[0] == []:  # Garry's Mod serializes an empty Lua table as an array.
    settings[0] = {}
settings[0].update(communityURL=args.play_url, communityText="GlutWorks forum")
write(relative, json.dumps(settings) + "\n")
