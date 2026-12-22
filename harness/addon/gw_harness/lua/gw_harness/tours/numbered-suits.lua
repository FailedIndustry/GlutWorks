-- Numbered suits: four bots, both shirts of each sex, two with their backs turned and one knocked out.
return {
	setup = function(client)
		return include("gw_harness/tourbots.lua")(client, 4, function(bots)
			for i, bot in ipairs(bots) do
				bot:SetBodygroup(bot:FindBodygroupByName("torso"), i > 2 and 1 or 0)
			end

			bots[2].gwTourYaw = bots[2].gwTourYaw + 180
			bots[3].gwTourYaw = bots[3].gwTourYaw + 180
			bots[4]:Freeze(false)
			bots[4]:SetRagdolled(true, 600)
		end)
	end,
	steps = {
		"Three bots in the blue suit stand in front of you, the second and third with their backs to you, and a fourth lies knocked out. Walk up close: each has its own five digits on the white patch on its chest and, across the spine, on its back, in dark ink, legible and evenly spaced, with no step where the back's halves meet. The body on the ground has its number too.",
		"In the console: record gwtour, then stop. The client is sent everything again, and every number is still there. /Tour next to finish; the bots leave."
	}
}
