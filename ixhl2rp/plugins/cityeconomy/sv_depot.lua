local PLUGIN = PLUGIN

-- Shipping crates and the depot: the city's token faucet, and it is physical end to end. Goods
-- are stocked into a crate by hand, the crate is sealed where it stands, and at a pad's
-- departure the sealed crates near it are taken away -- their contents' value, minus a levy
-- that is burned and never created, arrives as token items in the nearest city safe. Imports
-- run the other way: an operator orders at the pad, the nearest stocked safe pays, and at the
-- next departure a sealed crate of the goods arrives on the pad to be hauled away. There is no
-- terminal that buys from citizens and no price table beyond ITEM.price: citizens earn by
-- selling to vendors and to each other, or being handed tokens; the depot is Combine
-- infrastructure that turns shipped goods into the city's reserve.

--- Seals a crate for shipment: its inventory locks (nobody opens or takes from it again) and
-- the sealer's character ID is recorded on it. Server-validated like every interaction choice:
-- the sealer is alive, has a character, is not restricted, and stands at the crate.
function PLUGIN:SealCrate(client, crate)
	if (!IsValid(crate) or crate:GetClass() != "ix_shipping_crate" or crate:GetSealed() or
		!IsValid(client) or !client:Alive() or !client:GetCharacter() or client:IsRestricted() or
		IsValid(client.ixRagdoll) or !self:InReach(client, crate)) then
		return false
	end

	local inventory = crate:GetInventory()

	if (!inventory) then
		return false
	end

	crate:SetSealed(true)
	crate:SetInbound(false)
	crate.ixSealer = client:GetCharacter():GetID()

	-- Anyone still stocking it loses it mid-gesture: sealed means sealed.
	ix.storage.Close(inventory)
	crate:EmitSound("doors/door_latch3.wav")
	self:QueueSave()

	return true
end

--- Breaks a crate's seal so it can be opened (arriving imports, or an export crate being
-- repacked or raided). Same reach and character validation as SealCrate; clears Inbound so
-- the emptied crate can later be re-stocked and sealed for export.
function PLUGIN:UnsealCrate(client, crate)
	if (!IsValid(crate) or crate:GetClass() != "ix_shipping_crate" or !crate:GetSealed() or
		!IsValid(client) or !client:Alive() or !client:GetCharacter() or client:IsRestricted() or
		IsValid(client.ixRagdoll) or !self:InReach(client, crate)) then
		return false
	end

	crate:SetSealed(false)
	crate:SetInbound(false)
	crate.ixSealer = nil
	crate:EmitSound("doors/door_latch1.wav")
	self:QueueSave()

	return true
end

--- Puts an arriving import's goods into its crate and marks it sealed and inbound. The crate's
-- inventory is made through the database, so the goods wait on the entity (ixPendingContents)
-- until SetInventory runs, whichever way the inventory arrives.
function PLUGIN:FillArrivalCrate(crate)
	local inventory = crate:GetInventory()
	local contents = crate.ixPendingContents

	if (!inventory or !istable(contents)) then
		return false
	end

	crate.ixPendingContents = nil

	for uniqueID, amount in pairs(contents) do
		if (ix.item.list[uniqueID] and amount > 0) then
			ix.stack.Give(inventory, uniqueID, amount)
		end
	end

	crate:SetSealed(true)
	crate:SetInbound(true)
	self:QueueSave()

	return true
end

--- One arriving import: a sealed inbound crate on the pad holding the ordered goods, spawned
-- after a departure's exports have cleared and flagged Inbound so later departures never
-- re-export it while it waits to be hauled away and unsealed.
function PLUGIN:SpawnArrivalCrate(pad, uniqueID, amount)
	local crate = ents.Create("ix_shipping_crate")

	if (!IsValid(crate)) then
		return
	end

	crate.ixPendingContents = {[uniqueID] = amount}
	crate.ixSealer = 0
	crate:SetPos(pad:GetPos() + Vector(0, 0, 16))
	crate:SetAngles(pad:GetAngles())
	crate:Spawn()
	crate:SetSealed(true)
	crate:SetInbound(true)

	-- Immediate when the crate already has its inventory; otherwise its SetInventory fills it.
	self:FillArrivalCrate(crate)

	return crate
