local PLUGIN = PLUGIN
local datanet = ix.datanet

-- Sabotage: devices take damage and break (dark, linking nothing) until someone repairs them with tools and
-- parts; jammers silence the relays around them; taps clipped to a device's cable port copy every row written
-- across its segment.

datanet.deviceHealth = {terminal = 150, hub = 220, junction = 90, relay = 60, jammer = 60}
datanet.repairSeconds = 15
datanet.repairParts = 2
datanet.jamRange = 1200

-- ------------------------------------------------------------------ damage and repair

local function MaxHealth(entity)
	local spec = datanet.KindOf(entity)

	return spec and datanet.deviceHealth[spec.kind]
end

function datanet.Break(entity)
	local state = entity.dnet

	if (!state or state.broken) then
		return
	end

	state.broken, state.health = true, 0
	entity:SetNW2Bool("ixDnetBroken", true)
	entity:EmitSound("ambient/energy/spark" .. math.random(1, 6) .. ".wav", 75)
	entity:EmitSound("physics/metal/metal_box_break" .. math.random(1, 2) .. ".wav", 70)

	local effect = EffectData()

	effect:SetOrigin(entity:WorldSpaceCenter())
	effect:SetMagnitude(2)
	effect:SetScale(1)
	util.Effect("Sparks", effect)

	-- whoever stood at its screen is pushed off it
	local session = datanet.sessions[entity]

	if (session and session.operator) then
		datanet.StepAway(session)
	end

	hook.Run("DatanetDeviceBroken", entity)

	datanet.MarkTopology()
	datanet.QueueSave()
end

function datanet.Repair(entity)
	local state = entity.dnet

	if (!state or !state.broken) then
		return
	end

	state.broken, state.health = nil, MaxHealth(entity)
	entity:SetNW2Bool("ixDnetBroken", false)
	entity:EmitSound("buttons/button19.wav", 60)

	datanet.MarkTopology()
	datanet.QueueSave()
end

hook.Add("DatanetDeviceAdopted", "ixDatanetSabotage", function(entity, state)
	entity:SetNW2Bool("ixDnetBroken", state.broken == true)
end)

function PLUGIN:EntityTakeDamage(entity, damage)
	local most = MaxHealth(entity)

	if (!most or !entity.dnet or entity.dnet.broken) then
		return
	end

	local health = (entity.dnet.health or most) - damage:GetDamage()

	entity.dnet.health = health

	if (health <= 0) then
		datanet.Break(entity)
	elseif (math.random() < 0.3) then
		entity:EmitSound("ambient/energy/spark" .. math.random(1, 6) .. ".wav", 60, 110)
	end
end

function datanet.actions.repair(client, entity)
	if (!datanet.IsBroken(entity)) then
		return
	end

	local inventory = client:GetCharacter():GetInventory()

	if (!inventory:HasItem("dnet_toolkit")) then
		client:Notify("You need tools to mend it.")
		return
	elseif (ix.stack.Count(inventory, "electronics") < datanet.repairParts) then
		client:Notify(string.format("It needs %d lots of electronic components.", datanet.repairParts))
		return
	end

	datanet.Timed(client, entity, datanet.repairSeconds, "Repairing...", function()
		if (datanet.IsBroken(entity) and ix.stack.Take(inventory, "electronics", datanet.repairParts)) then
			datanet.Repair(entity)
		end
	end)
end

-- ------------------------------------------------------------------ jammers

--- Whether a point is inside a working jammer's reach.
function datanet.Jammed(position)
	for _, entity in ipairs(ents.FindByClass("ix_dnet_jammer")) do
		if (entity.dnet and entity.dnet.settings.on and !datanet.IsBroken(entity) and !entity:IsMarkedForDeletion()
			and entity:GetPos():DistToSqr(position) < datanet.jamRange * datanet.jamRange) then
			return entity
		end
	end
end

hook.Add("DatanetCanLink", "ixDatanetJammer", function(a, b, kind)
	if (kind == "radio" and (datanet.Jammed(a:GetPos()) or datanet.Jammed(b:GetPos()))) then
		return false
	end
end)

function datanet.ToggleJammer(entity, client)
	local on = !datanet.Setting(entity, "on", false)

	datanet.SetSetting(entity, "on", on)
	entity:SetNW2Bool("ixDnetJamming", on)
	entity:EmitSound(on and "buttons/button1.wav" or "buttons/button18.wav", 60)
	datanet.ScanRadio()
	datanet.UpdateLamps()
end

hook.Add("DatanetDeviceAdopted", "ixDatanetJammer", function(entity, state)
	entity:SetNW2Bool("ixDnetJamming", state.settings.on == true)
end)

-- a working jammer hisses
timer.Create("ixDatanetJammers", 3, 0, function()
	for _, entity in ipairs(ents.FindByClass("ix_dnet_jammer")) do
		if (entity.dnet and entity.dnet.settings.on and !datanet.IsBroken(entity)) then
			entity:EmitSound("ambient/levels/prison/radio_random" .. math.random(1, 15) .. ".wav", 58, math.random(70, 90), 0.5)
		end
	end
end)

-- ------------------------------------------------------------------ taps

datanet.slotItems.tap = {uniqueID = "dnet_tap", seconds = 8, fit = "Clipping something onto the port...",
	remove = "Unclipping it..."}

-- a stick slot takes a tap too: that is how what it heard is read
datanet.slotItems.stick.also = {dnet_tap = true}

--- Copies a row written through a segment into every tap fitted on it, whatever its realm.
hook.Add("DatanetRowWritten", "ixDatanetTaps", function(entity, dataset, key, data, where)
	if (where != "hub") then
		return
	end

	local stamp = datanet.NextStamp()

	for _, id in ipairs(datanet.SegmentMembers(entity)) do
		local device = datanet.GetDevice(id)
		local tap = device and datanet.Fitted(device, "tap")

		if (tap) then
			local replica = datanet.DataReplica(tap.data, "")

			datanet.ReplicaPut(replica, dataset, key, data, stamp, "TAP")
			datanet.ReplicaTrim(replica, dataset, 400)
			datanet.MarkReplica(replica)
		end
	end
end)
