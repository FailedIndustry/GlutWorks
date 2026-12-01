-- A smoke tour over the names that moved to gr: the datapad's Carry and Body, an item used, a door
-- and a Combine lock, as a Civil Protection officer so the lock answers, and a crate opened and taken
-- from (Helix's storage messages, now gr's).
return {
	setup = function(client)
		local scene = include("gw_harness/economy_tour_scene.lua")(client)
		local character = client:GetCharacter()
		local wounds = table.Copy(character:GetData("wounds", {}))
		scene:Role(FACTION_MPF)
		scene:Give("water", 1)
		gr.body.SetWound(client, "arms", "cut", 85)
		scene:Restore(function()
			character:SetData("wounds", wounds)
			if IsValid(client) then gr.body.SyncWounds(client) end
		end)

		local origin, heading = client:GetPos(), Angle(0, client:EyeAngles().y, 0)
		local function Door(right)
			local door = ents.Create("prop_door_rotating")
			door:SetModel("models/props_c17/door01_left.mdl")
			door:SetKeyValue("hardware", "1")
			door:SetKeyValue("distance", "90")
			door:SetKeyValue("speed", "100")
			door:SetKeyValue("returndelay", "-1")
			door:SetPos(origin + heading:Forward() * 120 + heading:Right() * right + Vector(0, 0, 54))
			door:SetAngles(Angle(0, heading.y, 0)) -- its face toward the player, its width to their left
			door:Spawn()
			door:Activate()
			scene:Restore(function() if IsValid(door) then door:Remove() end end)
			return door
		end

		local plain = Door(-70)
		local locked = Door(70)
		local lock = ents.Create("gr_combinelock")
		lock:SetPos(locked:GetPos())
		lock:Spawn()
		lock:Activate()
		local position, angles = lock:GetLockPosition(locked, Angle(0, heading.y + 180, 0))
		lock:SetDoor(locked, position, angles)
		lock:SetLocked(true)

		-- a crate behind the player, its inventory made as the containers plugin makes one, holding a bandage
		local model = "models/props_junk/wood_crate001a.mdl"
		local crate = ents.Create("gr_container")
		crate:SetPos(origin - heading:Forward() * 90 + Vector(0, 0, 20))
		crate:SetAngles(heading)
		crate:SetModel(model)
		crate:Spawn()
		local physics = crate:GetPhysicsObject()
		if IsValid(physics) then physics:EnableMotion(false) end
		scene:Restore(function() if IsValid(crate) then crate:Remove() end end)
		scene:Watch("bandage")
		gr.inventory.New(0, "container:" .. model, function(inventory)
			inventory.vars.isBag = true
			inventory.vars.isContainer = true
			if IsValid(crate) then crate:SetInventory(inventory) end
		end)
		scene:Stock(crate, {bandage = 1})
		scene:Aim(plain)

		return function() scene:Cleanup() end
	end,
	steps = {
		"Tap Tab to raise the datapad. In Carry, select Breen's Water and choose Drink: the can is gone and an empty can takes its place. Press B for Body and select the arms: the open cut shows. Press Tab to lower the datapad.",
		"Two doors stand ahead. Press E on the left one: it swings open. The right one has a Combine lock with a blue light, and the door stays shut. Aim at the lock and press E: it beeps, its light turns green and the door now opens. Press E on the lock again: its light turns blue and the door is locked again. /Tour next.",
		"Turn around: a wooden crate stands behind you. Press E on it: the datapad opens on Carry with the crate's contents beside yours, a Bandage among them. Select the Bandage in the crate and press T to take it: it moves into your own pockets. Press Tab to lower the datapad. /Tour next to finish."
	}
}
