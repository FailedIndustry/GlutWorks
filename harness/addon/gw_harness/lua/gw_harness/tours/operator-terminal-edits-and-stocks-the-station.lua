return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		scene:Role(FACTION_ADMIN)
		scene:Give("water", 2)
		local station = scene:Spawn("ix_rationdispenser", 76, 0, 47)
		scene:Aim(station)
		return function() scene:Cleanup() end
	end,
	steps = {
		"Tap Use to open the ration operator terminal (drawn like the datapad). Toggle Enabled, edit the ration contents, set the token allowance, tap the interval number and type 30, then Save.",
		"Open Stock, select the water in Carry and press T to move it into the station. Reopen the terminal and verify its saved settings and stock count.",
	}
}
