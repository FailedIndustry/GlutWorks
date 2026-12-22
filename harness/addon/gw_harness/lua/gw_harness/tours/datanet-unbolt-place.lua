-- Anyone can unbolt a device: several seconds of work, and it is an item in your hands carrying its node ID
-- (the plate in its description), its cables left behind. Placed again, it is the same node.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")

		return scene.Start(client, function(ctx)
			local terminal = scene.Place(ctx, "ix_dnet_terminal", 80, -60, 0, 180)
			local junction = scene.Place(ctx, "ix_dnet_junction", 80, 60, 0, 180)

			scene.Cable(ctx, terminal, junction)
		end)
	end,
	steps = {
		"Ahead of you a terminal (left) is cabled to a junction box (right); both lamps hold a steady amber. Walk up to the terminal, hold E on it and choose Examine: it says A plate on it reads T- and four letters. Remember that node ID.",
		"Hold E on the terminal and choose Unbolt, then keep looking at it: the wrench clanks for about ten seconds and the terminal comes away into your hands. Its cable comes off with it, and the junction box's lamp blinks slow red again.",
		"Press Tab and find the Terminal in your datapad's Carry list: its description ends A plate on it reads with the same node ID. Press Tab to lower it, walk a few steps to some open floor and look down at the floor about a step in front of you.",
		"Press Tab, select the Terminal and choose Place: it stands where you looked, its screen towards you. Lower the datapad, hold E on the terminal and choose Examine: the same plate, and its lamp blinks red, since its cable came off. /Tour next to finish."
	}
}
