return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		scene:Role(FACTION_CITIZEN)
		scene:Weapon("tfa_projecthl2_crowbar")
		scene:Watch("water", "water_sparkling", "water_special")
		local machine = scene:Spawn("gr_vendingmachine", 72, 0, 48)
		scene:Aim(machine)
		scene:When(function()
			return IsValid(machine) and machine:IsBroken()
		end, function()
			local restockAt = CurTime() + 8
			scene:When(function() return CurTime() >= restockAt end, function()
				scene:Role(FACTION_MPF)
				scene:Aim(machine, machine:GetPos() + machine:GetForward() * 17.5 - machine:GetRight() * 24.4 + machine:GetUp() * 5.3)
				client:Notify("You are now Civil Protection. Tap Use on the REGULAR button to restock.")
			end)
		end)
		return function() scene:Cleanup() end
	end,
	steps = {
		"Step up to the vending machine, raise the crowbar and strike it until drinks spill. While still a citizen, try its regular button again.",
		"When the tour makes you Civil Protection, tap Use on REGULAR. The machine repairs and that drink is back in stock.",
	}
}
