-- The answer to a stolen root key: as administrator, rotate CIVIL AUTHORITY at the terminal it is sealed in. Your old
-- card dies wherever the update is heard (the terminal, the lock on its hub), and lives on at a lock that never
-- heard, until a stick carrying TRUST UPDATES is pushed into it. Cleanup puts the regime's root back.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")
		local datanet = ix.datanet

		return scene.Start(client, function(ctx)
			scene.Regime(ctx)
			scene.Authority(ctx)

			local root = datanet.regime.root
			local hub = scene.Claim(ctx, scene.Place(ctx, "ix_dnet_hub", 180, -40, 0, 180))
			local office = scene.Claim(ctx, scene.Place(ctx, "ix_dnet_terminal", 90, -100, 0, 180))
			local near = scene.Claim(ctx, scene.Place(ctx, "ix_combinelock", 70, 40, 30, 180))
			local far = scene.Claim(ctx, scene.Place(ctx, "ix_combinelock", 60, 210, 30, 180))

			-- a lock hangs on its door; these, with no door, are held where they hang
			for _, lock in ipairs({near, far}) do
				local physics = lock:GetPhysicsObject()

				if (IsValid(physics)) then
					physics:EnableMotion(false)
				end
			end

			datanet.SealKey(office, root)
			scene.Cable(ctx, hub, office)
			scene.Cable(ctx, hub, near)
			scene.SignedCard(ctx, 4)
			scene.Give(ctx, "dnet_stick")

			-- the registry's new card, signed once the root is rotated (what a posting gets at its next load)
			scene.Blank(ctx, hub:GetPos() + Vector(0, 0, hub:OBBMaxs().z + 6), function(item)
				scene.When(ctx, function() return datanet.regime.root ~= root end, function()
					local character = ctx.client:GetCharacter()

					datanet.IssueCard(datanet.GetKey(datanet.regime.registry), item, {char = character:GetID(),
						name = character:GetName(), number = tostring(character:GetData("cid", ""))}, 4, "CIVIL REGISTRY")
				end)
			end)
		end, 320)
	end,
	steps = {
		"On your left a terminal stands cabled to a hub behind it: CIVIL AUTHORITY's root key is sealed in it. On your right a Combine lock hangs at waist height, cabled to the hub; further right a second lock hangs on its own, no cable to it. A blank card lies on top of the hub. Press Tab: your datapad holds a card in your name ending ADMINISTRATION, and a Data Stick. Press Tab to lower it.",
		"Look at the near lock and press E: it locks (its light turns blue); press E again after two seconds: green. Do the same at the far lock: it works too. It can ask nothing, and its fallback, SIGNATURE, takes any card that checks out.",
		"Tap E on the terminal, press 1 (PRESENT A CARD) and your card's figure, and choose a PIN (four figures and Enter, twice). Press the figure beside KEYS: it lists K- and five letters, CIVIL AUTHORITY, SEALED. Press O: the message line says [O] AGAIN: ITS CARDS DIE WHEREVER THIS IS HEARD. Press O again: CIVIL AUTHORITY ROTATED: NOW K- and a new key's letters, ISSUE CARDS AGAIN.",
		"Press the Down arrow: the message line says CARD NO GOOD HERE: NOT AN AUTHORITY THIS NODE TRUSTS. and the screen asks for a card again. Press 1 and your card's figure: REFUSED: NOT AN AUTHORITY THIS NODE TRUSTS. Press Escape.",
		"Press E on the near lock: its light flashes red; your card is dead there. Walk to the far lock and press E: it still locks and unlocks for your old card, as a thief's would. It never heard.",
		"The card on top of the hub is now the registry's new one, in your name: tap E on it to pick it up. Hold E on the terminal and choose Insert data stick. Tap E, press 1 and the figure of the second card (the one you picked up), and choose a PIN for it. An administrator's menu runs past nine, off the screen: press the Down arrow until DATA STICK is chosen and press Enter. Press the Down arrow until TRUST UPDATES is chosen, and press C: 1 ROWS COPIED TO THE STICK. Press Escape, hold E on the terminal and choose Take out data stick.",
		"Walk to the far lock, hold E on it and choose Insert data stick: it hears the update. Press E: it works, now for your new card. Press Tab and drop the new card (the second of the two), then press E on the far lock: its light flashes red; your old card is dead there too. Pick the card back up, then /Tour next to finish."
	}
}
