-- A card printed at the terminal drops out in front of it, and logs whoever carries it in as its record.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/network.lua")

		return scene.Start(client, ix.network.COMMAND, function(ctx)
			scene.Card(scene.Kerr(), "5555")
			scene.Terminal(ctx)
		end)
	end,
	steps = {
		"Tap E on the terminal ahead, Enter to present your card, choose a PIN twice. Open PERSONNEL, type kerr, Enter, and Enter to open Tomas Kerr. Press [I] and confirm: a new card drops out in front of the terminal, a Citizen ID with his number (#31907) and name. Its issue is also a line on his record, which CITIZEN RECORDS shows.",
		"Press Escape and pick the card up (E on it). Tap E on the terminal again, choose LOG OFF, then Enter to present a card: with two on you it asks which. Choose Tomas Kerr's and choose its PIN twice: you're logged in as Tomas Kerr, a citizen, whoever you are. MY RECORD shows his record. Escape, then /Tour next to finish."
	}
}
