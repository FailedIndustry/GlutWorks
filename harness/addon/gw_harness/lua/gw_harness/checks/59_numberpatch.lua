-- Number patch (numberpatch): the number a player wears comes from their character's "cid", a number issued at
-- the intake desk shows at once, and every body made from a player keeps it. The drawing itself is client-side
-- and is seen in play.

GWH.Check("numberpatch: a player wears their character's number and their bodies keep it", function(fail)
	local plugin = ix.plugin.list.numberpatch
	if (!plugin) then return {skipped = "numberpatch not loaded"} end

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local character = bot:GetCharacter()
	local oldNumber, oldPatch = character:GetData("cid"), bot:GetNetVar("patchNumber")
	local function Worn(entity) return entity:GetNetVar("patchNumber") end
	local bodies = {}

	local ok, err = pcall(function()
		character:SetData("cid", "31415")
		plugin:PlayerLoadedCharacter(bot, character)
		if (Worn(bot) != "31415") then
			fail("loading a character with cid 31415 gave " .. tostring(Worn(bot)))
		end

		character:SetData("cid", nil)
		plugin:PlayerLoadedCharacter(bot, character)
		if (Worn(bot) != nil) then fail("a character with no cid still wears a number") end

		plugin:CharacterRegistered(bot, character, "Ada Black", "27182")
		if (Worn(bot) != "27182") then
			fail("registering at the desk as 27182 gave " .. tostring(Worn(bot)))
		end

		-- knocked out, a corpse and a sleeping body are all made this way (ragdollstate's hook)
		local body = bot:CreateServerRagdoll(true)
		bodies[#bodies + 1] = body
		if (!IsValid(body)) then return fail("CreateServerRagdoll made no body") end
		if (Worn(body) != "27182") then fail("a body made from the player wears " .. tostring(Worn(body))) end
	end)

	for _, entity in ipairs(bodies) do
		if (IsValid(entity)) then entity:Remove() end
	end

	character:SetData("cid", oldNumber)
	bot:SetNetVar("patchNumber", oldPatch)

	if (!ok) then error(err, 0) end
end)
