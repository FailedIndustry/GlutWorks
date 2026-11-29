-- A citizen reads their own record at a terminal, and not who filed what on it.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/network.lua")

		return scene.Start(client, ix.network.CITIZEN, function(ctx)
			ix.network.AddEntry(ctx.record, "infraction", -5, "Loitering by the station gate.", {
				record = {id = 0, number = "", name = "MPF-UNION.04512", clearance = ix.network.UNIT}, card = "",
				node = {id = "T-0A11"}
			})
			scene.Terminal(ctx)
		end)
	end,
	steps = {
		"Tap E on the terminal ahead, press Enter to present your card, and choose a four-figure PIN twice. You're a citizen: the menu offers MY RECORD and LOG OFF, nothing else.",
		"Open MY RECORD. Its head shows your number, name, status, clearance, standing, and whether you're wanted. Below it are the entries, newest first, each with its time, kind and points: the infraction a unit filed in red, the network's own lines dimmed, and nowhere who filed them. Escape, then /Tour next to finish."
	}
}
