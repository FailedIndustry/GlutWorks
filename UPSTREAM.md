# Vendored upstream code

| Path | Upstream | Pinned at | Local changes |
|---|---|---|---|
| `gears/` | https://github.com/nebulouscloud/helix | `bb8bf86988b980d576419597ae6b966ee939e409` (2026-10-27) | Our fork: the changes below. |
| `glutworks/schema`, `glutworks/entities` | https://github.com/nebulouscloud/helix-hl2rp | forked from `e1377d0` (2022-04-11) | Edited in place; this is the project's own schema. |

## What's left of Helix

`gears/` is Helix with our changes in it, and replacing Helix is the intention. A name's `gr` doesn't say
whose code it is; this list does, system by system. A system is replaced, and ticked, when nothing of
Helix's is left in it. There are no dates and no order to it.

| | System | Names: Helix's | changed | ours | Helix's lines left | Our lines | Where in `gears/` |
|---|---|---|---|---|---|---|---|
| ☐ | Characters and attributes | 42 | 2 | 0 | 2,312 of 2,314 | 21 | `sh_character.lua` `cl_char*.lua` `cl_information.lua` `sh_attribs.lua` `cl_attribute.lua` `plugins/recognition.lua` `plugins/permakill.lua` `plugins/stamina/` `plugins/strength/` |
| ☐ | Factions, classes and flags | 20 | 0 | 0 | 317 of 317 | 0 | `sh_faction.lua` `sh_class.lua` `cl_classes.lua` `sh_flag.lua` |
| ☐ | Inventory and items | 44 | 4 | 4 | 2,729 of 2,735 | 62 | `sh_inventory.lua` `sh_item.lua` `cl_inventory.lua` `cl_spawnicon.lua` `cl_dev_icon.lua` `items/base/` `gr_item.lua` `plugins/ammosave.lua` `plugins/saveitems.lua` |
| ☐ | Storage and containers | 14 | 9 | 5 | 699 of 719 | 84 | `sh_storage.lua` `cl_storage.lua` `plugins/containers/` |
| ☐ | Money, business and vendors | 33 | 0 | 0 | 1,710 of 1,710 | 0 | `sh_currency.lua` `gr_money.lua` `sh_business.lua` `cl_business.lua` `cl_shipment.lua` `gr_shipment.lua` `plugins/vendor/` |
| ☐ | Chat | 23 | 0 | 0 | 1,327 of 1,327 | 0 | `sh_chatbox.lua` `plugins/chatbox/` `plugins/typing.lua` |
| ☐ | Commands | 11 | 1 | 0 | 748 of 749 | 2 | `sh_command.lua` `core/sh_commands.lua` |
| ☐ | Entity menus and tooltips | 11 | 1 | 2 | 481 of 485 | 10 | `sh_menu.lua` `cl_entitymenu.lua` `cl_tooltip.lua` |
| ☐ | Doors | 3 | 0 | 0 | 732 of 732 | 0 | `plugins/doors/` |
| ☐ | Areas and the map | 30 | 0 | 0 | 1,222 of 1,222 | 0 | `plugins/area/` `plugins/spawns.lua` `plugins/mapscene.lua` `plugins/3dtext.lua` `plugins/3dpanel.lua` |
| ☐ | Players, animation and acts | 36 | 0 | 0 | 2,237 of 2,237 | 0 | `sh_player.lua` `sv_player.lua` `sh_entity.lua` `sh_tool.lua` `sh_anims.lua` `gr_hands.lua` `plugins/act/` `plugins/thirdperson.lua` `plugins/wepselect.lua` `plugins/observer.lua` `plugins/propprotect.lua` `plugins/pac.lua` |
| ☐ | Hooks and plugins | 57 | 1 | 2 | 1,705 of 1,734 | 34 | `core/hooks/` `libs/sh_plugin.lua` |
| ☐ | Database | 11 | 1 | 3 | 442 of 442 | 68 | `sv_database.lua` `sv_mysql.lua` |
| ☐ | Saved data | 6 | 0 | 6 | 173 of 173 | 126 | `sh_data.lua` `plugins/persistence.lua` `plugins/spawnsaver.lua` |
| ☐ | Networking | 8 | 0 | 0 | 116 of 116 | 0 | `sv_networking.lua` `cl_networking.lua` |
| ☐ | Config and options | 43 | 3 | 1 | 1,058 of 1,063 | 39 | `sh_config.lua` `sh_option.lua` `sh_options.lua` `cl_config.lua` `cl_settings.lua` |
| ☐ | Logs | 13 | 0 | 0 | 220 of 220 | 0 | `sh_log.lua` `plugins/logging.lua` |
| ☐ | Languages | 5 | 0 | 0 | 4,204 of 4,204 | 8 | `sh_language.lua` `gamemode/languages/` |
| ☐ | The menus | 19 | 1 | 0 | 1,472 of 1,473 | 1 | `cl_menu.lua` `cl_menubutton.lua` `cl_subpanel.lua` `cl_help.lua` `cl_credits.lua` `cl_scoreboard.lua` `cl_intro.lua` |
| ☐ | The HUD and notices | 31 | 0 | 0 | 633 of 633 | 0 | `cl_bar.lua` `cl_hud.lua` `sh_notice.lua` `cl_notice.lua` `cl_noticebar.lua` `cl_deathscreen.lua` `plugins/crosshair.lua` |
| ☐ | Interface parts | 14 | 0 | 0 | 1,411 of 1,412 | 1 | `cl_skin.lua` `cl_generic.lua` `cl_overrides.lua` `cl_modelpanel.lua` `cl_markup.lua` `sh_animation.lua` |
| ☐ | Dates, utilities and start-up | 52 | 0 | 3 | 719 of 721 | 44 | `libs/sh_date.lua` `sh_util.lua` `init.lua` `cl_init.lua` `shared.lua` |
| ☐ | Other authors' libraries Helix ships | 7 | 0 | 0 | 3,657 of 3,657 | 0 | `thirdparty/sh_*.lua` `thirdparty/cl_ikon.lua` `thirdparty/data/` |

