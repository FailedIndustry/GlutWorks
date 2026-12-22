return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		local character = client:GetCharacter()
		local craft = gr.plugin.list.crafting.craft
		local stamina = character:GetData("craftStamina")
		local spentAt = character:GetData("craftStaminaAt")
		scene:Restore(function()
			character:SetData("craftStamina", stamina)
			character:SetData("craftStaminaAt", spentAt)
		end)

		scene:Config("craftStaminaRegen", 30)
		scene:Give("metal_scrap", 6)
		scene:Watch("box_of_gears")
		craft.SetStamina(client, 5)
		local bench = scene:Spawn("gr_station_workbench", 70)
		scene:Aim(bench)
		return function() scene:Cleanup() end
	end,
	steps = {
		"Tap Use at the workbench and find Box of Gears under Components. Craft once, then try again within a few seconds.",
		"The second attempt says you are too tired and leaves your ingredients intact. Rest for about ten seconds and try again. The scene has accelerated recovery.",
	}
}
