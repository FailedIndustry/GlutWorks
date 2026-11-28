-- City economy (cityeconomy): money is physical token items. The wrapped character money methods move
-- them and never go below zero, /DropMoney and an ix_money pickup round-trip with no duplication, a
-- legacy balance converts once, a vending machine purchase spends token items, a ration mints
-- nothing, salaries come out of a stocked city safe and stop when it is emptied (and pay nothing with
-- no safe on the map), and only a Combine character can open the safe. Everything created here is
-- removed again, and the bot's inventory, faction, legacy money and migration flag are put back.

local Lib = GWH.Lib
local S = Lib.NewS()
local Scoped, Plugin, Capture, Expect, Fresh, ResetBot, GiveItem, WithConfig =
	Lib.Scoped, Lib.Plugin, Lib.Capture, Lib.Expect, Lib.Fresh, Lib.ResetBot, Lib.GiveItem, Lib.WithConfig

-- Set by the checks that use it: check files load before ix exists.
local CHAR

local function Tokens(inventory)
	return ix.stack.Count(inventory, "token")
end

-- What the bot had, put back when the check ends: a fresh inventory holding its old token count.
local function RestoreMoney(defer, bot)
	local character = bot:GetCharacter()
	local money = character:GetMoney()

	defer(function()
		if (IsValid(bot) and bot:GetCharacter()) then
			Fresh(bot)
			bot:GetCharacter():SetMoney(money)
		end
	end)

	return character
end

local nextInventoryID = 2100300000

-- A city safe beside the bot holding `tokens` token items. A safe spawned in a check may not have its
-- inventory yet (it is made through the database), so a synchronous one is attached the way
-- 15_storage.lua makes its crates; either way the safe, its inventory and its items go when the
-- check ends.
local function NewSafe(defer, bot, tokens)
	local safe = ents.Create("ix_city_safe")
	safe:SetPos(bot:GetPos() + Vector(60, 0, 10))
	safe:Spawn()

	local inventory = safe:GetInventory()

	if (!inventory) then
		nextInventoryID = nextInventoryID + 1
		inventory = ix.inventory.Create(6, 4, nextInventoryID)
		inventory.vars.isBag = true
		inventory.vars.isContainer = true
		inventory.vars.isCitySafe = true
		safe:SetInventory(inventory)
	end

	if (tokens and tokens > 0) then
		ix.stack.Give(inventory, "token", tokens)
	end

	defer(function()
		if (bot.ixOpenStorage) then
			ix.storage.Close(bot.ixOpenStorage, bot)
		end

		for _, item in pairs(inventory:GetItems()) do
			item:Remove()
		end

		ix.item.inventories[inventory:GetID()] = nil

		if (IsValid(safe)) then
			safe:Remove()
		end
	end)

	return safe, inventory
end

-- Helix's salary timer, as it runs in sv_hooks.lua: ask, take the amount, GiveMoney it.
local function SalaryTick(bot, faction)
	if (hook.Run("CanPlayerEarnSalary", bot, faction) == false) then
		return false
	end

	local pay = hook.Run("GetSalaryAmount", bot, faction) or faction.pay

	bot:GetCharacter():GiveMoney(pay)

	return pay
end

GWH.Check("cityeconomy: plugin, token item, config and safe entity exist", function(fail)
	CHAR = ix.meta.character

	local plugin = Plugin("cityeconomy", fail)
	if (!plugin) then return end

	local token = ix.item.list.token

	if (!token) then return fail("no token item") end

	Expect(fail, "token: stackable", ix.stack.IsStackable(token), true)
	Expect(fail, "token: stack limit", token.stackLimit, 100000)
	Expect(fail, "token: width", token.width, 1)
	Expect(fail, "token: height", token.height, 1)
	Expect(fail, "token: noBusiness", token.noBusiness, true)
	Expect(fail, "token: model is the money model", token.model, ix.currency.model)
	Expect(fail, "config: cityPayFromSafe defaults on", ix.config.Get("cityPayFromSafe"), true)

	local stored = scripted_ents.GetStored("ix_city_safe")
	local safe = stored and stored.t

	if (!safe) then return fail("no ix_city_safe entity") end

	Expect(fail, "safe: not persisted by Helix", safe.bNoPersist, true)
	Expect(fail, "safe: staff-placed", safe.AdminOnly, true)

	if (!CHAR.ixLegacyGetMoney or !CHAR.ixLegacySetMoney) then
		fail("the stock money methods were not kept for legacy access")
	end
end)

