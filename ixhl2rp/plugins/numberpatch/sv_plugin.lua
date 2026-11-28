local PLUGIN = PLUGIN

--[[ Who learns whose number. It is character data ("cid", five digits), which Helix sends only to its
owner; here it is kept on the server (`entity.ixPatchNumber`, on players and on their bodies) and each
client is sent the numbers of those within PLUGIN.sendRange, as they come and go. The digits read to
about 4 m, so a number arrives, and is painted, before anyone could read it. ]]
PLUGIN.sendRange = 512 -- units, about 13 m

util.AddNetworkString("ixPatchNumbers")

PLUGIN.bodies = PLUGIN.bodies or {} -- bodies wearing a number, kept while they exist
PLUGIN.sent = PLUGIN.sent or {} -- [client] = {[entity index] = number} as that client knows it

function PLUGIN:PlayerLoadedCharacter(client, character)
	local number = character:GetData("cid")

	client.ixPatchNumber = number and tostring(number) or nil
end

-- A new arrival is numbered at the intake desk (arriving), after their character has loaded.
function PLUGIN:CharacterRegistered(client, character, name, number)
	client.ixPatchNumber = tostring(number)
end

-- Every body made from a player keeps the number they wore: knocked out, a corpse, asleep.
function PLUGIN:OnPlayerRagdollCreated(client, ragdoll)
	if (client.ixPatchNumber) then
		ragdoll.ixPatchNumber = client.ixPatchNumber
		self.bodies[ragdoll] = true
	end
end

-- The numbers `client` should know: {[entity index] = number} of those within PLUGIN.sendRange of
-- where they see from (themselves, or a camera or scanner they look through), their own included.
function PLUGIN:NumbersNear(client)
	local viewer = client:GetViewEntity()
	local numbers, origin = {}, (IsValid(viewer) and viewer or client):GetPos()
	local range = self.sendRange * self.sendRange

	local function Consider(entity)
		if (entity.ixPatchNumber and (entity == client or entity:GetPos():DistToSqr(origin) <= range)) then
			numbers[entity:EntIndex()] = entity.ixPatchNumber
		end
	end

	for _, other in player.Iterator() do
		if (other:GetCharacter()) then Consider(other) end
	end

	for body in pairs(self.bodies) do
		if (IsValid(body)) then
			Consider(body)
		else
			self.bodies[body] = nil
		end
	end

	return numbers
end

-- Sends `client` what changed in the numbers they should know: index and number, "" for one gone.
function PLUGIN:SendNumbers(client)
	local known, now = self.sent[client] or {}, self:NumbersNear(client)
	local changes = {}

	for index, number in pairs(now) do
		if (known[index] != number) then changes[#changes + 1] = {index, number} end
	end

	for index in pairs(known) do
		if (!now[index]) then changes[#changes + 1] = {index, ""} end
	end

	self.sent[client] = now

	for first = 1, #changes, 255 do
		local last = math.min(#changes, first + 254)

		net.Start("ixPatchNumbers")
			net.WriteUInt(last - first + 1, 8)

			for i = first, last do
				net.WriteUInt(changes[i][1], 16)
				net.WriteString(changes[i][2])
			end
		net.Send(client)
	end
end

timer.Create("ixPatchNumbers", 0.5, 0, function()
	for _, client in player.Iterator() do
		if (client.ixLoaded and !client:IsBot()) then PLUGIN:SendNumbers(client) end
	end
end)

function PLUGIN:PlayerDisconnected(client)
	self.sent[client] = nil
end
