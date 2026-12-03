# GlutWorks test harness

One command takes a branch through the finalization process:

```
harness/gw finalize --pr <number>
```

It checks the claims against the PR diff and loads each intended tour before booting the game.
It then runs two stages, shares the packet through the repository (and with this machine's
T3, when it has one) and posts the highlights on GitHub.

1. **Headless stage.** Boots a dedicated server on this checkout with no network, lets Helix
   create a bot character, and runs the checks in `addon/gw_harness/lua/gw_harness/checks/`:
   every plugin loaded, every Lua file compiles (client files included), every item can be
   instanced and spawned, every scripted entity spawns, recipes name real items, stations
   are real entities, plus the behaviour checks each area has added (stacking, crafting,
   stations, survival, schema permissions). It then does the same for the merge-base and
   **fails only on failures the branch introduced**; failures already on the base are
   listed as known. About 40 seconds per boot without the Workshop content, a few minutes
   with it.
2. **Play stage.** In the live session T3 Code started (Sessions, below), where the real
   game client hosts the gamemode as a listen server and T3 Code records the screen, a
   playtest agent (GPT-6.1-Terra through `codex exec`; `--model` and `--effort` change it)
   plays the claims through `harness/gw play ...`, takes screenshots, and reports what
   happened against each one. A Claude model (`--model
   claude-opus-5-5`) runs through `claude -p` instead, allowed only `harness/gw play ...` and reading its
   screenshots. It is billed to `ANTHROPIC_API_KEY` if set, else to the `ant` CLI's
   sign-in (`ant auth login`, an API organization), else to the machine's Claude Code
   login; the first two run `--bare`, without the machine's own hooks or `CLAUDE.md` files.
   The run's cost is printed and kept in the session folder's `playtest.json`. Without a
   live session (finalize run from a plain shell) the play stage is reported as not run.

The verdict (`pass`, `fail`, or `blocked` when nothing could be judged) is posted as the
commit status `gw/finalize` on the head commit, for example `130 checks pass · playtest
pass`. A failure to post it is a warning. The rest is written into the pull request body
between two markers, replacing the previous run, and it is short on purpose:

- one short video: a captioned clip for each highlight the playtest marked, joined into a reel,
- one screenshot and one sentence for each claim the playtest saw (eight at most), and the
  claims it did not show,
- blockers, if any, and the playtester's notes, collapsed.

The full check list, the playtest agent's whole report, every screenshot and the whole
session recording stay in `.gw/` (the session folder) on the machine that ran it. The part of the PR body above
the markers is the author's: a few lines saying what the change does, nothing else.

The playtest shows what happened; it does not direct the work. Its verdict is `fail` only
for a **blocker**: one of the specific things the change is meant to do cannot be done,
damages the player's items, money or character, or raises a Lua error. Everything else it
says is a **note**: a suggestion about wording or visuals, something outside the change, or
simply a mistake by the playtester. What to do about a blocker or a note, and whether to do
anything, is the author's decision. Opening an issue (`gh issue create`) instead of fixing
it in the same PR is always an option.

`--skip-play` runs stage 1 only. `--dry-run` builds the report and prints the commit
status but uploads, edits and posts nothing. Without `--pr` the report is left in
`.gw/report.md`. When the newest session is a person's, recorded at the current commit, it
is the playtest: `finalize` uses its marks instead of starting the agent. Other checkouts
can run their own play stage at the same time.

## Claims and the packet

The author describes the change as a few claims in `.gw/claims.json` (or `--claims
<file>`):

```json
{
  "summary": "optional: a few lines on what the change does",
  "claims": [
    { "tour": "trade-in-world", "title": "Trade in world",
      "statement": "Trading happens beside the vendor; choosing a row trades one unit.",
      "paths": ["ixhl2rp/plugins/vendorpanel/"] }
  ]
}
```

