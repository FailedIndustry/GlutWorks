return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		scene:Role(FACTION_MPF)
		scene:Watch("bandage")
		local pad = scene:Spawn("ix_depot_pad", 66)
		local safe = scene:Spawn("ix_city_safe", 68, -76)
		scene:Stock(safe, {token = 135})
		scene:Aim(pad)
		scene:Config("depotInterval", 15)
		scene:Config("depotImportMarkup", 1.5)
		scene:When(function() return IsValid(pad) and #pad.ixImportQueue > 0 end, function()
			pad.ixNextDeparture = os.time() + 5
		end)
		local existingCrates = {}
		for _, crate in ipairs(ents.FindByClass("ix_shipping_crate")) do existingCrates[crate] = true end
		local padPosition = pad:GetPos()
		scene:Restore(function()
			for _, crate in ipairs(ents.FindByClass("ix_shipping_crate")) do
				if not existingCrates[crate] and crate:GetPos():DistToSqr(padPosition) < 120 ^ 2 then
					crate:Remove()
				end
			end
		end)
		return function() scene:Cleanup() end
	end,
	steps = {
		"Tap Use on the pallet and order Bandage. The safe has exactly 135 tokens for one order, so a second order is refused.",
		"Wait for the sealed Inbound crate and check that it stays on the pallet through another departure. Hold Use to unseal it, then open it to take the five bandages.",
	}
}
