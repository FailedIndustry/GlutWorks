local PLUGIN = PLUGIN

local CHAR = gr.meta.character

--- Converts a positive legacy money balance into token items, once. The legacy var is zeroed through
-- the original setter and the char-data flag set before granting, so a relog can never grant twice;
-- GiveOrDrop puts at the character's feet whatever a full inventory cannot merge.
function PLUGIN:MigrateMoney(character)
	if (!character or character:GetData("tokensMigrated")) then
		return 0
	end

	local legacy = math.floor(tonumber(CHAR.grLegacyGetMoney(character)) or 0)

	character:SetData("tokensMigrated", true)

	if (legacy <= 0) then
		return 0
	end

	CHAR.grLegacySetMoney(character, 0)

	local client = character:GetPlayer()
	local inventory = character:GetInventory()

	if (IsValid(client) and inventory) then
		gr.stack.GiveOrDrop(client, "token", legacy)
	elseif (inventory) then
		gr.stack.Give(inventory, "token", legacy)
	else
		-- No inventory to receive them yet: put the balance back and convert on a later load.
		CHAR.grLegacySetMoney(character, legacy)
		character:SetData("tokensMigrated", false)
		return 0
	end

	return legacy
end

function PLUGIN:CharacterLoaded(character)
	self:MigrateMoney(character)
end

--- Whether this player may open a city safe: Combine characters only (schema/meta IsCombine, the
-- MPF and OTA factions), with no staff bypass — a safe is opened as a character, not as an admin.
function PLUGIN:CanOpenSafe(client)
	local character = IsValid(client) and client:GetCharacter()

	return character and character:IsCombine() or false
end

--- Every city safe on the map with a loaded inventory, and how many tokens sit in it.
function PLUGIN:GetSafes()
	local safes = {}

	for _, entity in ipairs(ents.FindByClass("gr_city_safe")) do
		local inventory = entity:GetInventory()

		if (inventory and !entity:IsMarkedForDeletion()) then
			safes[#safes + 1] = {
				entity = entity,
				inventory = inventory,
				tokens = math.floor(gr.stack.Count(inventory, "token"))
			}
		end
	end

	return safes
end

function PLUGIN:GetSafeTokens()
	local total = 0

	for _, safe in ipairs(self:GetSafes()) do
		total = total + safe.tokens
	end

	return total
end

-- The nearest safe to a position that holds any tokens. Salaries draw from one safe only, never
-- split across several: where the reserve physically sits decides who gets paid in full.
function PLUGIN:GetNearestStockedSafe(position)
	local nearest, nearestDistance

	for _, safe in ipairs(self:GetSafes()) do
		if (safe.tokens > 0) then
			local distance = safe.entity:GetPos():DistToSqr(position)

			if (!nearest or distance < nearestDistance) then
				nearest, nearestDistance = safe, distance
			end
		end
	end

	return nearest
end

--- Moves up to `amount` tokens from the nearest stocked safe into the character's tokens, through
-- gr.stack on both inventories (never GiveMoney, which would mint). Returns what was moved.
function PLUGIN:PayFromSafe(client, amount)
	local character = IsValid(client) and client:GetCharacter()
	local inventory = character and character:GetInventory()

	if (!inventory or amount <= 0) then
		return 0
	end

	local safe = self:GetNearestStockedSafe(client:GetPos())

	if (!safe) then
		return 0
	end

	local pay = math.min(amount, safe.tokens)

	if (!gr.stack.Take(safe.inventory, "token", pay)) then
		return 0
	end

	-- Taken out of the safe first, so a failure here can only drop tokens at the character's feet,
	-- never duplicate them.
	gr.stack.GiveOrDrop(client, "token", pay)

	return pay
end

-- Salaries. Helix's timer (helix/gamemode/core/hooks/sv_hooks.lua, in PlayerLoadedCharacter) asks
-- CanPlayerEarnSalary, then GetSalaryAmount, then GiveMoney(pay) and
-- the "salary" notice naming pay. GetSalaryAmount therefore moves the tokens itself and returns
-- what it moved, so the notice names only what was paid; the character's grCitySalaryPaid makes the
-- timer's own GiveMoney, which runs next in the same stack, a no-op instead of a second grant.
function PLUGIN:CanPlayerEarnSalary(client, faction)
	if (!gr.config.Get("cityPayFromSafe", true)) then
		return
	end

	if (self:GetSafeTokens() <= 0) then
		return false
	end
