-- Marks arrive whole: a bot whose marks are set and washed off in turn, every four seconds, so each repaint can
-- be watched as it lands. The blood differs each time (marks reach clients in steps of 1/32): the same marks
-- again would be the suit already painted, shown at once.
return {
	setup = function(client)
		local name = "gwTourMarks" .. client:EntIndex()
		local cleanup = include("gw_harness/tourbots.lua")(client, 1, function(bots)
			local bot, marked, times = bots[1], false, 0

			timer.Create(name, 4, 0, function()
				if (not IsValid(bot)) then return timer.Remove(name) end

				marked = not marked

				if (marked) then
					times = times + 1
					ix.marks.Add(bot, "dust", nil, 1)
					ix.marks.Add(bot, "blood", "chest", 0.4 + 0.05 * (times % 12))
					ix.marks.Add(bot, "oldblood", "waist", 0.6)
					ix.marks.Add(bot, "xen", "spatter", 0.6)
				else
					ix.marks.Wash(bot, nil, nil, 1)
				end
			end)
		end, {distance = 80})

		return function()
			timer.Remove(name)
			cleanup()
		end
	end,
	steps = {
		"A bot stands in front of you. Every four seconds its suit is marked (dust all over, blood on the chest, a little more or less each time, a dried stain at the waist, Xen specks) or washed clean. Watch it change a few times: the marks arrive within about a second, all at once; no band or patch of them shows before the rest, and the suit never looks half painted. Then /Tour next to finish; the bot leaves."
	}
}
