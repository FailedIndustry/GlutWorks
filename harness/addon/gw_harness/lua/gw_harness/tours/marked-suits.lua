-- Marked suits: four bots with dust or grime where each starts, one turned away and one knocked out.
return {
	setup = function(client)
		return include("gw_harness/tourbots.lua")(client, 4, function(bots)
			local marks = {
				{{"dust", "feet", 1}, {"dust", "knees", 0.8}},
				{{"dust", "seat", 0.4}, {"dust", "back", 0.4}},
				{{"grime", "hands", 1}, {"grime", "collar", 1}},
				{{"dust", "feet", 1}, {"dust", "knees", 0.8}, {"grime", "hands", 1}}
			}

			for i, bot in ipairs(bots) do
				for _, mark in ipairs(marks[i]) do ix.marks.Add(bot, unpack(mark)) end
			end

			bots[2].gwTourYaw = bots[2].gwTourYaw + 180
			bots[4]:Freeze(false)
			bots[4]:SetRagdolled(true, 600)
		end)
	end,
	steps = {
		"Three bots in the blue suit stand in front of you and a fourth lies knocked out. From the left: olive dust over the shoes and shins, thinning out about the knees; dust on the seat and across the back of the one turned away; dark grime at the cuffs, thinning up the sleeves (and round the back of the collar). The marks fade or end unevenly, never in a line along a seam. The body on the ground has dusty trouser legs and grimy cuffs. The numbers still read.",
		"Walk back as far as you can still make the suits out, watching them: the marks are there at every distance, and no suit turns clean on the way. Then /Tour next to finish; the bots leave."
	}
}
