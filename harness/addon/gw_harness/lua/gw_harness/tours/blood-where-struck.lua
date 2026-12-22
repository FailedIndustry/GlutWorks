-- Four bots shot where marks should show it: in the front of the chest, in the back (turned to show it), in
-- the left arm, and in the chest after three minutes of bleeding.
return {
	setup = function(client)
		return include("gw_harness/tourbots.lua")(client, 4, function(bots)
			local function Shoot(bot, region, forward, right)
				local facing = Angle(0, bot.gwTourYaw, 0)

				bot.ixMarksHit = {at = CurTime(),
					pos = bot:GetPos() + Vector(0, 0, 48) + facing:Forward() * forward + facing:Right() * right}
				ix.body.AddWound(bot, region, "gunshot", 80)
			end

			Shoot(bots[1], "chest", 8, 0)
			Shoot(bots[2], "chest", -8, 0)
			bots[2].gwTourYaw = bots[2].gwTourYaw + 180
			Shoot(bots[3], "arms", 0, -10)
			Shoot(bots[4], "chest", 8, 0)
			ix.plugin.list.marks:Bleed(bots[4], ix.marks.Get(bots[4]:GetCharacter()), 180)
			ix.marks.Add(bots[4], "blood", "chest", 0) -- stores and sends it now, not at the next tick
		end)
	end,
	steps = {
		"Four bots in the blue suit stand in front of you, each just shot. The first, on your left, was shot in the front of the chest: dark red blood spreads from the middle of its jacket, widest about the wound and running down from it, its edge ragged. The second has its back to you, shot in the back: the blood is on its back, high, running down.",
		"The third was shot in its own left arm (on your right as it faces you): the blood is on that sleeve, a small fresh patch about the elbow, so walk up close to see it. The fourth was shot in the chest and has bled for three minutes: the jacket's front is soaked and the blood runs past its hem onto the trousers. Open wounds go on bleeding, so the stains slowly grow. Then /Tour next to finish; the bots leave."
	}
}
