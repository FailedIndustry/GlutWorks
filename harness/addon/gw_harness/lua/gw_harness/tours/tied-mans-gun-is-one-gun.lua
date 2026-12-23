-- A tied man's gun can be taken from him in a search like anything else he carries, and untied he hasn't got it:
-- being tied puts it away, and untied he takes up only what's still his.
return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		scene:Role(FACTION_MPF)
		scene:Give("zip_tie", 1)
		scene:Watch("pistol")

		local front = client:GetPos() + client:GetForward() * 60
		local man = player.CreateNextBot("Tour Suspect")
		scene:Restore(function()
			if (IsValid(man)) then man:Kick("The tour is over.") end
		end)

		scene:When(function() return IsValid(man) and man:Alive() and man:GetCharacter() end, function()
			man:SetPos(front)
			man:SetEyeAngles((client:GetPos() - front):Angle())

			local pockets = man:GetCharacter():GetInventory()
			pockets:Add("pistol")

			local gun = pockets:HasItem("pistol")
			gun:Equip(man)
			man:SelectWeapon(gun.class)
			scene:Aim(man)
		end)

		return function() scene:Cleanup() end
	end,
	steps = {
		"The man in front of you has a pistol in his hands. Aim at him, open your inventory and use the zip tie: " ..
			"he's tied after five seconds, and his hands are empty.",
		"Hold Use on him and choose Search (Thorough). When the search has finished, take the USP Match from him.",
		"Close the datapad, then tap Use on him and keep looking at him for five seconds: he's untied, and his hands " ..
			"stay empty. The pistol is in your inventory; equip it, and you hold it."
	}
}
