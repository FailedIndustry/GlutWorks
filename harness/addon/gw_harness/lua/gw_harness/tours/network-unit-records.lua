-- A unit finds citizens' records, files on them and marks them wanted; a record at the unit's own
-- clearance stays shut, and their own is read only.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/network.lua")

		return scene.Start(client, ix.network.UNIT, function(ctx)
			scene.Kerr()
			scene.Unit()
			scene.Terminal(ctx)
		end)
	end,
	steps = {
		"Your record is at unit clearance. Tap E on the terminal ahead, Enter to present your card, choose a PIN twice. The menu now has CITIZEN RECORDS: open it, type kerr and press Enter. Tomas Kerr (#31907) is listed; Enter opens him, and his entries now say who filed each.",
		"Press [A] to file: choose INFRACTION, type 15 for the points, type a line of text as fast as you like and press Enter. The confirmation names you as signing it; Enter files it. It's at the top, and his standing has dropped by 15. Try [A] again with 0 or 60 points: each is refused, with a message saying so.",
		"Press [S] and choose another status: the head shows it. Press [W], type a reason and Enter: a red bar under the record's head says he's wanted, and why.",
		"Backspace back to the search, clear it, type rct and Enter: MPF-RCT.66261, a unit like you, is listed as RESTRICTED and won't open. Search varga: your own record opens, but nothing you press files on it. Escape, then /Tour next to finish."
	}
}
