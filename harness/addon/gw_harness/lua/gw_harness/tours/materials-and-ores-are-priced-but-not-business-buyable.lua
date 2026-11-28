return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		scene:Watch("token", "gold_ore", "metal_scrap")
		client:GetCharacter():SetMoney(40)
		local vendor = scene:Spawn("ix_vendor", 72)
		vendor.items.gold_ore = {[VENDOR_MODE] = VENDOR_SELLONLY}
		vendor.items.metal_scrap = {[VENDOR_MODE] = VENDOR_SELLONLY}
		scene:Aim(vendor)
		return function() scene:Cleanup() end
	end,
	steps = {
		"Open the Tab menu from the datapad and look for Gold Ore and Metal Scrap in Business. Neither is offered there.",
		"Close the menu, tap Use on the vendor and buy one unit of Gold Ore at the displayed price. Check the ore and the lower token balance in Carry.",
	}
}