end

function PLUGIN:GetSalaryAmount(client, faction)
	if (!gr.config.Get("cityPayFromSafe", true)) then
		return
	end

	local character = client:GetCharacter()

	if (!character) then
		return 0
	end

	local pay = self:PayFromSafe(client, math.floor(tonumber(faction and faction.pay) or 0))

	character.grCitySalaryPaid = pay

	-- The timer's GiveMoney consumes the flag in the same stack; this only matters if some other
	-- path called the hook, so a later real grant of the same amount is never swallowed.
	timer.Simple(0, function()
		if (character.grCitySalaryPaid == pay) then
			character.grCitySalaryPaid = nil
		end
	end)

	return pay
end

--- Saving. Safes are saved by this plugin like mining's ore nodes; the entity sets bNoPersist so
-- Helix persistence does not save a second copy. The inventory itself is a normal Helix inventory,
-- restored by ID like a container's (helix/plugins/containers/sh_plugin.lua).
--- The plugin's one saved table: the safes, the shipping crates and the depot pads. The first
-- version saved a plain list of safes, which LoadData still reads.
function PLUGIN:SaveAll()
	local safes = table.Copy(self.unloaded or {})

	for _, safe in ipairs(self:GetSafes()) do
		safes[#safes + 1] = {
			pos = safe.entity:GetPos(),
			ang = safe.entity:GetAngles(),
			invID = safe.inventory:GetID(),
			model = safe.entity:GetModel(),
			money = safe.entity:GetMoney()
		}
	end

	local crates = table.Copy(self.unloadedCrates or {})

	for _, crate in ipairs(ents.FindByClass("gr_shipping_crate")) do
		local inventory = crate:GetInventory()

		if (!crate:IsMarkedForDeletion() and inventory) then
			crates[#crates + 1] = {
				pos = crate:GetPos(),
				ang = crate:GetAngles(),
				invID = inventory:GetID(),
				model = crate:GetModel(),
				money = crate:GetMoney(),
				sealed = crate:GetSealed(),
				inbound = crate:GetInbound(),
				sealer = crate.grSealer,
				pending = crate.grPendingContents and table.Copy(crate.grPendingContents) or nil
			}
		end
	end

	local pads = table.Copy(self.unloadedPads or {})

	for _, pad in ipairs(ents.FindByClass("gr_depot_pad")) do
		if (!pad:IsMarkedForDeletion()) then
			pads[#pads + 1] = {
				pos = pad:GetPos(),
				ang = pad:GetAngles(),
				nextDeparture = pad.grNextDeparture,
				queue = pad.grImportQueue and table.Copy(pad.grImportQueue) or {}
			}
		end
	end

	local caches = table.Copy(self.unloadedCaches or {})

	for _, cache in ipairs(ents.FindByClass("gr_trade_cache")) do
		local inventory = cache:GetInventory()

		if (!cache:IsMarkedForDeletion() and inventory) then
			caches[#caches + 1] = {
				pos = cache:GetPos(),
				ang = cache:GetAngles(),
				invID = inventory:GetID(),
				model = cache:GetModel(),
				money = cache:GetMoney()
			}
		end
	end

	self:SetData({safes = safes, crates = crates, pads = pads, caches = caches})
end

function PLUGIN:SaveSafes()
	self:SaveAll()
end

function PLUGIN:QueueSave()
	if (!gr.shuttingDown) then
		timer.Create("grCitySafeSave", 1, 1, function()
			self:SaveAll()
		end)
	end
end

function PLUGIN:SaveData()
	self:SaveAll()
end

