-- A junction box shot until it breaks sparks and goes dark, and links nothing; a toolkit and two lots of electronic
-- components mend it, and what was cabled through it links again.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")
		local hadPistol, active = client:HasWeapon("weapon_pistol"), client:GetActiveWeapon()
		local ammo = client:GetAmmoCount("Pistol")

		local cleanup = scene.Start(client, function(ctx)
			local junction = scene.Place(ctx, "ix_dnet_junction", 110, 0, 0, 180)
			local terminal = scene.Place(ctx, "ix_dnet_terminal", 200, -110, 0, 180)
			local relay = scene.Place(ctx, "ix_dnet_relay", 200, 110, 0, 180)

			-- the cables run back from the box, out of the line of fire
			scene.Cable(ctx, junction, terminal)
			scene.Cable(ctx, junction, relay)
			scene.Lend(ctx, "dnet_toolkit", 1)
			scene.Lend(ctx, "electronics", 3)
		end, 260)

		client:Give("weapon_pistol", true)
		client:GiveAmmo(60, "Pistol", true)
		client:SelectWeapon("weapon_pistol")

		return function()
			cleanup()

			if (not IsValid(client)) then
				return
			end

			if (not hadPistol) then
				client:StripWeapon("weapon_pistol")
			end

			client:SetAmmo(ammo, "Pistol")

			if (IsValid(active)) then
				client:SelectWeapon(active:GetClass())
			end
		end
	end,
	steps = {
		"Ahead of you a junction box sits on the floor, with cables running back from it to a terminal (behind it, left) and a radio relay (behind it, right); all three lamps hold a steady amber. Press Tab: your datapad holds an Electronics Toolkit and 3 kg of Electronic Components, and you carry a pistol. Press Tab to lower it.",
		"Hold R until the pistol comes up, aim at the junction box itself (not the cables behind it) and fire single shots, about eight: it sparks with a crash of metal and its lamp goes dark. The terminal's and the relay's lamps now blink slow red: nothing links them. Hold R to lower the pistol, hold E on the box and choose Examine: the line says It is smashed and dead.",
		"Hold E on the junction box and choose Repair it, then keep looking at it for fifteen seconds: it beeps and its lamp is amber again, and so are the terminal's and the relay's.",
		"Press Tab: 1 kg of Electronic Components is left (the repair took two) and the toolkit is still there. Press Tab to lower it, then /Tour next to finish."
	}
}
