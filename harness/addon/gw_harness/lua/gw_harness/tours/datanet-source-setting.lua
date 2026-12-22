-- Where a device reads its data is a setting: [S] on THIS NODE turns it from HUB, ELSE LOCAL to HUB to LOCAL and
-- round again. With the cable to the hub pulled, HUB answers nothing while LOCAL and HUB, ELSE LOCAL read the
-- terminal's own data module.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")

		return scene.Start(client, function(ctx)
			local hub = scene.Place(ctx, "ix_dnet_hub", 130, 60, 0, 180)
			local terminal = scene.Place(ctx, "ix_dnet_terminal", 80, -40, 0, 180)

			scene.Notice(ctx, hub, "Block Warden", "Curfew at nine tonight.", 40)
			scene.Notice(ctx, hub, "Block Warden", "Water ration at the plaza.", 15)
			scene.Fit(ctx, terminal, "module")
			scene.Cable(ctx, hub, terminal)
		end)
	end,
	steps = {
		"Ahead of you a terminal is cabled to a hub (a squat grey cabinet on the right); both lamps hold a steady blue. A data module is screwed in behind the terminal's panel.",
		"Walk up to the terminal, tap E (a short press) and press 4 THIS NODE: it says READS FROM HUB, ELSE LOCAL, at the right HUB H- ANSWERS, below that MODULE D- with 2 ROWS and HUB SYNC NOW, and the bottom row offers [S] (CHANGE WHERE IT READS, or READS).",
		"Press S: the message line says the terminal's ID and NOW READS FROM HUB., and the line above reads READS FROM HUB. Press S again: READS FROM LOCAL. Press Backspace, then 1 NOTICES: both notices, with the top right reading LOCAL, SYNCED (not HUB): the terminal reads its module though the hub is cabled. Press Escape.",
		"Hold E on the terminal and choose Pull cable to H- (the hub's ID): its lamp blinks slow red. Tap E: NOTICES still lists both, LOCAL. Press Backspace, then 4, and press S twice: through HUB, ELSE LOCAL to READS FROM HUB. Press Backspace, then 1: the top right reads NO SOURCE and the board says NOTHING ANSWERS FOR THE BOARD HERE.",
		"Press Backspace, then 4, and press S twice more: through LOCAL back to READS FROM HUB, ELSE LOCAL. Press Backspace, then 1: both notices are back, read LOCAL from the module. Press Escape to step away, then /Tour next to finish."
	}
}