- **Names** are those the system makes: libraries and their functions, panels, commands, net messages, hook ids,
  entities. One is *Helix's* while its code is as upstream has it, *changed* once we've edited it, *ours* when
  upstream has none by that name.
- **Lines** are lines of code, without comments, blank lines and lone `end`s. *Helix's* are the ones still word
  for word upstream's, the move from `ix` to `gr` aside. They show what names can't: hooks, item bases and
  methods.
- Only `gears/` counts. A Helix panel that a plugin of ours puts its own in place of is Helix's here until it's
  deleted. The plugins are `docs/plugins.md`'s: its Origin column says which began as third-party code.

The figures come from the code, never typed. After a change to `gears/`, `python3 harness/names.py checklist`
fills them in again and prints the total, and `harness/gw lint` fails until it has. After a merge conflict in a
row, take either side and run it. A new file in `gears/` needs naming in one row's Where, or lint fails.
`python3 harness/names.py checklist chat` lists what's left in a system, by file and name.

## Our changes to `gears/`

`gears/` is Gears, our fork of Helix. A problem in the framework is fixed where it is, in `gears/`;
game behaviour goes in a plugin under `glutworks/plugins`. Each change to `gears/` is a pull request of
its own titled `gears: ...` (so once squashed, `git log --grep '^gears:\|^helix:'` lists them, the ones
from before the rename titled `helix: ...`), comes with a check in the harness, and gets a row here.