GWH.Check("cityeconomy: the money methods move physical tokens and cannot go below zero", function(fail)
	CHAR = ix.meta.character

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		ResetBot(bot)

		local character = RestoreMoney(defer, bot)
		local inventory = Fresh(bot)

		character:SetMoney(0)
		Expect(fail, "empty: tokens", Tokens(inventory), 0)
		Expect(fail, "empty: GetMoney", character:GetMoney(), 0)

		character:GiveMoney(50)
		Expect(fail, "give: tokens", Tokens(inventory), 50)
		Expect(fail, "give: GetMoney", character:GetMoney(), 50)
		Expect(fail, "give: HasMoney(50)", character:HasMoney(50), true)
		Expect(fail, "give: HasMoney(51)", character:HasMoney(51), false)
		Expect(fail, "give: one merging stack", #ix.stack.GetStacks(inventory, "token"), 1)

		character:TakeMoney(20)
		Expect(fail, "take: tokens", Tokens(inventory), 30)
		Expect(fail, "take: GetMoney", character:GetMoney(), 30)

		character:TakeMoney(999)
		Expect(fail, "overtake: tokens", Tokens(inventory), 0)
		Expect(fail, "overtake: never negative", character:GetMoney(), 0)

		character:SetMoney(42)
		Expect(fail, "set: tokens", Tokens(inventory), 42)

		character:SetMoney(7)
		Expect(fail, "set down: tokens", Tokens(inventory), 7)
		Expect(fail, "set down: GetMoney", character:GetMoney(), 7)

		-- the legacy var is not where money lives any more
		Expect(fail, "legacy var stays zero", CHAR.ixLegacyGetMoney(character), 0)
	end)
end)

GWH.Check("cityeconomy: /DropMoney and pickup round-trip the exact amount, with no duplication", function(fail)
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		ResetBot(bot)

		local character = RestoreMoney(defer, bot)
		local inventory = Fresh(bot)

		character:SetMoney(40)
		S.Command(bot, "/DropMoney 15")
		Expect(fail, "drop: tokens left", Tokens(inventory), 25)

		local pile

		for _, v in ipairs(ents.FindByClass("ix_money")) do
			if (!v:IsMarkedForDeletion() and v:GetAmount() == 15) then
				pile = v
			end
		end

		if (!pile) then return fail("drop: no ix_money pile of 15") end

		defer(function()
			if (IsValid(pile)) then pile:Remove() end
		end)

		-- what ix_money's Use runs once its pickup interaction finishes
		hook.Run("OnPickupMoney", bot, pile)
		pile:Remove()

		Expect(fail, "pickup: tokens back", Tokens(inventory), 40)
		Expect(fail, "pickup: GetMoney", character:GetMoney(), 40)
	end)
end)

GWH.Check("cityeconomy: a legacy balance converts to tokens once, on load", function(fail)
	CHAR = ix.meta.character

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local plugin = Plugin("cityeconomy", fail)
	if (!plugin) then return end

	Scoped(function(defer)
		ResetBot(bot)

		local character = RestoreMoney(defer, bot)
		local inventory = Fresh(bot)
		local legacy, migrated = CHAR.ixLegacyGetMoney(character), character:GetData("tokensMigrated")

		defer(function()
			CHAR.ixLegacySetMoney(character, legacy)
			character:SetData("tokensMigrated", migrated)
		end)

		character:SetMoney(0)
		CHAR.ixLegacySetMoney(character, 77)
		character:SetData("tokensMigrated", false)

		hook.Run("CharacterLoaded", character)
		Expect(fail, "migrate: tokens granted", Tokens(inventory), 77)
		Expect(fail, "migrate: legacy zeroed", CHAR.ixLegacyGetMoney(character), 0)
		Expect(fail, "migrate: flag set", character:GetData("tokensMigrated"), true)

		-- a relog converts nothing more
		CHAR.ixLegacySetMoney(character, 0)
		hook.Run("CharacterLoaded", character)
		Expect(fail, "migrate twice: still 77", Tokens(inventory), 77)
		Expect(fail, "migrate: method reports nothing left", plugin:MigrateMoney(character), 0)
	end)
end)

GWH.Check("cityeconomy: a vending machine purchase spends token items", function(fail)
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local state = S.Snapshot(bot)
	local machine = ents.Create("ix_vendingmachine")
	machine:SetPos(Vector(0, 0, 3000))
	machine:Spawn()

	Scoped(function(defer)
		defer(function()
			if (IsValid(machine)) then machine:Remove() end
			S.Restore(bot, state)
			Fresh(bot)
		end)

		ResetBot(bot)
		S.Become(bot, FACTION_CITIZEN)

		local character = bot:GetCharacter()
		local inventory = Fresh(bot)
		local price = machine.Items[1][3]

		Lib.Replace(defer, machine, "GetClosestButton", function() return 1 end)
		Lib.Replace(defer, ix.item, "Spawn", function(uniqueID, position, callback)
			if (callback) then callback({}, NULL) end
			return true
		end)

		character:SetMoney(price + 5)
		machine.nextUseTime = 0
		machine:Use(bot)
		Expect(fail, "buy: tokens spent", Tokens(inventory), 5)
		Expect(fail, "buy: stock", machine:GetStock(1), machine.MaxStock - 1)

		machine.nextUseTime = 0

		local seen = Capture(bot, function() machine:Use(bot) end)

		Expect(fail, "cannot afford: refusal said", seen.notices, "vendingNeedMoney")
		Expect(fail, "cannot afford: tokens kept", Tokens(inventory), 5)
	end)
end)