end

--- What a crate's contents are worth shipped: ITEM.price x quantity (ix.stack quantities, so
-- a resource counts by the kg its price is per), goods with no price worth 0.
function PLUGIN:GetCrateValue(crate)
	local inventory = crate:GetInventory()

	if (!inventory) then
		return 0
	end

	local total = 0

	for _, item in pairs(inventory:GetItems()) do
		local itemTable = ix.item.list[item.uniqueID]
		local price = itemTable and tonumber(itemTable.price) or 0

		total = total + price * ix.stack.GetQuantity(item)
	end

	return total
end

--- The nearest city safe to a position, stocked or not: where a departure's proceeds land.
function PLUGIN:GetNearestSafe(position)
	local nearest, nearestDistance

	for _, safe in ipairs(self:GetSafes()) do
		local distance = safe.entity:GetPos():DistToSqr(position)

		if (!nearest or distance < nearestDistance) then
			nearest, nearestDistance = safe, distance
		end
	end

	return nearest
end

--- Pays physical tokens to the city: into the nearest safe's inventory, or as token stacks on
-- the pad when no safe exists on the map (or the safe cannot hold them all). This is where
-- shipped value becomes tokens -- the depot is the faucet, and the levy never reaches here.
function PLUGIN:PayToCity(position, amount)
	amount = math.floor(tonumber(amount) or 0)

	if (amount <= 0) then
		return 0
	end

	local safe = self:GetNearestSafe(position)

	if (safe) then
		local bSuccess, leftover = ix.stack.Give(safe.inventory, "token", amount)

		if (bSuccess) then
			return amount
		end

		amount = math.floor(leftover or 0)
	end

	if (amount > 0) then
		ix.stack.Spawn("token", position + Vector(0, 0, 8), amount)
	end

	return amount
end

