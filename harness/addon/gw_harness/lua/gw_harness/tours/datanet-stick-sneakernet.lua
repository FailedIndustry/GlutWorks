-- A data stick carries data where no cable goes: copied at a terminal a hub serves, taken out, put into a terminal
-- standing alone with a data module, and sent; that terminal's board then has the hub's notices.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")

		return scene.Start(client, function(ctx)
			local hub = scene.Place(ctx, "ix_dnet_hub", 150, -100, 0, 180)
			local served = scene.Place(ctx, "ix_dnet_terminal", 80, -100, 0, 180)
			local lonely = scene.Place(ctx, "ix_dnet_terminal", 80, 110, 0, 180)

			scene.Notice(ctx, hub, "Block Warden", "Curfew at nine tonight.", 40)
			scene.Notice(ctx, hub, "Block Warden", "Water ration at the plaza.", 15)
			scene.Fit(ctx, lonely, "module")
			scene.Cable(ctx, hub, served)
			scene.Give(ctx, "dnet_stick")
		end, 260)
	end,
	steps = {
		"On your left a terminal stands cabled to a hub (a squat grey cabinet behind it); both lamps hold a steady blue. On your right a terminal stands on its own, its lamp blinking slow red; a data module is screwed in behind its panel. Press Tab: your datapad lists a Data Stick. Press Tab to lower it.",
		"Walk to the right terminal, tap E (a short press) and press 1 NOTICES: its top right reads LOCAL, SYNCED NEVER and it says NOTHING POSTED: its module has never met a hub. Press Escape.",
		"Walk to the left terminal, hold E on it and choose Insert data stick. Tap E: the main menu now has 3 DATA STICK. Press 3: the page is headed DATA STICK D- and five letters, and its NOTICES row says 0 on the stick, 2 here, 2 NEW HERE, 0 NEW ON STICK. Press C: the message line says 2 ROWS COPIED TO THE STICK. Press Escape.",
		"Hold E on the left terminal and choose Take out data stick: it is back in your datapad. Walk to the right terminal, hold E on it and choose Insert data stick. Tap E, press Backspace until the screen says MAIN MENU, then 3 DATA STICK, and press S: the message line says 2 ROWS SENT FROM THE STICK.",
		"Press Backspace, then 1 NOTICES: the right terminal's board now lists both Block Warden notices, read LOCAL, though no cable reaches it. Press Escape to step away, then /Tour next to finish."
	}
}
