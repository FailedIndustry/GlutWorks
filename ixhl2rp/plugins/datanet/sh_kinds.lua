local datanet = ix.datanet

-- Device kinds: what makes an entity class a device. The registry, not a base class, decides it, so an entity
-- another plugin owns can be one.
datanet.kinds = datanet.kinds or {}

--- Registers an entity class as a device. `spec` fields:
-- kind (string, shown in listings), prefix (node IDs: "T" gives T-4F21), name, ports (cables it takes),
-- radio (range in units, for a device that links by radio), screen (true: it has a console), slots (what can
-- be fitted to it), item (what it packs into, nil: it can't be unbolted), mount ("floor" or "wall"),
-- spawnedElsewhere (true: another plugin spawns and saves the entity; this one matches its state to it),
-- port (a model-space point the cables leave from), lamp (a model-space point for its lamp), unbolt (seconds).
function datanet.RegisterKind(class, spec)
	spec.class = class
	spec.ports = spec.ports or 1
	spec.slots = spec.slots or {}
	spec.unbolt = spec.unbolt or 6
	spec.name = spec.name or class

	datanet.kinds[class] = spec
end

function datanet.KindOf(entity)
	return IsValid(entity) and datanet.kinds[entity:GetClass()] or nil
end

function datanet.IsDevice(entity)
	return datanet.KindOf(entity) != nil
end

--- A device's node ID, on either side ("" until it has one).
function datanet.NodeID(entity)
	return IsValid(entity) and entity:GetNW2String("ixDnetID", "") or ""
end

--- What a device's lamp says (datanet.LAMP_*), on either side.
function datanet.Lamp(entity)
	return IsValid(entity) and entity:GetNW2Int("ixDnetLamp", datanet.LAMP_ALONE) or datanet.LAMP_OFF
end

--- Where cables leave a device, in the world: its kind's port, or the middle of its back near the bottom.
function datanet.PortPos(entity)
	local spec = datanet.KindOf(entity)

	if (spec and spec.port) then
		return entity:LocalToWorld(spec.port)
	end

	local mins, maxs = entity:OBBMins(), entity:OBBMaxs()

	return entity:LocalToWorld(Vector(mins.x + 1, (mins.y + maxs.y) / 2, mins.z + (maxs.z - mins.z) * 0.2))
end

--- Where a device's lamp is, in the world: its kind's lamp, or the top of its front edge.
function datanet.LampPos(entity)
	local spec = datanet.KindOf(entity)

	if (spec and spec.lamp) then
		return entity:LocalToWorld(spec.lamp)
	end

	local mins, maxs = entity:OBBMins(), entity:OBBMaxs()

	return entity:LocalToWorld(Vector(maxs.x - 0.5, mins.y + (maxs.y - mins.y) * 0.8, maxs.z - 1))
end

--- The Helix area a point is in, as a device names its place ("" outside every area).
function datanet.PlaceOf(position)
	if (!ix.area or !ix.area.stored) then
		return ""
	end

	for id, info in pairs(ix.area.stored) do
		if (info.startPosition and info.endPosition
			and position:WithinAABox(info.startPosition, info.endPosition)) then
			return id
		end
	end

	return ""
end

-- ------------------------------------------------------------------ the kinds this plugin brings

datanet.RegisterKind("ix_dnet_terminal", {
	kind = "terminal",
	prefix = "T",
	name = "Terminal",
	ports = 2,
	screen = true,
	slots = {"stick", "module", "tap"},
	item = "dnet_terminal",
	mount = "floor",
	port = Vector(-6, -2, 4),
	lamp = Vector(4.2, 7.2, 44.2),
	unbolt = 10,
})

datanet.RegisterKind("ix_dnet_hub", {
	kind = "hub",
	prefix = "H",
	name = "Hub",
	ports = 8,
	slots = {"tap"},
	item = "dnet_hub",
	mount = "floor",
	unbolt = 12,
})

datanet.RegisterKind("ix_dnet_junction", {
	kind = "junction",
	prefix = "J",
	name = "Junction box",
	ports = 6,
	slots = {"tap"},
	item = "dnet_junction",
	mount = "wall",
	unbolt = 5,
})

datanet.RegisterKind("ix_dnet_relay", {
	kind = "relay",
	prefix = "W",
	name = "Radio relay",
	ports = 2,
	radio = 2400,
	item = "dnet_relay",
	mount = "floor",
	unbolt = 6,
})

datanet.RegisterKind("ix_dnet_jammer", {
	kind = "jammer",
	prefix = "X",
	name = "Jammer",
	ports = 0,
	item = "dnet_jammer",
	mount = "floor",
	unbolt = 4,
})

-- Readers another part of the gamemode spawns and saves (the schema's Combine locks and forcefields): the datanet
-- matches its state to them. Their access is in sv_readers.lua.
datanet.RegisterKind("ix_combinelock", {
	kind = "lock",
	prefix = "L",
	name = "Combine lock",
	ports = 1,
	slots = {"module", "stick"},
	spawnedElsewhere = true,
	legacyRealm = "regime",
	reader = true,
	-- a lock moves with its door: it is known by its door's place in the map
	match = function(entity)
		local door = entity.door

		return IsValid(door) and door.MapCreationID and door:MapCreationID() > 0 and ("door:" .. door:MapCreationID()) or nil
	end,
})

datanet.RegisterKind("ix_forcefield", {
	kind = "field",
	prefix = "F",
	name = "Forcefield",
	ports = 1,
	alwaysRegime = true,
	-- the entity's box spans the whole shield; these are on its emitter post (its origin)
	port = Vector(0, 0, -20),
	lamp = Vector(4, 0, 60),
	slots = {"module", "stick"},
	spawnedElsewhere = true,
	legacyRealm = "regime",
	reader = true,
})

-- The city's machines (cityeconomy and the schema spawn and save them): they read cards for whoever operates them,
-- and publish their stock to the `stores` dataset when they reach a hub.
for class, spec in pairs({
	ix_city_safe = {kind = "safe", prefix = "S", name = "City safe"},
	ix_rationdispenser = {kind = "ration", prefix = "R", name = "Ration station"},
	ix_depot_pad = {kind = "depot", prefix = "P", name = "Depot pad"},
}) do
	spec.ports = 1
	spec.slots = {"module", "stick"}
	spec.spawnedElsewhere = true
	spec.legacyRealm = "regime"
	spec.alwaysRegime = true
	spec.reader = true

	datanet.RegisterKind(class, spec)
end