function PLUGIN:LoadData()
	-- Records whose inventory cannot be restored are kept and saved again, rather than dropped.
	self.unloaded = {}
	self.unloadedCrates = {}
	self.unloadedPads = {}
	self.unloadedCaches = {}

	local saved = self:GetData()
	local safes = istable(saved.safes) and saved.safes or (istable(saved[1]) and saved or {})
	local crates = istable(saved.crates) and saved.crates or {}
	local pads = istable(saved.pads) and saved.pads or {}
	local caches = istable(saved.caches) and saved.caches or {}

	for _, v in ipairs(safes) do
		local invID = istable(v) and tonumber(v.invID)

		if (!istable(v) or !isvector(v.pos) or !invID or invID < 1) then
			continue
		end

		local entity = ents.Create("gr_city_safe")

		if (!IsValid(entity)) then
			self.unloaded[#self.unloaded + 1] = v
			continue
		end

		entity.grRestoring = true
		entity:SetPos(v.pos)
		entity:SetAngles(isangle(v.ang) and v.ang or angle_zero)

		if (isstring(v.model) and v.model != "") then
			entity:SetModel(v.model)
		end

		entity:Spawn()
		entity:SetMoney(tonumber(v.money) or 0)

		gr.inventory.Restore(invID, self.safeWidth, self.safeHeight, function(inventory)
			inventory.vars.isBag = true
			inventory.vars.isContainer = true
			inventory.vars.isCitySafe = true

			if (IsValid(entity)) then
				entity:SetInventory(inventory)
			end
		end)
	end

	for _, v in ipairs(crates) do
		local invID = istable(v) and tonumber(v.invID)

		if (!istable(v) or !isvector(v.pos) or !invID or invID < 1) then
			continue
		end

		local entity = ents.Create("gr_shipping_crate")

		if (!IsValid(entity)) then
			self.unloadedCrates[#self.unloadedCrates + 1] = v
			continue
		end

		entity.grRestoring = true
		entity.grSealer = tonumber(v.sealer)
		entity.grPendingContents = istable(v.pending) and table.Copy(v.pending) or nil
		entity:SetPos(v.pos)
		entity:SetAngles(isangle(v.ang) and v.ang or angle_zero)

		if (isstring(v.model) and v.model != "") then
			entity:SetModel(v.model)
		end

		entity:Spawn()
		entity:SetMoney(tonumber(v.money) or 0)
		entity:SetSealed(v.sealed == true)
		entity:SetInbound(v.inbound == true)

		local definition = gr.container and gr.container.stored[(entity:GetModel() or ""):lower()]
		local width = definition and definition.width or self.crateWidth
		local height = definition and definition.height or self.crateHeight

		gr.inventory.Restore(invID, width, height, function(inventory)
			inventory.vars.isBag = true
			inventory.vars.isContainer = true
			inventory.vars.isShippingCrate = true

			if (IsValid(entity)) then
				entity:SetInventory(inventory)
			end
		end)
	end

	for _, v in ipairs(pads) do
		if (!istable(v) or !isvector(v.pos)) then
			continue
		end

		local entity = ents.Create("gr_depot_pad")

		if (!IsValid(entity)) then
			self.unloadedPads[#self.unloadedPads + 1] = v
			continue
		end

		entity.grRestoring = true
		entity.grNextDeparture = tonumber(v.nextDeparture) or nil
		entity.grImportQueue = {}

		for _, order in ipairs(istable(v.queue) and v.queue or {}) do
			if (istable(order) and isstring(order.uniqueID)) then
				entity.grImportQueue[#entity.grImportQueue + 1] = {
					uniqueID = order.uniqueID,
					amount = math.max(math.floor(tonumber(order.amount) or 1), 1)
				}
			end
		end

		entity:SetPos(v.pos)
		entity:SetAngles(isangle(v.ang) and v.ang or angle_zero)
		entity:Spawn()
	end

	for _, v in ipairs(caches) do
		local invID = istable(v) and tonumber(v.invID)

		if (!istable(v) or !isvector(v.pos) or !invID or invID < 1) then
			continue
		end

		local entity = ents.Create("gr_trade_cache")

		if (!IsValid(entity)) then
			self.unloadedCaches[#self.unloadedCaches + 1] = v
			continue
		end

		entity.grRestoring = true
		entity.grNeedsSeed = false
		entity:SetPos(v.pos)
		entity:SetAngles(isangle(v.ang) and v.ang or angle_zero)

		if (isstring(v.model) and v.model != "") then
			entity:SetModel(v.model)
		end

		entity:Spawn()
		entity:SetMoney(tonumber(v.money) or 0)

		local definition = gr.container and gr.container.stored[(entity:GetModel() or ""):lower()]
		local width = definition and definition.width or self.cacheWidth
		local height = definition and definition.height or self.cacheHeight

		gr.inventory.Restore(invID, width, height, function(inventory)
			inventory.vars.isBag = true
			inventory.vars.isContainer = true
			inventory.vars.isTradeCache = true

			if (IsValid(entity)) then
				entity:SetInventory(inventory)
			end
		end)
	end
end
