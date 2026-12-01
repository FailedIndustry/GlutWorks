return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		scene:Role(FACTION_CITIZEN)
		scene:Give("token", 40)
		local safe = scene:Spawn("gr_city_safe", 65)
		scene:Aim(safe)
		local openedAt = client.grNextOpen
		scene:When(function()
			return client.grNextOpen ~= openedAt
		end, function()
			scene:Role(FACTION_MPF)
			client:Notify("You are now Civil Protection. Try the safe again after a second.")
		end)
		return function() scene:Cleanup() end
	end,
	steps = {
		"Tap Use on the wooden city safe as a citizen. Listen for the locked sound. When the tour changes your role to Civil Protection, tap Use again to open storage.",
		"Select your token stack and press T to store it. Select it on the safe's side and press T to take it back.",
	}
}
