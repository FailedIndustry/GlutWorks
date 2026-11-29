-- Data lives somewhere: a terminal with a data module keeps reading and posting when its cable to the hub is
-- pulled, from its own copy; what it posts meanwhile reaches nobody else until the cable is run again, and then
-- both sides have everything.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")

		return scene.Start(client, function(ctx)
			local hub = scene.Place(ctx, "ix_dnet_hub", 130, 0, 0, 180)
			local left = scene.Place(ctx, "ix_dnet_terminal", 80, -90, 0, 180)
			local right = scene.Place(ctx, "ix_dnet_terminal", 80, 90, 0, 180)

			scene.Notice(ctx, hub, "Block Warden", "Curfew at nine tonight.", 40)
			scene.Notice(ctx, hub, "Block Warden", "Water ration at the plaza.", 15)
			scene.Fit(ctx, left, "module")
			scene.Cable(ctx, hub, left)
			scene.Cable(ctx, hub, right)
			scene.Spools(ctx, 20)
		end)
	end,
	steps = {
		"Ahead of you a hub, a squat grey cabinet, stands between two terminals, cabled to both; every lamp holds a steady blue. Hold E on the left terminal and choose Examine: it says a data module is screwed in behind its panel.",
		"Tap E at the left terminal and press 1 NOTICES: two notices from the Block Warden, and the top right reads HUB H- and four letters. Press Backspace, then 4 THIS NODE: it says READS FROM HUB, ELSE LOCAL, at the right HUB H- ANSWERS, and below MODULE D- with five letters, 2 ROWS and HUB SYNC NOW. Press Escape.",
		"Hold E on the left terminal and choose Pull cable to H- (the hub's ID): the cable comes away and the left terminal's lamp blinks slow red. Tap E: press Backspace until the screen says MAIN MENU, then 4: THIS NODE now says NO HUB ANSWERS, still READS FROM HUB, ELSE LOCAL, and the module line is still there.",
		"Press Backspace, then 1: NOTICES still lists both notices, its top right now LOCAL, SYNCED and how long ago its module last met the hub (NOW, or a few MIN AGO). Press P, type a notice and press Enter: the message line says POSTED HERE. IT GOES OUT WHEN THIS NODE NEXT MEETS A HUB. and your notice is listed. Press Escape.",
		"Walk to the right terminal, still blue on the hub, tap E and press 1: only the two Block Warden notices, not yours. Press Escape.",
		"Hold E on the hub and choose Run cable from here, then hold E on the left terminal and choose Connect cable: both lamps are blue again. Tap E at the right terminal (press Backspace until MAIN MENU, then 1): your notice is now on its board too. Press Escape, then /Tour next to finish."
	}
}
