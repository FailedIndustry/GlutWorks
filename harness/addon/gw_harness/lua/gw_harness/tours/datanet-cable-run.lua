-- A cable run from a terminal to a junction box: chosen on the first, connected at the second, paid for from
-- the spools in meters, drawn sagging between them; the two lamps go from slow red to amber and the terminal's
-- screen counts them as one segment.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")

		return scene.Start(client, function(ctx)
			scene.Place(ctx, "ix_dnet_terminal", 90, -80, 0, 180)
			scene.Place(ctx, "ix_dnet_junction", 90, 80, 0, 180)
			scene.Spools(ctx, 20)
		end)
	end,
	steps = {
		"Ahead of you stand a terminal (left) and a grey junction box (right), about three meters apart. A small lamp on each blinks slowly red: no link. Press Tab: your datapad lists two spools of cable, 10 meters each. Press Tab again to lower it.",
		"Walk up to the terminal, hold E on it and choose Run cable from here. Walk over to the junction box and hold E on it: one option now reads Connect cable with the length of the run in meters (about 4 m). Choose it.",
		"A dark cable now hangs between the terminal and the junction box, sagging lowest in the middle, and both lamps hold a steady amber instead of blinking red. Press Tab: your spools are down by the meters the option named. Press Tab to lower the datapad.",
		"Walk back to the terminal and tap E (a short press): the view eases onto its screen, and the second row says SEGMENT 2 NODES at the right. Press Escape to step away, then /Tour next to finish."
	}
}
