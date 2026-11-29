-- Staff tools for setting the network up and mending it. Play goes through the terminals; these are for
-- what play can't reach yet (a first administrator, a card held before anyone can reset it). Each is
-- filed on the record and in the audit log under the node STAFF.
local STAFF = {id = "STAFF", place = ""}

ix.command.Add("NetworkSetClearance", {
	description = "Set a character's clearance on the network (0 none, 1 citizen, 2 unit, 3 command, 4 administration).",
	superAdminOnly = true,
	arguments = {ix.type.character, ix.type.number},
	OnRun = function(self, client, target, level)
		local network = ix.network
		local record = network.GetCharacterRecord(target)

		level = math.floor(level)

		if (!record or !network.clearanceNames[level]) then
			return "That isn't a clearance: 0 to 4."
		end

		local by = {card = "", node = STAFF}

		network.SetClearance(record, level, by)
		network.Audit(by, "clearance set", record,
			"CLEARANCE " .. network.clearanceNames[level] .. " ON " .. network.Describe(record) .. " BY STAFF ("
			.. client:SteamID() .. ")")

		return string.format("%s now has %s clearance.", target:GetName(), network.clearanceNames[level])
	end
})

ix.command.Add("NetworkResetPIN", {
	description = "Clear the PINs on a character's cards and release any held ones: each asks for a new PIN on its next use.",
	adminOnly = true,
	arguments = ix.type.character,
	OnRun = function(self, client, target)
		local network = ix.network
		local record = network.GetCharacterRecord(target)

		if (!record) then
			return "That character has no record yet."
		end

		local count = 0

		for _, card in ipairs(network.GetCards(record)) do
			if (card.state != "revoked") then
				network.ResetPIN(card)
				count = count + 1
			end
		end

		network.Audit({node = STAFF}, "pin cleared", record,
			"PINS CLEARED ON " .. network.Describe(record) .. " BY STAFF (" .. client:SteamID() .. ")")

		return string.format("Reset %d card(s) of %s.", count, target:GetName())
	end
})
