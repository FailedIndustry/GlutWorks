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

-- The stocked station, crates and depot (economy 2/4). A stocked entity spawned in a check may
-- not have its inventory yet (it is made through the database), so a synchronous one is attached
-- the way NewSafe does; everything spawned is removed again, inventory and items included.
local function AttachInventory(entity, width, height, vars)
	local inventory = entity:GetInventory()

	if (!inventory) then
		nextInventoryID = nextInventoryID + 1
		inventory = ix.inventory.Create(width, height, nextInventoryID)

		for k, v in pairs(vars) do
			inventory.vars[k] = v
		end

		entity:SetInventory(inventory)
	end

	return inventory
end

local function RemoveInventoried(defer, entity, inventory)
	defer(function()
		if (inventory) then
			for _, item in pairs(inventory:GetItems()) do
				item:Remove()
			end

			ix.item.inventories[inventory:GetID()] = nil
		end

		if (IsValid(entity)) then
			entity:Remove()
		end
	end)
end

local function NewDispenser(defer, bot)
	local dispenser = ents.Create("ix_rationdispenser")
	dispenser:SetPos(bot:GetPos() + Vector(40, 0, 10))
	dispenser:Spawn()

	local inventory = AttachInventory(dispenser, 8, 6, {isBag = true, isContainer = true, isRationStation = true})

	RemoveInventoried(defer, dispenser, inventory)

	return dispenser, inventory
end

local function NewCrate(defer, position)
	local crate = ents.Create("ix_shipping_crate")
	crate:SetPos(position)
	crate:Spawn()

	local inventory = AttachInventory(crate, 4, 4, {isBag = true, isContainer = true, isShippingCrate = true})

	RemoveInventoried(defer, crate, inventory)

	return crate, inventory
end

local function NewPad(defer, position)
	local pad = ents.Create("ix_depot_pad")
	pad:SetPos(position)
	pad:Spawn()
	pad.ixNextDeparture = os.time() + 100000

	defer(function()
		if (IsValid(pad)) then pad:Remove() end
	end)

	return pad
end

