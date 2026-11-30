return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		scene:Role(FACTION_CITIZEN)
		local inventory = client:GetCharacter():GetInventory()
		if not inventory:HasItem("cid") then scene:Give("cid", 1) end
		local cid = inventory:HasItem("cid")
		local nextRation = cid:GetData("nextRationTime")
		cid:SetData("nextRationTime", 0)
		scene:Restore(function() cid:SetData("nextRationTime", nextRation) end)
		scene:Watch("ration", "token", "water", "supplements")
		local station = scene:Spawn("gr_rationdispenser", 76, 0, 47)
		scene:Aim(station)
		local economy = ix.plugin.list.cityeconomy
		economy:SetRationConfig(station, {
			contents = {{uniqueID = "water", amount = 1}, {uniqueID = "supplements", amount = 1}},
			tokensPerRation = 10,
			interval = 30
		})

		scene:Stock(station, {water = 1, supplements = 1, token = 10})
		return function() scene:Cleanup() end
	end,
	steps = {
		"Check your token count in Carry. Close the datapad, tap Use on the stocked station and wait about 14 seconds for its packet.",
		"Pick up and open the packet from Carry. It contains one water, one supplements and ten tokens. After the station finishes its animation, a new draw finds it offline.",
	}
}
