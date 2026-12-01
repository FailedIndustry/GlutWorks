-- The city safe reads the cards carried, not the uniform: a citizen's card in Civil Protection's uniform is refused,
-- a UNIT card opens it; and a terminal on the same hub lists what the safe holds on CITY STORES.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")

		return scene.Start(client, function(ctx)
			scene.Regime(ctx)
			scene.Authority(ctx)
			scene.Role(ctx, FACTION_MPF)

			local heading = Angle(0, ctx.yaw, 0)
			local hub = scene.Claim(ctx, scene.Place(ctx, "ix_dnet_hub", 170, 0, 0, 180))
			local safe = scene.Claim(ctx, scene.Place(ctx, "ix_city_safe", 90, -90, 0, 180))
			local terminal = scene.Claim(ctx, scene.Place(ctx, "ix_dnet_terminal", 90, 90, 0, 180))

			scene.Cable(ctx, hub, safe)
			scene.Cable(ctx, hub, terminal)
			scene.SignedCard(ctx, 1)
			scene.SignedCard(ctx, 2, nil, ctx.origin + heading:Forward() * 50 + heading:Right() * -70 + Vector(0, 0, 8))

			-- the safe's stock, and its report to the stores now rather than at the minute
			local function Stock()
				scene.Tokens(ctx, safe, 120)
				scene.ReportStores()
			end

			if (safe:GetInventory()) then
				Stock()
			else
				scene.When(ctx, function() return IsValid(safe) and safe:GetInventory() ~= nil end, Stock)
			end
		end, 260)
	end,
	steps = {
		"You wear Civil Protection's uniform for this tour. Ahead on your left stands the city safe (a wooden crate), cabled to a hub behind it; on your right a terminal is cabled to the same hub; all the lamps are blue. Press Tab: your datapad holds one card, in your name and ending CITIZEN. Press Tab to lower it.",
		"Tap E (a short press) on the city safe: it gives a locked thud and nothing opens. The safe reads the cards you carry, not your uniform, and a citizen's card does not open it.",
		"A card lies on the floor in front of the safe: tap E on it to pick it up. Press Tab: it is in your name and ends UNIT. Press Tab to lower it, and tap E on the safe again: it opens, holding 120 tokens. Close it.",
		"Tap E on the terminal, press 1 (PRESENT A CARD) and the figure beside your UNIT card, then choose a PIN: four figures and Enter, the same again and Enter. Press the figure beside CITY STORES: it lists the safe's node (S- and four letters), SAFE and 120 TOKENS, HEARD NOW, read from the HUB. Press Escape to step away, then /Tour next to finish."
	}
}
