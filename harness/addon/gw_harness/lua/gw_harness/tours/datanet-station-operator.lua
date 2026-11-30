return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")

		return scene.Start(client, function(ctx)
			scene.Regime(ctx)
			scene.Authority(ctx)
			scene.Role(ctx, FACTION_CITIZEN)

			local hub = scene.Claim(ctx, scene.Place(ctx, "ix_dnet_hub", 180, 0, 0, 180))
			local station = scene.Claim(ctx, scene.Place(ctx, "ix_rationdispenser", 100, -90, 0, 180))
			local pad = scene.Claim(ctx, scene.Place(ctx, "ix_depot_pad", 100, 90, 0, 180))

			scene.Cable(ctx, hub, station)
			scene.Cable(ctx, hub, pad)
			scene.SignedCard(ctx, 1)
			local heading = Angle(0, ctx.yaw, 0)
			scene.SignedCard(ctx, 2, nil, ctx.origin + heading:Forward() * 45 + Vector(0, 0, 8))
		end, 270)
	end,
	steps = {
		"You are a citizen carrying a CITIZEN card. Walk to the depot pad on the right and tap E. It gives a locked sound. Tap E on the ration station on the left. Its operator terminal stays closed.",
		"Pick up the UNIT card on the ground between you and the machines. Tap E on the depot pad again. The depot terminal opens. Close it and tap E on the ration station. Its operator terminal opens in the same civilian clothes. Close it and enter /Tour next to finish."
	}
}
