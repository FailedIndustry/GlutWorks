-- Arrests (Gears' PutAwayWeapons and TakeUpWeapons, dropitems): tying or knocking someone out puts their weapons away,
-- and each comes back only to whoever still has its item, so one gun is never in two pairs of hands.

local Lib = GWH.Lib
local Scoped, Expect, GiveItem = Lib.Scoped, Lib.Expect, Lib.GiveItem
local ResetBotFully, OtherBot, NewCharacter, Switch = Lib.ResetBotFully, Lib.OtherBot, Lib.NewCharacter, Lib.Switch

-- The bot on its feet with its loadout and a pistol in its hands: 7 rounds in it, 30 to spare. Returns the item.
local function Arm(defer, bot)
	ResetBotFully(bot)
	bot:Spawn()

	local gun = GiveItem(bot:GetCharacter():GetInventory(), "pistol")
	gun:Equip(bot, true, true)

	local weapon = bot:GetWeapon(gun.class)
	weapon:SetClip1(7)
	bot:SetAmmo(30, weapon:GetPrimaryAmmoType())

	defer(function()
		if (ix.item.instances[gun:GetID()]) then gun:Remove() end
		ResetBotFully(bot)
	end)

	return gun
end

local function Holds(bot, gun)
	return IsValid(bot:GetWeapon(gun.class))
end

-- Helix gets someone up as their ragdoll goes, at the end of the tick; this does it now.
local function WakeUp(bot)
	local ragdoll = bot.ixRagdoll
	local fixer = ragdoll.OnDieFunctions.fixer

	ragdoll:RemoveCallOnRemove("fixer")
	fixer.Function(ragdoll)
	ragdoll:Remove()
end

GWH.Check("arrests: the frisk takes a tied man's gun, and untied he hasn't got it", function(fail)
	local man, officer, pad = GWH.Bot(), OtherBot(), ix.datapad
	if (!pad) then return {skipped = "datapad not loaded"} end

	Scoped(function(defer)
		ResetBotFully(officer)

		local gun = Arm(defer, man)
		local pockets = officer:GetCharacter():GetInventory()
		local stood = officer:GetPos()

		defer(function()
			pad.EndFrisk(officer)
			ResetBotFully(officer)
			officer:SetPos(stood)
		end)

		officer:SetPos(man:GetPos() + Vector(36, 0, 0))
		man:SetRestricted(true)
		Expect(fail, "tied, his hands hold", #man:GetWeapons(), 0)

		if (!pad.BeginFrisk(officer, man, "thorough")) then return fail("the frisk could not start") end

		for i = 1, 40 do
			if (officer.ixOpenStorage) then break end
			pad.UpdateFrisks(CurTime() + i * 10)
		end

		local bTaken, fault = pad.Move(officer, gun:GetID(), "auto")
		if (!bTaken) then return fail("the frisk could not take the gun: " .. tostring(fault)) end

		pad.EndFrisk(officer)
		man:SetRestricted(false)

		Expect(fail, "untied, he holds the gun the officer took", Holds(man, gun), false)
		Expect(fail, "untied, he has his hands", man:HasWeapon("ix_hands"), true)

		gun:Equip(officer, true, true)
		Expect(fail, "the officer equips it", Holds(officer, gun), true)
		Expect(fail, "rounds in it", officer:GetWeapon(gun.class):Clip1(), 7)

		-- nor does the man drop it when he's killed: it's the officer's
		man:SetRestricted(true)
		man:Kill()
		Expect(fail, "the inventory the gun is in after its first owner died", gun.invID, pockets:GetID())
	end)
end)

GWH.Check("arrests: a gun dropped or destroyed while he's tied doesn't come back", function(fail)
	local man = GWH.Bot()

	for label, Lose in pairs({
		dropped = function(gun) gun:Transfer(nil, nil, nil, man) end,
		destroyed = function(gun) gun:Remove() end
	}) do
		Scoped(function(defer)
			local gun = Arm(defer, man)

			man:SetRestricted(true)
			Lose(gun)
			man:SetRestricted(false)
			Expect(fail, "holds the gun " .. label .. " while he was tied", Holds(man, gun), false)
		end)
	end
end)

GWH.Check("arrests: his own gun comes back as it was once he's neither tied nor down", function(fail)
	local man = GWH.Bot()

	local steps = {
		tie = function() man:SetRestricted(true) end,
		untie = function() man:SetRestricted(false) end,
		fall = function() man:SetRagdolled(true, 30) end,
		wake = function() WakeUp(man) end
	}

	for _, order in ipairs({
		"tie untie", "fall wake", "tie tie untie", "tie fall wake untie", "fall tie wake untie", "tie fall untie wake"
	}) do
		Scoped(function(defer)
			local gun = Arm(defer, man)
			local before = #man:GetWeapons()
			local list = string.Explode(" ", order)

			for i, step in ipairs(list) do
				steps[step]()

				if (i < #list) then
					Expect(fail, order .. ": weapons in hand after step " .. i, #man:GetWeapons(), 0)
				end
			end

			local weapon = man:GetWeapon(gun.class)
			if (!IsValid(weapon)) then return fail(order .. ": his gun didn't come back") end

			Expect(fail, order .. ": weapons", #man:GetWeapons(), before)
			Expect(fail, order .. ": the gun's item is equipped", gun:GetData("equip"), true)
			Expect(fail, order .. ": rounds in it", weapon:Clip1(), 7)
			Expect(fail, order .. ": rounds to spare", man:GetAmmoCount(weapon:GetPrimaryAmmoType()), 30)
		end)
	end
end)

GWH.Check("arrests: killed while tied he drops his gun, and the next untying doesn't bring it back", function(fail)
	local man = GWH.Bot()

	Scoped(function(defer)
		local gun = Arm(defer, man)

		man:SetRestricted(true)
		man:Kill()
		Expect(fail, "the inventory the gun is in (0 is the ground)", gun.invID, 0)

		man:Spawn()
		man:SetRestricted(true)
		man:SetRestricted(false)
		Expect(fail, "holds the gun he dropped", Holds(man, gun), false)
	end)
end)

GWH.Check("arrests: another character of his isn't handed the tied one's gun", function(fail)
	local man = GWH.Bot()

	Scoped(function(defer)
		local gun = Arm(defer, man)
		local mine = man:GetCharacter()
		defer(function() Switch(man, mine) end)

		man:SetRestricted(true)
		Switch(man, NewCharacter(man))
		man:SetRestricted(false)
		Expect(fail, "the other character holds the gun", Holds(man, gun), false)
	end)
end)