Give each PR claim a title, an observable statement and repo-relative paths that match
the committed PR diff. A player-facing claim's `tour` is its stable ID. Commit
`harness/addon/gw_harness/lua/gw_harness/tours/<id>.lua` with that name. Start from
[the wound tour](addon/gw_harness/lua/gw_harness/tours/localized-wound-animation.lua).
The file returns a table of short `steps`, each giving an action and what to look for.
Optional `setup(player)` prepares the scene and may return a function to restore it.
Use Lua 5.1 syntax in these files and access game APIs inside setup or cleanup. Preflight
loads the table with LuaJIT or Lua 5.1. It leaves the actual setup to the game.

Omit `tour` for documents and tooling. If a claim changes gamemode Lua but has no
player-visible outcome, use `"tour": false`. Finalize flags an unclassified game claim.
Their IDs default to a slug of the title. An explicit `id` still works, including for
older claims that already have a matching tour. Local exploratory play can use
`--focus "<text>"` without a claims file.

**Play this** in the T3 Packet tab starts a fresh session with `session run --claim <id>`.
When the character loads, the harness starts that tour. In an existing session, enter
`/Tour <id>` in chat. Use `/Tour next`, `/Tour back` and `/Tour stop`. The playtest
agent gets the same commands. A recorded mark in a selected claim session defaults to that claim.

The playtest agent is given the claims and reports each highlight and blocker against a
claim id. A highlight that names no claim becomes a note with its evidence. Marks made in
the session (below) go the same way: a mark naming a claim is evidence on it (a clip of
exactly its range, its screenshot, or for a moment without one the recording's frame at
that moment, captioned with its note) and makes the claim `seen`; any other mark is a
note with that evidence. A person's session sets `status.playtest.by` to `person`.

The packet has no place yet for some of what a mark records, so it is left out rather
than given new fields: a mark's `region`, who made each mark or note (only the session as a
whole is `by` a person or an agent), a caption on a clip, and the moment an image was taken
in the recording. The session folder's `marks.jsonl` keeps all of it.

`harness/gw packet` (run by `finalize`) takes the play results from the live session, else
from the newest session folder in `sessions/` that became ready, and assembles
`.gw/packet/`: `packet.json` with the
revision, status, each claim's result (`seen`, `not-seen` when a blocker names it,
`untested` otherwise), evidence and paths, plus the screenshots and clips under `media/`,
each named by its SHA-256 and written once. A clip is exactly its `startMs`..`endMs` of the
session recording, in real time and without a caption, so it keeps its hash while that
stretch is unchanged; the recording itself is hashed but not copied. A highlight's clip runs
from its first screenshot to its last, each placed in the recording when it was taken (noted
beside it, in the session folder's `shots/<name>.json`), so a copy of `.gw` builds the same clips
whether or not it kept the files' times. The pull request body is rendered from the packet,
with its reel cut separately, captioned and sped up.

For a PR, finalize first pushes the assembled folder to `refs/packets/<head sha>` on
`origin`, where any machine can take it (Shared packets, under T3 Code below). It then
submits the folder with the thread's T3 CLI (`T3CODE_CLI_PATH`, otherwise `t3` on PATH,
honoring `T3CODE_HOME`) when there is one; without one it says so and carries on. The
receipt confirms the PR, head, seen count and playable count. If the push or the
delivery fails, fix the reported problem and run `harness/gw finalize --pr <number>
--retry-delivery` to publish the saved packet at the same head without repeating either
stage. A dry run keeps all output local. T3’s Guide tab is an optional walkthrough of the code.

**When handing a PR to another thread.** Include the PR URL returned by the forge,
the pushed head SHA, the receipt's seen and playable counts, and the location of the
claims file. Each stack layer has its own branch, base, claims and receipt. The default
`.gw/claims.json` is ignored by Git. A fresh worktree needs access to that file or a
tracked claims file supplied with `--claims <path>`.

