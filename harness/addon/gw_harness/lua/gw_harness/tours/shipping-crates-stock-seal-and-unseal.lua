return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		scene:Role(FACTION_CITIZEN)
		scene:Give("water", 1)
		local crate = scene:Spawn("gr_shipping_crate", 68)
		scene:Aim(crate)
		return function() scene:Cleanup() end
	end,
	steps = {
		"Tap Use on the shipping crate, select the water in Carry and press T to stock it. Close the datapad.",
		"Hold Use and choose Seal Crate. Tapping Use no longer opens storage. Hold Use, choose Unseal Crate, then open it and retrieve the water.",
	}
}
