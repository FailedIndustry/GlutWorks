-- A press by a door's handle reaches what it's aimed at: the door, or the Combine lock fitted by the handle. Source
-- hands a press to the usable thing nearest the crosshair, and from past the door's edge on the handle side that
-- was the lock, even aimed at the door.
return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		scene:Role(FACTION_MPF) -- the lock lets a unit work it

		local origin, yaw = client:GetPos(), client:EyeAngles().y
		local heading = Angle(0, yaw, 0)

		-- a door 70 units ahead, facing the player, its handle nearest them: its origin is its hinge, halfway up,
		-- 90 units to the left, and it reaches 47 units toward the right
		local door = ents.Create("prop_door_rotating")
		door:SetModel("models/props_c17/door01_left.mdl")
		door:SetKeyValue("hardware", "1")
		door:SetKeyValue("distance", "90")
		door:SetKeyValue("speed", "100")
		door:SetKeyValue("returndelay", "-1")
		door:SetKeyValue("spawnflags", "8192") -- a press shuts it as well as opens it
		door:SetPos(origin + heading:Forward() * 70 - heading:Right() * 90 + Vector(0, 0, 55))
		door:SetAngles(Angle(0, yaw + 180, 0))
		door:Spawn()
		door:Activate()

		-- the lock goes with its door, and a lock removed saves the map's locks: this one is the tour's alone
		scene:Restore(function()
			local save = Schema.SaveCombineLocks
			Schema.SaveCombineLocks = function() end
			SafeRemoveEntity(door)
			Schema.SaveCombineLocks = save
		end)

		-- fitted where a unit aiming at the door's face fits one, and locked
		local lock = ents.Create("ix_combinelock")
		lock:SetPos(door:GetPos())
		lock:Spawn()
		lock:Activate()
		lock:SetDoor(door, lock:GetLockPosition(door, door:GetForward():Angle()))
		lock:SetLocked(true)

		-- past the door's edge on the handle side, on the floor, looking at the door's face toward its hinge: the
		-- crosshair is on the door, and the lock is nearer it than the door (the engine's pick for a press)
		local above = door:LocalToWorld(Vector(52, 95, -40))
		local spot = util.TraceLine({start = above, endpos = above - Vector(0, 0, 100), mask = MASK_PLAYERSOLID}).HitPos
		local onDoor = door:LocalToWorld(Vector(0, 10, 15))

		local function Stand()
			client:SetPos(spot)
			client:SetVelocity(-client:GetVelocity())
			scene:Aim(door, onDoor)
		end

		Stand()

		-- once the lock is open, back to the same spot and aim, so the next press at the door is from there too
		scene:When(function()
			return IsValid(lock) and !lock:GetLocked()
		end, function()
			timer.Simple(1, function()
				if (IsValid(client) and IsValid(door)) then
					Stand()
					client:Notify("The tour turns you back to the door's face, where you started.")
				end
			end)
		end)

		return function() scene:Cleanup() end
	end,
	steps = {
		"You're a Civil Protection unit beside a door, past its edge on the handle side, with a Combine lock fitted by the handle (its light: green open, blue locked, red refused). It's locked, blue. You're looking at the door's face toward its hinge, past the lock. Without turning, press E: the door stays shut and the lock stays blue.",
		"Look down and to the right at the lock and press E on it: it turns green with an unlock sound. A second later the tour turns you back to the door's face, where you started. Without turning, press E: the door swings open, away from you, and the lock stays green. /Tour next to finish."
	}
}
