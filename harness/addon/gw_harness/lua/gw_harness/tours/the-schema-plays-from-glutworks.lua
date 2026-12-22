-- A smoke tour over what moved with the schema's folder (2026-11-30): the datapad's wound textures, now under
-- materials/glutworks/datapad, and the crafting plugin under its own ID.
return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		local character = client:GetCharacter()
		local craft = gr.plugin.list.crafting.craft
		local wounds = table.Copy(character:GetData("wounds", {}))
		local stamina = character:GetData("craftStamina")
		local spentAt = character:GetData("craftStaminaAt")
		scene:Restore(function()
			character:SetData("wounds", wounds)
			character:SetData("craftStamina", stamina)
			character:SetData("craftStaminaAt", spentAt)
			if IsValid(client) then gr.body.SyncWounds(client) end
		end)

		gr.body.SetWound(client, "arms", "cut", 85)
		scene:Give("metal_scrap", 6)
		scene:Watch("box_of_gears")
		craft.SetStamina(client, gr.config.Get("craftStaminaMax", 100))
		local bench = scene:Spawn("gr_station_workbench", 70)
		scene:Aim(bench)
		return function() scene:Cleanup() end
	end,
	steps = {
		"Tap Tab to raise the datapad and press B for Body. Select the arms: the open cut shows, drawn as a wound with its blood, not a purple and black checkerboard. Press Tab to lower the datapad. /Tour next.",
		"A workbench stands ahead. Press E on it, find Box of Gears under Components and craft it once: two Boxes of Gears are in your pockets and two metal scrap are fewer. /Tour next to finish."
	}
}
