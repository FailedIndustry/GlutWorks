# GlutWorks

Garry's Mod gamemodes folder: Gears, our fork of the Helix framework (`gears/`), and the HL2RP schema with the
project's plugins (`glutworks/`).

## Where things are

- `gears/` is Gears, our fork of Helix: its upstream pin and our changes are in `UPSTREAM.md`,
  which says how a change to it is made. Fix a framework problem there; game behaviour goes
  in a plugin. Its hooks are documented in `gears/docs/hooks/plugin.lua`. We mean to replace what
  is still Helix's in it: before adding to a system there, read its row in `UPSTREAM.md`'s
  "What's left of Helix", and run `python3 harness/names.py checklist` after.
- `glutworks/schema` is the project's own schema: factions, classes, items, Combine logic.
- `glutworks/plugins` holds the plugins; many began as third-party code and most of those have
  been changed here. `docs/plugins.md` has one row per plugin (what it owns, where it came
  from, what it depends on) and the rules that cut across plugins. Read it before deciding
  where a change goes.
- `docs/hooks.lua` documents the hooks the project fires itself, with arguments and what a
  return value does.
- `harness/` is the test harness. Its checks are in
  `harness/addon/gw_harness/lua/gw_harness/checks/`, one file per plugin or feature.

The UI rule: nothing is drawn in screen space for players during play. State is shown in the world, felt
(full-screen post effects, sound) or said in one private chat line (notices already are; see `immersion`);
short lists of choices go on `gr.worldui` as text, with no icons or glyphs. Nothing floats, nothing pops up. Exceptions: staff
tools, the line and keys at `arriving`'s mirror (which replaced the character menu), the Tab menu, the handheld
inventory datapad, reading and typed-prompt windows, Combine terminals and the Combine visor; while the Tab menu is up
(it hides the chat), a notice is Helix's corner notice. `immersionHideHUD` turns the hidden stock HUD back on
for comparison; the chat's look, the typing indicator and pruned notices do not follow it. Details in
`docs/plugins.md`.

The rules that are easiest to break:

- A stackable item (`ITEM.stackLimit`) is one instance holding `data.quantity`. Count, give,
  take and spawn through `gr.stack` (`glutworks/plugins/stacking`), not `HasItem`,
  `GetItemCount`, `Remove` or `gr.item.Spawn`.
- Crafting is two plugins: `crafting` has the engine, the station panel, the recipes and the station
  definitions; `glutcraft` has the materials, station items, smelting and placement.
- A hook that returns anything but nil stops every other implementation, the schema's
  included. Return nothing unless that is the point.
- The file prefix is the realm: `sv_` server, `cl_` client, `sh_` both.
- Every name is `gr` (`gr.stack`, `grStackSplit`, `gr_station`, `GR_RELOADED`), Helix's own
  included, so a name never moves when we change its code. `harness/gw lint` errors on one spelled
  `ix`, and `python3 harness/names.py rename` moves it. What we've changed from Helix, the HL2RP
  schema or a third-party plugin is the tool's to say, not the prefix's:
  `python3 harness/names.py changed`; what's still Helix's is `UPSTREAM.md`'s checklist.
- Only plugins go directly in `glutworks/plugins/`. Helix loads every file there as one, a
  README included.

## While working

```
harness/gw lint                     # two seconds: syntax errors, names not spelled gr, warnings on changed lines
harness/gw dump items metal_scrap   # what the game resolved: base, stack limit, price, recipes
harness/gw headless --only "stacking"   # the checks whose name contains the text, one boot
```

`dump` also takes `recipes`, `stations`, `commands`, `config`, `plugins`, `hooks`,
`entities`, `factions`, `classes` and `flags`; without an ID it lists the section. A play
session (the game on a private desktop, recorded) is started only by T3 Code: a person
presses Play, and an agent calls its `harness_session_start` tool, which returns the
variables to set; with them set, `harness/gw play sv '<lua>'`, `play state`, `play shot`,
`play xdo` and `gw mark` act on that session. There is no way to start one from a plain shell.
T3 Code finds the harness through `t3.json` and calls its JSON verbs. `harness/README.md`
has the rest.

A new plugin gets a row in `docs/plugins.md` and a new project-fired hook an entry in
`docs/hooks.lua`; `lint` warns when either is missing.

## Before a change is done

Write observable claims (title, statement, changed paths) in `.gw/claims.json`. For each
player-facing claim, set `"tour": "<stable-id>"` and commit the matching
`harness/addon/gw_harness/lua/gw_harness/tours/<stable-id>.lua` with the starting scene,
actions and expected outcomes. See the wound tour there for an example.

Finalize each stack layer from its own pushed head with `harness/gw finalize --pr <number>`.
For a handoff, give the canonical PR URL, head, seen and playable counts, and the path to
the claims file. Check that **Packet → Play this** is available on the player-facing
claims at that URL. See [Claims and the packet](harness/README.md#claims-and-the-packet)
if the tab or a controller is missing.

Keep pull request descriptions short: a few lines on what the change does. `finalize` adds
a short video and one screenshot per claim below that and posts the verdict as a commit
status; do not add test logs, file lists or long write-ups.

Open every pull request as a draft (`gh pr create --draft`) and mark it ready
(`gh pr ready`) only when `finalize` has passed and you would be content to see it merged
exactly as it stands. An open pull request that is not a draft is presumed mergeable at any
time and may be merged without anyone asking first. If one needs more work after all, put
it back to draft (`gh pr ready --undo`) before pushing to it.

Work split into pull requests that depend on each other goes up as a GitHub stack
(`gh stack link <bottom> ... <top>`, from the `github/gh-stack` extension), and is reported
as one stack, bottom to top, not as separate pull requests. Pull requests that do not
depend on each other are not a stack.

The playtest reports what happened; it does not decide the work. Only a blocker on the
specific thing a change is for counts against it. Its other remarks are suggestions and may
be wrong: whoever implements or orchestrates the change chooses whether to act, and an
issue is often the better place for them than the same PR.
