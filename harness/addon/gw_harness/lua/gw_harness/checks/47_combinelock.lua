-- Combine lock (the schema's ix_combinelock): Source hands a press of Use to the usable thing nearest the
-- crosshair, which by a door's handle is the lock on it, so a press the lock gets is its own only when aimed at
-- it and its door's otherwise. Who the lock lets through, and its look, are seen in play.

local Lib = GWH.Lib
local Scoped, Replace = Lib.Scoped, Lib.Replace

local S = Lib.NewS()

GWH.Check("combine lock: a press aimed at a door reaches the door, and only one aimed at the lock works it", function(fail)
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local state = S.Snapshot(bot)

	Scoped(function(defer)
		Replace(defer, Schema, "SaveCombineLocks", function() end)

		-- a unit, whom the lock lets work it
		defer(function() S.Restore(bot, state) end)
		Lib.ResetBot(bot)
		S.Become(bot, FACTION_MPF)

		local door = ents.Create("prop_door_rotating")
		door:SetModel("models/props_c17/door01_left.mdl")
		door:SetKeyValue("hardware", "1")
		door:SetKeyValue("distance", "90")
		door:SetKeyValue("speed", "100")
		door:SetKeyValue("spawnflags", "8192")
		door:SetPos(bot:GetPos() + Vector(0, 0, 1000))
		door:Spawn()
		door:Activate()
		defer(function() SafeRemoveEntity(door) end)

		local lock = ents.Create("ix_combinelock")
		lock:SetPos(door:GetPos())
		lock:Spawn()
		lock:Activate()
		lock:SetDoor(door, lock:GetLockPosition(door, door:GetForward():Angle()))

		if (lock.door != door) then return fail("the lock was not fitted to the door") end

		-- from the handle's side, past the door's edge, where a press found the lock; later checks look around
		-- the bot, so it goes back after
		local home, facing = bot:GetPos(), bot:EyeAngles()

		defer(function()
			bot:SetPos(home)
			bot:SetEyeAngles(facing)
		end)

		bot:SetPos(door:LocalToWorld(Vector(28, 90, -54)))

		-- a door moves only on a later tick, so what shows a press reached it is the door's Use being called
		local doorUsed = false
		local use = FindMetaTable("Entity").Use

		Replace(defer, FindMetaTable("Entity"), "Use", function(entity, ...)
			if (entity == door) then doorUsed = true end

			return use(entity, ...)
		end)

		local onDoor = door:LocalToWorld(Vector(0, 10, 30))

		local function Aim(target)
			bot:SetEyeAngles((target - bot:EyePos()):Angle())
			lock.nextUseTime = 0
			doorUsed = false
		end

		-- the engine gives each press here to the lock: the checks hand it there as it does
		Aim(onDoor)
		lock:Use(bot, bot)
		if (lock:GetLocked()) then fail("a press aimed at a door worked the lock on it") end
		if (!doorUsed) then fail("a press aimed at a door with a lock on it did not reach the door") end

		Aim(lock:GetPos())
		lock:Use(bot, bot)
		if (!lock:GetLocked()) then fail("a press aimed at a lock on a door did not work it") end
		if (doorUsed) then fail("a press aimed at a lock on a door reached the door") end

		Aim(onDoor)
		lock:Use(bot, bot)
		if (!lock:GetLocked()) then fail("a press aimed at a locked door opened its lock") end

		-- sprinting, a unit's press at the door works its lock instead: Gears' KeyPress runs the door's PlayerUse
		-- (the schema toggles the lock there), then the engine hands the same press to the lock, which must leave
		-- the door alone
		local keyDown = FindMetaTable("Player").KeyDown

		Replace(defer, FindMetaTable("Player"), "KeyDown", function(client, key)
			if (client == bot and key == IN_SPEED) then return true end

			return keyDown(client, key)
		end)

		Aim(onDoor)
		hook.Run("PlayerUse", bot, door)
		lock:Use(bot, bot)
		if (lock:GetLocked()) then fail("a sprinting press at a locked door did not open its lock") end
		if (doorUsed) then fail("a sprinting press at a door worked its lock and the door as well") end
	end)
end)
