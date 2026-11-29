-- Water rinses fresh blood and the stain still wet beneath it, not what has dried: four bots with the same
-- chest wound's blood, two of them left to dry five minutes, and one of each pair rinsed as water does.
return {
	setup = function(client)
		return include("gw_harness/tourbots.lua")(client, 4, function(bots)
			for i, bot in ipairs(bots) do
				ix.marks.Add(bot, "blood", "chest", 0.8)
				if (i > 2) then
					ix.plugin.list.marks:Dry(ix.marks.Get(bot:GetCharacter()), 300)
					ix.marks.Add(bot, "blood", "chest", 0) -- stores and sends it now, not at the next tick
				end
			end

			ix.marks.Wash(bots[2], "blood", nil, 1)
			ix.marks.Wash(bots[4], "blood", nil, 1)
		end)
	end,
	steps = {
		"Four bots stand in front of you. The two on your left were bloodied seconds ago: the first is left as it is, a wet dark red over its chest; the second was rinsed, and its suit is all but clean. The two on your right bled the same, then dried for five minutes: the third keeps fresh blood over a brown stain; the fourth was rinsed, and keeps a brown stain smaller than the third's patch, only what had dried. Then /Tour next to finish; the bots leave."
	}
}
