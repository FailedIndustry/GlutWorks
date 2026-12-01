-- The scenes the datanet tours share. Server only: a tour includes this inside its setup.
-- Each tour starts the player afresh, whatever an earlier tour left: carrying no cable and no packed device,
-- running no cable, turned to face open floor. The cleanup takes away every device the tour put down (wherever
-- it stands by then: an unbolted one may have been placed again elsewhere), the items that came of them, and
-- the spools.
local datanet = ix.datanet
local scene = {}

local SPOOL = "cable_spool"

local function IsTourItem(item)
	return item and (item.uniqueID == SPOOL or item.base == "base_dnet_device")
end

-- Takes every spool and packed device off the player, and ends any run of cable or unbolting they were in.
local function Clear(client)
	local character = client:GetCharacter()
	local inventory = character and character:GetInventory()

	if (inventory) then
		for _, item in pairs(inventory:GetItems()) do
			if (IsTourItem(item)) then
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

	Clear(client)
	scene.FaceOpen(client, room or 220)

	ctx.yaw = client:EyeAngles().y
	ctx.origin = client:GetPos()

	build(ctx)

	return function()
		for _, entity in ipairs(ctx.placed) do
			SafeRemoveEntity(entity)
		end

		for id in pairs(ctx.ids) do
			SafeRemoveEntity(datanet.GetDevice(id))
		end

		-- spools pulled back or dropped at the feet, and devices packed and put down as items
		for _, entity in ipairs(ents.FindByClass("ix_item")) do
			if (IsTourItem(ix.item.instances[entity.ixItemID]) and entity:GetPos():DistToSqr(ctx.origin) < 800 * 800) then
				entity:Remove()
			end
		end

		if (IsValid(client) and client:GetCharacter() == character) then
			Clear(client)
		end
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

--- Whether two relays see each other: nothing of the world between their tops, as their radio needs.
function scene.InSight(a, b)
	local function Top(entity)
		return entity:LocalToWorld(Vector(0, 0, entity:OBBMaxs().z - 1))
	end

	return !util.TraceLine({start = Top(a), endpos = Top(b), mask = MASK_SOLID_BRUSHONLY}).Hit
end

return scene
