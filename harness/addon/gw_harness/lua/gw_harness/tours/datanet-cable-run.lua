-- A cable laid by hand from a terminal to a junction box with a concrete barrier between them: it pays out from
-- the spool to the player's hand as they walk, bends round the barrier's ends, is clipped to the floor with a
-- tap of E (and unclipped with another), and is laid along that route, its meters the way it went; the two lamps
-- go from slow red to amber and the terminal's screen counts them as one segment.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")

		return scene.Start(client, function(ctx)
			scene.Place(ctx, "ix_dnet_terminal", 100, -90, 0, 180)
			scene.Place(ctx, "ix_dnet_junction", 100, 90, 0, 180)
			scene.Prop(ctx, "models/props_c17/concrete_barrier001a.mdl", 100, 0, 180)
			scene.Spools(ctx, 20)
		end)
	end,
	steps = {
		"Ahead of you a terminal (left) and a grey junction box (right) stand about three and a half meters apart, with a long concrete barrier between them, solid down to the ground. A small lamp on each device blinks slowly red: no link. You carry two spools of cable, 10 meters each.",
		"Walk up to the terminal, hold E on it and choose Run cable from here. A chat line says the cable pays out from the spool as you walk. A dark cable now runs from the back of the terminal to your hand. Take a few steps about and watch it follow you, sagging down to the floor between the terminal and your hand.",
		"Walk round behind the barrier (go past its left end, along its back, and out past its right end) and come out on the junction box's side. Look at the cable: it does not cut through the barrier; it bends round the barrier's ends.",
		"A step or two short of the junction box, look down at the floor just ahead of your feet and tap E (a short press): a soft metal click, and the cable is pinned to the floor there. Step past it and look back: the cable runs through that spot. Tap E on the same spot again to unclip it (the pinned point lets go), then tap it once more to clip it back.",
		"Hold E on the junction box. One option reads Connect cable with a length in meters: more than the four or so meters of a straight run, because it counts the way round the barrier and through your clip. Choose it. The cable stays where you laid it, round the barrier and through your clip, and both lamps now hold a steady amber.",
		"Walk back to the terminal and tap E on it: the view eases onto its screen, and the second row says SEGMENT 2 NODES at the right. Press Escape to step away, then /Tour next to finish."
	}
}
