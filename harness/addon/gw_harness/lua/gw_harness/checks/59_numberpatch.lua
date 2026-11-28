-- Number patch (numberpatch): the number a player wears comes from their character's "cid", a number issued at
-- the intake desk shows at once, every body made from a player keeps it, and a client learns only the numbers
-- near enough to read, never everyone's. The drawing itself is client-side and is seen in play.

GWH.Check("numberpatch: a player wears their character's number, their bodies keep it, and only those near learn it", function(fail)
	local plugin = ix.plugin.list.numberpatch
	if (!plugin) then return {skipped = "numberpatch not loaded"} end

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local character = bot:GetCharacter()
	local oldNumber, oldPatch = character:GetData("cid"), bot.ixPatchNumber
	local bodies = {}

	local ok, err = pcall(function()
		character:SetData("cid", "31415")
		plugin:PlayerLoadedCharacter(bot, character)
		if (bot.ixPatchNumber != "31415") then
			fail("loading a character with cid 31415 gave " .. tostring(bot.ixPatchNumber))
		end

		character:SetData("cid", nil)
		plugin:PlayerLoadedCharacter(bot, character)
		if (bot.ixPatchNumber != nil) then fail("a character with no cid still wears a number") end

		plugin:CharacterRegistered(bot, character, "Ada Black", "27182")
		if (bot.ixPatchNumber != "27182") then
			fail("registering at the desk as 27182 gave " .. tostring(bot.ixPatchNumber))
		end

		-- knocked out, a corpse and a sleeping body are all made this way (ragdollstate's hook)
		local body = bot:CreateServerRagdoll(true)
		bodies[#bodies + 1] = body
		if (!IsValid(body)) then return fail("CreateServerRagdoll made no body") end
		if (body.ixPatchNumber != "27182") then fail("a body made from the player wears " .. tostring(body.ixPatchNumber)) end

		if (bot:GetNetVar("patchNumber") != nil or body:GetNetVar("patchNumber") != nil) then
			fail("a number is in a networked variable, so every client learns it")
		end

		body:SetPos(bot:GetPos())
		local near = plugin:NumbersNear(bot)
		if (near[bot:EntIndex()] != "27182") then fail("a player isn't sent their own number") end
		if (near[body:EntIndex()] != "27182") then fail("a body at the player's feet isn't sent") end

		body:SetPos(bot:GetPos() + Vector(plugin.sendRange * 2, 0, 0))
		if (plugin:NumbersNear(bot)[body:EntIndex()]) then
			fail("a body " .. plugin.sendRange * 2 .. " units away is sent")
		end
	end)

	for _, entity in ipairs(bodies) do
		if (IsValid(entity)) then entity:Remove() end
	end

	character:SetData("cid", oldNumber)
	bot.ixPatchNumber = oldPatch

	if (!ok) then error(err, 0) end
end)
