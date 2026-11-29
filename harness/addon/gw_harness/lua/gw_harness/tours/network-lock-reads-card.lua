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
		"A door stands ahead and to your left with a Combine lock fitted by its handle; the lock's light is green for open, blue for locked, red for refused. You're a citizen carrying only your own card: press E on the lock. It flashes red with a refusal sound and stays open. Now press E on the door itself, away from the lock: it opens, as any door does while its lock is open.",
		"A unit's card (MPF-RCT.66261's) lies on the floor ahead of you: pick it up (tap E on it (don't hold E) and keep looking at it for half a second). Still in citizen clothes, walk up to the lock and press E on it: it locks, blue, with a lock sound, and its door swings shut and locks. Press E on the door away from the lock: it stays shut and the lock stays blue. Wait two seconds (a reader rests between reads) and press E on the lock again: it opens, green, with an unlock sound, and E on the door opens it. /Tour next to finish."
	}
}
