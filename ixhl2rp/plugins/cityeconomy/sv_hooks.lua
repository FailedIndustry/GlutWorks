local PLUGIN = PLUGIN

local CHAR = ix.meta.character

--- Converts a positive legacy money balance into token items, once. The legacy var is zeroed through
-- the original setter and the char-data flag set before granting, so a relog can never grant twice;
-- GiveOrDrop puts at the character's feet whatever a full inventory cannot merge.
function PLUGIN:MigrateMoney(character)
	if (!character or character:GetData("tokensMigrated")) then
		return 0
	end

	local legacy = math.floor(tonumber(CHAR.ixLegacyGetMoney(character)) or 0)

	character:SetData("tokensMigrated", true)

	if (legacy <= 0) then
		return 0
	end

	CHAR.ixLegacySetMoney(character, 0)

	local client = character:GetPlayer()
	local inventory = character:GetInventory()

	if (IsValid(client) and inventory) then
		ix.stack.GiveOrDrop(client, "token", legacy)
	elseif (inventory) then
		ix.stack.Give(inventory, "token", legacy)
	else
		-- No inventory to receive them yet: put the balance back and convert on a later load.
		CHAR.ixLegacySetMoney(character, legacy)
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

	for _, entity in ipairs(ents.FindByClass("ix_city_safe")) do
		local inventory = entity:GetInventory()

		if (inventory and !entity:IsMarkedForDeletion()) then
			safes[#safes + 1] = {
				entity = entity,
				inventory = inventory,
				tokens = math.floor(ix.stack.Count(inventory, "token"))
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
-- ix.stack on both inventories (never GiveMoney, which would mint). Returns what was moved.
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

	if (!ix.stack.Take(safe.inventory, "token", pay)) then
		return 0
	end

	-- Taken out of the safe first, so a failure here can only drop tokens at the character's feet,
	-- never duplicate them.
	ix.stack.GiveOrDrop(client, "token", pay)

	return pay
end

-- Salaries. Helix's timer (helix/gamemode/core/hooks/sv_hooks.lua, in PlayerLoadedCharacter) asks
-- CanPlayerEarnSalary, then GetSalaryAmount, then GiveMoney(pay) and
-- the "salary" notice naming pay. GetSalaryAmount therefore moves the tokens itself and returns
-- what it moved, so the notice names only what was paid; the character's ixCitySalaryPaid makes the
-- timer's own GiveMoney, which runs next in the same stack, a no-op instead of a second grant.
function PLUGIN:CanPlayerEarnSalary(client, faction)
	if (!ix.config.Get("cityPayFromSafe", true)) then
		return
	end

	if (self:GetSafeTokens() <= 0) then
		return false
	end
end

function PLUGIN:GetSalaryAmount(client, faction)
	if (!ix.config.Get("cityPayFromSafe", true)) then
		return
	end

	local character = client:GetCharacter()

	if (!character) then
		return 0
	end

	local pay = self:PayFromSafe(client, math.floor(tonumber(faction and faction.pay) or 0))

	character.ixCitySalaryPaid = pay

	-- The timer's GiveMoney consumes the flag in the same stack; this only matters if some other
	-- path called the hook, so a later real grant of the same amount is never swallowed.
	timer.Simple(0, function()
		if (character.ixCitySalaryPaid == pay) then
			character.ixCitySalaryPaid = nil
		end
	end)

	return pay
end

--- Saving. Safes are saved by this plugin like mining's ore nodes; the entity sets bNoPersist so
-- Helix persistence does not save a second copy. The inventory itself is a normal Helix inventory,
-- restored by ID like a container's (helix/plugins/containers/sh_plugin.lua).
function PLUGIN:SaveSafes()
	local data = table.Copy(self.unloaded or {})

	for _, safe in ipairs(self:GetSafes()) do
		data[#data + 1] = {
			pos = safe.entity:GetPos(),
			ang = safe.entity:GetAngles(),
			invID = safe.inventory:GetID(),
			model = safe.entity:GetModel(),
			money = safe.entity:GetMoney()
		}
	end

	self:SetData(data)
end

function PLUGIN:QueueSave()
	if (!ix.shuttingDown) then
		timer.Create("ixCitySafeSave", 1, 1, function()
			self:SaveSafes()
		end)
	end
end

function PLUGIN:SaveData()
	self:SaveSafes()
end

function PLUGIN:LoadData()
	-- Records whose inventory cannot be restored are kept and saved again, rather than dropped.
	self.unloaded = {}

	for _, v in ipairs(self:GetData()) do
		local invID = istable(v) and tonumber(v.invID)

		if (!istable(v) or !isvector(v.pos) or !invID or invID < 1) then
			continue
		end

		local entity = ents.Create("ix_city_safe")

		if (!IsValid(entity)) then
			self.unloaded[#self.unloaded + 1] = v
			continue
		end

		entity.ixRestoring = true
		entity:SetPos(v.pos)
		entity:SetAngles(isangle(v.ang) and v.ang or angle_zero)

		if (isstring(v.model) and v.model != "") then
			entity:SetModel(v.model)
		end

		entity:Spawn()
		entity:SetMoney(tonumber(v.money) or 0)

		ix.inventory.Restore(invID, self.safeWidth, self.safeHeight, function(inventory)
			inventory.vars.isBag = true
			inventory.vars.isContainer = true
			inventory.vars.isCitySafe = true

			if (IsValid(entity)) then
				entity:SetInventory(inventory)
			end
		end)
	end
end
