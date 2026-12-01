-- The records live on the network: a terminal whose cable to the hub is pulled can't read them (NOTHING ANSWERS),
-- while one with a data module reads its own copy and says it may not be current.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")

		return scene.Start(client, function(ctx)
			scene.Regime(ctx)
			scene.Authority(ctx)

			local hub = scene.Claim(ctx, scene.Place(ctx, "ix_dnet_hub", 160, 0, 0, 180))
			local bare = scene.Claim(ctx, scene.Place(ctx, "ix_dnet_terminal", 80, -100, 0, 180))
			local backed = scene.Claim(ctx, scene.Place(ctx, "ix_dnet_terminal", 80, 100, 0, 180))
			local kerr = scene.Citizen(ctx, "Tomas Kerr", "31907")

			scene.Entry(ctx, kerr, "note", 0, "Out after curfew.", "Unit 4", 2)
			scene.Cable(ctx, hub, bare)
			scene.Cable(ctx, hub, backed)
			scene.Fit(ctx, backed, "module")
			scene.SignedCard(ctx, 2)
		end, 260)
	end,
	steps = {
		"Two terminals stand ahead of you, left and right, each cabled to the hub behind them; all three lamps hold a steady blue. The right terminal has a data module screwed in behind its panel (Examine it to read so). Press Tab: your datapad holds a card in your name ending UNIT. Press Tab to lower it.",
		"Tap E on the left terminal. Press 1 (PRESENT A CARD), the figure beside your card, then choose a PIN: four figures and Enter, the same again and Enter. Press the figure beside CITIZEN RECORDS, type kerr and press Enter: the record #31907 TOMAS KERR reads HUB and the hub's node ID at its top right and lists a NOTE from UNIT 4, Out after curfew. Press Escape.",
		"Hold E on the left terminal and choose Pull cable to H- (the hub's node ID): the cable goes and its lamp blinks slow red. Tap E: the record is gone from the screen, which says NOTHING ANSWERS FOR THE RECORDS HERE. Press Escape.",
		"Tap E on the right terminal, present your card and type the same PIN. Open CITIZEN RECORDS, type kerr and press Enter: the same record, read from the HUB. Press Escape.",
		"Hold E on the right terminal and choose Pull cable to H-: its lamp blinks slow red too. Tap E: the record is still there, its top right now reads LOCAL, SYNCED NOW, and its bottom line says READ FROM THIS NODE'S MODULE: IT MAY NOT BE CURRENT. Press Escape to step away, then /Tour next to finish."
	}
}
