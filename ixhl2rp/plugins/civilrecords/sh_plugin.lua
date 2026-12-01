local PLUGIN = PLUGIN

PLUGIN.name = "Civil Records"
PLUGIN.author = "GlutWorks"
PLUGIN.description = "The regime's records of its citizens and its access log, kept on the datanet."
PLUGIN.readme = [[
The regime's records, as data of the CIVIL AUTHORITY realm on the datanet (`docs/datanet.md`, section 4). So a
terminal cut off from its hub can't read them, a module carries a copy of them (and loses it to whoever takes the
module), and two halves of a cut network keep two versions until they meet.

- **Datasets** (`sv_records.lua`): `records` (one row per character, keyed by character ID: number, name, civil
  status, wanted and why) and `entries` (infractions, commendations, notes and medical notes, each signed with who
  filed it, the card and the node). Standing is the sum of an entry's points, worked out where it's read, so entries
  filed on both sides of a cut cable all count once they meet.
- **The registry opens the record** when someone is given their name at the intake desk (`CharacterRegistered`),
  and for any character loading without one: the row goes to every regime hub and to the realm's archive.
- **Apps** (`sv_pages.lua`): MY RECORD (`records.own`: your own, without who filed what), CITIZEN RECORDS
  (`records.read`: search by name or number, read; with `records.write`, file an entry, set civil status, mark
  wanted) and ACCESS LOG (`audit.read`: the network's audit log, filtered by node, card or name).
- **Taken over** (`sv_migrate.lua`): the third-party `datafile` plugin's rows (`ix_datafile`) and the schema's
  `/ViewData` notes (character data `combineData`) are moved into the records once (ix.data `civilRecordsMigrated`),
  their sources left as they were. Both are removed from the gamemode. Adapted from Oebelysk's migration (#73).
]]

ix.util.Include("sv_records.lua")
ix.util.Include("sv_pages.lua")
ix.util.Include("sv_migrate.lua")
