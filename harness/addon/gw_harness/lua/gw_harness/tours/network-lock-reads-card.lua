-- A Combine lock reads the cards a player carries, never their uniform.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/network.lua")

		return scene.Start(client, ix.network.CITIZEN, function(ctx)
			scene.Lock(ctx)
			scene.FloorCard(ctx, scene.Card(scene.Unit()), 70, 0)
		end)
	end,
	steps = {
		"A Combine lock is fixed at chest height ahead and to your left; its light is green for open, blue for locked, red for refused. You're a citizen carrying only your own card: press E on the lock. It flashes red with a refusal sound and stays open.",
		"A unit's card (MPF-RCT.66261's) lies on the floor ahead of you: pick it up (press E on it and keep looking at it for half a second). Still in citizen clothes, press E on the lock: it locks, blue, with a lock sound. Wait two seconds (a reader rests between reads) and press E again: it opens, green. /Tour next to finish."
	}
}
