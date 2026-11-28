return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		scene:Role(FACTION_MPF)
		scene:Config("depotLevy", 0.3)
		local crate = scene:Spawn("ix_shipping_crate", 68)
		local pad = scene:Spawn("ix_depot_pad", 112, 65)
		scene:Spawn("ix_city_safe", 68, -76)
		scene:Stock(crate, {bandage = 2})
		scene:Aim(crate)
		scene:When(function() return IsValid(crate) and crate:GetSealed() end, function()
			pad.ixNextDeparture = os.time() + 5
		end)
		return function() scene:Cleanup() end
	end,
	steps = {
		"Tap Use to inspect the two bandages in the crate. Close storage, then hold Use and choose Seal Crate.",
		"Watch the crate leave five seconds after sealing. Open the city safe beside the loading area and check for 25 tokens from the two 18-token bandages after the 30 percent levy.",
	}
}
