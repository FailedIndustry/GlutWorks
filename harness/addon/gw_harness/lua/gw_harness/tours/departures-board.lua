-- The departures booth's board (plugin arriving, drawn through displays): transit's amber lamps over the booth.
-- The station's own booth when the map has one, else one stood in front of the player.
return {
	setup = function(client)
		local position, angles = client:GetPos(), client:EyeAngles()
		local booth, made = ents.FindByClass("ix_departures")[1], false

		if (!IsValid(booth)) then
			booth, made = ents.Create("ix_departures"), true
			booth:SetPos(position + Angle(0, angles.y, 0):Forward() * 250)
			booth:SetAngles(Angle(0, angles.y + 180, 0))
			booth:Spawn()

			local physics = booth:GetPhysicsObject()

			if (IsValid(physics)) then
				physics:EnableMotion(false)
			end
		end

		-- stood 150 units in front of the board, on the floor, looking at it
		local board = booth:LocalToWorld(Vector(67.3, 0, 82))
		local spot = board + booth:GetForward() * 150
		local floor = util.TraceLine({start = Vector(spot.x, spot.y, board.z), endpos = Vector(spot.x, spot.y, board.z - 400),
			mask = MASK_PLAYERSOLID_BRUSHONLY})

		client:SetPos(floor.HitPos)
		client:SetEyeAngles((board - (floor.HitPos + client:GetViewOffset())):Angle())

		return function()
			if (made and IsValid(booth)) then
				booth:Remove()
			end

			if (IsValid(client)) then
				client:SetPos(position)
				client:SetEyeAngles(angles)
			end
		end
	end,
	steps = {
		"Ahead is the departures booth. On the top of its front, a board of amber lamps (each letter a 5 by 7 grid of dots) reads DEPARTURES and the time, then OUTBOUND ANY HOUR PAPERS FIRST and INBOUND ON ARRIVAL PLATFORM, while its dim bottom row crawls SHOW YOUR PAPERS AT THE BOOTH. THE TRAIN OUT LEAVES WHEN YOU BOARD IT. Walk up close and step to each side: the dots stay sharp and the board stays on the booth's glass. /Tour next to finish."
	}
}