GWH.Check("cityeconomy: a ration gives its food and no tokens", function(fail)
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		ResetBot(bot)

		local character = RestoreMoney(defer, bot)
		local inventory = Fresh(bot)

		character:SetMoney(3)

		local ration = GiveItem(inventory, "ration")

		ration.player = bot
		ration.functions.Open.OnRun(ration)

		Expect(fail, "ration: tokens unchanged", Tokens(inventory), 3)
		Expect(fail, "ration: supplements given", #inventory:GetItemsByUniqueID("supplements"), 1)
		Expect(fail, "ration: water given", #inventory:GetItemsByUniqueID("water"), 1)
	end)
end)

GWH.Check("cityeconomy: salary pays out of the nearest stocked safe and stops when it is empty", function(fail)
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local plugin = Plugin("cityeconomy", fail)
	if (!plugin) then return end

	Scoped(function(defer)
		ResetBot(bot)

		local state = S.Snapshot(bot)
		defer(function() S.Restore(bot, state) end)

		local character = RestoreMoney(defer, bot)
		local inventory = Fresh(bot)
		local faction = ix.faction.indices[FACTION_MPF]

		S.Become(bot, FACTION_MPF)
		character:SetMoney(0)

		-- No stocked safe: no salary, and CanPlayerEarnSalary says so before any notice. Another
		-- check may have left a safe on the map (20_content spawns every entity), so any tokens
		-- already in safes are taken out for this check and put back after it.
		local drained = {}

		for _, safe in ipairs(plugin:GetSafes()) do
			if (safe.tokens > 0) then
				ix.stack.Take(safe.inventory, "token", safe.tokens)
				drained[#drained + 1] = {safe.inventory, safe.tokens}
			end
		end

		defer(function()
			for _, v in ipairs(drained) do
				ix.stack.Give(v[1], "token", v[2])
			end
		end)

		Expect(fail, "no safe: tokens in safes", plugin:GetSafeTokens(), 0)
		Expect(fail, "no safe: salary refused", SalaryTick(bot, faction), false)
		Expect(fail, "no safe: nothing paid", Tokens(inventory), 0)

		-- the escape hatch: off means the hooks do not decide, stock Helix pays
		WithConfig({cityPayFromSafe = false}, function()
			Expect(fail, "escape hatch: not refused", plugin:CanPlayerEarnSalary(bot, faction), nil)
			Expect(fail, "escape hatch: no amount decided", plugin:GetSalaryAmount(bot, faction), nil)
		end)

		local _, safeInventory = NewSafe(defer, bot, 25)

		Expect(fail, "stocked: safe total", plugin:GetSafeTokens(), 25)
		Expect(fail, "first pay: amount", SalaryTick(bot, faction), faction.pay)
		Expect(fail, "first pay: character tokens", Tokens(inventory), faction.pay)
		Expect(fail, "first pay: safe tokens", Tokens(safeInventory), 25 - faction.pay)

		Expect(fail, "second pay: amount", SalaryTick(bot, faction), faction.pay)
		Expect(fail, "second pay: character tokens", Tokens(inventory), faction.pay * 2)
		Expect(fail, "second pay: safe tokens", Tokens(safeInventory), 25 - faction.pay * 2)

		-- less in the safe than a full salary: only what is there is paid (and named)
		local left = 25 - faction.pay * 2

		Expect(fail, "short pay: amount", SalaryTick(bot, faction), left)
		Expect(fail, "short pay: safe emptied", Tokens(safeInventory), 0)
		Expect(fail, "short pay: character tokens", Tokens(inventory), 25)

		-- emptied (as if its tokens were taken out): salary stops
		ix.stack.Give(safeInventory, "token", faction.pay)
		ix.stack.Take(safeInventory, "token", faction.pay)
		Expect(fail, "emptied: salary refused", SalaryTick(bot, faction), false)
		Expect(fail, "emptied: character tokens kept", Tokens(inventory), 25)
	end)
end)

GWH.Check("cityeconomy: only a Combine character can open the city safe", function(fail)
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local plugin = Plugin("cityeconomy", fail)
	if (!plugin) then return end

	Scoped(function(defer)
		ResetBot(bot)

		local state = S.Snapshot(bot)
		defer(function() S.Restore(bot, state) end)
		RestoreMoney(defer, bot)
		Fresh(bot)

		local safe, safeInventory = NewSafe(defer, bot, 5)

		S.Become(bot, FACTION_CITIZEN)
		Expect(fail, "citizen: CanOpenSafe", plugin:CanOpenSafe(bot), false)

		bot.ixNextOpen = 0
		safe:Use(bot)
		Expect(fail, "citizen: nothing opened", bot.ixOpenStorage, nil)

		S.Become(bot, FACTION_MPF)
		Expect(fail, "combine: CanOpenSafe", plugin:CanOpenSafe(bot), true)

		bot.ixNextOpen = 0
		safe:Use(bot)
		Expect(fail, "combine: the safe is open", bot.ixOpenStorage, safeInventory)

		ix.storage.Close(safeInventory, bot)
		Expect(fail, "combine: closed again", bot.ixOpenStorage, nil)
	end)
end)
