-- A revoked card opens nothing and raises the alarm, and the access log keeps every door, field and dead
-- card, by the card that worked it.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/network.lua")

		return scene.Start(client, ix.network.CITIZEN, function(ctx)
			local lost = scene.Card(scene.Unit())
			ix.network.RevokeCard(lost)

			scene.FaceOpen(ctx, 600)
			scene.Lock(ctx)
			scene.Field(ctx, 3)
			scene.Terminal(ctx, 40, 110)
			scene.FloorCard(ctx, lost, 30, -40)
			scene.FloorCard(ctx, scene.Card(scene.Commander(), "2468"), 30, 50)
		end)
	end,
	steps = {
		"In front of the door ahead and to your left, with a Combine lock by its handle, lies MPF-RCT.66261's card, revoked when he reported it lost. Pick it up (tap E on it (don't hold E) and keep looking at it for half a second), then press E on the lock: it flashes red and refuses, and the Combine visors are told. Walk into the forcefield ahead (only unit cards): it stops you.",
		"A commander's card (MPF-CmD.20410's, PIN 2468) lies by the terminal on your right: pick it up the same way. Press E on the lock: it locks (blue) and shuts its door; two seconds later E again: it opens (green). Press E on the field's post, two seconds apart, round to Only allow unit cards again, and walk through.",
		"Tap E on the terminal, Enter, choose the commander's card and type 2468. Open ACCESS LOG: the revoked card presented at the lock (a node starting L-) and at the field (F-), in red, as DEAD CARD; the lock's DOOR LOCKED and DOOR UNLOCKED; and the field's mode as each press left it (FIELD OFF, FIELD CARDS, FIELD UNITS), all by the commander's card. Type the lock's node and Enter: only its rows. Escape, then /Tour next to finish."
	}
}
