return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		scene:Role(FACTION_CITIZEN)
		scene:Watch("token", "water")
		client:GetCharacter():SetMoney(40)
		local machine = scene:Spawn("gr_vendingmachine", 88, 0, 48)
		scene:Aim(machine, machine:GetPos() + machine:GetForward() * 17.5 - machine:GetRight() * 24.4 + machine:GetUp() * 5.3)
		return function() scene:Cleanup() end
	end,
	steps = {
		"Tap Tab and find your 40-token stack in Carry. Close the datapad, enter /DropMoney 15, then look down and use the dropped tokens to pick them back up.",
		"Aim at the top REGULAR button on the vending machine and tap Use. Pick up the drink, then check Carry for 25 tokens. Try /DropMoney 26 and check that you still have 25.",
	}
}
