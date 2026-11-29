return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		scene:Give("ration", 1)
		scene:Watch("token", "water", "supplements")
		client:GetCharacter():SetMoney(40)
		return function() scene:Cleanup() end
	end,
	steps = {
		"In the datapad's Carry view, find the ration packet and choose Open. Check that you gained water and supplements and still have 40 tokens.",
	}
}