If T3 shows Summary with no Packet tab, compare the owner/repository in the T3 PR
header with the canonical PR URL, then check the branch and the host that received the
packet. GitHub redirects old repository names, while T3 keys packets by host, repository
and branch. Open the canonical PR in T3. If a checkout still opens the old name, verify
that both names resolve to the same repository before updating its remote URL. If the
Packet tab opens but a claim lacks **Play this**, check the PR head against the packet
revision and check that the claim in `packet.json` has `"playable": true`. A new head
needs a new packet; on a machine that did not run it, `harness/gw packet pull --pr
<number>` takes the published one. At the same head, a failed delivery can reuse the
saved packet with `--retry-delivery` and the same output directory.

The media is uploaded as GitHub attachments with `gh pr edit --attach`, which uses the token
`gh` is already signed in with and needs gh 2.99 or newer and push access to the repository.
No branch is committed to or pushed; the packet's ref is the one push. With an older gh the report is still written
and the media stays in the session folder for you to drag in.

Before either stage, `finalize` lints the changed files (below) and stops on a syntax error.

## Lint

```
harness/gw lint                  # .lua files the branch changed, about a quarter of a second
harness/gw lint --all            # every tracked .lua file under ixhl2rp/ and harness/
harness/gw lint gears/plugins/doors   # named files or folders: how the rest of gears/ is linted
```

It runs [glualint](https://github.com/FPtje/GLuaFixer) (pinned in `gw`, fetched into the
tools prefix on first use), which understands Garry's Mod Lua. The default set is every
`.lua` file under `ixhl2rp/`, `harness/` and `gears/` that differs from the merge-base with
`origin/main` (`--base` changes it), untracked files included. Each finding is printed as
`path:line: severity: message`.

A syntax error fails the command. Warnings never do, and only the ones on lines the branch
changed are printed; `--all-warnings` shows the rest. `glualint.json` turns off the style
rules that disagree with the Helix style (parentheses around conditions, `!` and `&&`
mixed with `and`, whitespace) and keeps the ones that catch mistakes: unused variables,
shadowing, deprecated calls, empty blocks, duplicate keys.

It also warns when `docs/plugins.md` lacks a row for a plugin (or has one for a plugin that
is gone) and when a hook the project fires is neither Helix's nor in `docs/hooks.lua`.

## Registry dump

```
harness/gw dump                       # build or reuse .gw/registry.json, count per section
harness/gw dump items                 # the IDs in a section
harness/gw dump items metal_scrap     # one entry as JSON; a wrong ID suggests close ones
```

The registry is what the running gamemode holds once bases, plugins and overrides are
applied: plugins, items, recipes, stations, commands, config, factions, classes, flags,
the gamemode's scripted entities and weapons, and which plugins implement each hook. Items,
recipes, stations, plugins and entities carry the `file` they come from; items list the
recipes that require, use as a tool, or produce them.

Building it boots the server in its own sandbox layer (about 15 seconds; it can run while a
headless run of the same checkout does). The file is reused while HEAD is the same and
nothing under `gears/`, `ixhl2rp/` or `harness/addon/` has changed since; `--fresh` boots
anyway. It boots without the Workshop content, which none of these definitions depend on;
`--addons` mounts it. It is the server's view: client-only functions are not in it.

## Setup

```
harness/gw setup     # dedicated server and Workshop content via SteamCMD, glualint, the client's libraries
harness/gw doctor    # what is present and what is missing (--json: [{id, state, detail, fix}])
```

Nothing is installed system-wide and nothing needs root. Everything lives under
`~/.local/share/gw-harness` (see Environment below), about 14 GB with the Workshop content.
The desktop a session plays on, its stream and its recording are T3 Code's, which checks and
installs their tools itself; `setup` and `doctor` cover only what the game needs.

The Workshop content the gamemode expects (models, weapons, PAC3 and so on) is listed in
`addons.json`. `setup` downloads each entry once and both stages mount them read-only.
`required: false` entries are skipped. `GW_NO_ADDONS=1` runs without any of it, which
boots faster; models then render as errors and external weapon classes do not exist, so
use it for a quick loop and not for the final run.

The play stage also needs the Garry's Mod client (Steam app 4000) installed in a Steam
library, and Steam running: the client proves ownership to it. The headless stage needs
neither. From a terminal, with Steam running:

