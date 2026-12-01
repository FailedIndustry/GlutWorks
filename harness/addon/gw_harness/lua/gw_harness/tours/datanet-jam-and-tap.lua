-- A jammer switched on drowns the radio relays near it, their lamps going from amber to a red blink; and a tap clipped
-- onto a junction box hears a notice posted on its segment, then plugged into a terminal no cable reaches it reads
-- like a stick.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")

		return scene.Start(client, function(ctx)
			scene.Place(ctx, "ix_dnet_relay", 260, -140, 0, 180)
			scene.Place(ctx, "ix_dnet_relay", 260, 140, 0, 180)
			scene.Place(ctx, "ix_dnet_jammer", 110, -150, 0, 180)

			local hub = scene.Place(ctx, "ix_dnet_hub", 190, 70, 0, 180)
			local junction = scene.Place(ctx, "ix_dnet_junction", 120, 30, 0, 180)
			local board = scene.Place(ctx, "ix_dnet_terminal", 90, 130, 0, 180)

			scene.Place(ctx, "ix_dnet_terminal", 90, -40, 0, 180)
			scene.Cable(ctx, hub, junction)
			scene.Cable(ctx, junction, board)
			scene.Give(ctx, "dnet_tap")
		end, 300)
	end,
	steps = {
		"Far ahead two radio relays stand apart, both lamps a steady amber: they hear each other. Nearer, on your left, a jammer (a relay's box, its paint scorched) sits with its lamp dark. On your right a junction box stands cabled to a hub behind it and to a terminal further right, all three lamps blue; in the middle a second terminal stands on its own, blinking slow red. Press Tab: your datapad holds a Line Tap. Press Tab to lower it.",
		"Tap E (a short press) on the jammer: it clicks and its lamp starts blinking red. Look at the far relays: within a couple of seconds both their lamps go from amber to a slow red blink, drowned out. Tap E on the jammer again: its lamp goes dark and the relays turn amber again.",
		"Hold E on the junction box and choose Clip a tap onto its cable port, then keep looking at it for eight seconds. Hold E on it again and choose Examine: the line says Something small is clipped onto its cable port. Nothing else shows it.",
		"Tap E on the right terminal, press 1 (NOTICES), then P, type Meet at nine and press Enter: it says POSTED. Press Escape.",
		"Hold E on the junction box and choose Unclip the tap (eight seconds): the tap is back in your datapad. Hold E on the middle terminal, the one on its own, and choose Plug the tap into its port.",
		"Tap E on the middle terminal: its main menu now lists DATA STICK. Press its figure: NOTICES is listed, with 1 on the stick. Press R: NOTICES ON THE STICK lists your name and Meet at nine, heard by the tap at the junction box. Press Escape to step away, then /Tour next to finish."
	}
}
