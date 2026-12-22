-- The scenes the datanet tours share. Server only: a tour includes this inside its setup.
-- Each tour starts the player afresh, whatever an earlier tour left: carrying no cable, no packed device, no data
-- module or stick, running no cable, turned to face open floor. The cleanup takes away every device the tour put
-- down (wherever it stands by then: an unbolted one may have been placed again elsewhere), the items that came of
-- them, the spools, and every replica of data they held, in memory and in the database.
local datanet = ix.datanet
local scene = {}

local SPOOL = "cable_spool"

local function IsTourItem(item)
	return item and (item.uniqueID == SPOOL or item.uniqueID == "dnet_module" or item.uniqueID == "dnet_stick"
		or item.base == "base_dnet_device")
end

-- Notes in `ids` the replicas a device's state or an item's data holds: a hub's store, what is fitted to a device,
-- a module's or a stick's own, a packed device's.
local function Holds(data, ids)
	if (!istable(data)) then
		return
	end

	if (isstring(data.replica)) then
		ids[data.replica] = true
	end

	for _, fitted in pairs(istable(data.slots) and data.slots or {}) do
		Holds(fitted.data, ids)
	end

	Holds(data.dnet, ids)
end

-- Drops replicas from memory, from the save queue and from the database.
local function Forget(ids)
	if (!datanet.replicas) then
		return
	end

	for id in pairs(ids) do
		datanet.replicas[id] = nil
		datanet.dirtyReplicas[id] = nil

		local query = mysql:Delete("ix_dnet_replicas")
			query:Where("id", id)
		query:Execute()
	end
end

-- Takes every spool, packed device, module and stick off the player (noting in `ids` the replicas they held), and
-- ends any run of cable or unbolting they were in.
local function Clear(client, ids)
	local character = client:GetCharacter()
	local inventory = character and character:GetInventory()

	if (inventory) then
		for _, item in pairs(inventory:GetItems()) do
			if (IsTourItem(item)) then
				Holds(item.data, ids)
				item:Remove()
			end
		end
	end

	datanet.EndRun(client)
	client.ixDnetBusy = nil
end

--- Turns the player, level, to the nearest way with `room` units of open floor ahead, so what a tour sets out
-- in front of them stands in the open.
function scene.FaceOpen(client, room)
	local origin = client:GetPos() + Vector(0, 0, 4)
	local yaw = client:EyeAngles().y

	for _, half in ipairs({40, 16}) do
		for _, turn in ipairs({0, -90, 90, 180, -45, 45, -135, 135}) do
			local trace = util.TraceHull({start = origin, endpos = origin + Angle(0, yaw + turn, 0):Forward() * room,
				mins = Vector(-half, -half, 0), maxs = Vector(half, half, 52), filter = client, mask = MASK_PLAYERSOLID})

			if (!trace.Hit and !trace.StartSolid) then
				client:SetEyeAngles(Angle(0, yaw + turn, 0))

				return
			end
		end
	end

	client:SetEyeAngles(Angle(0, yaw, 0))
end