| Change | Why |
|---|---|
| The engine is called Gears: the folder `gears/`, the gamemode `gears` (the schema derives from it), the name players see, and its own derma skin. Its settings are read from `gamemodes/gears/gears.yml`, or from `gamemodes/helix/helix.yml` until that is moved, and it saves under `data/gears/`: `gr.data.CarryOver` copies what it reads back from `data/helix/` once, at load, on the server and on each player's client, keeping the original. Helix's hooks and Helix Content's materials and sounds keep their names; its own names are `gr` (the next row). | To tell what is ours from what is upstream's as we replace it. Helix's MIT licence stays with its code (`gears/LICENSE.txt`), and our changes are under the same terms. |
| Every name is `gr` (AGENTS.md), Helix's untouched ones included, where Helix's were `ix`: the global table, its libraries, functions and fields, commands, convars, net messages, timers, hook ids, panels, fonts, entity classes and database tables. Which of them we've changed from upstream is `harness/names.py`'s to say: `python3 harness/names.py changed` lists them, comparing each definition here with the pinned upstreams' (`harness/names-upstream.json`), and `harness/gw lint` errors on a name still spelled `ix`. What was saved under the old names is carried at every start: `gr.data.CarryClasses` rewrites a JSON string in `data/gears/` that is exactly an old class (when the old name is no class and `gr_<name>` is one), and `mysql:Create("gr_<name>")` renames the old `ix_` table, rows and all, when `gr_<name>` doesn't exist yet; `gr.db.CarrySchemaRows` moves the `gr_schema` row that lists the columns added to `gr_characters`, and `gr.data.CarryPersist` copies every map's persisted entities (`sbox_persist`, now `gr_<schema>`) to the new page. | The engine is Gears, and its names say so. With `gr` only on what we'd changed, a name moved, with all its callers, in whatever pull request first changed it, and a library we'd added to was split between the two prefixes; with one, a name never moves when its code does, and the comparison says what is ours. A save names classes and tables: moving them without carrying the saves would lose a server's characters, items, props and containers. |
| Storage access is held by the server: a player acts on a container, corpse or searched inventory only once the search has finished and while they're within reach (`maxDistance`, 128 by default) of its entity, alive and on the same character; the server closes it for them otherwise. Items moved between inventories need access at both ends. The storage view, closing, removes only its own two inventory panels, not whatever `gr.gui.inv1` points at by then. | Access was granted before the search finished and taken away only when the client said it had closed, so a modified client kept a searched player's inventory and money from anywhere, and could put items into any loaded inventory. Once the server closed one storage as another opened, the old view's cleanup, run after its fade, removed the new view's inventory panel. |
| Every placement is checked: `CanItemFit` keeps the whole item inside the grid on whole cells, and `Inventory:Add` checks a position its caller (or the client, through `Transfer`) gives. A client's inventory moves and item actions are rate limited (`gr.item.netBurst` 10, then `netPerSecond` 20). Items found outside their grid when an inventory loads are reported in the console. | The grid was bounded only on the right, and a given position wasn't checked at all, so a client could stack items on one cell or park them past the last row: unlimited room, and the items vanished at the next restart. Each move writes to the database, with no limit on how fast. |
| Saves happen in the tick of the change: `gr.data.SaveSoon` queues a save to run once at the end of the tick. Every setter of a saved character var queues the character's (`CHAR:SaveSoon`); the storage money handlers queue the container's on the other side; what `CharacterPreSave` hooks set during a save doesn't queue another; and a `CharacterPreSave` error is reported without stopping the save. The 300 s and 600 s timers stay as a backstop. | Items were written to the database at once, but character money only every 300 s and container money every 600 s. A crash refunded what a player bought, lost what they'd sold, and duplicated money taken out of a container. |
| The limits every item action and entity menu choice needs are the core's: `gr.item.CanInteract` (alive, with a character, not tied or ragdolled, a world item not another of your characters', a combined item reachable) and `gr.menu.CanInteract` (alive, within `gr.menu.reach`, 112, of the entity's nearest point). They run before `CanPlayerInteractItem` and `CanPlayerInteractEntity`, which can now only refuse. `GM:CanPlayerInteractItem` and `GM:CanPlayerInteractEntity` are gone, and so is glutcraft's override for stations. | The limits were the gamemode's own hook implementations, and Helix stops at the first hook that returns anything, so any plugin returning `true` switched them all off. glutcraft did, for stations, because the distance was measured to an entity's origin, which for a large station is inside the model. |
| What a client sends is read only if it's plain: `gr.util.ReadClientType` and `ReadClientTable` read the format `net.WriteType` writes, but only nil, booleans, finite numbers, strings up to 4,096 bytes, and tables of those with string or number keys, at most 4 deep and 64 entries (`gr.util.clientValueLimits`). Item actions, entity-menu choices, character creation, commands and both option receivers use them. `gr.option.Sanitize` keeps an option's value only as its type allows: booleans, numbers rounded and clamped, strings, an array option's listed entries. | Those receivers used `net.ReadTable` and `net.ReadType`, which take entities, NaN, and tables nested without end from anyone, and the options stored whatever arrived, which server code then read as the option's value. |

To update Helix, apply upstream's changes between the pin and the new commit onto `gears/`, from a
clone of upstream: `git diff <pin> <new> > helix.patch`, then here
`git apply -3 --directory=gears helix.patch`. Resolve any conflict with our changes, update the pin,
rebuild the names baseline at it (`python3 harness/names.py baseline`), move what upstream's new code
calls by our names (`python3 harness/names.py rename`), fill in the checklist (`python3 harness/names.py
checklist`), and run `harness/gw finalize`.
