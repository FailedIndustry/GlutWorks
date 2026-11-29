local datanet = ix.datanet

-- What can be fitted to a device: a data module (its own copy of the data it needs, kept without any network) and
-- a data stick (a copy in someone's pocket). A fitted item keeps only its uniqueID and data in the device's state
-- (`state.slots[slot] = {uniqueID, data}`); taking it out makes the item again. Clients see what is fitted through
-- NW2 strings `ixDnetSlot_<slot>`.

-- Which item goes in which slot, and how long it takes to fit or take out (a stick slides in; a module is screwed
-- in place behind a panel).
datanet.slotItems = {
	module = {uniqueID = "dnet_module", seconds = 5, fit = "Fitting the module...", remove = "Taking the module out..."},
	stick = {uniqueID = "dnet_stick", seconds = 0},
}

local function HasSlot(entity, slot)
	local spec = datanet.KindOf(entity)

	if (!spec) then
		return false
	end

	for _, name in ipairs(spec.slots) do
		if (name == slot) then
			return true
		end
	end

	return false
end

datanet.HasSlot = HasSlot

--- What is fitted in a device's slot: {uniqueID, data}, or nil.
function datanet.Fitted(entity, slot)
	return entity.dnet and entity.dnet.slots[slot] or nil
end

local function Show(entity, slot)
	local fitted = datanet.Fitted(entity, slot)

	entity:SetNW2String("ixDnetSlot_" .. slot, fitted and fitted.uniqueID or "")
end

hook.Add("DatanetDeviceAdopted", "ixDatanetSlots", function(entity, state)
	for slot in pairs(state.slots) do
		Show(entity, slot)
	end
end)

--- Fits an item into a device's slot. The item leaves the world; its data goes into the device. Returns whether
--- it did.
function datanet.Fit(entity, slot, item)
	if (!HasSlot(entity, slot) or datanet.Fitted(entity, slot)) then
		return false
	end

	local data = table.Copy(item.data or {})

	-- a module that never held anything takes the device's realm; a stick keeps whatever it was
	datanet.DataReplica(data, datanet.DeviceRealm(entity))

	entity.dnet.slots[slot] = {uniqueID = item.uniqueID, data = data}
	item:Remove()

	Show(entity, slot)
	hook.Run("DatanetSlotChanged", entity, slot, entity.dnet.slots[slot])
	datanet.QueueSave()

	return true
end

--- Takes what's in a device's slot out, into a player's hands (at their feet when they have no room), or into the
--- world in front of the device when nobody takes it. Returns the slot's contents.
function datanet.Unfit(entity, slot, client)
	local fitted = datanet.Fitted(entity, slot)

	if (!fitted) then
		return
	end

	entity.dnet.slots[slot] = nil

	local character = IsValid(client) and client:GetCharacter()
	local inventory = character and character:GetInventory()

	if (!inventory or !inventory:Add(fitted.uniqueID, 1, fitted.data)) then
		ix.item.Spawn(fitted.uniqueID, entity:WorldSpaceCenter() + entity:GetAngles():Forward() * 16, nil, angle_zero,
			fitted.data)
	end

	Show(entity, slot)
	hook.Run("DatanetSlotChanged", entity, slot, nil)
	datanet.QueueSave()

	return fitted
end

-- A stick going into a device without a screen merges at once with the device's module, if it's of its realm:
-- that is how a door nobody cabled hears about a revoked card.
local function MergeStick(entity)
	local spec = datanet.KindOf(entity)
	local stick = datanet.Fitted(entity, "stick")
	local module = datanet.ModuleReplica(entity)

	if (spec.screen or !stick or !module) then
		return
	end

	local replica = datanet.DataReplica(stick.data, module.realm)

	if (replica.realm != module.realm) then
		return
	end

	local changed = datanet.MergeAll({module, replica})

	datanet.MarkReplica(module)
	datanet.MarkReplica(replica)

	entity:EmitSound(changed > 0 and "buttons/button17.wav" or "buttons/button16.wav", 55)
end

hook.Add("DatanetSlotChanged", "ixDatanetSlotSync", function(entity, slot, fitted)
	if (!fitted) then
		datanet.RenderAll()
		return
	end

	if (slot == "stick") then
		MergeStick(entity)
	elseif (slot == "module") then
		-- a module fitted to a networked device joins its segment's data at once
		datanet.SyncSegment(datanet.SegmentMembers(entity))
	end

	datanet.UpdateLamps()
	datanet.RenderAll()
end)

-- A device packed into an item keeps what was fitted to it: it is part of its state. A device staff removed
-- drops it at its feet.
hook.Add("DatanetDeviceRemoved", "ixDatanetSlots", function(entity, state, bPacked)
	if (bPacked) then
		return
	end

	for slot in pairs(table.Copy(state.slots)) do
		datanet.Unfit(entity, slot)
	end
end)

-- ------------------------------------------------------------------ the options

-- The first item a player carries that goes in a slot: its own item, or another it also takes (a tap in a stick's).
local function Carried(client, info)
	local character = client:GetCharacter()
	local inventory = character and character:GetInventory()

	if (!inventory) then
		return
	end

	local item = inventory:GetItemsByUniqueID(info.uniqueID)[1]

	for uniqueID in pairs(item and {} or info.also or {}) do
		item = item or inventory:GetItemsByUniqueID(uniqueID)[1]
	end

	return item
end

-- Runs `done` once a player has stood at an entity for `seconds` (at once for none). Returns whether it began:
-- false while they are busy with another. `cancelled` runs if they stop or look away.
local function Timed(client, entity, seconds, text, done, cancelled)
	if (seconds <= 0) then
		done()
		return true
	end

	if (client.ixDnetBusy) then
		return false
	end

	client.ixDnetBusy = true
	client:SetAction(text, seconds)
	entity:EmitSound("physics/metal/metal_solid_impact_soft" .. math.random(1, 3) .. ".wav", 60)

	client:DoStaredAction(entity, function()
		client.ixDnetBusy = nil

		if (IsValid(entity) and datanet.CanReach(client, entity)) then
			done()
		end
	end, seconds, function()
		client.ixDnetBusy = nil
		client:SetAction()

		if (cancelled) then
			cancelled()
		end
	end)

	return true
end

datanet.Timed = Timed

function datanet.actions.fit(client, entity, data)
	local slot = tostring(data.slot or "")
	local info = datanet.slotItems[slot]

	if (!info or !HasSlot(entity, slot) or datanet.Fitted(entity, slot)) then
		return
	end

	if (!Carried(client, info)) then
		client:Notify("You have nothing to fit.")
		return
	end

	Timed(client, entity, info.seconds, info.fit, function()
		local item = Carried(client, info)

		if (item and !datanet.Fitted(entity, slot)) then
			datanet.Fit(entity, slot, item)
			entity:EmitSound(slot == "stick" and "buttons/button24.wav" or "buttons/lever8.wav", 55)
		end
	end)
end

function datanet.actions.unfit(client, entity, data)
	local slot = tostring(data.slot or "")
	local info = datanet.slotItems[slot]

	if (!info or !datanet.Fitted(entity, slot)) then
		return
	end

	Timed(client, entity, info.seconds, info.remove, function()
		if (datanet.Unfit(entity, slot, client)) then
			entity:EmitSound("buttons/lever7.wav", 55, 110)
		end
	end)
end
