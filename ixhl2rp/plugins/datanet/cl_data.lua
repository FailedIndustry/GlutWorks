local datanet = ix.datanet

-- What a device offers for its slots when you hold Use on it: fit a module or a stick you carry, take out what's in.
-- The server checks again; this only decides what to offer.
local SLOT_WORDS = {
	module = {uniqueID = "dnet_module", fit = "Fit data module", remove = "Take out data module"},
	stick = {uniqueID = "dnet_stick", fit = "Insert data stick", remove = "Take out data stick",
		also = {dnet_tap = "Plug the tap into its port"}},
	tap = {uniqueID = "dnet_tap", fit = "Clip a tap onto its cable port", remove = "Unclip the tap"},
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
			local fitted = entity:GetNW2String("ixDnetSlot_" .. slot, "")

			if (fitted != "") then
				-- a tap plugged in where a stick goes is taken out as a tap
				options[fitted == "dnet_tap" and slot == "stick" and "Unplug the tap" or words.remove] = function()
					return {dnet = "unfit", slot = slot}
				end
			elseif (Carries(client, words.uniqueID)) then
				options[words.fit] = function()
					return {dnet = "fit", slot = slot}
				end
			else
				for uniqueID, label in pairs(words.also or {}) do
					if (Carries(client, uniqueID)) then
						options[label] = function()
							return {dnet = "fit", slot = slot}
						end
					end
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

-- With tools in hand, a device's casing can be opened; open, its key store read onto a fitted stick.
hook.Add("PopulateInteractionOptions", "ixDatanetCasing", function(entity, client, options)
	local spec = datanet.KindOf(entity)

	if (!spec or datanet.NodeID(entity) == "" or (!spec.item and !spec.reader)) then
		return
	end

	if (entity:GetNW2Bool("ixDnetCasing", false)) then
		options["Close the casing"] = function()
			return {dnet = "closecasing"}
		end

		if (entity:GetNW2String("ixDnetSlot_stick", "") != "") then
			options["Read the key store onto the stick"] = function()
				return {dnet = "dumpkeys"}
			end
		end
	elseif (Carries(client, "dnet_toolkit")) then
		options["Open the casing"] = function()
			return {dnet = "opencasing"}
		end
	end
end)

hook.Add("DatanetDeviceInfo", "ixDatanetCasing", function(entity, tooltip)
	if (entity:GetNW2Bool("ixDnetCasing", false)) then
		local row = tooltip:AddRow("casing")

		row:SetText("Its casing hangs open, its boards bare.")
		row:SizeToContents()
	end
end)

hook.Add("DatanetDeviceInfo", "ixDatanetSabotage", function(entity, tooltip)
	if (entity:GetNW2String("ixDnetSlot_tap", "") != "") then
		local row = tooltip:AddRow("tap")

		row:SetText("Something small is clipped onto its cable port.")
		row:SizeToContents()
	end

	if (entity:GetNW2Bool("ixDnetBroken", false)) then
		local row = tooltip:AddRow("broken")

		row:SetText("It is smashed and dead.")
		row:SizeToContents()
	end
end)

-- a broken device can be mended with tools and parts
hook.Add("PopulateInteractionOptions", "ixDatanetRepair", function(entity, client, options)
	if (datanet.KindOf(entity) and entity:GetNW2Bool("ixDnetBroken", false) and Carries(client, "dnet_toolkit")) then
		options["Repair it"] = function()
			return {dnet = "repair"}
		end
	end
end)
