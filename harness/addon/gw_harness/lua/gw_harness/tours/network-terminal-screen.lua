-- A Combine terminal draws its screen on its own glass, in the world, and stepping up to it eases the
-- view onto the glass.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/network.lua")

		return scene.Start(client, ix.network.CITIZEN, function(ctx)
			scene.Terminal(ctx)
		end)
	end,
	steps = {
		"A Combine terminal stands a step ahead of you. From where you stand, look at its glass: pale blue monospaced text across the whole screen, a soft glow, scanlines, a faint flicker and a band rolling down it, and light falling on the floor before it.",
		"Tap E on it (a short press; holding E opens the interaction options): the view eases onto the glass and holds still, and the screen fills most of it with a margin round the text. Press Escape: you step away and the view eases back.",
		"Step up and away a few more times. Once, leave with a quick double tap of Escape: you step away and the pause menu stays shut. Escape pressed after the view is back opens the pause menu as usual. Then /Tour next to finish."
	}
}
