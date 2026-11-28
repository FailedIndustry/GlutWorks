return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		scene:Config("traderFundsSeed", 100)
		scene:Watch("token", "crowbar")
		client:GetCharacter():SetMoney(50)
		scene:Give("metal_scrap", 1)
		local cache = scene:Spawn("ix_trade_cache", 70)
		scene:Aim(cache)
		return function() scene:Cleanup() end
	end,
	steps = {
		"Tap Use on the trade cache. Sell one kilogram of Metal Scrap. Your balance goes from 50 to 52 and the cache's reserve falls from 100 to 98.",
		"Buy a Crowbar. The cache gains 40 tokens and you keep 12. Staff can hold Use and open the cache stock to see its physical token stack.",
	}
}
