-- The hit that kills bleeds on the body: a wounded bot finished by one shot through the front of its chest, a
-- real bullet so the hit has its hit group. An ordinary shot: the engine knocks a player back 5 units a second
-- for each point of damage, and the body takes that speed, so a huge one throws it across the square. The bot
-- is let go a second before (one still frozen takes no knockback, and its body drops where it stood, face down
-- over the blood, or tucked under whatever's near), so it falls back, chest up. The body goes with the tour.
return {
	setup = function(client)
		local name, body = "gwTourKill" .. client:EntIndex()
		local cleanup = include("gw_harness/tourbots.lua")(client, 1, function(bots)
			local bot = bots[1]

			bot:Freeze(false)
			hook.Add("OnPlayerRagdollCreated", name, function(owner, ragdoll)
				if (owner == bot) then body = ragdoll end
			end)

			timer.Create(name, 1, 1, function()
				if (not IsValid(bot) or not IsValid(client)) then return end

				local bone = bot:LookupBone("ValveBiped.Bip01_Spine2")
				local target = bone and bot:GetBonePosition(bone) or bot:WorldSpaceCenter()
				local toward = Angle(0, bot.gwTourYaw, 0):Forward()

				bot:SetHealth(1)
				client:FireBullets({Attacker = client, Src = target + toward * 40, Dir = -toward, Damage = 25, Num = 1,
					Spread = vector_origin, Force = 1, Tracer = 0, IgnoreEntity = client})
			end)
		end, {distance = 100})

		return function()
			timer.Remove(name)
			hook.Remove("OnPlayerRagdollCreated", name)
			if (IsValid(body)) then body:Remove() end
			cleanup()
		end
	end,
	steps = {
		"The bot in front of you was wounded, then shot dead through the front of its chest. Its body lies where it fell with fresh blood on the chest, where the bullet struck: the killing shot made no wound, but bled all the same. Walk up to it to look. Then /Tour next to finish; the bot and its body leave."
	}
}