--- A pad's departure: sealed crates within the depot radius ship (unsealed and distant crates
-- stay), each paying floor(value x (1 - levy)) into the city's reserve; then the paid import
-- queue arrives as sealed crates on the pad. Exports are gathered before anything arrives, so
-- a just-arrived crate never leaves on the departure that brought it.
function PLUGIN:RunDeparture(pad, now)
	if (!IsValid(pad) or pad:GetClass() != "ix_depot_pad") then
		return 0
	end

	now = now or os.time()

	local interval = math.max(math.floor(tonumber(ix.config.Get("depotInterval", 1800)) or 1800), 1)
	local levy = math.Clamp(tonumber(ix.config.Get("depotLevy", 0.3)) or 0.3, 0, 1)

	pad.ixNextDeparture = now + interval

	local crates = {}

	for _, entity in ipairs(ents.FindInSphere(pad:GetPos(), self.depotRadius)) do
		if (entity:GetClass() == "ix_shipping_crate" and entity:GetSealed() and !entity:GetInbound() and
			!entity:IsMarkedForDeletion()) then
			crates[#crates + 1] = entity
		end
	end

	local proceeds = 0

	for _, crate in ipairs(crates) do
		proceeds = proceeds + math.floor(self:GetCrateValue(crate) * (1 - levy))

		local inventory = crate:GetInventory()

		if (inventory) then
			ix.storage.Close(inventory)

			for _, item in pairs(inventory:GetItems()) do
				item:Remove()
			end

			ix.item.inventories[inventory:GetID()] = nil
		end

		crate.ixExported = true
		crate:Remove()
	end

	self:PayToCity(pad:GetPos(), proceeds)

	local queue = pad.ixImportQueue or {}
	pad.ixImportQueue = {}

	for _, order in ipairs(queue) do
		if (isstring(order.uniqueID) and ix.item.list[order.uniqueID]) then
			self:SpawnArrivalCrate(pad, order.uniqueID, math.max(math.floor(tonumber(order.amount) or 1), 1))
		end
	end

	self:QueueSave()

	return proceeds
end

--- Runs every pad whose departure time has come. `now` is os.time() in play; checks pass their
-- own to fake the schedule.
function PLUGIN:CheckDepartures(now)
	now = now or os.time()

	for _, pad in ipairs(ents.FindByClass("ix_depot_pad")) do
		if (!pad:IsMarkedForDeletion() and (pad.ixNextDeparture or 0) <= now) then
			self:RunDeparture(pad, now)
		end
	end
end

function PLUGIN:Think()
	if (CurTime() < (self.nextDepotCheck or 0)) then
		return
	end

	self.nextDepotCheck = CurTime() + 1
	self:CheckDepartures()
end

--- What one import order of a good costs, or nil when it cannot be ordered: only goods on the
-- import list with a base price, at ceil(price x quantity x markup).
function PLUGIN:GetImportPrice(uniqueID)
	local quantity = self.importGoods[uniqueID]
	local itemTable = quantity and ix.item.list[uniqueID]
	local price = itemTable and tonumber(itemTable.price)

	if (!price or price <= 0) then
		return
	end

	local markup = math.max(tonumber(ix.config.Get("depotImportMarkup", 1.5)) or 1.5, 0)

	return math.ceil(price * quantity * markup), quantity
end

--- Orders one import at a pad for an operator standing there. The nearest stocked city safe
-- pays in physical tokens, all or nothing -- imports are bought with city funds, so the
-- orderer's own tokens are never touched, and an order the safe cannot cover is refused whole.
-- A paid order queues on the pad (saved with it) and arrives at its next departure.
function PLUGIN:OrderImport(client, pad, uniqueID)
	if (!IsValid(pad) or pad:GetClass() != "ix_depot_pad" or !isstring(uniqueID) or
		!self:IsOperator(client, pad) or !self:InReach(client, pad)) then
		return false
	end

	local price, quantity = self:GetImportPrice(uniqueID)

	if (!price) then
		return false
	end

	local safe = self:GetNearestStockedSafe(pad:GetPos())

	if (!safe or safe.tokens < price or !ix.stack.Take(safe.inventory, "token", price)) then
		return false
	end

	pad.ixImportQueue = pad.ixImportQueue or {}
	pad.ixImportQueue[#pad.ixImportQueue + 1] = {uniqueID = uniqueID, amount = quantity}
	self:QueueSave()

	return true
end

--- Sends the import list to an operator at the pad, for the worldui panel beside it.
function PLUGIN:OpenDepot(client, pad)
	if (!IsValid(pad) or pad:GetClass() != "ix_depot_pad" or !self:IsOperator(client, pad) or
		!self:InReach(client, pad)) then
		return false
	end

	local goods = {}

	for uniqueID in SortedPairs(self.importGoods) do
		local price, quantity = self:GetImportPrice(uniqueID)

		if (price) then
			goods[#goods + 1] = {uniqueID = uniqueID, amount = quantity, price = price}
		end
	end

	netstream.Start(client, "ixDepotOpen", {
		entity = pad,
		goods = goods,
		nextDeparture = pad.ixNextDeparture or 0,
		queued = #(pad.ixImportQueue or {})
	})

	return true
end

netstream.Hook("ixDepotRequest", function(client, pad)
	PLUGIN:OpenDepot(client, pad)
end)

netstream.Hook("ixDepotOrder", function(client, data)
	if (!istable(data)) then
		return
	end

	if (PLUGIN:OrderImport(client, data.entity, data.uniqueID)) then
		netstream.Start(client, "ixDepotResult", true, "")
		PLUGIN:OpenDepot(client, data.entity)
	elseif (IsValid(data.entity) and PLUGIN:IsOperator(client, data.entity) and PLUGIN:InReach(client, data.entity)) then
		netstream.Start(client, "ixDepotResult", false, "The nearest city safe cannot cover that order.")
	end
end)
