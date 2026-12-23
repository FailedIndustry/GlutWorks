-- Arrests (Gears' PutAwayWeapons and TakeUpWeapons, dropitems, ties): tying or knocking someone out puts their weapons
-- away, and each comes back only to whoever still has its item, so one gun is never in two pairs of hands. Quitting
-- doesn't end a tie; being left alone with it does.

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

-- ------------------------------------------------------------------ quitting, and working loose (ties)

GWH.Check("arrests: quitting tied leaves his body until he's back, and he comes back tied", function(fail)
	local man, L = GWH.Bot(), ix.plugin.list.logoff
	if (!L) then return {skipped = "logoff not loaded"} end

	Scoped(function(defer)
		local gun = Arm(defer, man)
		local mine = man:GetCharacter()
		defer(function() Switch(man, mine) end)

		-- even from somewhere safe, where he'd otherwise leave cleanly
		Lib.Replace(defer, ix.logoff, "GetSafety", function() return ix.logoff.SAFE end)
		man.ixLogoffFight = nil
		Expect(fail, "untied, he leaves cleanly", ix.logoff.MayLeaveCleanly(man), true)

		man:SetRestricted(true)
		mine:SetData("tied", 100)
		Expect(fail, "tied, his body sleeps (true: the whole time)", ix.logoff.GetSleep(man), true)
		Expect(fail, "tied, he leaves cleanly", ix.logoff.MayLeaveCleanly(man), false)

		Switch(man, NewCharacter(man))
		Expect(fail, "his other character is tied", man:IsRestricted(), false)

		-- plugins give weapons after a loadout too, in no fixed order (doors, the keys): here one comes last
		local later, Simple = {}, timer.Simple
		hook.Add("PostPlayerLoadout", "gwh_arrests", function(client) client:Give("ix_keys") end)
		defer(function() hook.Remove("PostPlayerLoadout", "gwh_arrests") end)

		Scoped(function(deferSwitch)
			Lib.Replace(deferSwitch, timer, "Simple", function(delay, callback)
				if (delay > 0) then return Simple(delay, callback) end
				later[#later + 1] = callback
			end)
			Switch(man, mine)
		end)

		Expect(fail, "back, he's tied", man:IsRestricted(), true)
		for _, callback in ipairs(later) do callback() end
		Expect(fail, "back, his hands hold", #man:GetWeapons(), 0)
		Expect(fail, "back, the seconds he'd worked at the tie", mine:GetData("tied"), 100)

		man:SetRestricted(false)
		Expect(fail, "untied, he has his hands", man:HasWeapon("ix_hands"), true)
		Expect(fail, "his gun is still in his pockets", gun.invID, mine:GetInventory():GetID())

		-- death ends it
		man:SetRestricted(true)
		man:Kill()
		man:Spawn()
		Expect(fail, "tied after dying", man:IsRestricted(), false)
	end)
end)

GWH.Check("arrests: tied and left alone he works loose; someone near only pauses it", function(fail)
	local man, guard, P = GWH.Bot(), OtherBot(), ix.plugin.list.ties
	if (!P) then return fail("the ties plugin isn't loaded") end

	Scoped(function(defer)
		ResetBotFully(guard)

		local gun = Arm(defer, man)
		local character = man:GetCharacter()
		local stood, stoodGuard = man:GetPos(), guard:GetPos()
		local said = {}

		defer(function()
			ResetBotFully(guard)
			man:SetPos(stood)
			guard:SetPos(stoodGuard)
		end)

		Lib.Replace(defer, ix.plugin.list.immersion, "SendPrivate", function(_, client, text)
			if (client == man) then said[#said + 1] = text end
		end)

		-- up in the air, away from the other checks' bots
		local alone = stood + Vector(0, 0, 1000)
		local time = ix.config.Get("tieWorkLooseTime", 300)

		local function Work(seconds)
			for _ = 1, seconds / P.interval do P:WorkLoose() end
			return character:GetData("tied")
		end

		man:SetPos(alone)
		man:SetRestricted(true)

		guard:SetPos(alone + Vector(100, 0, 0))
		Expect(fail, "worked with a guard beside him", Work(time), 0)

		guard:SetPos(stoodGuard)
		Expect(fail, "worked alone", Work(time / 2 - P.interval), time / 2 - P.interval)
		Expect(fail, "lines before it gives", #said, 0)
		Work(P.interval)
		Expect(fail, "the line as it gives", table.concat(said, "|"), L("tieGives", man))

		guard:SetPos(alone + Vector(100, 0, 0))
		Expect(fail, "worked once the guard is back", Work(time), time / 2)

		-- a guard who's down, or tied too, watches nobody
		guard:SetRagdolled(true, 30)
		Expect(fail, "worked beside a guard knocked out", Work(P.interval), time / 2 + P.interval)
		WakeUp(guard)
		guard:SetRestricted(true)
		Expect(fail, "worked beside someone tied", Work(P.interval), time / 2 + P.interval * 2)

		-- nor does he get anywhere while he's down himself
		man:SetRagdolled(true, 30)
		Expect(fail, "worked while knocked out", Work(P.interval), time / 2 + P.interval * 2)
		WakeUp(man)

		Work(time / 2 - P.interval * 2)
		Expect(fail, "tied once the time is up", man:IsRestricted(), false)
		Expect(fail, "the last line", said[2], L("tieLoose", man))
		Expect(fail, "lines in all", #said, 2)
		Expect(fail, "free, he holds his gun again", Holds(man, gun), true)
	end)
end)
