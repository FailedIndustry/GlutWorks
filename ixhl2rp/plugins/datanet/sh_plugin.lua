local PLUGIN = PLUGIN

PLUGIN.name = "Datanet"
PLUGIN.author = "GlutWorks"
PLUGIN.description = "Devices, the cables and radio links between them, and the consoles drawn on their glass."
PLUGIN.readme = [[
The city's computers as things in the world (`docs/datanet.md` has the whole design, all five layers).

- **Devices** (`sh_kinds.lua`, `sv_devices.lua`): an entity class registered with `ix.datanet.RegisterKind`
  is a device, whatever its base. Each has a node ID (`T-4F21`, `ix.datanet.NodeID(entity)`), a place (its
  Helix area) and server state (`entity.dnet`). Devices are saved here, keyed by node ID; classes this
  plugin spawns are put back on load, and classes spawned elsewhere (`spawnedElsewhere`) are matched to the
  entity standing where they were saved. A packed device is an item of base `base_dnet_device` carrying its
  state; Place puts the same node back. Anyone can unbolt a device (hold Use, several seconds); its cables
  come off.
- **Links** (`sv_links.lua`): cables, laid by hand with `cable_spool` (counted in meters through `ix.stack`)
  from one device to another: the cable pays out to the layer's hand, bends round what it is carried past,
  is clipped to surfaces by tapping Use, goes taut at the spool's end and is laid along that route, each
  stretch sagging on its own; pulled out at either end (most of it comes back) or cut by gunfire (lost). Radio relays link to every relay in range they can see. Segments are recomputed at
  the end of any tick that changed a link; `DatanetCanLink` can forbid a link and `DatanetTopologyChanged`
  says whose segment changed.
- **Lamps** (`cl_devices.lua`): placed from each device's bounding box. Dark: off. Slow red: no link. Amber:
  linked, nothing answers for it. Blue: served.
- **The console** (`sv_console.lua`, `cl_console.lua`, `sv_pages.lua`): a device with a screen draws a 64 by
  16 character screen on its glass, composed on the server and sent to everyone close enough to read it
  (adapted from Oebelysk's terminal, #73). Tap Use to step up, Escape to step away. Pages and apps are
  registered (`ix.datanet.RegisterPage`, `RegisterApp`). Apps here: NETWORK and THIS NODE.
- **Data** (`libs/sh_replica.lua`, `sv_data.lua`): datasets (`ix.datanet.RegisterDataset`) live in replicas of one
  realm, rows stamped by one server-wide counter, the newest stamp winning a merge, deletions kept as tombstones.
  Replicas are held by hubs (`ix_dnet_hub`, answering for their whole segment; two of one realm on one segment are
  one store), by data modules fitted to a device (answering for it alone, without any network) and by data sticks.
  Every replica online on a segment gets every write made through it, and replicas merge when a link joins their
  segments; each copy keeps when it last met a hub. A device reads through its `source` setting (HUB, LOCAL, or HUB
  ELSE LOCAL: `ix.datanet.View`). Stored in table `ix_dnet_replicas`.
- **Slots** (`sv_slots.lua`): a module is screwed in (seconds, hold Use); a stick slides in. A stick into a device
  without a screen merges with its module at once. Apps: DATA (every dataset, browsed as a table), NOTICES (a board
  anyone posts on: the plainest way to see data live in one place), DATA STICK (copy to and from a stick).
]]

ix.util.Include("sh_kinds.lua")
ix.util.Include("sv_devices.lua")
ix.util.Include("sv_links.lua")
ix.util.Include("sv_console.lua")
ix.util.Include("sv_pages.lua")
ix.util.Include("sv_data.lua")
ix.util.Include("sv_slots.lua")
ix.util.Include("sv_datapages.lua")
ix.util.Include("cl_devices.lua")
ix.util.Include("cl_console.lua")
ix.util.Include("cl_data.lua")