--- Readies the player, faces them to `room` units (default 220) of open floor, then calls `build(ctx)` to set
-- out what the tour needs. `ctx` has the client, `yaw` (the way they face), `origin` (where they stand) and
-- `placed`. Returns the tour's cleanup.
function scene.Start(client, build, room)
	local character = client:GetCharacter()
	local ctx = {client = client, placed = {}, ids = {}}
	local leftover = {}

	Clear(client, leftover)
	Forget(leftover)
	scene.FaceOpen(client, room or 220)

	ctx.yaw = client:EyeAngles().y
	ctx.origin = client:GetPos()

	build(ctx)

	return function()
		local replicas = {}

		-- what is fitted goes with the device rather than dropping at its feet, and the device leaves the network
		-- now (as at the end of the tick, through the datanet's own handler), so nothing asks it for a store again
		-- before it's gone
		local removed = hook.GetTable().EntityRemoved and hook.GetTable().EntityRemoved.ixDatanetDevices

		local function Take(entity)
			if (!IsValid(entity)) then
				return
			end

			if (entity.dnet) then
				Holds(entity.dnet, replicas)
				entity.dnet.slots = {}
			end

			datanet.sessions[entity] = nil

			if (removed) then
				removed(entity)
			end

			SafeRemoveEntity(entity)
		end

		for _, entity in ipairs(ctx.placed) do
			Take(entity)
		end

		for id in pairs(ctx.ids) do
			Take(datanet.GetDevice(id))
		end

		-- spools pulled back or dropped at the feet, devices packed and put down as items, modules and sticks
		for _, entity in ipairs(ents.FindByClass("ix_item")) do
			local item = ix.item.instances[entity.ixItemID]

			if (IsTourItem(item) and entity:GetPos():DistToSqr(ctx.origin) < 800 * 800) then
				Holds(item.data, replicas)
				entity:Remove()
			end
		end

		if (IsValid(client) and client:GetCharacter() == character) then
			Clear(client, replicas)
		end

		Forget(replicas)
	end
end

--- Places a device of `class` `forward` units ahead of where the player stood, `right` to their right, on the
-- floor there and `up` above it, turned `yaw` from the way they face (180: its front to them). It's taken away
-- by the cleanup, node and all.
function scene.Place(ctx, class, forward, right, up, yaw)
	local heading = Angle(0, ctx.yaw, 0)
	local spot = ctx.origin + heading:Forward() * forward + heading:Right() * right
	local floor = util.TraceLine({start = spot + Vector(0, 0, 40), endpos = spot - Vector(0, 0, 160), mask = MASK_SOLID_BRUSHONLY})
	local ground = (floor.Hit and !floor.StartSolid) and floor.HitPos or spot
	local entity = ents.Create(class)

	entity:SetPos(ground)
	entity:SetAngles(Angle(0, ctx.yaw + (yaw or 0), 0))
	entity:Spawn()
	entity:Activate()
	entity:SetPos(ground + Vector(0, 0, -entity:OBBMins().z + (up or 0)))

	ctx.placed[#ctx.placed + 1] = entity
	ctx.ids[datanet.NodeID(entity)] = true

	return entity
end

--- Stands a frozen prop of `model` `forward` units ahead of where the player stood and `right` to their right, on
-- the floor there, turned `yaw` from the way they face. It's taken away by the cleanup.
function scene.Prop(ctx, model, forward, right, yaw)
	local heading = Angle(0, ctx.yaw, 0)
	local spot = ctx.origin + heading:Forward() * forward + heading:Right() * right
	local floor = util.TraceLine({start = spot + Vector(0, 0, 40), endpos = spot - Vector(0, 0, 160), mask = MASK_SOLID_BRUSHONLY})
	local ground = (floor.Hit and !floor.StartSolid) and floor.HitPos or spot
	local entity = ents.Create("prop_physics")

	entity:SetModel(model)
	entity:SetPos(ground)
	entity:SetAngles(Angle(0, ctx.yaw + (yaw or 0), 0))
	entity:Spawn()
	entity:SetPos(ground + Vector(0, 0, -entity:OBBMins().z))

	local physics = entity:GetPhysicsObject()

	if (IsValid(physics)) then
		physics:EnableMotion(false)
	end

	ctx.placed[#ctx.placed + 1] = entity

	return entity
end

--- Puts `meters` of cable in the player's pockets.
function scene.Spools(ctx, meters)
	local inventory = ctx.client:GetCharacter():GetInventory()

	ix.stack.Give(inventory, SPOOL, meters)
end

--- Lays a cable between two devices as a run would, its length what the run would take. Returns the meters.
function scene.Cable(ctx, a, b)
	local meters = datanet.CableMeters(datanet.PortPos(a), datanet.PortPos(b))

	datanet.Connect(a, b, meters)

	return meters
end

--- Puts an item in the player's pockets (at their feet when they have no room), with `data`.
function scene.Give(ctx, uniqueID, data)
	local inventory = ctx.client:GetCharacter():GetInventory()

	if (!inventory:Add(uniqueID, 1, data)) then
		ix.item.Spawn(uniqueID, ctx.client:GetPos() + Vector(0, 0, 16), nil, angle_zero, data)
	end
end

--- Fits a new data module (or stick) into a device's slot, as though someone had screwed it in. Returns whether it
-- went in.
function scene.Fit(ctx, entity, slot)
	local info = datanet.slotItems[slot or "module"]

	return datanet.Fit(entity, slot or "module", {uniqueID = info.uniqueID, data = {}, Remove = function() end})
end

--- Puts a notice on a hub's board as though `author` had posted it `minutes` ago.
function scene.Notice(ctx, hub, author, text, minutes)
	local replica = datanet.HubReplica(hub)
	local stamp = datanet.NextStamp()

	datanet.ReplicaPut(replica, "notices", tostring(stamp), {
		author = author, text = text, node = datanet.NodeID(hub), time = os.time() - (minutes or 0) * 60,
	}, stamp, replica.id)
end

--- Whether two relays see each other: nothing of the world between their tops, as their radio needs.
function scene.InSight(a, b)
	local function Top(entity)
		return entity:LocalToWorld(Vector(0, 0, entity:OBBMaxs().z - 1))
	end

	return !util.TraceLine({start = Top(a), endpos = Top(b), mask = MASK_SOLID_BRUSHONLY}).Hit
end

return scene
