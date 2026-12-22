-- Fresh blood beside the stain it dries into.
return {
	setup = function(client)
		return include("gw_harness/tourbots.lua")(client, 2, function(bots)
			ix.marks.Add(bots[1], "blood", "chest", 0.8)
			ix.marks.Add(bots[2], "oldblood", "chest", 0.8)
		end)
	end,
	steps = {
		"Two bots stand in front of you, the same patch of blood on each one's chest. On your left it's fresh: a wet dark red. On your right it has dried: a duller brown-black stain, reaching as far as the fresh blood does. Then /Tour next to finish; the bots leave."
	}
}
