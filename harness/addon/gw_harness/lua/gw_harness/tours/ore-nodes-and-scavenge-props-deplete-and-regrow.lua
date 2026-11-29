return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		scene:Weapon("weapon_pistol", "Pistol")
		scene:Watch("iron_ore", "wooden_scrap")
		scene:Config("oreNodeRespawnTime", 5)
		scene:Config("oreRichnessFloor", 0.8)
		scene:Config("oreRichnessRegen", 60)
		scene:Config("scavengeRespawnTime", 5)
		scene:Config("scavengeRichnessFloor", 0.8)
		scene:Config("scavengeRichnessRegen", 60)
		local node = scene:Spawn("ix_orenode_iron", 72, -55)
		scene:Spawn("ix_bench", 72, 55)
		node.richness = 0.85
		scene:Aim(node)
		return function() scene:Cleanup() end
	end,
	steps = {
		"Raise the pistol and break a stage of the iron node, which starts partly depleted. Pick up the iron. Compare it with the breakable wooden bench nearby and pick up its wood.",
		"After each disappears, it stays gone past the five-second minimum. Watch for the ore and wood to return as their richness rebuilds. The tour shortens the normal timers.",
	}
}
