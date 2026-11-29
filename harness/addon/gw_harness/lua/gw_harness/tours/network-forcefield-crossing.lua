-- Crossing a forcefield is smooth for whoever it lets through and a clean stop for whoever it doesn't:
-- the client predicts the wall the server enforces.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/network.lua")

		return scene.Start(client, ix.network.CITIZEN, function(ctx)
			scene.FaceOpen(ctx, 600)
			scene.Field(ctx, 3)
			scene.FloorCard(ctx, scene.Card(scene.Unit()), 40, -70)
		end)
	end,
	steps = {
		"A forcefield stands about 3 m ahead, letting only unit cards through. With only your citizen card, walk straight into it and keep pushing: you stop at the shield itself, where it's drawn, not before it or a step through it, and you hold still against it, with no jitter.",
		"Pick up the unit's card (MPF-RCT.66261's) lying on the floor to the left of where you started (tap E on it (don't hold E) and keep looking at it for half a second), and walk across the field: it carries you straight over, with no stutter, snapping back or sideways push. Cross back and forth a few times, then /Tour next to finish."
	}
}
