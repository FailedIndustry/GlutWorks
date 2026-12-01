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
		local economy = gr.plugin.list.cityeconomy
		economy:SetRationConfig(station, {
			contents = {{uniqueID = "water", amount = 1}, {uniqueID = "supplements", amount = 1}},
			tokensPerRation = 10,
			interval = 30
		})

		scene:When(function() return IsValid(station) and station:GetDisplay() == 6 end, function()
			local restockAt = CurTime() + 5
			scene:When(function() return CurTime() >= restockAt end, function()
				scene:Stock(station, {water = 1, supplements = 1, token = 10})
				client:Notify("The dispenser has been restocked. Try the same card again.")
			end)
		end)
		return function() scene:Cleanup() end
	end,
	steps = {
		"Tap Use on the empty ration dispenser. Its screen says OFFLINE and no packet comes out.",
		"After the restock message, use it again with the same Citizen ID. The card is still eligible and the station dispenses a packet.",
	}
}
