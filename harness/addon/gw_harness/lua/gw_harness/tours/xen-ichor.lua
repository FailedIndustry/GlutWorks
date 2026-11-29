-- Xen creatures' ichor on the suit: spattered, soaked and dried.
return {
	setup = function(client)
		return include("gw_harness/tourbots.lua")(client, 3, function(bots)
			ix.marks.Add(bots[1], "xen", "spatter", 0.6)
			ix.marks.Add(bots[2], "xen", "chest", 0.6)
			ix.marks.Add(bots[3], "oldxen", "chest", 0.6)
		end)
	end,
	steps = {
		"Three bots stand in front of you, marked with Xen ichor. On your left, specks over its front; in the middle, a soaked patch on its chest: both a sickly yellow-green, not red. On your right the same patch dried: a dull khaki brown, darker and browner than the fresh, and yellower than dried blood. Then /Tour next to finish; the bots leave."
	}
}
