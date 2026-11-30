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
- **Authority** (`libs/sh_crypto.lua`, `libs/sh_certs.lua`, `sv_authority.lua`): keys (table `ix_dnet_keys`; the
  secret never leaves the server) are held by devices (sealed) and sticks. A root founds a realm; an issuing key is
  signed by its parent and limited to its scopes. A card (`cid`, or a blank `dnet_card`) carries one certificate
  (HMAC-SHA256 over canonical claims) and the chain up to its root; a device checks it with the roots it trusts and
  what its source says of `revocations` (and `issued`, with LEDGER on). The regime's CIVIL AUTHORITY root and CIVIL
  REGISTRY key are made on first start; papers from the intake desk and postings' cards are signed by the registry.
  Every login, issue, revocation, door and field worked goes in the `audit` dataset, or a device's outbox until it
  reaches a hub; alarms go to Combine visors (the regime) or to cards with `alerts` (other realms).
- **Logging in** (`sv_login.lua`): a claimed device asks for a card, then its PIN (set at first use; three wrong
  tries hold the card); apps need scopes. **Readers** (`sv_readers.lua`): Combine locks and forcefields read the
  cards carried, with a per-node fallback (CLOSED, SIGNATURE, OPEN) for when nothing answers; an unclaimed one pairs
  with the first good card. **Pages** (`sv_authpages.lua`): PERSONNEL, KEYS, TRUST, CLAIM NODES, FOUND AN
  AUTHORITY; THIS NODE sets fallback, LEDGER and what a lock opens for. **Casing** (`sv_casing.lua`): a toolkit
  opens one (a networked device reports it); open, its key store reads onto a stick and its trust can be changed.
]]

ix.util.Include("sh_kinds.lua")
ix.util.Include("sv_devices.lua")
ix.util.Include("sv_links.lua")
ix.util.Include("sv_console.lua")
ix.util.Include("sv_pages.lua")
ix.util.Include("sv_data.lua")
ix.util.Include("sv_slots.lua")
ix.util.Include("sv_datapages.lua")
ix.util.Include("sv_authority.lua")
ix.util.Include("sv_login.lua")
ix.util.Include("sv_readers.lua")
ix.util.Include("sv_authpages.lua")
ix.util.Include("sv_casing.lua")
ix.util.Include("sv_sabotage.lua")
ix.util.Include("sv_rotation.lua")
ix.util.Include("sh_commands.lua")
ix.util.Include("cl_devices.lua")
ix.util.Include("cl_console.lua")
ix.util.Include("cl_data.lua")

-- The regime's papers say what's written on their chip, and every device kind another plugin owns takes the options
-- the datanet adds: Helix calls an entity's OnOptionSelected after PlayerInteractEntity whatever the option was.
function PLUGIN:InitializedPlugins()
	for class in pairs(ix.datanet.kinds) do
		local stored = scripted_ents.GetStored(class)

		if (stored and stored.t and !stored.t.OnOptionSelected) then
			stored.t.OnOptionSelected = function() end
		end
	end

	local cid = ix.item.list.cid

	if (!cid or cid.ixDatanetDescription) then
		return
	end

	local describe = cid.GetDescription

	cid.ixDatanetDescription = true

	function cid:GetDescription()
		local text = describe(self)
		local cert = self:GetData("cert")

		if (istable(cert) and cert.serial) then
			text = text .. " Its chip reads " .. cert.serial .. "."
		end

		return text
	end
end
