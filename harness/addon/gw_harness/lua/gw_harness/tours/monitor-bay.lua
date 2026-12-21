-- Overwatch's monitor bay (plugin monitorbay): four Combine cameras watching the space in front of it, a
-- ration dispenser for its tubes to report on.
local CAMERA = "models/props_combine/combinecamera001.mdl"

return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)

		-- a Combine wall camera on its arm, its plate at `plate`, looking along `yaw`
		local function Camera(plate, yaw)
			local camera = ents.Create("prop_dynamic")

			camera:SetModel(CAMERA)
			camera:SetAngles(Angle(0, yaw, 0))
			-- its plate is the back of its bounds
			camera:SetPos(plate - camera:GetForward() * camera:OBBMins().x)
			camera:Spawn()
			scene:Restore(function()
				if (IsValid(camera)) then
					camera:Remove()
				end
			end)

			return camera
		end

		-- stood on the floor, whatever its model's origin
		local function Floor(entity)
			local below = util.TraceLine({start = entity:GetPos() + Vector(0, 0, 40), endpos = entity:GetPos() - Vector(0, 0, 200),
				filter = entity, mask = MASK_SOLID_BRUSHONLY})

			entity:SetPos(below.HitPos + Vector(0, 0, -entity:OBBMins().z))

			local physics = entity:GetPhysicsObject()

			if (IsValid(physics)) then
				physics:EnableMotion(false)
			end
		end

		local bay = scene:Spawn("ix_monitor_bay", 330, 0, 0)

		Floor(bay)

		-- two cameras at the corners of the bay's roof looking out over the space in front, and two on sign poles
		-- either side of it
		local yaw = bay:GetAngles().y

		Camera(bay:LocalToWorld(Vector(40, -60, 52)), yaw - 15)
		Camera(bay:LocalToWorld(Vector(40, 60, 52)), yaw + 15)

		for _, side in ipairs({-1, 1}) do
			local pole = ents.Create("prop_physics")

			pole:SetModel("models/props_c17/signpole001.mdl")
			pole:SetPos(bay:GetPos() + bay:GetForward() * 190 + bay:GetRight() * 200 * side)
			pole:Spawn()
			Floor(pole)
			scene:Restore(function()
				if (IsValid(pole)) then
					pole:Remove()
				end
			end)

			local top = pole:LocalToWorld(Vector(0, 0, pole:OBBMaxs().z - 8))
			local toward = (client:GetPos() - top)

			toward.z = 0
			toward:Normalize()
			Camera(top + toward * 3, toward:Angle().y)
		end

		-- a stocked ration dispenser for the bay to watch, and a citizen's card that it will take now
		local inventory = client:GetCharacter():GetInventory()

		scene:Role(FACTION_CITIZEN)

		if (!inventory:HasItem("cid")) then
			scene:Give("cid", 1)
		end

		local cid = inventory:HasItem("cid")
		local nextRation = cid:GetData("nextRationTime")

		cid:SetData("nextRationTime", 0)
		scene:Restore(function()
			cid:SetData("nextRationTime", nextRation)
		end)
		scene:Watch("ration", "token", "water", "supplements")

		local dispenser = scene:Spawn("ix_rationdispenser", 120, -110, 47)

		ix.plugin.list.cityeconomy:SetRationConfig(dispenser, {
			contents = {{uniqueID = "water", amount = 1}, {uniqueID = "supplements", amount = 1}},
			tokensPerRation = 10,
			interval = 30
		})
		scene:Stock(dispenser, {water = 2, supplements = 2, token = 20})
		scene:Aim(bay)

		return function()
			scene:Cleanup()
		end
	end,
	steps = {
		"Ahead stands Overwatch's monitor bay, its tubes in Overwatch's white phosphor. The big tube shows four Combine cameras live (two on its roof, two on poles), each picture refreshed ten times a second: walk in front of one and find yourself on it. Each small tube on the bay's arms shows one count, large, with what it counts above it: the time, units on duty, citizens, feeds, the log, fields, the area, locks shut, rations handed out, cameras; three stand by. Read them from in front and from 45 degrees to each side. Under the roof, a strip of white dots crawls the post's log and each machine's state.",
		"Tap Use on the ration dispenser to your left, then come back: the RATION tube counts one more, the LOG tube one more, and the strip under the roof starts again with the new line. /Tour next to finish."
	}
}
