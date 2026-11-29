-- A cut at arm's length spatters whoever dealt it, and soaks the hand that cut: one bot cuts a headcrab three
-- times, another cuts a third bot three times. They stand 90 apart, beyond a spatter's 64 units of each other's.
return {
	setup = function(client)
		return include("gw_harness/tourbots.lua")(client, 3, function(bots)
			local function Cut(attacker, victim)
				local forward = Angle(0, attacker.gwTourYaw, 0):Forward()

				for _ = 1, 3 do
					local damage = DamageInfo()

					damage:SetDamage(30)
					damage:SetDamageType(DMG_SLASH)
					damage:SetAttacker(attacker)
					damage:SetInflictor(attacker)
					damage:SetDamagePosition(attacker:WorldSpaceCenter() + forward * 32)
					ix.plugin.list.marks:PostEntityTakeDamage(victim, damage, true)
				end
			end

			local headcrab = ents.Create("npc_headcrab")

			headcrab:SetPos(bots[1]:GetPos() + Angle(0, bots[1].gwTourYaw, 0):Forward() * 40)
			headcrab:Spawn()
			Cut(bots[1], headcrab)
			headcrab:Remove()
			Cut(bots[2], bots[3])
		end, {gap = 90, distance = 110})
	end,
	steps = {
		"Three bots stand in front of you; walk up close to see the specks. The one on your left has just cut a headcrab in front of it three times, at arm's length: yellow-green specks over the front of its suit, and ichor soaking its right cuff (on your left as it faces you), none on its back. The one in the middle cut the bot on your right the same way: its specks and cuff are dark red. Then /Tour next to finish; the bots leave."
	}
}
