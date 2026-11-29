-- PERSONNEL clears a card's PIN (releasing a held card) and revokes a card for good; a revoked card is
-- refused wherever it's presented.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/network.lua")

		return scene.Start(client, ix.network.COMMAND, function(ctx)
			local card = scene.Card(scene.Kerr(), "5555")

			-- three wrong PINs, typed somewhere else: the card is held
			for _ = 1, 3 do
				ix.network.CheckPIN(card, "0000")
			end

			scene.Give(ctx, card)
			scene.Terminal(ctx)
		end)
	end,
	steps = {
		"You carry your own card and Tomas Kerr's. Tap E on the terminal ahead, Enter, and when it asks which card choose your own; choose a PIN twice. Open PERSONNEL, find kerr and open him: his card is HELD, a PIN set, three wrong tries. The line above the cards says what works on them: up and down choose one, [P] clears its PIN, [R] revokes it. Live cards are listed first, so his held card is the one chosen; any revoked ones come after.",
		"With his card chosen, press [P] and confirm: its PIN is cleared and the list shows it active again at once. Then press [R] and confirm: the list shows it REVOKED. Each is also a line on his record, which CITIZEN RECORDS shows.",
		"Choose LOG OFF from the main menu, press Enter and choose Tomas Kerr's card: it's refused as revoked, and the attempt is reported to every Combine visor. Present your own card and log back in with your PIN: near the top of ACCESS LOG, under your login, is that revoked card presented, in red, as reported rows are. It names Kerr: the network knows the card, not the hand that held it. Escape, then /Tour next to finish."
	}
}
