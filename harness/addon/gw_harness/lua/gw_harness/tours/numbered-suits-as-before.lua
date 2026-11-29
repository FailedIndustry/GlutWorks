-- Numbered suits look as before: four bots, two of them turned to show the patch on their backs.
return {
	setup = function(client)
		return include("gw_harness/tourbots.lua")(client, 4, function(bots)
			bots[2].gwTourYaw = bots[2].gwTourYaw + 180
			bots[4].gwTourYaw = bots[4].gwTourYaw + 180
		end)
	end,
	steps = {
		"Four bots in the blue suit stand in front of you, each with its own number; the second and fourth have their backs to you. Each wears its number on the patch on its chest and, across the spine, on its back: crisp and legible, and each back patch's cloth matches the jacket around it in colour and brightness, not lighter or washed out. Walk up close to read them. Then /Tour next to finish; the bots leave."
	}
}
