-- A Combine lock cabled to the regime's hub reads the cards a player carries, never their clothes: a citizen's card
-- is refused, a unit's card picked up off the floor opens it.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")

		return scene.Start(client, function(ctx)
			scene.Authority(ctx)

			local hub = scene.Hub(ctx, 150, 70)
			local lock = scene.Door(ctx, 110, -90, true)

			scene.Cable(ctx, lock, hub)
			scene.Card(ctx, 1)
			scene.FloorCard(ctx, 2, "MPF-RCT.4418", 50, 40)
		end, 260)
	end,
	steps = {
		"A door stands ahead and to your left with a Combine lock fitted by its handle. The lock's light is blue: the door is shut and locked. A cable runs from the lock to a grey hub on the floor ahead on the right, so the lock can ask the regime's records about a card. Press Tab: your pockets hold one Keycard, and its description says it is printed with your name as CITIZEN. Whatever clothes you wear, the card is all the lock reads. Press Tab to lower the datapad.",
		"Walk up to the lock and tap E on the lock itself (not on the door): its light flashes red with a refusal tone and then shows blue again, and the door stays locked. A citizen's card does not open a secure door.",
		"A second keycard lies on the floor ahead of you, a little to the right: tap E on it to pick it up. Press Tab: it is printed MPF-RCT.4418, UNIT. Lower the datapad, wait two seconds (a lock rests between reads) and tap E on the lock: its light turns green with an unlock sound. Tap E on the door itself, away from the lock: it swings open. /Tour next to finish."
	}
}
