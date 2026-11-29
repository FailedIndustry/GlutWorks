local datanet = ix.datanet

-- Staff tools for the datanet: claim devices for a realm, seal a key into one, hand out a regime card, and list the
-- realms. Each acts on the device the caller looks at.

local function Aimed(client)
	local entity = client:GetEyeTrace().Entity

	return datanet.IsDevice(entity) and entity.dnet and entity or nil
end

-- A realm by the start of its name, or the regime's when none is given.
local function FindRealm(name)
	if (!name or name == "") then
		return datanet.regime.root
	end

	name = string.upper(name)

	for id, key in pairs(datanet.keys) do
		if (!key.parent and (key.name:sub(1, #name) == name or id == name)) then
			return id
		end
	end
end

ix.command.Add("DatanetClaim", {
	description = "Claim the device you look at, and every unclaimed device on its segment, for a realm (the regime's by default).",
	adminOnly = true,
	arguments = bit.bor(ix.type.text, ix.type.optional),
	OnRun = function(self, client, name)
		local entity = Aimed(client)
		local realm = FindRealm(name)

		if (!entity) then
			return "Look at a device."
		elseif (!realm) then
			return "No realm by that name."
		end

		local count = 0

		for _, id in ipairs(datanet.SegmentMembers(entity)) do
			local device = datanet.GetDevice(id)

			if (device and (device == entity or !datanet.IsClaimed(device))) then
				datanet.Claim(device, realm)
				count = count + 1
			end
		end

		return string.format("%d device(s) now belong to %s.", count, datanet.RealmName(realm))
	end,
})

ix.command.Add("DatanetSealKey", {
	description = "Seal a copy of a key into the device you look at, by the start of its name (CIVIL REGISTRY, CIVIL AUTHORITY, ...).",
	adminOnly = true,
	arguments = ix.type.text,
	OnRun = function(self, client, name)
		local entity = Aimed(client)

		if (!entity) then
			return "Look at a device."
		end

		name = string.upper(name)

		for id, key in pairs(datanet.keys) do
			if (key.name:sub(1, #name) == name or id == name) then
				datanet.SealKey(entity, id)
				return string.format("%s (%s) sealed into %s.", key.name, id, datanet.NodeID(entity))
			end
		end

		return "No key by that name."
	end,
})

ix.command.Add("DatanetCard", {
	description = "Give a player a regime card at a tier: 1 citizen, 2 unit, 3 command, 4 administration.",
	adminOnly = true,
	arguments = {ix.type.player, ix.type.number},
	OnRun = function(self, client, target, tier)
		local character = target:GetCharacter()
		local registry = datanet.GetKey(datanet.regime.registry)

		if (!character or !registry) then
			return "They have no character, or the registry has no key."
		end

		tier = math.Clamp(math.floor(tier), 1, 4)

		local inventory = character:GetInventory()

		if (!inventory:Add("dnet_card", 1, {})) then
			return "Their hands are full."
		end

		local cards = inventory:GetItemsByUniqueID("dnet_card")
		local card = datanet.IssueCard(registry, cards[#cards], {char = character:GetID(), name = character:GetName(),
			number = tostring(character:GetData("cid", ""))}, tier, "STAFF")

		return string.format("%s now carries %s.", character:GetName(), datanet.DescribeCard(card))
	end,
})

ix.command.Add("DatanetRealms", {
	description = "List the realms and their keys.",
	adminOnly = true,
	OnRun = function(self, client)
		for id, key in SortedPairs(datanet.keys) do
			client:ChatPrint(string.format("%s %s%s%s", id, key.name, key.parent and (" under " .. key.parent) or " (root)",
				key.retired and " retired" or ""))
		end
	end,
})
