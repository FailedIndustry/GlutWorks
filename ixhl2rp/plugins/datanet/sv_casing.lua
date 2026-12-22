local datanet = ix.datanet

-- Taking a device apart: with a toolkit, a device's casing comes open (long, loud; a device that reaches a hub
-- reports it), and with a stick fitted its key store can be read onto the stick (longer). No card is asked for:
-- this is the way into a machine that doesn't involve its owners. An open casing also lets anyone at its screen
-- change what it trusts. Unbolting a networked device of a realm reports it too.

datanet.casingSeconds = 20
datanet.dumpSeconds = 30
datanet.closeSeconds = 5

function datanet.CasingOpen(entity)
	return IsValid(entity) and entity.dnet != nil and entity.dnet.casing == true
end

local function Carries(client, uniqueID)
	local character = client:GetCharacter()
	local inventory = character and character:GetInventory()

	return inventory and inventory:HasItem(uniqueID) or nil
end

local function Show(entity)
	entity:SetNW2Bool("ixDnetCasing", datanet.CasingOpen(entity))
end

hook.Add("DatanetDeviceAdopted", "ixDatanetCasing", function(entity)
	Show(entity)
end)

local function Noise(entity, seconds, name)
	timer.Create(name, 1.1, math.floor(seconds / 1.1), function()
		if (IsValid(entity)) then
			entity:EmitSound("physics/metal/metal_box_scrape_rough_loop1.wav", 62, math.random(90, 110), 0.4)
		end
	end)
end

function datanet.actions.opencasing(client, entity)
	if (datanet.CasingOpen(entity) or !datanet.KindOf(entity).item and !datanet.KindOf(entity).reader) then
		return
	end

	if (!Carries(client, "dnet_toolkit")) then
		client:Notify("You need tools to get into it.")
		return
	end

	local noise = "ixDnetCasing" .. client:EntIndex()

	local bBegan = datanet.Timed(client, entity, datanet.casingSeconds, "Opening the casing...", function()
		timer.Remove(noise)
		entity.dnet.casing = true
		Show(entity)
		datanet.QueueSave()
		entity:EmitSound("physics/metal/metal_box_break1.wav", 70)
		datanet.RenderAll()
	end, function()
		timer.Remove(noise)
	end)

	if (bBegan) then
		Noise(entity, datanet.casingSeconds, noise)

		-- someone working at the screws is what a networked device reports, as soon as they start
		datanet.Audit(entity, {name = "", card = ""}, "tamper", "CASING BEING OPENED", true)
	end
end

function datanet.actions.closecasing(client, entity)
	if (!datanet.CasingOpen(entity)) then
		return
	end

	datanet.Timed(client, entity, datanet.closeSeconds, "Closing the casing...", function()
		entity.dnet.casing = nil
		Show(entity)
		datanet.QueueSave()
		entity:EmitSound("physics/metal/metal_box_impact_soft2.wav", 60)
		datanet.RenderAll()
	end)
end

--- Reads a device's key store onto the stick fitted to it. Returns how many keys it took.
function datanet.DumpKeys(entity)
	local stick = datanet.Fitted(entity, "stick")
	local keys = datanet.DeviceKeys(entity)

	if (!stick or #keys == 0) then
		return 0
	end

	stick.data.keys = stick.data.keys or {}

	local count = 0

	for _, kid in ipairs(keys) do
		if (!table.HasValue(stick.data.keys, kid)) then
			table.insert(stick.data.keys, kid)
			count = count + 1
		end
	end

	datanet.QueueSave()

	return count
end

function datanet.actions.dumpkeys(client, entity)
	if (!datanet.CasingOpen(entity)) then
		return
	end

	if (!datanet.Fitted(entity, "stick")) then
		client:Notify("There's nothing fitted to read it onto.")
		return
	end

	if (#datanet.DeviceKeys(entity) == 0) then
		client:Notify("Its key store is empty.")
		return
	end

	local noise = "ixDnetDump" .. client:EntIndex()

	if (client.ixDnetBusy) then
		return
	end

	Noise(entity, datanet.dumpSeconds, noise)

	datanet.Timed(client, entity, datanet.dumpSeconds, "Reading the key store...", function()
		timer.Remove(noise)

		local count = datanet.DumpKeys(entity)

		datanet.Audit(entity, {name = "", card = ""}, "tamper", "KEY STORE READ", true)
		entity:EmitSound("buttons/button17.wav", 55)
		client:Notify(count > 0 and string.format("%d key%s copied onto the stick.", count, count == 1 and "" or "s")
			or "The stick already had what it holds.")
	end, function()
		timer.Remove(noise)
	end)
end

-- Unbolting a networked device is reported (a stolen issuing terminal is a stolen key).
hook.Add("DatanetDevicePacking", "ixDatanetCasing", function(entity, state, client)
	datanet.Audit(entity, {name = "", card = ""}, "tamper", "TAKEN FROM WHERE IT STOOD", true)
end)

-- A stick pushed into an open device without a screen teaches it to trust whatever roots the stick carries (its
-- keys' realms, and roots copied onto it at a TRUST page): how a door comes to open for another realm's cards.
hook.Add("DatanetSlotChanged", "ixDatanetPlant", function(entity, slot, fitted)
	if (slot != "stick" or !fitted or !datanet.CasingOpen(entity) or datanet.KindOf(entity).screen) then
		return
	end

	local roots = {}

	for _, kid in ipairs(fitted.data.roots or {}) do
		roots[#roots + 1] = kid
	end

	for _, kid in ipairs(fitted.data.keys or {}) do
		local key = datanet.GetKey(kid)

		if (key) then
			roots[#roots + 1] = key.realm
		end
	end

	entity.dnet.trust = entity.dnet.trust or {}

	for _, kid in ipairs(roots) do
		if (datanet.GetKey(kid) and !entity.dnet.trust[kid]) then
			entity.dnet.trust[kid] = true
			datanet.Audit(entity, {name = "", card = ""}, "trust added", "NOW TRUSTS " .. datanet.RealmName(kid)
				.. " (A STICK, CASING OPEN)", true)
		end
	end

	datanet.QueueSave()
end)
