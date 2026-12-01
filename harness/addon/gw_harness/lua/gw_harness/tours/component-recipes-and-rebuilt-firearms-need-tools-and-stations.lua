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

		scene:Give("metal_scrap", 12)
		scene:Give("wooden_scrap", 3)
		scene:Give("box_of_springs", 2)
		scene:Give("box_of_screws", 2)
		scene:Give("junk_weapon_components", 2)
		scene:Watch("box_of_gears", "blowtorch", "nailgun", "makarov", "spectre")
		craft.SetStamina(client, 100)
		local bench = scene:Spawn("gr_station_workbench", 70)
		local machinery = scene:Spawn("gr_station_machinery", 125, -105)
		scene:Spawn("gr_station_advanced_workbench", 125, 105)
		gr.stack.Spawn("blowtorch", machinery:GetPos() + Vector(0, 0, 58), 1)
		scene:Aim(bench)
		return function() scene:Cleanup() end
	end,
	steps = {
		"Tap Use on the workbench. In Components, craft Box of Gears from metal scrap. In Salvaged Weapons, inspect Nailgun before you have the blowtorch.",
		"Pick up the blowtorch at the machinery station and return to craft the Nailgun. Find Makarov at the machinery station and Spectre at the advanced workbench, then check what each uses from Carry.",
	}
}