```
steam +app_install 4000
steam +app_set_config 4000 BetaKey x86-64    # the 64-bit branch
```

Use the 64-bit branch. The default 32-bit client idles at 3.3 GB of its 4 GB address
space once the Workshop content is mounted and dies ("failed to lock index buffer") the
first time a menu needs a blur buffer. Run `harness/gw setup` again after switching
branches so the libraries that client needs are collected.

## Isolation

Each checkout gets its own run, keyed by its path, so worktrees can run at the same time.
A run is a bubblewrap sandbox with:

- no network: only its own loopback. The one exception is Steam's local IPC port
  (127.0.0.1:57343), relayed in through a Unix socket in a folder only the sandbox and this
  user can reach, without which the client refuses to start. The relay sets TCP_NODELAY
  (the game's Steam traffic is many small writes; without it the game ran at under a fifth
  of its frame rate), which `doctor` checks. A session run with `--net direct` gives this up
  (see Sessions);
- a copy-on-write view of the game install, discarded at the start of the next run, so
  the SQLite database and data files always start empty;
- the checkout's `gears/` and `ixhl2rp/` mounted read-only over the server's gamemodes
  (the server's own current `base`/`sandbox` are used, not the 2022 copies in this repo;
  `GW_MOUNT=all` mounts those too);
