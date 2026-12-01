return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		scene:Role(FACTION_MPF)
		scene:Config("cityPayFromSafe", true)
		scene:Watch("token")
		local character = client:GetCharacter()
		character:SetMoney(0)
		local safe = scene:Spawn("gr_city_safe", 65)
		scene:Aim(safe)
		scene:Stock(safe, {token = 15})
		local salary = "grSalary" .. client:SteamID64()
		scene:When(function()
			return IsValid(safe) and safe:GetInventory() and gr.stack.Count(safe:GetInventory(), "token") == 15
		end, function()
			gmod.GetGamemode():PlayerLoadedCharacter(client, character)
			timer.Adjust(salary, 10, 0)
		end)
		scene:Restore(function() timer.Remove(salary) end)
		return function() scene:Cleanup() end
	end,
	steps = {
		"Open the city safe and check its 15-token reserve. Stay by it for two salary payments, about ten seconds apart.",
		"Check that Carry gained 10 tokens, then the last 5. The safe should be empty and the carried balance should stay at 15 through the next payday.",
	}
}
