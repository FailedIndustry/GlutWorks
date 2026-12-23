
local PLUGIN = PLUGIN

--- The weapon items a dying player has equipped, and those put away when they were tied or knocked out (Gears'
-- `PutAwayWeapons`) that they still have on them.
function PLUGIN:GetDeathDrops(client, inventory)
	local result = {}

	for _, v in pairs(inventory:GetItems(true)) do
		if (v.isWeapon and v:GetData("equip")) then
			result[#result + 1] = v
		end
	end

	for _, v in ipairs(client.ixPutAway or {}) do
		if (v.item and inventory:GetItemByID(v.item:GetID(), true)) then
			result[#result + 1] = v.item
		end
	end

	return result
end

function PLUGIN:DoPlayerDeath(client)
	local character = client:GetCharacter()
	local inventory = character and character:GetInventory()

	if (!inventory or !ix.config.Get("dropWeaponOnDeath", true)) then
		return
	end

	for _, item in ipairs(self:GetDeathDrops(client, inventory)) do
		if (item:GetData("equip") and item.Unequip) then
			item:Unequip(client, false)
		end

		item:Transfer(nil, nil, nil, client)
	end
end
