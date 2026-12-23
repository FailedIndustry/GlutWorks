-- Tied, you work loose while nobody's near enough to watch you, and someone near only pauses it. Someone who quits
-- while tied leaves their body behind. (Five minutes on a server; half a minute here.)
return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		scene:Config("tieWorkLooseTime", 30)

		local front = client:GetPos() + client:GetForward() * 90
		local away = client:GetPos() - client:GetForward() * 700
		local pockets = client:GetCharacter():GetInventory()

		pockets:Add("pistol")
		local gun = pockets:HasItem("pistol")
		gun:Equip(client)
		client:SelectWeapon(gun.class)

		local guard = player.CreateNextBot("Tour Guard")

		scene:When(function() return IsValid(guard) and guard:Alive() and guard:GetCharacter() end, function()
			guard:Freeze(true)
			guard:SetPos(front)
			guard:SetEyeAngles((client:GetPos() - front):Angle())
			client:SetRestricted(true)

			timer.Create("gwTourGuard", 20, 1, function()
				if (IsValid(guard)) then guard:SetPos(away) end
			end)
		end)

		-- once free: the guard is back, tied, and quits
		scene:When(function()
			return !timer.Exists("gwTourGuard") and IsValid(guard) and guard:GetPos():Distance(away) < 100
				and !client:IsRestricted()
		end, function()
			timer.Create("gwTourGuard", 15, 1, function()
				if (!IsValid(guard)) then return end

				guard:SetPos(front)
				guard:SetRestricted(true)
				timer.Create("gwTourGuard", 5, 1, function()
					if (IsValid(guard)) then guard:Kick("They quit.") end
				end)
			end)
		end)

		return function()
			timer.Remove("gwTourGuard")
			if (IsValid(guard)) then guard:Kick("The tour is over.") end
			client:SetRestricted(false)
			gun:Remove()
			scene:Cleanup()
		end
	end,
	steps = {
		"You're tied, your pistol is put away, and a guard stands in front of you for 20 seconds. Nothing happens " ..
			"while they do. Then they leave.",
		"Alone, after about 15 seconds a private line says the tie is starting to give, and about 15 seconds later " ..
			"another says it comes off: your pistol is back. Select it and hold R to raise it.",
		"About 15 seconds after that the guard stands in front of you again, tied this time, and 5 seconds later " ..
			"quits: their body stays there, asleep."
	}
}
