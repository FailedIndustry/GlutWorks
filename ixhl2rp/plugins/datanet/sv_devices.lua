local PLUGIN = PLUGIN
local datanet = ix.datanet

-- Devices on the server: node IDs, adopting an entity as a device, saving and loading, packing a device into an
-- item and placing it back. Links and segments are in sv_links.lua.

-- Every device present, by node ID.
datanet.devices = datanet.devices or {}
-- Every node ID ever given out, so none is given twice (a packed device keeps its ID in an item).
datanet.givenIDs = datanet.givenIDs or {}
-- Saved states of devices another plugin spawns, waiting for their entity: {[id] = {class, pos, ang, state}}.
datanet.waiting = datanet.waiting or {}

local ID_LETTERS = "0123456789ACEFHJKLMNPRTWXY"

--- A node ID nobody has had: the kind's prefix and four letters.
function datanet.NewNodeID(prefix)
	for _ = 1, 200 do
		local letters = {}

		for i = 1, 4 do
			local index = math.random(1, #ID_LETTERS)

			letters[i] = ID_LETTERS:sub(index, index)
		end

		local id = prefix .. "-" .. table.concat(letters)

		if (!datanet.givenIDs[id] and !datanet.devices[id]) then
			datanet.givenIDs[id] = true
			return id
		end
	end

	error("no free node ID for prefix " .. prefix)
end

--- A device's settings, with a default for whatever is unset.
function datanet.Setting(entity, key, default)
	local state = entity.dnet

	if (!state or state.settings[key] == nil) then
		return default
	end

	return state.settings[key]
end

function datanet.SetSetting(entity, key, value)
	entity.dnet.settings[key] = value
	datanet.QueueSave()
end

--- Makes an entity a device: gives it a node ID (or the one in `state`), its state, and a place in the network.
--- Called by a device's Initialize, or when a device another plugin spawned is found.
function datanet.Adopt(entity, state)
	local spec = datanet.KindOf(entity)

	if (!spec or entity.dnet) then
		return
	end

	state = state or {}
	state.id = state.id or datanet.NewNodeID(spec.prefix)
	state.settings = state.settings or {}
	state.slots = state.slots or {}

	-- a second entity with an ID already standing (a duplicated device) gets a new one
	if (IsValid(datanet.devices[state.id]) and datanet.devices[state.id] != entity) then
		state.id = datanet.NewNodeID(spec.prefix)
	end

	datanet.givenIDs[state.id] = true
	entity.dnet = state
	entity:SetNW2String("ixDnetID", state.id)
	entity:SetNWInt("ixDnetLamp", datanet.LAMP_ALONE)
	datanet.devices[state.id] = entity
	entity.ixDnetPlace = datanet.PlaceOf(entity:GetPos())

	hook.Run("DatanetDeviceAdopted", entity, state)

	datanet.MarkTopology()
	datanet.QueueSave()
end

--- The device with a node ID, if it stands in the world.
function datanet.GetDevice(id)
	local entity = datanet.devices[id]

	return IsValid(entity) and entity or nil
end

--- A device's place, upper case for a screen ("" outside every area).
function datanet.Place(entity)
	return string.upper(entity.ixDnetPlace or "")
end

--- How a device is described on a screen: "T-4F21 TERMINAL" and its place.
function datanet.Describe(entity)
	local spec = datanet.KindOf(entity)

	return datanet.NodeID(entity) .. " " .. string.upper(spec and spec.kind or "device")
end

-- A device removed: its links go with it, unless the map is being cleaned up or the server is stopping (it comes
-- back then from the save), or it was packed (its state went with the item).
hook.Add("EntityRemoved", "ixDatanetDevices", function(entity)
	local state = entity.dnet

	if (!state or datanet.devices[state.id] != entity) then
		return
	end

	datanet.devices[state.id] = nil
	datanet.MarkTopology()

	if (ix.shuttingDown or (Schema and Schema.bCleaningUp)) then
		return
	end

	hook.Run("DatanetDeviceRemoved", entity, state, entity.ixDnetPacked == true)

	datanet.DropLinks(state.id)
	datanet.QueueSave()
end)

-- ------------------------------------------------------------------ saving

function datanet.QueueSave()
	timer.Create("ixDatanetSave", 1, 1, function()
		if (!ix.shuttingDown) then
			PLUGIN:SaveDevices()
		end
	end)
end

function PLUGIN:SaveDevices()
	-- a load that hasn't happened yet must not be overwritten with nothing
	if (!self.bLoaded) then
		return
	end

	local devices = {}

	for id, entity in pairs(datanet.devices) do
		if (IsValid(entity) and !entity.ixDnetPacked) then
			local spec = datanet.KindOf(entity)

			devices[#devices + 1] = {
				id = id, class = entity:GetClass(), pos = entity:GetPos(), ang = entity:GetAngles(),
				state = entity.dnet, match = spec.match and spec.match(entity) or nil,
			}
		end
	end

	-- states still waiting for their entity are kept as they were
	for id, record in pairs(datanet.waiting) do
		if (!datanet.devices[id]) then
			devices[#devices + 1] = record
		end
	end

	local cables = {}

	for _, cable in pairs(datanet.cables) do
		cables[#cables + 1] = {a = cable.a, b = cable.b, meters = cable.meters, points = cable.points}
	end

	local ids = {}

	for id in pairs(datanet.givenIDs) do
		ids[#ids + 1] = id
	end

	self:SetData({version = 1, devices = devices, cables = cables, ids = ids})
end

function PLUGIN:SaveData()
	self:SaveDevices()
end

function PLUGIN:LoadData()
	local data = self:GetData()

	self.bLoaded = true

	for _, id in ipairs(data.ids or {}) do
		datanet.givenIDs[id] = true
	end

	datanet.waiting = {}
	datanet.bMatched = false

	for _, record in ipairs(data.devices or {}) do
		local spec = datanet.kinds[record.class]

		if (!spec or !record.id or !record.state) then
			-- a kind that no longer exists: kept, in case it comes back
			if (record.id) then
				datanet.waiting[record.id] = record
			end
		elseif (spec.spawnedElsewhere) then
			datanet.waiting[record.id] = record
		elseif (!datanet.GetDevice(record.id)) then
			local entity = ents.Create(record.class)

			if (IsValid(entity)) then
				entity:SetPos(record.pos)
				entity:SetAngles(record.ang)
				entity.ixDnetState = record.state
				entity:Spawn()
				entity:Activate()
			else
				datanet.waiting[record.id] = record
			end
		end
	end

	datanet.cables = {}

	for _, cable in ipairs(data.cables or {}) do
		if (cable.a and cable.b) then
			local points = {}

			for _, point in ipairs(istable(cable.points) and cable.points or {}) do
				if (isvector(point)) then
					points[#points + 1] = point
				end
			end

			datanet.cables[datanet.LinkKey(cable.a, cable.b)] = {a = cable.a, b = cable.b, meters = cable.meters or 0,
				points = points}
		end
	end

	datanet.SendCables()
	datanet.MarkTopology()

	-- entities other plugins spawn come up in their own LoadData: look for them once they have
	timer.Simple(3, datanet.MatchWaiting)
end

--- Gives the devices another plugin spawned their saved state: the entity of the saved class standing where it
--- was saved. One that finds none keeps waiting (and stays in the save).
function datanet.MatchWaiting()
	for id, record in pairs(datanet.waiting) do
		local spec = datanet.kinds[record.class]

		if (spec and spec.spawnedElsewhere and record.pos) then
			for _, entity in ipairs(ents.FindByClass(record.class)) do
				-- by what the kind knows it by (a lock by its door), else by where it stood
				local bSame

				if (record.match and spec.match) then
					bSame = spec.match(entity) == record.match
				else
					bSame = entity:GetPos():DistToSqr(record.pos) < 16 * 16
				end

				if (!entity.dnet and bSame) then
					datanet.waiting[id] = nil
					datanet.Adopt(entity, record.state)
					break
				end
			end
		end
	end

	datanet.bMatched = true

	-- whatever is still unadopted is a new device: one standing in the map from before the datanet (a Combine lock)
	-- belongs to the realm its kind came from
	for class, spec in pairs(datanet.kinds) do
		if (spec.spawnedElsewhere) then
			for _, entity in ipairs(ents.FindByClass(class)) do
				if (!entity.dnet) then
					datanet.Adopt(entity)

					if (spec.legacyRealm == "regime" and datanet.regime and datanet.regime.root and datanet.Claim) then
						datanet.Claim(entity, datanet.regime.root)
					end
				end
			end
		end
	end

	-- cables to the devices just matched were left out when the save was loaded: clients hear them now
	datanet.SendCables()
end

-- Devices another plugin spawns after the first match (placed by a player or staff) are adopted as they appear.
hook.Add("OnEntityCreated", "ixDatanetAdopt", function(entity)
	local spec = datanet.kinds[entity:GetClass()]

	if (spec and spec.spawnedElsewhere) then
		timer.Simple(0.5, function()
			-- before the first match, an entity coming up with the map may be one of the saved ones
			if (IsValid(entity) and !entity.dnet and datanet.bMatched) then
				datanet.Adopt(entity)

				-- what only staff place (a forcefield, the city's machines) is the regime's from the start; a lock a
				-- player fits to a door pairs with the first good card instead
				if (spec.alwaysRegime and datanet.regime and datanet.regime.root and datanet.Claim) then
					datanet.Claim(entity, datanet.regime.root)
				end
			end
		end)
	end
end)

-- ------------------------------------------------------------------ packing and placing

--- Whether a player can act on a device in front of them: alive, in character, untied, within reach.
function datanet.CanReach(client, entity)
	local interaction = ix.plugin.list.interaction

	if (interaction and interaction.CanUseEntity) then
		return interaction:CanUseEntity(client, entity) != false
	end

	return IsValid(client) and client:Alive() and client:GetCharacter() != nil and !client:IsRestricted()
		and client:GetShootPos():DistToSqr(entity:NearestPoint(client:GetShootPos())) < 112 * 112
end

--- Packs a device into its item, in the player's hands (at their feet when they have no room). Its cables come
--- off. Returns whether it did.
function datanet.Pack(entity, client)
	local spec = datanet.KindOf(entity)

	if (!spec or !spec.item or !entity.dnet) then
		return false
	end

	local state = entity.dnet

	hook.Run("DatanetDevicePacking", entity, state, client)

	-- it leaves the network now, not at the end of the tick: its item may be placed again at once
	entity.ixDnetPacked = true
	datanet.devices[state.id] = nil
	hook.Run("DatanetDeviceRemoved", entity, state, true)
	datanet.DropLinks(state.id)
	datanet.MarkTopology()

	local character = client:GetCharacter()
	local inventory = character and character:GetInventory()
	local data = {dnet = state}

	if (!inventory or !inventory:Add(spec.item, 1, data)) then
		ix.item.Spawn(spec.item, client:GetPos() + Vector(0, 0, 16), nil, angle_zero, data)
	end

	entity:EmitSound("physics/metal/metal_box_impact_hard" .. math.random(1, 3) .. ".wav", 70)
	entity:Remove()

	return true
end

-- How long into unbolting each player is, so a second press doesn't start a second one.
local function Unbolt(entity, client)
	local spec = datanet.KindOf(entity)

	if (!spec or !spec.item or client.ixDnetBusy) then
		return
	end

	client.ixDnetBusy = true
	client:SetAction("Unbolting...", spec.unbolt)
	entity:EmitSound("physics/metal/metal_grenade_impact_hard" .. math.random(1, 3) .. ".wav", 70, 90)

	-- the wrench's noise goes on while it takes
	local noise = "ixDnetUnbolt" .. client:EntIndex()

	timer.Create(noise, 1.4, math.floor(spec.unbolt / 1.4), function()
		if (IsValid(entity)) then
			entity:EmitSound("physics/metal/metal_solid_impact_soft" .. math.random(1, 3) .. ".wav", 72, 80)
		end
	end)

	client:DoStaredAction(entity, function()
		client.ixDnetBusy = nil
		timer.Remove(noise)

		if (IsValid(entity) and datanet.CanReach(client, entity)) then
			datanet.Pack(entity, client)
		end
	end, spec.unbolt, function()
		client.ixDnetBusy = nil
		timer.Remove(noise)
		client:SetAction()
	end)
end

datanet.Unbolt = Unbolt

--- Places a packed device where a player aims: on a floor for a floor device, on a wall for a wall one. The item's
--- state goes into the new entity, node ID and all. Returns the entity, or nil and why not.
function datanet.PlaceFromItem(client, item)
	local spec

	for _, kind in pairs(datanet.kinds) do
		if (kind.item == item.uniqueID) then
			spec = kind
			break
		end
	end

	if (!spec) then
		return nil, "That can't be placed."
	end

	local start = client:GetShootPos()
	local trace = util.TraceLine({
		start = start,
		endpos = start + client:GetAimVector() * 96,
		filter = client,
		mask = MASK_SOLID,
	})

	if (!trace.Hit or trace.HitSky or (IsValid(trace.Entity) and !trace.Entity:IsWorld()
		and trace.Entity:GetClass() != "prop_physics")) then
		return nil, "There's nowhere there to put it."
	end

	local bWall = spec.mount == "wall"

	if (bWall and math.abs(trace.HitNormal.z) > 0.3) then
		return nil, "That goes on a wall."
	elseif (!bWall and trace.HitNormal.z < 0.7) then
		return nil, "That has to stand on something flat."
	end

	local entity = ents.Create(spec.class)

	if (!IsValid(entity)) then
		return nil, "That can't be placed."
	end

	local angles

	if (bWall) then
		angles = trace.HitNormal:Angle()
	else
		local toward = (client:GetPos() - trace.HitPos):Angle()

		angles = Angle(0, toward.y, 0)
	end

	entity:SetAngles(angles)
	entity:SetPos(trace.HitPos)
	entity.ixDnetState = table.Copy(item:GetData("dnet", {}))
	entity:Spawn()
	entity:Activate()

	-- rest it on the surface rather than half inside it
	local mins = entity:OBBMins()

	if (bWall) then
		entity:SetPos(trace.HitPos + trace.HitNormal * -mins.x)
	else
		entity:SetPos(trace.HitPos + Vector(0, 0, -mins.z))
	end

	-- nothing may stand where it would: a player, another device, anything solid but the world
	local low, high = entity:WorldSpaceAABB()
	local shrink = Vector(1, 1, 1)

	for _, other in ipairs(ents.FindInBox(low + shrink, high - shrink)) do
		if (other != entity and !other:IsMarkedForDeletion() and (other:IsPlayer() or datanet.IsDevice(other) or other:GetClass() == "prop_physics")) then
			-- it goes back to being the item, which stays where it was
			entity.ixDnetPacked = true
			entity:Remove()

			return nil, "Something is in the way."
		end
	end

	entity.ixDnetPlace = datanet.PlaceOf(entity:GetPos())
	entity:EmitSound("physics/metal/metal_box_impact_soft" .. math.random(1, 3) .. ".wav", 65)

	datanet.SendCables()
	datanet.QueueSave()

	return entity
end