GWH.Check("cityeconomy: an unstocked station refuses without cooldown, a stocked one dispenses exactly its stock", function(fail)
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
		local dispenser, stock = NewDispenser(defer, bot)

		S.Become(bot, FACTION_CITIZEN)
		character:SetMoney(0)

		local cid = GiveItem(inventory, "cid")
		cid:SetData("nextRationTime", 0)

		local config = plugin:GetRationConfig(dispenser)
		Expect(fail, "default config: entries", #config.contents, 2)
		Expect(fail, "default config: tokens is rationTokens", config.tokensPerRation, ix.config.Get("rationTokens"))
		Expect(fail, "unstocked: cannot dispense", plugin:CanDispenseRation(dispenser), false)

		dispenser.canUse = true
		dispenser.nextUseTime = 0
		dispenser:Use(bot)
		Expect(fail, "unstocked: display sits OFFLINE", dispenser:GetDisplay(), 6)
		Expect(fail, "unstocked: card not on cooldown", cid:GetData("nextRationTime", 0), 0)
		Expect(fail, "unstocked: commit refused", plugin:CommitRationDraw(dispenser, cid), nil)
		Expect(fail, "unstocked: card still not on cooldown", cid:GetData("nextRationTime", 0), 0)

		ix.stack.Give(stock, "supplements", 2)
		ix.stack.Give(stock, "water", 2)
		ix.stack.Give(stock, "token", 50)
		Expect(fail, "stocked: can dispense", plugin:CanDispenseRation(dispenser), true)

		local data = plugin:CommitRationDraw(dispenser, cid)

		if (!data) then return fail("stocked: commit refused") end

		Expect(fail, "dispense: tokens carried", data.tokens, config.tokensPerRation)
		Expect(fail, "dispense: stock supplements debited", plugin:RationStockCount(dispenser, "supplements"), 1)
		Expect(fail, "dispense: stock water debited", plugin:RationStockCount(dispenser, "water"), 1)
		Expect(fail, "dispense: float debited", Tokens(stock), 50 - config.tokensPerRation)

		if (!(cid:GetData("nextRationTime", 0) > os.time())) then fail("dispense: card was not put on cooldown") end

		local ration = GiveItem(inventory, "ration")
		ration:SetData("contents", data.contents)
		ration:SetData("tokens", data.tokens)
		ration.player = bot
		ration.functions.Open.OnRun(ration)

		Expect(fail, "open: supplements granted", #inventory:GetItemsByUniqueID("supplements"), 1)
		Expect(fail, "open: water granted", #inventory:GetItemsByUniqueID("water"), 1)
		Expect(fail, "open: physical tokens granted", Tokens(inventory), config.tokensPerRation)

		-- A configured station dispenses its own ration, on its own interval.
		plugin:SetRationConfig(dispenser, {
			contents = {{uniqueID = "supplements", amount = 2}},
			tokensPerRation = 5,
			interval = 999
		})
		Expect(fail, "configured: interval override", plugin:GetRationInterval(dispenser), 999)
		Expect(fail, "configured: one supplements short", plugin:CanDispenseRation(dispenser), false)

		ix.stack.Give(stock, "supplements", 1)
		cid:SetData("nextRationTime", 0)

		local custom = plugin:CommitRationDraw(dispenser, cid)

		if (!custom) then return fail("configured: commit refused") end

		Expect(fail, "configured: tokens carried", custom.tokens, 5)
		Expect(fail, "configured: supplements debited", plugin:RationStockCount(dispenser, "supplements"), 0)

		if (math.abs(cid:GetData("nextRationTime", 0) - (os.time() + 999)) > 2) then
			fail("configured: cooldown is not the station interval")
		end
	end)
end)

GWH.Check("cityeconomy: station config is validated and the terminal and stock refuse citizens", function(fail)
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

		local dispenser, stock = NewDispenser(defer, bot)
		local good = {contents = {{uniqueID = "water", amount = 1}}, tokensPerRation = 3, interval = 0}

		Expect(fail, "validate: good config", plugin:ValidateRationConfig(good) != nil, true)
		Expect(fail, "validate: unknown item", plugin:ValidateRationConfig({
			contents = {{uniqueID = "no_such_item", amount = 1}}, tokensPerRation = 0, interval = 0}), nil)

		local oversize = {contents = {}, tokensPerRation = 0, interval = 0}

		for i = 1, 7 do oversize.contents[i] = {uniqueID = "water", amount = 1} end

		Expect(fail, "validate: oversize list", plugin:ValidateRationConfig(oversize), nil)
		Expect(fail, "validate: amount too big", plugin:ValidateRationConfig({
			contents = {{uniqueID = "water", amount = 51}}, tokensPerRation = 0, interval = 0}), nil)
		Expect(fail, "validate: fractional amount", plugin:ValidateRationConfig({
			contents = {{uniqueID = "water", amount = 1.5}}, tokensPerRation = 0, interval = 0}), nil)
		Expect(fail, "validate: tokens too big", plugin:ValidateRationConfig({
			contents = {}, tokensPerRation = 501, interval = 0}), nil)
		Expect(fail, "validate: an item twice", plugin:ValidateRationConfig({
			contents = {{uniqueID = "water", amount = 1}, {uniqueID = "water", amount = 2}},
			tokensPerRation = 0, interval = 0}), nil)

		S.Become(bot, FACTION_CITIZEN)
		Expect(fail, "citizen: not an operator", plugin:IsOperator(bot), false)
		Expect(fail, "citizen: terminal edit refused", plugin:ApplyRationTerminal(bot, dispenser, good), false)
		Expect(fail, "citizen: config unchanged", plugin:GetRationConfig(dispenser).tokensPerRation,
			ix.config.Get("rationTokens"))
		Expect(fail, "citizen: terminal refused", plugin:OpenRationTerminal(bot, dispenser), false)
		Expect(fail, "citizen: stock refused", plugin:OpenRationStock(bot, dispenser), false)
		Expect(fail, "citizen: nothing opened", bot.ixOpenStorage, nil)

		S.Become(bot, FACTION_ADMIN)
		Expect(fail, "administrator: an operator", plugin:IsOperator(bot), true)
		S.Become(bot, FACTION_MPF)
		Expect(fail, "combine: an operator", plugin:IsOperator(bot), true)

		local far, _ = NewDispenser(defer, bot)
		far:SetPos(bot:GetPos() + Vector(2000, 0, 0))
		Expect(fail, "combine, out of reach: edit refused", plugin:ApplyRationTerminal(bot, far, good), false)
		Expect(fail, "combine, out of reach: stock refused", plugin:OpenRationStock(bot, far), false)

		good.enabled = false
		Expect(fail, "combine: terminal edit applied", plugin:ApplyRationTerminal(bot, dispenser, good), true)
		Expect(fail, "combine: config applied", plugin:GetRationConfig(dispenser).tokensPerRation, 3)
		Expect(fail, "combine: enable toggle applied", dispenser:GetEnabled(), false)
		Expect(fail, "combine: a forged edit is refused whole", plugin:ApplyRationTerminal(bot, dispenser, oversize), false)
		Expect(fail, "combine: config kept after forged edit", plugin:GetRationConfig(dispenser).tokensPerRation, 3)

		Expect(fail, "combine: stock opens", plugin:OpenRationStock(bot, dispenser), true)
		Expect(fail, "combine: the stock is open", bot.ixOpenStorage, stock)
		ix.storage.Close(stock, bot)

		defer(function()
			if (bot.ixOpenStorage) then ix.storage.Close(bot.ixOpenStorage, bot) end
		end)
	end)
end)

GWH.Check("cityeconomy: sealing locks a crate and a departure ships sealed crates near the pad, minus the levy", function(fail)
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local plugin = Plugin("cityeconomy", fail)
	if (!plugin) then return end

	WithConfig({depotLevy = 0.3, depotInterval = 1800, depotImportMarkup = 1.5}, function()
		Scoped(function(defer)
			ResetBot(bot)

			local state = S.Snapshot(bot)
			defer(function() S.Restore(bot, state) end)
			RestoreMoney(defer, bot)
			Fresh(bot)
			S.Become(bot, FACTION_CITIZEN)

			local base = bot:GetPos()
			local pad = NewPad(defer, base + Vector(80, 0, 10))
			local _, safeInventory = NewSafe(defer, bot, 0)

			local crate, crateInventory = NewCrate(defer, base + Vector(100, 0, 10))
			ix.stack.Give(crateInventory, "bandage", 2)
			ix.stack.Give(crateInventory, "metal_scrap", 10)
			ix.stack.Give(crateInventory, "supplements", 1)

			-- bandage 18 x2 + metal_scrap 4 x10kg; the supplements have no price and count 0.
			Expect(fail, "value: priced contents only", plugin:GetCrateValue(crate), 76)
			Expect(fail, "seal: anyone at the crate may seal", plugin:SealCrate(bot, crate), true)
			Expect(fail, "seal: networked sealed", crate:GetSealed(), true)
			Expect(fail, "seal: sealer recorded", crate.ixSealer, bot:GetCharacter():GetID())
			Expect(fail, "seal: twice refused", plugin:SealCrate(bot, crate), false)

			bot.ixNextOpen = 0
			crate:Use(bot)
			Expect(fail, "sealed: inventory will not open", bot.ixOpenStorage, nil)

			local unsealed, unsealedInventory = NewCrate(defer, base + Vector(120, 0, 10))
			ix.stack.Give(unsealedInventory, "bandage", 1)

			local distant, distantInventory = NewCrate(defer, base + Vector(2000, 0, 10))
			ix.stack.Give(distantInventory, "bandage", 1)
			distant:SetSealed(true)

			pad.ixNextDeparture = os.time() - 1
			plugin:CheckDepartures(os.time())

			Expect(fail, "departure: sealed near crate shipped", crate:IsMarkedForDeletion(), true)
			Expect(fail, "departure: unsealed crate stayed", unsealed:IsMarkedForDeletion(), false)
			Expect(fail, "departure: distant crate stayed", distant:IsMarkedForDeletion(), false)
			-- floor(76 x 0.7); the levy share exists nowhere.
			Expect(fail, "departure: safe paid minus levy", Tokens(safeInventory), 53)

			if (!(pad.ixNextDeparture > os.time())) then fail("departure: the next one was not scheduled") end

			-- With no safe on the map the same proceeds land on the pad as token stacks:
			-- covered through PayToCity's safe path above; here the unsealed crate, once
			-- sealed, ships on a faked second departure and pays the only safe again.
			plugin:SealCrate(bot, unsealed)
			plugin:RunDeparture(pad, os.time())
			Expect(fail, "second departure: newly sealed crate shipped", unsealed:IsMarkedForDeletion(), true)
			Expect(fail, "second departure: paid floor(18 x 0.7)", Tokens(safeInventory), 53 + 12)
		end)
	end)
end)

GWH.Check("cityeconomy: an import is paid by the safe all-or-nothing and arrives sealed, not re-exported", function(fail)
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local plugin = Plugin("cityeconomy", fail)
	if (!plugin) then return end

	WithConfig({depotLevy = 0.3, depotInterval = 1800, depotImportMarkup = 1.5}, function()
		Scoped(function(defer)
			ResetBot(bot)

			local state = S.Snapshot(bot)
			defer(function() S.Restore(bot, state) end)

			local character = RestoreMoney(defer, bot)
			local inventory = Fresh(bot)

			local base = bot:GetPos()
			local pad = NewPad(defer, base + Vector(80, 0, 10))
			local _, safeInventory = NewSafe(defer, bot, 100)

			-- bandage: 5 per order at 18, x1.5 markup = 135.
			local price, quantity = plugin:GetImportPrice("bandage")
			Expect(fail, "price: bandage order", price, 135)
			Expect(fail, "price: bandage quantity", quantity, 5)
			Expect(fail, "price: an unlisted good", plugin:GetImportPrice("supplements"), nil)

			character:SetMoney(7)
			S.Become(bot, FACTION_CITIZEN)
			Expect(fail, "citizen: order refused", plugin:OrderImport(bot, pad, "bandage"), false)

			S.Become(bot, FACTION_MPF)
			Expect(fail, "short safe: order refused", plugin:OrderImport(bot, pad, "bandage"), false)
			Expect(fail, "short safe: nothing taken", Tokens(safeInventory), 100)
			Expect(fail, "short safe: orderer not charged instead", Tokens(inventory), 7)
			Expect(fail, "short safe: nothing queued", #pad.ixImportQueue, 0)

			ix.stack.Give(safeInventory, "token", 50)
			Expect(fail, "order: accepted", plugin:OrderImport(bot, pad, "bandage"), true)
			Expect(fail, "order: safe paid", Tokens(safeInventory), 15)
			Expect(fail, "order: orderer kept their tokens", Tokens(inventory), 7)
			Expect(fail, "order: queued on the pad", #pad.ixImportQueue, 1)

			local before = {}

			for _, v in ipairs(ents.FindByClass("ix_shipping_crate")) do before[v] = true end

			plugin:RunDeparture(pad, os.time())
			Expect(fail, "arrival: queue cleared", #pad.ixImportQueue, 0)
			Expect(fail, "arrival: safe not paid again", Tokens(safeInventory), 15)

			local arrival

			for _, v in ipairs(ents.FindByClass("ix_shipping_crate")) do
				if (!before[v] and !v:IsMarkedForDeletion()) then arrival = v end
			end

			if (!arrival) then return fail("arrival: no crate arrived (or it was instantly re-exported)") end

			defer(function()
				local arrivalInventory = arrival:GetInventory()

				if (arrivalInventory) then
					for _, item in pairs(arrivalInventory:GetItems()) do item:Remove() end
					ix.item.inventories[arrivalInventory:GetID()] = nil
				end

				if (IsValid(arrival)) then arrival:Remove() end
			end)

			Expect(fail, "arrival: sealed", arrival:GetSealed(), true)
			Expect(fail, "arrival: flagged inbound", arrival:GetInbound(), true)

			local arrivalInventory = AttachInventory(arrival, 4, 4, {isBag = true, isContainer = true, isShippingCrate = true})
			Expect(fail, "arrival: holds the ordered goods", ix.stack.Count(arrivalInventory, "bandage"), 5)

			-- An inbound crate still sitting on the pad is not re-exported by a later departure.
			plugin:RunDeparture(pad, os.time())
			Expect(fail, "arrival: stays after a second departure", arrival:IsMarkedForDeletion(), false)
			Expect(fail, "arrival: second departure pays nothing for inbound crate", Tokens(safeInventory), 15)

			-- Unsealing breaks the seal and lets a player open the crate to take the goods out.
			Expect(fail, "arrival: unseal succeeds in reach", plugin:UnsealCrate(bot, arrival), true)
			Expect(fail, "arrival: unsealed", arrival:GetSealed(), false)
			Expect(fail, "arrival: inbound cleared", arrival:GetInbound(), false)

			bot.ixNextOpen = 0
			arrival:Use(bot)
			Expect(fail, "arrival: opens once unsealed", bot.ixOpenStorage, arrivalInventory)
			ix.storage.Close(arrivalInventory, bot)
		end)
	end)
end)

GWH.Check("cityeconomy: saves round-trip station stock and config, crates, and the pad with its queue", function(fail)
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local plugin = Plugin("cityeconomy", fail)
	if (!plugin) then return end

	Scoped(function(defer)
		ResetBot(bot)
		RestoreMoney(defer, bot)
		Fresh(bot)

		local oldPluginData = table.Copy(plugin:GetData())
		local oldDispensers = ix.data.Get("rationDispensers")

		defer(function()
			plugin:SetData(oldPluginData)
			ix.data.Set("rationDispensers", oldDispensers)
		end)

		local base = bot:GetPos() + Vector(0, 300, 10)
		local dispenser, stock = NewDispenser(defer, bot)
		dispenser:SetPos(base)
		ix.stack.Give(stock, "supplements", 3)
		ix.stack.Give(stock, "token", 33)
		plugin:SetRationConfig(dispenser, {
			contents = {{uniqueID = "supplements", amount = 1}},
			tokensPerRation = 7,
			interval = 444
		})

		local crate, crateInventory = NewCrate(defer, base + Vector(60, 0, 0))
		ix.stack.Give(crateInventory, "bandage", 1)
		crate:SetSealed(true)
		crate:SetInbound(true)
		crate.ixSealer = 4242

		local pad = NewPad(defer, base + Vector(120, 0, 0))
		pad.ixNextDeparture = os.time() + 9999
		pad.ixImportQueue = {{uniqueID = "bandage", amount = 5}}

		local stockID, crateID = stock:GetID(), crateInventory:GetID()
		local dispenserPos, cratePos, padPos = dispenser:GetPos(), crate:GetPos(), pad:GetPos()

		plugin:SaveAll()
		Schema:SaveRationDispensers()

		local saved = plugin:GetData()
		local savedCrate, savedPad

		for _, v in ipairs(saved.crates or {}) do
			if (v.invID == crateID) then savedCrate = v end
		end

		for _, v in ipairs(saved.pads or {}) do
			if (v.pos == padPos) then savedPad = v end
		end

		if (!savedCrate) then return fail("save: the crate was not saved") end

		Expect(fail, "save: crate sealed", savedCrate.sealed, true)
		Expect(fail, "save: crate inbound", savedCrate.inbound, true)
		Expect(fail, "save: crate sealer", savedCrate.sealer, 4242)

		if (!savedPad) then return fail("save: the pad was not saved") end

		Expect(fail, "save: pad queue kept", savedPad.queue[1] and savedPad.queue[1].uniqueID, "bandage")

		local savedDispenser

		for _, v in ipairs(ix.data.Get("rationDispensers") or {}) do
			if (v[4] == stockID) then savedDispenser = v end
		end

		if (!savedDispenser) then return fail("save: the dispenser's stock was not saved with it") end

		Expect(fail, "save: dispenser config tokens", savedDispenser[5].tokensPerRation, 7)

		local old = {}

		for _, class in ipairs({"ix_rationdispenser", "ix_shipping_crate", "ix_depot_pad", "ix_city_safe"}) do
			for _, v in ipairs(ents.FindByClass(class)) do old[v] = true end
		end

		defer(function()
			for _, class in ipairs({"ix_rationdispenser", "ix_shipping_crate", "ix_depot_pad", "ix_city_safe"}) do
				for _, v in ipairs(ents.FindByClass(class)) do
					if (!old[v]) then
						local restoredInventory = v.GetInventory and v:GetInventory()

						if (restoredInventory) then
							for _, item in pairs(restoredInventory:GetItems()) do item:Remove() end
							ix.item.inventories[restoredInventory:GetID()] = nil
						end

						v:Remove()
					end
				end
			end
		end)

		plugin:LoadData()
		Schema:LoadRationDispensers()

		local function Restored(class, position)
			for _, v in ipairs(ents.FindByClass(class)) do
				if (!old[v] and !v:IsMarkedForDeletion() and v:GetPos():Distance(position) < 1) then
					return v
				end
			end
		end

		local restoredDispenser = Restored("ix_rationdispenser", dispenserPos)

		if (!restoredDispenser) then return fail("load: the dispenser was not restored") end

		Expect(fail, "load: dispenser config tokens", plugin:GetRationConfig(restoredDispenser).tokensPerRation, 7)
		Expect(fail, "load: dispenser config interval", plugin:GetRationConfig(restoredDispenser).interval, 444)

		if (!ix.item.inventories[stockID]) then fail("load: the dispenser's stock inventory was not restored") end

		local restoredCrate = Restored("ix_shipping_crate", cratePos)

		if (!restoredCrate) then return fail("load: the crate was not restored") end

		Expect(fail, "load: crate sealed", restoredCrate:GetSealed(), true)
		Expect(fail, "load: crate inbound", restoredCrate:GetInbound(), true)
		Expect(fail, "load: crate sealer", restoredCrate.ixSealer, 4242)

		local restoredPad = Restored("ix_depot_pad", padPos)

		if (!restoredPad) then return fail("load: the pad was not restored") end

		Expect(fail, "load: pad queue", restoredPad.ixImportQueue[1] and restoredPad.ixImportQueue[1].uniqueID, "bandage")

		if (math.abs(restoredPad.ixNextDeparture - (os.time() + 9999)) > 5) then
			fail("load: the pad's departure time was not restored")
		end

		-- A save from before stocked stations (position, angles, enabled only) loads as a
		-- fresh station on the default config.
		local legacyPos = base + Vector(300, 0, 0)

		for _, v in ipairs(ents.FindByClass("ix_rationdispenser")) do old[v] = true end

		ix.data.Set("rationDispensers", {{legacyPos, angle_zero, true}})
		Schema:LoadRationDispensers()

		local legacy = Restored("ix_rationdispenser", legacyPos)

		if (!legacy) then return fail("legacy: an old-format dispenser was not restored") end

		Expect(fail, "legacy: default tokens", plugin:GetRationConfig(legacy).tokensPerRation,
			ix.config.Get("rationTokens"))
	end)
end)

-- Physical off-map trade caches (economy 4/4).
local function NewCache(defer, position, tokens)
	local cache = ents.Create("ix_trade_cache")
	cache.ixNeedsSeed = false
	cache:SetPos(position)
	cache:Spawn()

	local inventory = AttachInventory(cache, 5, 3, {isBag = true, isContainer = true, isTradeCache = true})

	if (tokens and tokens > 0) then
		ix.stack.Give(inventory, "token", tokens)
	end

	RemoveInventoried(defer, cache, inventory)

	return cache, inventory
end

GWH.Check("cityeconomy: trade cache tables name real goods with no depot arbitrage", function(fail)
	local plugin = Plugin("cityeconomy", fail)
	if (!plugin) then return end

	local stored = scripted_ents.GetStored("ix_trade_cache")
	local cache = stored and stored.t

	if (!cache) then return fail("no ix_trade_cache entity") end

	Expect(fail, "cache: not persisted by Helix", cache.bNoPersist, true)
	Expect(fail, "cache: staff-placed", cache.AdminOnly, true)
	Expect(fail, "config: traderFundsSeed defaults positive", ix.config.Get("traderFundsSeed") > 0, true)

	local levy = math.Clamp(tonumber(ix.config.Get("depotLevy", 0.3)) or 0.3, 0, 1)

	for uniqueID, price in pairs(plugin.traderBuy) do
		local itemTable = ix.item.list[uniqueID]

		if (!itemTable) then fail("traderBuy names unknown item " .. uniqueID) end
		if (!(price > 0)) then fail("traderBuy " .. uniqueID .. " has a bad price") end

		if (itemTable and tonumber(itemTable.price) and itemTable.price > 0) then
			local depotExport = math.floor(itemTable.price * (1 - levy))

			if (price > depotExport) then
				fail("traderBuy " .. uniqueID .. " (" .. price .. ") beats depot export (" .. depotExport .. ")")
			end
		end

		if (plugin.traderSell[uniqueID] and price >= plugin.traderSell[uniqueID]) then
			fail("traderBuy " .. uniqueID .. " (" .. price .. ") is not below traderSell (" .. plugin.traderSell[uniqueID] .. ")")
		end
	end

	for uniqueID, price in pairs(plugin.traderSell) do
		local itemTable = ix.item.list[uniqueID]

		if (!itemTable) then fail("traderSell names unknown item " .. uniqueID) end
		if (!(price > 0)) then fail("traderSell " .. uniqueID .. " has a bad price") end
		if (itemTable and price < (itemTable.price or 0)) then
			fail("traderSell " .. uniqueID .. " undercuts its ITEM.price")
		end
	end
end)

GWH.Check("cityeconomy: trade caches move physical tokens on sell and buy, refuse short and out of reach", function(fail)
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

		S.Become(bot, FACTION_CITIZEN)

		local base = bot:GetPos()
		local cache, cacheInventory = NewCache(defer, base + Vector(60, 0, 10), 100)
		local far, farInventory = NewCache(defer, base + Vector(2000, 0, 10), 100)

		local unit = ix.stack.GetTradeAmount("metal_scrap")
		local pay = math.floor(plugin.traderBuy.metal_scrap * unit)

		ix.stack.Give(inventory, "metal_scrap", unit * 2)
		character:SetMoney(50)

		-- Selling moves physical tokens out of this cache's inventory into the seller's pockets.
		local ok = plugin:SellToTrader(bot, cache, "metal_scrap")
		Expect(fail, "sell: succeeded", ok, true)
		Expect(fail, "sell: seller tokens", Tokens(inventory), 50 + pay)
		Expect(fail, "sell: cache physical tokens", Tokens(cacheInventory), 100 - pay)
		Expect(fail, "sell: GetCacheTokens matches inventory", plugin:GetCacheTokens(cache), 100 - pay)
		Expect(fail, "sell: scrap taken", ix.stack.Count(inventory, "metal_scrap"), unit)

		-- Short physical pool refuses whole: nothing taken, no tokens moved.
		local dropTo = pay - 1
		ix.stack.Take(cacheInventory, "token", Tokens(cacheInventory) - dropTo)
		Expect(fail, "short: refused", plugin:SellToTrader(bot, cache, "metal_scrap"), false)
		Expect(fail, "short: seller tokens kept", Tokens(inventory), 50 + pay)
		Expect(fail, "short: cache tokens kept", Tokens(cacheInventory), dropTo)
		Expect(fail, "short: scrap kept", ix.stack.Count(inventory, "metal_scrap"), unit)

		-- Buying moves physical tokens from the buyer into this cache's inventory.
		local buyCost = math.floor(plugin.traderSell.duct_tape * ix.stack.GetTradeAmount("duct_tape"))
		local beforePlayer = Tokens(inventory)
		local beforeCache = Tokens(cacheInventory)

		Expect(fail, "buy: succeeded", plugin:BuyFromTrader(bot, cache, "duct_tape"), true)
		Expect(fail, "buy: buyer tokens debited", Tokens(inventory), beforePlayer - buyCost)
		Expect(fail, "buy: cache tokens credited", Tokens(cacheInventory), beforeCache + buyCost)
		Expect(fail, "buy: item received", ix.stack.Count(inventory, "duct_tape") > 0, true)

		-- Out of reach is refused silently; nothing moves.
		local moneyNow = Tokens(inventory)
		Expect(fail, "far: sell refused", plugin:SellToTrader(bot, far, "metal_scrap"), false)
		Expect(fail, "far: buy refused", plugin:BuyFromTrader(bot, far, "duct_tape"), false)
		Expect(fail, "far: player tokens untouched", Tokens(inventory), moneyNow)
		Expect(fail, "far: far cache tokens untouched", Tokens(farInventory), 100)

		-- Citizens cannot open the cache's container inventory directly.
		Expect(fail, "citizen: stock open refused", plugin:OpenCacheStock(bot, cache), false)
		Expect(fail, "citizen: no storage opened", bot.ixOpenStorage, nil)
	end)
end)

GWH.Check("cityeconomy: trade caches seed physical tokens once and round-trip through save and load", function(fail)
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local plugin = Plugin("cityeconomy", fail)
	if (!plugin) then return end

	Scoped(function(defer)
		ResetBot(bot)
		RestoreMoney(defer, bot)
		Fresh(bot)

		local oldPluginData = table.Copy(plugin:GetData())

		defer(function()
			plugin:SetData(oldPluginData)
		end)

		local base = bot:GetPos() + Vector(0, 420, 10)

		-- A newly placed cache gets traderFundsSeed physical tokens once when its inventory attaches.
		WithConfig({traderFundsSeed = 345}, function()
			local seeded = ents.Create("ix_trade_cache")
			seeded:SetPos(base)
			seeded:Spawn()

			local seededInventory = AttachInventory(seeded, 5, 3, {isBag = true, isContainer = true, isTradeCache = true})
			RemoveInventoried(defer, seeded, seededInventory)

			Expect(fail, "seed: physical tokens placed", Tokens(seededInventory), 345)
			Expect(fail, "seed: second SeedCache is a no-op", plugin:SeedCache(seeded), 0)
			Expect(fail, "seed: still 345", Tokens(seededInventory), 345)
		end)

		local cachePos = base + Vector(80, 0, 0)
		local _, cacheInventory = NewCache(defer, cachePos, 777)
		local cacheID = cacheInventory:GetID()

		plugin:SaveAll()

		local saved = plugin:GetData()
		local savedCache

		for _, v in ipairs(saved.caches or {}) do
			if (v.invID == cacheID) then savedCache = v end
		end

		if (!savedCache) then return fail("save: the trade cache was not saved") end

		local old = {}

		for _, class in ipairs({"ix_city_safe", "ix_shipping_crate", "ix_depot_pad", "ix_trade_cache"}) do
			for _, v in ipairs(ents.FindByClass(class)) do old[v] = true end
		end

		defer(function()
			for _, class in ipairs({"ix_city_safe", "ix_shipping_crate", "ix_depot_pad", "ix_trade_cache"}) do
				for _, v in ipairs(ents.FindByClass(class)) do
					if (!old[v]) then
						local restoredInventory = v.GetInventory and v:GetInventory()

						if (restoredInventory) then
							for _, item in pairs(restoredInventory:GetItems()) do item:Remove() end
							ix.item.inventories[restoredInventory:GetID()] = nil
						end

						v:Remove()
					end
				end
			end
		end)

		plugin:LoadData()

		local restored

		for _, v in ipairs(ents.FindByClass("ix_trade_cache")) do
			if (!old[v] and !v:IsMarkedForDeletion() and v:GetPos():Distance(cachePos) < 1) then
				restored = v
			end
		end

		if (!restored) then return fail("load: the trade cache was not restored") end

		Expect(fail, "load: restored cache does not re-seed", restored.ixNeedsSeed, false)

		if (!ix.item.inventories[cacheID]) then fail("load: the trade cache's inventory was not restored") end
	end)
end)
