-- A hub answers for every device on its segment: two terminals cabled to it read and write the one board, and
-- every lamp on the segment turns blue. A notice posted at one terminal is read at the other.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")

		return scene.Start(client, function(ctx)
			local hub = scene.Place(ctx, "ix_dnet_hub", 130, 0, 0, 180)
			local left = scene.Place(ctx, "ix_dnet_terminal", 80, -90, 0, 180)
			local right = scene.Place(ctx, "ix_dnet_terminal", 80, 90, 0, 180)

			scene.Cable(ctx, hub, left)
			scene.Cable(ctx, hub, right)
		end)
	end,
	steps = {
		"Ahead of you a hub, a squat grey cabinet, stands between two terminals, with a cable running from it to each. The small lamp on each of the three holds a steady blue: the hub answers for all of them.",
		"Walk up to the left terminal and tap E (a short press) to step up to its screen. The main menu lists 1 NOTICES, 2 DATA, 3 NETWORK and 4 THIS NODE. Press 1: the board's top right reads HUB H- and four letters (the hub's node ID), and it says NOTHING POSTED.",
		"Press P: the screen reads POST A NOTICE and SIGNED with your character's name. Type a short notice (for example: water at the plaza at noon) and press Enter. The message line near the bottom says POSTED. and the board lists your notice with the date and time, your name and its text. Press Escape to step away.",
		"Walk over to the right terminal, tap E and press 1: its board lists the same notice with your name, and its top right reads the same HUB H- ID. Press Escape to step away, then /Tour next to finish."
	}
}
