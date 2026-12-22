-- What a lock does when nothing answers is its fallback, set per node: SIGNATURE (the default) lets a card that
-- checks out through when its cable is cut; set to CLOSED from a terminal, a cut lock keeps everyone out and says so.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")

		return scene.Start(client, function(ctx)
			scene.Authority(ctx)

			local hub = scene.Hub(ctx, 160, 60)
			local terminal = scene.Terminal(ctx, 80, 90)
			local lock = scene.Door(ctx, 110, -90, true)

			scene.Cable(ctx, terminal, hub)
			scene.Cable(ctx, lock, hub)
			scene.Spools(ctx, 10)
			scene.Card(ctx, 3)
		end, 260)
	end,
	steps = {
		"Ahead and to your left is a door with a Combine lock, locked (blue), cabled to a grey hub further ahead on the right; the terminal to your right is cabled to the same hub. You carry a COMMAND keycard in your name and 10 m of cable. Tap E on the terminal: it names CIVIL AUTHORITY and offers 1 PRESENT A CARD. Press 1, then 1 for your card. It has no PIN yet: type four figures and press Enter, then the same four again and Enter. It says PIN SET. LOGGED IN. and shows the main menu.",
		"Press the figure beside THIS NODE: the terminal's own page has a line IF NOTHING ANSWERS: SIGNATURE   RECORD OF ISSUE: NOT CHECKED. Press Backspace, then the figure beside NETWORK, press Down to the row starting L- (the LOCK) and press Enter: the lock's page says IF NOTHING ANSWERS: SIGNATURE and OPENS FOR DOOR.SECURE, and the bottom row offers [F] FALLBACK. Press Escape to step away.",
		"Hold E on the lock and choose Pull cable to H- (the hub's plate): the cable comes away and most of it comes back to your pockets. Tap E on the lock: green, with an unlock sound. Nothing answers it now, so its SIGNATURE fallback decides: your card's signature holds, so it opens. Wait two seconds and tap E again: blue, locked.",
		"Hold E on the lock and choose Run cable from here, then hold E on the hub and choose Connect cable. Step up to the terminal again (if it asks for a card, present yours and type your PIN), open NETWORK, choose the lock's row, press Enter, then press F: the message row says the lock's plate and FALLBACK NOW CLOSED., and its page says IF NOTHING ANSWERS: CLOSED. Press Escape.",
		"Hold E on the lock and pull its cable again. Tap E on the lock: it flashes red and stays blue, and a line in chat says The lock's light stutters. It can't reach anything to ask. Cut off, a lock set to CLOSED keeps everyone out, its own commanders included. /Tour next to finish."
	}
}
