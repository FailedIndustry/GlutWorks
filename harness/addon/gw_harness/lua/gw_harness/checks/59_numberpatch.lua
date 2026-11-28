-- Number patch (numberpatch): the number a player wears comes from their character's "cid", a number issued at
-- the intake desk shows at once, and a knocked-out player's ragdoll and a corpse keep it. The drawing itself is
-- client-side and is seen in play.

GWH.Check("numberpatch: a player wears their character's number, and their bodies keep it", function(fail)
	local plugin = ix.plugin.list.numberpatch
	if (!plugin) then return {skipped = "numberpatch not loaded"} end

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local character = bot:GetCharacter()
	local oldNumber, oldNetVar = character:GetData("cid"), bot:GetNetVar("patchNumber")
	local bodies = {}

	local function Body()
		local entity = ents.Create("prop_ragdoll")
		entity:SetModel(bot:GetModel())
		entity:Spawn()
		bodies[#bodies + 1] = entity
		return entity
	end

	local ok, err = pcall(function()
		character:SetData("cid", "31415")
		plugin:PlayerLoadedCharacter(bot, character)
		if (bot:GetNetVar("patchNumber") != "31415") then
			fail("loading a character with cid 31415 gave " .. tostring(bot:GetNetVar("patchNumber")))
		end

		character:SetData("cid", nil)
		plugin:PlayerLoadedCharacter(bot, character)
		if (bot:GetNetVar("patchNumber") != nil) then fail("a character with no cid still wears a number") end

		plugin:CharacterRegistered(bot, character, "Ada Black", "27182")
		if (bot:GetNetVar("patchNumber") != "27182") then
			fail("registering at the desk as 27182 gave " .. tostring(bot:GetNetVar("patchNumber")))
		end

		local ragdoll = Body()
		plugin:OnCharacterFallover(bot, ragdoll, true)
		if (IsValid(ragdoll) and ragdoll:GetNetVar("patchNumber") != "27182") then
			fail("a knocked-out ragdoll wears " .. tostring(ragdoll:GetNetVar("patchNumber")))
		end

		plugin:OnCharacterFallover(bot, nil, false) -- getting up has no ragdoll to mark

		local corpse = Body()
		plugin:OnPlayerCorpseCreated(bot, corpse)
		if (IsValid(corpse) and corpse:GetNetVar("patchNumber") != "27182") then
			fail("a corpse wears " .. tostring(corpse:GetNetVar("patchNumber")))
		end
	end)

	for _, entity in ipairs(bodies) do
		if (IsValid(entity)) then entity:Remove() end
	end

	character:SetData("cid", oldNumber)
	bot:SetNetVar("patchNumber", oldNetVar)

	if (!ok) then error(err, 0) end
end)