- in a session, only the desktop's X11 socket, bound in at `/tmp/.X11-unix/X0` with
  `DISPLAY` set to that path (never `:0`: with `--net direct` Xlib would find another
  desktop's abstract socket first), and no access to the home directory beyond Steam's own
  folders, read-only, for the real client;
- no sound: no sound cards, and ALSA reads only `alsa.conf`, which defines no device, so the
  game's opens fail at once and it runs silent. Left to the host's configuration, they reached
  for the host's PipeWire, failed, and now and then hung the game's start (`alsa.conf` says why).

Output goes to `.gw/` in the checkout (git-ignored), or `T3CODE_OUTPUT_PATH`.

## Sessions

T3 Code runs a session: it starts a private desktop in its own sandbox (1280x720, every
window fullscreen), streams it to the person playing, records it, and ends it. The harness
only plays the game on it. A session starts from T3 Code, with **Play** (or **Play this** on
a claim), or from an agent's `harness_session_start` tool, which returns the variables to
set for the commands below. A plain shell cannot start one.

T3 Code runs, in the foreground, as its own child:

```
harness/gw session run --by person|agent --net isolated|direct [--claim ID]
```

It boots the dedicated server or the real client (a listen server) in the sandbox above, on
the desktop T3 Code gives, prints `{"phase": ...}` lines while it starts and
`{"ready": true}` once the game has loaded the map, and stays until the game exits. On
SIGTERM it stops the game, the server and the Steam relay and exits 0; a failure prints
`{"error": ...}`, naming the log to read, and exits 1. `--client-cmd CMD` (or
`GW_CLIENT_CMD`) runs a stand-in instead of the game client, with a dedicated server, which
is how the harness is tested without the game. `--map`, `--fps-max`, `--timeout` and
`--room-wait` (below) are as in `--help`.

The game client draws at most 30 frames a second (`fps_max`), so several can run beside
someone playing on the same machine. `--fps-max N` sets the cap for a session, 0 for none,
and `GMOD_FPS_MAX=N` in the environment changes the default for agents' sessions. A person's
session (`--by person`) has no cap unless `--fps-max` gives one, and a recorded session is
never capped below the recording's 30. The cap is on the launch line: Garry's Mod blocks
`fps_max` from Lua, so a session keeps it until it restarts.

**Room for the game.** A machine that runs Garry's Mod clients for several programs at once
can install `gmod-room`, one check every launcher there asks before it starts a client (how
many run, how many draw on the integrated GPU, how much memory stays free). Where it is on
`PATH`, `session run` asks it for room for the game client (on the integrated GPU, the only one
the sandbox reaches; uncapped when the session has no frame cap) before it touches the sandbox,
and keeps that room for exactly as long as the game runs. With no room it waits, asking every
10 s, up to `--room-wait SECONDS`: 30 minutes by default for an agent's session, and none for a
person's, whose runner shows them at once why. Each new set of reasons is a line `{"phase":
"Waiting for room on this machine", "room": ...}`, and a session that gives up exits 1 with
`{"error": ..., "room": ...}`; `room` is gmod-room's whole answer (`why` holds its reasons, one
a line). Where `gmod-room` isn't installed nothing changes: nothing is asked and nothing is
said. A stand-in client (`--client-cmd`) asks for no room.

Network profiles (`--net`):

- `isolated` (the default): as under Isolation, the game has no outbound network; Steam
  crosses through `portproxy.py`.
- `direct`: the sandbox shares this machine's network namespace, so **the game and its
  server can make outbound connections**, and anything they listen on is reachable as if
  run on the host. There is no relay: the game talks to Steam directly and takes this
  checkout's ports on loopback (27100 + slot, client port 800 above it).

Each session has a folder, `$T3CODE_OUTPUT_PATH/sessions/<id>/`, named by
`T3CODE_SESSION_PATH` while it runs. T3 Code writes `session.json` (who, which network,
the claim, the commit, when it started, became ready and ended, and when the recording
started), `recording.mkv` and `run.log` there; the harness adds `session.log`,
`server.log`, `client.log`, `console.log`, the RPC files, `shots/`, `marks.jsonl` and,
after a playtest, `playtest.md`. T3 Code keeps a checkout's five newest session folders.

## Driving a session

With the live session's variables set (`T3CODE_SESSION_PATH`, `DISPLAY` as a socket path,
`T3CODE_SCREENSHOT`), each of these acts on it; without them they refuse and say to start
the session from T3 Code:

```
harness/gw play state            # player, character, inventory, surroundings, focus, open options (JSON)
harness/gw play shot crafting    # screenshot -> shots/NN_crafting.png in the session folder
harness/gw play panels           # visible UI with click coordinates
harness/gw play press "Create"   # click the visible button or label with that text
harness/gw play click 640 360    # click whatever panel is at that point
harness/gw play type "John Doe" --replace   # type into the focused field (click it first)
harness/gw play key KEY_TAB 0.5  # hold a key
harness/gw play xdo key Escape   # raw xdotool input to the game window
harness/gw play xdo key e        # tap Use: the obvious action (take, open, talk)
harness/gw play xdo keydown e sleep 0.6   # hold Use: the options open beside the thing
harness/gw play choose "Pick Up" # aim at that option and confirm it, as a player does
                                 # (tap e at a workbench, then choose "Makarov" to craft it;
                                 # tap e at a vendor, then choose "Buy Metal Scrap")
