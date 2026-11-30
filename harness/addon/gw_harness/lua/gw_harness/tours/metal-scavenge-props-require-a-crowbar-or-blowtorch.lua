return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		scene:Weapon("weapon_pistol", "Pistol")
		scene:Watch("metal_scrap")
		local drum = scene:Spawn("gr_barrel", 65)
		local crowbar = scene:Spawn("prop_dynamic", 60, 65, 6)
		crowbar:SetModel("models/props_junk/wood_crate001a.mdl")
		scene:Watch("blowtorch")
		gr.stack.Spawn("blowtorch", crowbar:GetPos() + Vector(0, 0, 34), 1)
		scene:Aim(drum)
		return function() scene:Cleanup() end
	end,
	steps = {
		"Raise the pistol and fire several times at the metal drum. It stays intact.",
		"Pick up the blowtorch beside the drum, then shoot the same drum. It breaks and leaves metal scrap.",
	}
}
