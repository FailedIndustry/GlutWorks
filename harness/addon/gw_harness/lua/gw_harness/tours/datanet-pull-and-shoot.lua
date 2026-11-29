-- A cable pulled out at one end gives most of its meters back to your spools; one shot through is cut, with a
-- spark, and its meters are lost. Each device left with no link goes back to blinking red.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")
		local hadPistol, active = client:HasWeapon("weapon_pistol"), client:GetActiveWeapon()
		local ammo = client:GetAmmoCount("Pistol")

		local cleanup = scene.Start(client, function(ctx)
			local junction = scene.Place(ctx, "ix_dnet_junction", 100, 0, 0, 180)
			local terminal = scene.Place(ctx, "ix_dnet_terminal", 100, -130, 0, 180)
			local relay = scene.Place(ctx, "ix_dnet_relay", 100, 130, 0, 180)

			scene.Cable(ctx, junction, terminal)
			scene.Cable(ctx, junction, relay)
		end)

		client:Give("weapon_pistol", true)
		client:GiveAmmo(36, "Pistol", true)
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
		"Ahead of you a junction box stands between a terminal (left) and a radio relay (right), with a cable running from the junction box to each. All three lamps hold a steady amber. You carry no cable, and a pistol.",
		"Walk up to the junction box, hold E on it and choose Pull cable to T- (the terminal's node ID). The cable to the terminal disappears and the terminal's lamp goes back to blinking slow red. Press Tab: your datapad now lists a spool of cable holding most of that cable's meters, a little under its length (the ends are cut off). Press Tab to lower it.",
		"Step back two or three meters from the other cable, the one to the relay. Hold R until the pistol comes up, aim at the middle of that cable where it sags lowest and fire single shots (it can take a few): a spark crackles at the cable and it disappears. Nothing of it is added to your spools.",
		"With both cables gone, all three lamps blink slow red again. Hold R to lower the pistol, then /Tour next to finish."
	}
}
