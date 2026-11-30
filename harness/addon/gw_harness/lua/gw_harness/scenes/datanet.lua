-- The scenes the datanet tours share. Server only: a tour includes this inside its setup.
-- Each tour starts the player afresh, whatever an earlier tour left: carrying no cable, no packed device, no data
-- module, stick or tap, running no cable, turned to face open floor. The cleanup takes away every device the tour put
-- down (wherever it stands by then: an unbolted one may have been placed again elsewhere), the items that came of
-- them, the spools, and every replica of data they held, in memory and in the database; then the cards it gave, and
-- (scene.Regime) the regime as it was: its keys, its archive and its hubs' rows, whatever the tour did to them.
-- The authority tours (layer 3) add doors with Combine locks, regime hubs, terminals and cards, and call
-- scene.Authority first, which puts the player's own cards and sticks away until the tour ends.
local datanet = ix.datanet
local scene = {}

local SPOOL = "cable_spool"

local function IsTourItem(item)
	return item and (item.uniqueID == SPOOL or item.uniqueID == "dnet_module" or item.uniqueID == "dnet_stick"
		or item.uniqueID == "dnet_tap" or item.base == "base_dnet_device")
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
	local ctx = {client = client, placed = {}, ids = {}, before = {}, after = {}}
	local own = {}
	local inventory = character and character:GetInventory()

	-- the player's own cable, devices, modules and sticks are put away for the tour and given back after it: a
	-- tour never costs anyone what they carried in
	for _, item in pairs(inventory and inventory:GetItems() or {}) do
		if (IsTourItem(item)) then
			own[#own + 1] = {uniqueID = item.uniqueID, data = table.Copy(item.data or {})}
			item:Remove()
		end
	end

	datanet.EndRun(client)
	client.ixDnetBusy = nil
	scene.FaceOpen(client, room or 220)

	ctx.yaw = client:EyeAngles().y
	ctx.origin = client:GetPos()

	build(ctx)

	return function()
		for i = #ctx.before, 1, -1 do
			ctx.before[i]()
		end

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

		-- what the tour gave or changed besides its devices (cards, the regime), the last thing it changed first
		for i = #ctx.after, 1, -1 do
			ctx.after[i]()
		end

		if (IsValid(client) and client:GetCharacter() == character) then
			for _, kept in ipairs(own) do
				if (kept.uniqueID == SPOOL) then
					ix.stack.Give(character:GetInventory(), SPOOL, tonumber(kept.data.quantity) or 1)
				else
					character:GetInventory():Add(kept.uniqueID, 1, kept.data)
				end
			end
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

-- ------------------------------------------------------------------ the regime (layers 3 and after)

-- What Helix's data keeps for the realms: a rotated root's successor, and each realm's archive.
local REALM_DATA = {"datanetRealmAliases", "datanetArchives"}

--- What the regime is now, and the function that puts it back as it was: its root and registry, every key's role and
-- retirement (a key made since is taken away again, from memory and the database), the realm aliases and archives
-- Helix's data keeps, and the rows of every replica of the regime's realm that stood before (its archive, and its
-- hubs and modules wherever they are: the registry writes into all of them). An archive made since goes too. The
-- datanet checks use this as well (Lib.Datanet.KeepRegime).
function scene.KeepRegime()
	local regime = datanet.regime
	local root, registry = regime.root, regime.registry
	local keys, kept, stores = {}, {}, {}

	for id, key in pairs(datanet.keys) do
		keys[id] = {retired = key.retired, role = key.role}
	end

	for _, name in ipairs(REALM_DATA) do
		local value = ix.data.Get(name, nil, false, true)

		kept[name] = istable(value) and table.Copy(value) or value
	end

	for id, replica in pairs(datanet.replicas) do
		if (replica.realm == root) then
			stores[id] = {realm = replica.realm, sets = table.Copy(replica.sets), metHub = replica.metHub}
		end
	end

	return function()
		local made = {}

		for id, key in pairs(datanet.keys) do
			local before = keys[id]

			if (!before) then
				made[#made + 1] = id
			elseif (key.retired != before.retired or key.role != before.role) then
				key.retired, key.role = before.retired, before.role
				datanet.SaveKey(key)
			end
		end

		for _, id in ipairs(made) do
			datanet.keys[id] = nil

			local query = mysql:Delete("ix_dnet_keys")
				query:Where("id", id)
			query:Execute()
		end

		regime.root, regime.registry = root, registry

		-- an archive made since is no one's once the archives are put back
		local before = {}

		for _, id in pairs(istable(kept.datanetArchives) and kept.datanetArchives or {}) do
			before[id] = true
		end

		for _, id in pairs(ix.data.Get("datanetArchives", {}, false, true)) do
			if (!before[id] and !stores[id]) then
				Forget({[id] = true})
			end
		end

		for _, name in ipairs(REALM_DATA) do
			if (kept[name] == nil) then
				ix.data.Delete(name, false, true)
			else
				ix.data.Set(name, kept[name], false, true)
			end
		end

		for id, store in pairs(stores) do
			local replica = datanet.replicas[id]

			if (replica) then
				-- saved again: what the tour wrote may have been saved meanwhile
				replica.realm, replica.sets, replica.metHub = store.realm, store.sets, store.metHub
				datanet.MarkReplica(replica)
			end
		end
	end
end

--- Keeps the regime for the tour: its cleanup puts it back (scene.KeepRegime). Call it first, before anything the
-- tour issues or writes.
function scene.Regime(ctx)
	ctx.after[#ctx.after + 1] = scene.KeepRegime()
end

--- Claims a device for the regime, as the city's own are (one another plugin spawns, such as a lock, is adopted
-- first: it would be a moment after it appeared). Returns it.
function scene.Claim(ctx, entity)
	datanet.Adopt(entity)
	datanet.Claim(entity, datanet.regime.root)
	ctx.ids[datanet.NodeID(entity)] = true

	return entity
end

--- A citizen the registry knows who is no character on the server: their record opened as the registry opens one,
-- in the realm's archive and every regime hub (scene.Regime takes it back). Returns what their papers would name:
-- {char, name, number}.
function scene.Citizen(ctx, name, number)
	local subject = {char = 990000000 + (tonumber(number) or 0), name = name, number = number}

	datanet.WriteRealm(datanet.regime.root, "records", tostring(subject.char), {number = number, name = name,
		status = "CITIZEN", wanted = ""})

	return subject
end

--- An entry on a citizen's record (from scene.Citizen), filed `days` ago by `author`.
function scene.Entry(ctx, subject, kind, points, text, author, days)
	datanet.WriteRealm(datanet.regime.root, "entries", tostring(datanet.NextStamp()), {
		record = tostring(subject.char), kind = kind, points = points or 0, text = text, author = author or "",
		card = "", node = "", time = os.time() - (days or 0) * 86400,
	})
end

-- ------------------------------------------------------------------ sabotage and the city (layer 5)

--- Lends the player `amount` of an item (a toolkit, electronics): the cleanup takes back what is left of it.
function scene.Lend(ctx, uniqueID, amount)
	local inventory = ctx.client:GetCharacter():GetInventory()

	if (ix.stack.IsStackable(uniqueID)) then
		local before = ix.stack.Count(inventory, uniqueID)

		ix.stack.Give(inventory, uniqueID, amount)

		ctx.after[#ctx.after + 1] = function()
			local extra = ix.stack.Count(inventory, uniqueID) - before

			if (extra > 0) then
				ix.stack.Take(inventory, uniqueID, extra)
			end
		end

		return
	end

	local before = {}

	for _, item in pairs(inventory:GetItems()) do
		before[item:GetID()] = true
	end

	inventory:Add(uniqueID, amount or 1)

	local lent = {}

	for _, item in pairs(inventory:GetItems()) do
		if (!before[item:GetID()] and item.uniqueID == uniqueID) then
			lent[#lent + 1] = item:GetID()
		end
	end

	ctx.after[#ctx.after + 1] = function()
		for _, id in ipairs(lent) do
			if (ix.item.instances[id]) then
				ix.item.instances[id]:Remove()
			end
		end
	end
end

--- Puts the player in a faction for the tour (the uniform the city's machines don't read); the cleanup puts back
-- the one they had.
function scene.Role(ctx, faction)
	local client, character = ctx.client, ctx.client:GetCharacter()
	local before, team = character:GetFaction(), client:Team()

	character:SetFaction(faction)
	client:SetTeam(faction)

	ctx.after[#ctx.after + 1] = function()
		if (character) then
			character:SetFaction(before)
		end

		if (IsValid(client) and client:GetCharacter() == character) then
			client:SetTeam(team)
		end
	end
end

--- Runs `action` once `condition` holds, looked at five times a second while the tour lasts.
function scene.When(ctx, condition, action)
	ctx.whens = (ctx.whens or 0) + 1

	local name = "gwDatanetTour" .. ctx.client:EntIndex() .. "_" .. ctx.whens

	timer.Create(name, 0.2, 0, function()
		if (!IsValid(ctx.client)) then
			timer.Remove(name)
		elseif (condition()) then
			timer.Remove(name)
			action()
		end
	end)

	ctx.after[#ctx.after + 1] = function()
		timer.Remove(name)
	end
end

--- A blank card lying at `position`, for the tour to sign later; `callback(item)` once it exists. The cleanup takes
-- it back wherever it is.
function scene.Blank(ctx, position, callback)
	ix.item.Spawn("dnet_card", position, function(item)
		ctx.after[#ctx.after + 1] = function()
			local held = ix.item.instances[item:GetID()]

			if (held) then
				held:Remove()
			end
		end

		callback(item)
	end, angle_zero, {})
end

--- Puts `amount` tokens in a city safe placed for the tour; the cleanup takes out whatever it holds then.
function scene.Tokens(ctx, safe, amount)
	local inventory = safe:GetInventory()

	if (!inventory) then
		return false
	end

	ix.stack.Give(inventory, "token", amount)

	ctx.after[#ctx.after + 1] = function()
		for _, item in pairs(inventory:GetItems()) do
			item:Remove()
		end
	end

	return true
end

--- What cityeconomy's ixCityStores timer does once a minute (sv_stores.lua), done now, as the timer's own function
-- can't be reached: every city machine that reaches a hub writes what it holds to `stores`. Cables laid this tick
-- are counted (the segments are worked out first).
function scene.ReportStores()
	local economy = ix.plugin.list.cityeconomy

	if (!economy or !economy.DescribeStore or !datanet.datasets.stores) then
		return
	end

	datanet.RecomputeTopology()

	for _, class in ipairs({"ix_city_safe", "ix_rationdispenser", "ix_depot_pad"}) do
		for _, entity in ipairs(ents.FindByClass(class)) do
			if (entity.dnet and #datanet.HubsFor(entity) > 0) then
				local kind, holds = economy:DescribeStore(entity)

				datanet.Write(entity, "stores", datanet.NodeID(entity), {kind = kind, place = datanet.Place(entity),
					holds = holds, time = os.time()})
			end
		end
	end
end

--- Whether two relays see each other: nothing of the world between their tops, as their radio needs.
function scene.InSight(a, b)
	local function Top(entity)
		return entity:LocalToWorld(Vector(0, 0, entity:OBBMaxs().z - 1))
	end

	return !util.TraceLine({start = Top(a), endpos = Top(b), mask = MASK_SOLID_BRUSHONLY}).Hit
end

-- ------------------------------------------------------------------ authority (layer 3)

-- What the authority tours hand out and take back again.
local AUTHORITY_ITEMS = {cid = true, dnet_card = true, dnet_stick = true, dnet_module = true, dnet_toolkit = true}

local function Registry()
	return datanet.GetKey(datanet.regime.registry)
end

-- Adds an item to an inventory and returns the new instance (nil when it doesn't fit).
local function Given(inventory, uniqueID, data)
	local before = {}

	for _, item in pairs(inventory:GetItems()) do
		before[item:GetID()] = true
	end

	inventory:Add(uniqueID, 1, data or {})

	for _, item in pairs(inventory:GetItems()) do
		if (item.uniqueID == uniqueID and !before[item:GetID()]) then
			return item
		end
	end
end

--- For a tour about cards: the player's own cards (their papers and any keycard), sticks, modules and toolkits are
-- put away until it ends, so a reader sees only the cards the tour hands out, and Insert data stick takes the
-- tour's stick (it takes the first one carried). The cleanup takes away the cards, sticks, modules and tools the
-- tour gave or printed, in the pockets or on the floor; the keys it made (a realm founded) and the replicas its
-- devices and sticks held, with their rows; and gives the player's own things back. The regime's keys, and
-- anything that stood before the tour, are left alone.
function scene.Authority(ctx)
	local client = ctx.client
	local character = client:GetCharacter()
	local inventory = character:GetInventory()
	local stash, keys, replicas, held = {}, {}, {}, {}

	for id in pairs(datanet.keys) do
		keys[id] = true
	end

	for id in pairs(datanet.replicas) do
		replicas[id] = true
	end

	for _, item in pairs(inventory:GetItems()) do
		if (AUTHORITY_ITEMS[item.uniqueID]) then
			stash[#stash + 1] = {uniqueID = item.uniqueID, data = table.Copy(item.data or {})}
			item:Remove()
		end
	end

	-- the keys and replicas a thing of the tour's holds
	local function Hold(data)
		if (!istable(data)) then
			return
		end

		if (isstring(data.replica)) then
			held[data.replica] = true
		end

		for _, kid in ipairs(istable(data.keys) and data.keys or {}) do
			held[kid] = true
		end
	end

	-- before the devices go: what is fitted goes with them (not onto the floor), and their sessions
	ctx.before[#ctx.before + 1] = function()
		for _, entity in ipairs(ctx.placed) do
			local state = IsValid(entity) and entity.dnet

			if (state) then
				Hold({replica = state.replica, keys = state.keys})

				for _, fitted in pairs(state.slots or {}) do
					Hold(fitted.data)
				end

				state.slots = {}
				datanet.sessions[entity] = nil
			end
		end
	end

	ctx.after[#ctx.after + 1] = function()
		local bSame = IsValid(client) and client:GetCharacter() == character

		if (bSame) then
			for _, item in pairs(inventory:GetItems()) do
				if (AUTHORITY_ITEMS[item.uniqueID]) then
					Hold(item.data)
					item:Remove()
				end
			end
		end

		for _, entity in ipairs(ents.FindByClass("ix_item")) do
			local item = ix.item.instances[entity.ixItemID]

			if (item and AUTHORITY_ITEMS[item.uniqueID] and entity:GetPos():DistToSqr(ctx.origin) < 800 * 800) then
				Hold(item.data)
				entity:Remove()
			end
		end

		for id in pairs(held) do
			if (datanet.keys[id] and !keys[id] and id != datanet.regime.root and id != datanet.regime.registry) then
				datanet.keys[id] = nil

				local query = mysql:Delete("ix_dnet_keys")
					query:Where("id", id)
				query:Execute()
			elseif (datanet.replicas[id] and !replicas[id]) then
				datanet.replicas[id] = nil
				datanet.dirtyReplicas[id] = nil

				local query = mysql:Delete("ix_dnet_replicas")
					query:Where("id", id)
				query:Execute()
			end
		end

		if (bSame) then
			for _, own in ipairs(stash) do
				if (!inventory:Add(own.uniqueID, 1, own.data)) then
					ix.item.Spawn(own.uniqueID, client:GetPos() + Vector(0, 0, 40), nil, angle_zero, own.data)
				end
			end
		end
	end
end

--- A hub claimed for the regime, `forward` ahead and `right` to the right, its front to the player.
function scene.Hub(ctx, forward, right)
	local hub = scene.Place(ctx, "ix_dnet_hub", forward, right, 0, 180)

	datanet.Claim(hub, datanet.regime.root)

	return hub
end

--- A terminal facing the player: the regime's, or one nobody claimed when `bOpen`.
function scene.Terminal(ctx, forward, right, bOpen)
	local terminal = scene.Place(ctx, "ix_dnet_terminal", forward, right, 0, 180)

	if (!bOpen) then
		datanet.Claim(terminal, datanet.regime.root)
	end

	return terminal
end

--- A door standing `forward` ahead, its hinge `right` to the player's right, facing them, with a Combine lock fitted
-- by its handle as a unit fits one (its light: green open, blue locked, red refused). The door's leaf reaches about
-- 47 units to the player's right of its hinge, its handle at 43. The lock belongs to the regime, or to no realm when
-- `bUnclaimed`, and starts locked (the door shut and locked) when `bLocked`. Returns the lock and its door.
function scene.Door(ctx, forward, right, bLocked, bUnclaimed)
	local heading = Angle(0, ctx.yaw, 0)
	local spot = ctx.origin + heading:Forward() * forward + heading:Right() * right
	local floor = util.TraceLine({start = spot + Vector(0, 0, 40), endpos = spot - Vector(0, 0, 160), mask = MASK_SOLID_BRUSHONLY})
	local ground = (floor.Hit and !floor.StartSolid) and floor.HitPos or spot
	local door = ents.Create("prop_door_rotating")

	door:SetModel("models/props_c17/door01_left.mdl")
	door:SetKeyValue("hardware", "1")
	door:SetKeyValue("distance", "90")
	door:SetKeyValue("speed", "100")
	door:SetKeyValue("returndelay", "-1")
	door:SetKeyValue("spawnflags", "8192") -- a press shuts it as well as opens it
	door:SetPos(ground + Vector(0, 0, 55))
	door:SetAngles(Angle(0, ctx.yaw + 180, 0))
	door:Spawn()
	door:Activate()
	ctx.placed[#ctx.placed + 1] = door

	local lock = ents.Create("ix_combinelock")

	lock:SetPos(door:GetPos())
	lock:Spawn()
	lock:Activate()
	ctx.placed[#ctx.placed + 1] = lock

	-- where a unit aiming at the door's face would fit it
	lock:SetDoor(door, lock:GetLockPosition(door, door:GetForward():Angle()))

	-- a lock someone fitted is adopted half a second on; this one at once, so the tour can cable and claim it
	datanet.Adopt(lock)
	ctx.ids[datanet.NodeID(lock)] = true

	if (!bUnclaimed) then
		datanet.Claim(lock, datanet.regime.root)
	end

	if (bLocked) then
		lock:SetLocked(true)
	end

	return lock, door
end

--- A data module screwed into a device, as Fit data module leaves it.
function scene.Module(ctx, device)
	local item = Given(ctx.client:GetCharacter():GetInventory(), "dnet_module")

	if (item) then
		datanet.Fit(device, "module", item)
	end
end

--- Puts an item in the player's pockets (at their feet when they're full).
function scene.Give(ctx, uniqueID, data)
	if (!Given(ctx.client:GetCharacter():GetInventory(), uniqueID, data)) then
		ix.item.Spawn(uniqueID, ctx.client:GetPos() + Vector(0, 0, 40), nil, angle_zero, data or {})
	end
end

--- A regime keycard at `tier` (1 CITIZEN, 2 UNIT, 3 COMMAND, 4 ADMINISTRATION) in the player's pockets, printed by
-- the registry with their name, no PIN set. Returns the item.
function scene.Card(ctx, tier)
	local character = ctx.client:GetCharacter()
	local item = Given(character:GetInventory(), "dnet_card")

	if (item) then
		datanet.IssueCard(Registry(), item, {char = character:GetID(), name = character:GetName(),
			number = tostring(character:GetData("cid", ""))}, tier, "TOUR")
	end

	return item
end

--- A regime keycard at `tier`, printed by the registry for someone else (`name`), lying on the floor `forward` ahead
-- and `right` to the right. Returns its certificate.
function scene.FloorCard(ctx, tier, name, forward, right)
	local card = {data = {}}

	function card:SetData(key, value)
		self.data[key] = value
	end

	function card:GetData(key, default)
		local value = self.data[key]

		if (value == nil) then
			return default
		end

		return value
	end

	datanet.IssueCard(Registry(), card, {char = 0, name = name, number = ""}, tier, "TOUR")

	local heading = Angle(0, ctx.yaw, 0)
	local position = ctx.origin + heading:Forward() * forward + heading:Right() * right + Vector(0, 0, 8)

	ix.item.Spawn("dnet_card", position, function(_, entity)
		if (IsValid(entity)) then
			ctx.placed[#ctx.placed + 1] = entity
		end
	end, angle_zero, card.data)

	return card.data.cert
end

--- A card signed by the regime's registry at a tier (1 CITIZEN, 2 UNIT, 3 COMMAND, 4 ADMINISTRATION), naming
-- `subject` ({char, name, number}) or the player: in their pockets, or lying at `position`. The cleanup takes it
-- back wherever it is. Returns the item (in pockets). (scene.Card is the layer 3 one: the player's own, no subject.)
function scene.SignedCard(ctx, tier, subject, position)
	local character = ctx.client:GetCharacter()

	subject = subject or {char = character:GetID(), name = character:GetName(),
		number = tostring(character:GetData("cid", ""))}

	local function Sign(item)
		datanet.IssueCard(Registry(), item, subject, tier, "CIVIL REGISTRY")

		ctx.after[#ctx.after + 1] = function()
			local held = ix.item.instances[item:GetID()]

			if (held) then
				held:Remove()
			end
		end
	end

	if (position) then
		ix.item.Spawn("dnet_card", position, function(item)
			Sign(item)
		end, angle_zero, {})

		return
	end

	local item = Given(character:GetInventory(), "dnet_card")

	if (item) then
		Sign(item)
	end

	return item
end

return scene
