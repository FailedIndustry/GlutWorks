-- A cut at arm's length spatters whoever dealt it, and soaks the hand that cut: one bot cuts a headcrab three
-- times, another cuts a third bot three times. They stand 90 apart, beyond a spatter's 64 units of each other's.
-- Real damage, so body wounds the bot that's cut and it bleeds where the blade struck. Both victims are given
-- the health to take all three standing: under 20 a player is knocked out (customdamage), and a frozen bot's
-- knockback piles up unspent, throwing its body across the square.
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
					damage:SetDamageForce(forward)
					victim:TakeDamageInfo(damage)
				end
			end

			local headcrab = ents.Create("npc_headcrab")

			headcrab:SetPos(bots[1]:GetPos() + Angle(0, bots[1].gwTourYaw, 0):Forward() * 40)
			headcrab:Spawn()
			headcrab:SetHealth(1000)
			Cut(bots[1], headcrab)
			headcrab:Remove()
			bots[3]:SetHealth(1000)
			Cut(bots[2], bots[3])
		end, {gap = 90, distance = 110})
	end,
	steps = {
		"Three bots stand in front of you; walk up close to see the specks. The one on your left has just cut a headcrab in front of it three times, at arm's length: yellow-green specks over the front of its suit, and ichor soaking its right cuff (on your left as it faces you), none on its back. The one in the middle cut the bot on your right the same way: its specks and cuff are dark red, and the bot it cut bleeds on the front of its jacket, where the blade struck. Then /Tour next to finish; the bots leave."
	}
}
