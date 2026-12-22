local datanet = ix.datanet

-- What a device offers for its slots when you hold Use on it: fit a module or a stick you carry, take out what's in.
-- The server checks again; this only decides what to offer.
local SLOT_WORDS = {
	module = {uniqueID = "dnet_module", fit = "Fit data module", remove = "Take out data module"},
	stick = {uniqueID = "dnet_stick", fit = "Insert data stick", remove = "Take out data stick"},
}

local function Carries(client, uniqueID)
	local character = client:GetCharacter()
	local inventory = character and character:GetInventory()

	return inventory != nil and inventory:HasItem(uniqueID) and true or false
end

hook.Add("PopulateInteractionOptions", "ixDatanetSlots", function(entity, client, options)
	local spec = datanet.KindOf(entity)

	if (!spec or datanet.NodeID(entity) == "") then
		return
	end

	for _, slot in ipairs(spec.slots) do
		local words = SLOT_WORDS[slot]

		if (words) then
			if (entity:GetNW2String("ixDnetSlot_" .. slot, "") != "") then
				options[words.remove] = function()
					return {dnet = "unfit", slot = slot}
				end
			elseif (Carries(client, words.uniqueID)) then
				options[words.fit] = function()
					return {dnet = "fit", slot = slot}
				end
			end
		end
	end
end)

-- Examine says what's fitted.
hook.Add("DatanetDeviceInfo", "ixDatanetSlots", function(entity, tooltip)
	if (entity:GetNW2String("ixDnetSlot_module", "") != "") then
		local row = tooltip:AddRow("module")

		row:SetText("A data module is screwed in behind its panel.")
		row:SizeToContents()
	end

	if (entity:GetNW2String("ixDnetSlot_stick", "") != "") then
		local row = tooltip:AddRow("stick")

		row:SetText("A data stick sticks out of its port.")
		row:SizeToContents()
	end
end)
