-- A revoked card dies where the revocation is heard and nowhere else: the lock on the hub refuses it, a lock cut off
-- on its own data module still opens for it, until a data stick carries the news there.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")
		local datanet = ix.datanet

		return scene.Start(client, function(ctx)
			scene.Authority(ctx)

			local hub = scene.Hub(ctx, 190, -40)
			local near = scene.Door(ctx, 120, -140, true)
			local far = scene.Door(ctx, 120, 40, true)

			scene.Module(ctx, near)
			scene.Module(ctx, far)
			scene.Cable(ctx, near, hub)
			scene.Cable(ctx, far, hub)

			local card = scene.Card(ctx, 2)

			-- the right-hand lock's module meets the hub once, then its cable is pulled
			datanet.RecomputeTopology()
			datanet.Disconnect(datanet.NodeID(hub), datanet.NodeID(far))
			datanet.RecomputeTopology()

			-- and the card is reported lost, at the hub
			if (card) then
				datanet.Revoke(near, datanet.CardOf(card).cert.serial, "card", client:GetCharacter():GetName(),
					"REPORTED LOST", "TOUR")
			end

			scene.Give(ctx, "dnet_stick")
		end, 260)
	end,
	steps = {
		"Two doors stand ahead, each with a Combine lock, both locked (blue). The left-hand lock is cabled to a grey hub further back. The right-hand lock's cable has been pulled: until a moment ago it stood on the hub's line, and a data module behind its panel keeps its own copy of what it heard. You carry a UNIT keycard in your name, which has just been reported lost and revoked at the hub, and a blank data stick.",
		"Tap E on the left-hand lock: it flashes red with a refusal tone and stays blue. It asked the hub, which knows the card is revoked (and every Combine visor is told a dead card was shown).",
		"Tap E on the right-hand lock: green, with an unlock sound. Its module never heard of the revocation, so the card still opens it. Wait two seconds and tap E again to lock it (blue).",
		"Hold E on the left-hand lock and choose Insert data stick: it chirps as the stick takes that lock's copy of the records, the revocation with them. Hold E on it again and choose Take out data stick.",
		"Hold E on the right-hand lock and choose Insert data stick: it chirps as its module takes what the stick carries. Wait two seconds and tap E on the lock: red now, and it stays blue. /Tour next to finish."
	}
}
