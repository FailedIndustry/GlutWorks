-- Every door worked and every login goes in the network's access log: a commander reads it at a terminal, and
-- typing a door's node narrows it to that door's lines.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")

		return scene.Start(client, function(ctx)
			scene.Regime(ctx)
			scene.Authority(ctx)

			local hub = scene.Claim(ctx, scene.Place(ctx, "ix_dnet_hub", 160, 0, 0, 180))
			local terminal = scene.Claim(ctx, scene.Place(ctx, "ix_dnet_terminal", 80, -90, 0, 180))
			local lock = scene.Claim(ctx, scene.Place(ctx, "ix_combinelock", 60, 70, 30, 180))
			local physics = lock:GetPhysicsObject()

			-- a lock hangs on its door; this one, with no door, is held where it hangs
			if (IsValid(physics)) then
				physics:EnableMotion(false)
			end

			scene.Cable(ctx, hub, terminal)
			scene.Cable(ctx, hub, lock)
			scene.SignedCard(ctx, 3)
		end, 260)
	end,
	steps = {
		"Ahead on your left a terminal stands cabled to a hub behind it; on your right a Combine lock hangs at waist height with no door, a cable running from it to the hub, its light green. Press Tab: your datapad holds a card in your name ending COMMAND. Press Tab to lower it.",
		"Look at the Combine lock and press E: it chirps and its light turns blue (locked). Wait two seconds and press E again: green again (unlocked). Hold E on the hub and read its Pull cable to options: one names the lock's node, L- and four letters.",
		"Tap E on the terminal, press 1 (PRESENT A CARD), the figure beside your card, and choose a PIN (four figures and Enter, twice). Press the figure beside ACCESS LOG: newest first, it lists DOOR UNLOCKED and DOOR LOCKED from the lock's node and a LOGIN from the terminal's T- node, each with your name.",
		"Type the lock's node ID, L- and its four letters: only the lock's two lines remain and the LOGIN is gone. Press Enter: LOG LINE shows WHEN, WHERE (the lock's node), BY (your name), CARD (your card's serial) and ACTION DOOR UNLOCKED. Press Escape to step away, then /Tour next to finish."
	}
}
