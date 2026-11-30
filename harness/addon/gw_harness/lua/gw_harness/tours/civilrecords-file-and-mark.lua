-- A unit at the records terminal finds a citizen by name, files an infraction on him and marks him wanted; then the
-- citizen's own card, at the same terminal, reads MY RECORD: the infraction and the bar, but not who filed it.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")

		return scene.Start(client, function(ctx)
			scene.Regime(ctx)
			scene.Authority(ctx)

			local hub = scene.Claim(ctx, scene.Place(ctx, "ix_dnet_hub", 150, 0, 0, 180))
			local terminal = scene.Claim(ctx, scene.Place(ctx, "ix_dnet_terminal", 80, 0, 0, 180))
			local kerr = scene.Citizen(ctx, "Tomas Kerr", "31907")

			scene.Cable(ctx, hub, terminal)
			scene.SignedCard(ctx, 2)
			scene.SignedCard(ctx, 1, kerr)
		end, 240)
	end,
	steps = {
		"Ahead of you a terminal stands cabled to a hub (the squat grey cabinet behind it); both lamps hold a steady blue. Press Tab: your datapad holds two cards, one in your name ending UNIT, and Tomas Kerr's papers, reading TOMAS KERR #31907 CITIZEN: he has handed them over. Press Tab to lower it.",
		"Tap E (a short press) on the terminal: it reads CIVIL AUTHORITY and AUTHORISED ACCESS ONLY. Press 1 (PRESENT A CARD), then the figure beside your UNIT card. It says THIS CARD HAS NO PIN: type four figures and Enter, then the same four and Enter. The message line says PIN SET. LOGGED IN. and the main menu lists CITIZEN RECORDS.",
		"Press the figure beside CITIZEN RECORDS and type kerr: the list shows #31907 TOMAS KERR CITIZEN. Press Enter: the record is headed #31907 TOMAS KERR, with HUB and the hub's node ID at the top right, and reads STATUS CITIZEN, STANDING +0 and NOT WANTED.",
		"Press F, then 1 (INFRACTION). Type 15 and press Enter, type loitering at the gate and press Enter: it asks FILE IT, SIGNED AS and your name. Press Enter: the message line says FILED., the record reads STANDING -15, and the entry lists INFRACTION -15, then your name in a column of its own, then the reason.",
		"Press W, type fled a search and press Enter: the message line says MARKED WANTED. and a bar across the record reads WANTED: FLED A SEARCH.",
		"Press Backspace until the screen says MAIN MENU (on the search page it first erases what you typed), then once more: it says LOGGED OFF. and asks for a card again.",
		"Press 1, then the figure beside TOMAS KERR #31907 CITIZEN, and choose a PIN for his card the same way. His menu lists MY RECORD and no CITIZEN RECORDS. Press the figure beside MY RECORD: it shows #31907 TOMAS KERR, STANDING -15, the WANTED: FLED A SEARCH bar and the infraction with its reason, but not your name: the citizen does not see who filed it. Press Escape to step away, then /Tour next to finish."
	}
}