harness/gw play xdo keyup e      # let go of Use (on no option: cancel)
harness/gw play look '{"ent": 123}'
harness/gw play move '{"forward": 1, "seconds": 2, "buttons": ["IN_USE"]}'
harness/gw play sv 'ix.item.Spawn("metal_scrap", Entity(1):GetPos())'
harness/gw play errors           # Lua errors on both sides since last asked
harness/gw mark "the vendor menu flickered" --last 10 --claim trade-in-world
harness/gw playtest              # the playtest agent plays the claims in this session
```

`xdo` runs `xdotool` with the session's `DISPLAY`; `shot` runs T3 Code's
`T3CODE_SCREENSHOT`. A session run with a stand-in client (`--client-cmd`) has a dedicated
server and no client, for poking server Lua with `play sv`. `harness/gw play --help` lists
the rest. `harness/playtest.md` is the brief the playtest agent receives.

**Marks.** `gw mark NOTE` (also `gw play mark`) records a moment of the live session against
its recording: by default now, with `--last SECONDS` the range ending now (for "that thing
that just happened"), or with `--from`/`--to` a range in recording seconds, which also works
on the newest session once it has ended. `--shot` takes a screenshot as well, `--region
x,y,w,h` names the part of the screen as fractions, `--claim ID` the claim it is about (by
default the session's), `--by person|agent` who made it (default: who the session is by).
Each mark is one line appended to `marks.jsonl` in the session folder and printed as JSON. A
moment has `atMs`, and a range has `startMs` and `endMs`, measured from
`recordingStartedAt` in `session.json`. A session T3 Code does not record, or one whose
recording has not started yet, refuses marks, and `finalize` does not take an unrecorded
session as the playtest. Any number of processes can mark one session at once.

## Environment

Nothing has to be set for the headless stage, lint, dump or the packet. T3 Code sets:

| Variable | Default | What it is |
|---|---|---|
| `T3CODE_CACHE_PATH` | `GW_HARNESS_HOME`, else `~/.local/share/gw-harness` | the harness home: server, tools, Workshop content, run state |
| `T3CODE_OUTPUT_PATH` | `GW_OUT`, else `.gw/` in the checkout | where every result is written; sessions in `sessions/<id>/` |
| `T3CODE_WORKTREE_PATH` | the checkout `harness/gw` is in | the checkout played and checked |
| `T3CODE_SLOT` | none | a number from 0 to 99, unique among the checkouts running at once: the session's server port is 27100 + slot |
| `GMOD_FPS_MAX` | `30` | the game client's frame cap in an agent's session, 0 for none (Sessions); `--fps-max` overrides it |

and, only while a session is live, `T3CODE_SESSION_PATH` (its folder), `DISPLAY` (the
desktop's X11 socket as a path), `WAYLAND_DISPLAY`, `T3CODE_SCREEN_SIZE` (`1280x720`) and
`T3CODE_SCREENSHOT` (a program that writes a PNG of the desktop to the path it is given).

T3 Code runs the harness of the project folder (its main checkout) against whichever
checkout is played. The harness's own tooling (`session.sh`, `portproxy.py`) therefore
always comes from beside the `gw` that runs, so an older commit, such as a review
packet's, plays with the current harness and its fixes. The `gw_harness` addon is the
exception: the game loads the played checkout's own, because a branch's tours, scenes and
checks live there and belong to that branch's game code.

## T3 Code

`t3.json` at the checkout root names this harness (`"harness": "harness/gw"`). T3 Code runs
it in the checkout with the variables above and these verbs. Except `session run` (above),
each prints one JSON document on standard output, progress goes to standard error, and the
exit code is the outcome (0 done, 1 failed, 2 bad usage); a failure's document is
`{"ok": false, "error": ...}`, except for a command line the parser rejects, which gets only
its usage message on standard error.

| Verb | Answers with |
|---|---|
| `doctor --json` | `[{id, state, detail, fix}]`; exit 1 when anything is missing |
| `setup` | `{ok, doctor}` after installing (above) |
| `prepare` | `{ok, actions}`: nothing is needed per checkout, so `actions` is empty |
| `check [--base REF] [--only TEXT]` | the headless verdict against the merge-base: `{ok, pass, head, base, checks, passed, new, fixed, known, artifacts}`; exit 1 on a new failure |
| `session run --by person\|agent --net isolated\|direct [--claim ID]` | JSON lines while the session lasts (Sessions) |
| `mark [--last S] NOTE` | the mark |
| `packet` | `{ok, packet, verdict, head, claims, seen, notSeen, untested, blockers, notes, media}` |
| `packet pull --pr N` | `{ok, packet, ref, commit, head, pullRequest, verdict, claims, seen, playable, media, bytes, submitted}` once the PR's published packet is fetched, checked and in `.gw/packet` (Shared packets, below) |

**Shared packets.** A T3 server keeps the packets submitted to it, so `t3 packet submit`
reaches only the T3 of the machine that ran the playtest. The repository carries a packet to
every other one. `publish` (so `finalize --pr`) pushes `.gw/packet` to `origin` as one
parentless commit at `refs/packets/<head>`, where `<head>` is the packet's full
`revision.head`, and keeps the same ref in the clone. Its tree is the folder itself,
`packet.json` and `media/<sha256><ext>`, all plain files. The commit is dated
`revision.recordedAt` and names the change in trailers (`Packet-Repository`, `Packet-Branch`,
`Packet-Pull-Request`, `Packet-Head`), so the same packet published again from the same
clone is the same commit, and a new packet at the same head replaces the old one. Plain
clones and fetches take only branches and tags, so nobody downloads packets without asking.

```
harness/gw packet pull --pr 68   # PR #68's packet at its current head, into .gw/packet, then into T3
```

`packet pull` fetches `refs/packets/<head>` for the pull request's current head from
`origin`, keeping the ref in the clone, and checks it as T3's intake does before using it:
the tree holds only `packet.json` and `media/<sha256><ext>`, each file is the size and
SHA-256 `packet.json` lists and no unlisted file is present, all evidence names listed
media, and the packet names this pull request, its branch and its head. Only a packet that
passes replaces `.gw/packet`; one that fails is refused and its ref deleted. It then runs
`t3 packet submit` on the folder when there is a T3 CLI (as above), and says so when there
is none. A head with no packet yet is an error: the machine that ran it posts one with
`finalize --pr`. `publish` runs the same check on `.gw/packet` before it pushes.

Each publish keeps the change's 20 newest packets (a change is a repository and branch, as
T3 keeps a change's 20 newest revisions) and deletes the older ones on `origin` and in the
clone, and drops the change's refs in the clone that `origin` no longer has (pruned from
another machine). `git ls-remote` names the refs: GitHub's GraphQL lists only branches and
tags, so `refs(refPrefix: "refs/packets/")` is always empty. Each ref's commit gives its date
and trailers, read in the clone when it has it, else from GitHub's GraphQL by commit id, a
hundred to a query (about 0.3 s), with no packet downloaded. A ref whose commit can be read
neither way is kept, with a warning. A packet weighs what its media does (#68's: 8 KB of
JSON, 1.6 MB of media), and GitHub can keep a deleted ref's objects for a while.

`harness/tests/` checks the round trip, the refusals and the pruning without a game or
GitHub, a bare repository standing in for `origin` and answering the GraphQL lookups:
`python3 -m unittest discover -s harness/tests`.

## Adding a check

Checks live in `addon/gw_harness/lua/gw_harness/checks/`, one file per plugin or tight
feature group, named after it (`40_stacking.lua`, `56_datafile.lua`, `60_schema.lua`), so
`ls` there shows where the existing checks for something are. A new check goes in the file for
the plugin or feature it exercises, or in a new file named for it; the header of each file
says what it covers. Helpers used by more than one file (`Scoped`, `ResetBot`, the `S` bots and
snapshots, ...) are defined once in `00_support.lua` on `GWH.Lib`, whose header says which
near-twin to pick; take them as locals instead of copying them.

```lua
GWH.Check("ores can be smelted", function(fail)
	if (!ix.item.list.iron_ore) then fail("iron_ore is not registered") end
end)
```

`fail(message)` records a failure; a thrown error counts as one too. `GWH.Bot()` returns a
bot with a character and an inventory to act on.

Files load in name order and all checks run in that order against one server and one bot, so
each check puts back what it changes: 10-20 framework and content, 30 compat, 40-59 plugins,
60 the schema (its last check is a real map cleanup), 90 teardown. The extra bots some files
share are kicked in `60_schema.lua` and `90_teardown.lua`, so files using them sort before
those. Keep a check's name when moving it: `--compare` matches failures by name.

## Known limits

- The play stage is a listen server, so the player is the host. A dedicated server with a
  separate client would be closer to production, but inside the network sandbox the
  dedicated server's replies to the client's handshake never arrive (plain UDP between
  other processes there works). The headless stage is what covers the dedicated server.
- The client is started with `-noworkshop`, so it uses only the content in `addons.json`
  and does not touch the account's Workshop subscriptions.
- The 32-bit client shows a "SetLocale failed" box at startup; the session clicks it away.
  The 64-bit client does not.
