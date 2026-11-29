-- A forcefield lets through the cards its mode names, and a unit's card at its post steps the mode.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/network.lua")

		return scene.Start(client, ix.network.CITIZEN, function(ctx)
			scene.FaceOpen(ctx, 600)
			scene.Field(ctx, 2)
			scene.FloorCard(ctx, scene.Card(scene.Unit()), 40, -70)
		end)
	end,
	steps = {
		"A forcefield stands about 3 m ahead across the way, set to let through any live card; its post is the near end, on the right. You carry only your citizen card: walk through the field, and it lets you. Press E on the post: nothing changes.",
		"Walk back and pick up the unit's card (MPF-RCT.66261's) lying on the floor to the left of where you started: tap E on it (don't hold E) and keep looking at it for half a second. Press E on the post: the mode steps to Only allow unit cards, and chat says so. Walk through: it lets you, on the unit's card.",
		"Keep pressing E on the post, two seconds or more apart: Off (the shield vanishes, and anyone passes), Only allow a live card, Only allow unit cards. Do it from a step away (about 1.2 m) and up close, in every mode, the ones that let you through included: each press lands on the post, and you can't walk into the post itself. /Tour next to finish."
	}
}
