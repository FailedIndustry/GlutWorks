-- Shared helpers for the check files, on GWH.Lib. This file sorts first and registers no checks; each check
-- file takes what it uses as locals at the top (`local Scoped, Replace = Lib.Scoped, Lib.Replace`). Do not
-- call the alias `L`: that is Helix's global localisation function, which S.Notices uses.
-- Choosing between the near-twins:
--   Scoped / ScopedLenient     a cleanup that errors fails the check / is only printed.
--   ResetBot / ResetBotFully   back on its feet, alive, full health / that, and also untied, out of god mode,
--                              and deathTime cleared.
--   Fill / FillAll (40_stacking.lua)  fill until `leave` cells are free / until nothing more fits.
--   Receive / ReceiveReads     run a receiver function with values in read order / look a receiver up by
--                              name, with a list of values per net.Read* function.
--   ReceiveWire (with Wire)    a receiver by name, fed a message laid out as the client's net.Write* calls
--                              would lay it out: for receivers that read tables or typed values.
--   S.Target / S.ReviewTarget  two different second bots ("GWH Target" / "GWH Review"); each group of
--                              checks keeps to its own so neither sees the other's leftovers.
--   S.Snapshot / S.SnapshotWithFlags  the character's faction, name, model, money and usergroup / that
--                              and its flags; restore with the matching S.Restore / S.RestoreWithFlags.
--   OtherBot (here) is the shared "GWH Hygiene" bot; 40_stacking.lua has its own OtherBot ("GWH Stacking").
-- Nothing here keeps state between calls except the bots (found by flag or GWH field) and NewCharacter's
-- ID counter; the helpers that replace functions (Replace, Capture, S.Net, S.Notices, ReceiveReads) put
-- them back before they return.

GWH.Lib = {}

local Lib = GWH.Lib

-- Runs fn(defer); every function passed to defer runs afterwards in reverse order, even if fn threw.
-- A cleanup that errors fails the check (its error is raised once the other cleanups have run).
local function Scoped(fn)
	local cleanups = {}
	local ok, result = xpcall(fn, debug.traceback, function(cleanup)
		cleanups[#cleanups + 1] = cleanup
	end)

	for i = #cleanups, 1, -1 do
		local bCleaned, fault = xpcall(cleanups[i], debug.traceback)

		if (!bCleaned and ok) then
			ok, result = false, fault
		end
	end

	if (!ok) then error(result, 0) end

	return result
end

-- Like Scoped, but a cleanup that errors is printed with ErrorNoHalt and does not fail the check.
local function ScopedLenient(fn)
	local deferred = {}
	local ok, result = xpcall(fn, debug.traceback, function(cleanup)
		deferred[#deferred + 1] = cleanup
	end)

	for i = #deferred, 1, -1 do
		local bCleaned, err = pcall(deferred[i])

		if (!bCleaned) then ErrorNoHalt("check cleanup: " .. tostring(err) .. "\n") end
	end

	if (!ok) then error(result, 0) end

	return result
end

-- Sets target[key] = value inside a Scoped block and puts the original back when it ends.
local function Replace(defer, target, key, value)
	local original = target[key]
	target[key] = value
	defer(function() target[key] = original end)
end

-- Calls a net receiver function as though `client` had sent `values`, in read order (ReadEntity, ReadUInt,
-- ReadString, ReadTable).
local function Receive(receiver, client, values)
	Scoped(function(defer)
		local index = 0

		for _, name in ipairs({"ReadEntity", "ReadUInt", "ReadString", "ReadTable"}) do
			Replace(defer, net, name, function()
				index = index + 1
				return values[index]
			end)
		end

		receiver(0, client)
	end)
end

-- Calls the net receiver registered as `name` as though client had sent it. reads maps a net.Read* name
-- to the values it returns in order, e.g. {ReadUInt = {id}, ReadString = {"1"}}.
local function ReceiveReads(name, client, reads)
	local receiver = net.Receivers[name:lower()]

	if (!receiver) then
		error("no net receiver " .. name, 2)
	end

	Scoped(function(defer)
		for readName, values in pairs(reads) do
			local index = 0

			Replace(defer, net, readName, function()
				index = index + 1
				return values[index]
			end)
		end

		receiver(0, client)
	end)
end

-- A message as a client's net.Write* calls lay it out, for ReceiveWire: Wire():String("Drink"):UInt(5):Table({}).
-- Type and Table write what net.WriteType and net.WriteTable would, type tags included, so the receiver's own
-- net.ReadTable or net.ReadType (or Helix's ix.util.ReadClientType) decodes it as it would a real message; Type
-- also writes what a modified client could, such as an entity or a table nested without end.
local function Wire()
	local wire = {stream = {}}

	local function Put(read, value)
		wire.stream[#wire.stream + 1] = {read, value}
		return wire
	end

	function wire:UInt(value) return Put("ReadUInt", value) end
	function wire:String(value) return Put("ReadString", value) end
	function wire:Bool(value) return Put("ReadBool", value) end
	function wire:Double(value) return Put("ReadDouble", value) end
	function wire:Entity(value) return Put("ReadEntity", value) end

	function wire:Type(value)
		if (value == nil) then
			return self:UInt(TYPE_NIL)
		elseif (isbool(value)) then
			return self:UInt(TYPE_BOOL):Bool(value)
		elseif (isnumber(value)) then
			return self:UInt(TYPE_NUMBER):Double(value)
		elseif (isstring(value)) then
			return self:UInt(TYPE_STRING):String(value)
		elseif (isentity(value)) then
			return self:UInt(TYPE_ENTITY):Entity(value)
		elseif (istable(value)) then
			return self:UInt(TYPE_TABLE):Table(value)
		end

		error("Wire can't write a " .. type(value))
	end

	function wire:Table(value)
		for k, v in pairs(value) do
			self:Type(k)
			self:Type(v)
		end

		return self:UInt(TYPE_NIL)
	end

	return wire
end

-- Calls the net receiver registered as `name` as though client had sent `wire` (from Wire). Only the primitive reads
-- are replaced, each taking the next thing written and failing the check if it was written by another kind of
-- write; past the end they return what net does (0, "", false).
local function ReceiveWire(name, client, wire)
	local receiver = net.Receivers[name:lower()]

	if (!receiver) then
		error("no net receiver " .. name, 2)
	end

	local empty = {ReadUInt = 0, ReadString = "", ReadBool = false, ReadDouble = 0}

	Scoped(function(defer)
		local index = 0

		for _, readName in ipairs({"ReadUInt", "ReadString", "ReadBool", "ReadDouble", "ReadEntity"}) do
			Replace(defer, net, readName, function()
				index = index + 1

				local entry = wire.stream[index]

				if (!entry) then
					return empty[readName]
				end

				if (entry[1] != readName) then
					error(name .. " read " .. readName .. " where the client wrote " .. entry[1], 0)
				end

				return entry[2]
			end)
		end

		receiver(0, client)
	end)
end

-- The plugin with this unique ID, or nil after reporting it as missing through fail.
local function Plugin(uniqueID, fail)
	local plugin = ix.plugin.list[uniqueID]

	if (!plugin) then
		fail(uniqueID .. " is not loaded")
	end

	return plugin
end

-- Sets configs for the duration of `fn` and puts the old values back even if it errors.
local function WithConfig(values, fn)
	local old = {}

	for k, v in pairs(values) do
		old[k] = ix.config.Get(k)
		ix.config.Set(k, v)
	end

	local ok, err = pcall(fn)

	for k, v in pairs(old) do
		ix.config.Set(k, v)
	end

	if (!ok) then error(err, 0) end
end

-- Removes every item of this kind from the inventory.
local function RemoveAll(inventory, uniqueID)
	for _, v in pairs(inventory:GetItemsByUniqueID(uniqueID)) do
		v:Remove()
	end
end

-- Entities of this class that are not already being removed (Remove only takes effect at the end of the
-- tick, and all checks run in one tick).
local function Live(class)
	local result = {}

	for _, v in ipairs(ents.FindByClass(class)) do
		if (!v:IsMarkedForDeletion()) then
			result[#result + 1] = v
		end
	end

	return result
end

-- Whether a notice list (from S.Notices) holds one containing text, ignoring case.
local function HasNotice(notices, text)
	for _, v in ipairs(notices) do
		if (string.find(string.lower(v), string.lower(text), 1, true)) then return true end
	end

	return false
end

-- Gets the bot back on its feet: alive, not ragdolled, full health, no armour, standing still.
local function ResetBot(bot)
	if (!bot:Alive()) then
		bot:Spawn()
	end

	if (IsValid(bot.ixRagdoll)) then
		bot.ixRagdoll.ixWeapons = nil
		bot:SetRagdolled(false)
	end

	bot.ixRagdoll = nil
	bot.ixKnockoutGrace = nil
	bot:SetHealth(100)
	bot:SetArmor(0)

	-- Engine bots run about on their own, and getting up hands back the ragdoll's velocity. The
	-- checks run within one tick, so this holds for the rest of the check.
	bot:SetLocalVelocity(vector_origin)
end

-- Moves every loose entity (items, and anything with physics) within 200 units of the bot's eyes, other than
-- `keep`, 4000 units up. Earlier checks leave items, props, weapons and corpses around the spawn point until
-- the next tick (entities removed in this tick still exist), and one on the bot's use line becomes its engine
-- use entity, which makes Helix refuse to take or act on any other world item (PerformInventoryAction, and the
-- pickup a Use press runs).
local function ClearAround(bot, keep)
	for _, entity in ipairs(ents.FindInSphere(bot:GetShootPos(), 200)) do
		if (entity != keep and entity != bot and entity:GetOwner() != bot and !entity:IsPlayer() and
			(entity:GetClass() == "ix_item" or IsValid(entity:GetPhysicsObject()))) then
			entity:SetPos(entity:GetPos() + Vector(0, 0, 4000))
		end
	end
end

-- Whether something solid other than the bot (and the weapons it holds) is within 96 units of a spot: another
-- player, or a leftover item, weapon or prop. Entities removed earlier in the run are still there until the
-- tick ends, such as the weapons 30_compat.lua gives and strips where the bot first spawned.
local function Occupied(bot, position)
	for _, entity in ipairs(ents.FindInSphere(position + Vector(0, 0, 36), 96)) do
		if (entity != bot and !(entity:GetOwner() == bot and !entity:IsMarkedForDeletion())) then
			if (entity:IsPlayer() or entity:IsWeapon() or entity:GetClass() == "ix_item" or IsValid(entity:GetPhysicsObject())) then
				return true
			end
		end
	end

	return false
end

-- Puts the bot on a spawn point, standing still: bots drift (on gm_construct they end up in the pond), so
-- checks that need open floor around the bot start from one. The first spawn point with nothing around it
-- (Occupied) is used: the extra bots spawn on random ones, and a bot put inside another player or a leftover
-- weapon has every trace from its eyes start in it.
-- The spawn point a fixture stands on, if any: one where its box (turned with it) overlaps a standing
-- player's (32 by 32 by 72). A player spawning there would be stuck inside it.
local function SpawnPointUnder(fixture)
	local low, high

	for _, x in ipairs({fixture:OBBMins().x, fixture:OBBMaxs().x}) do
		for _, y in ipairs({fixture:OBBMins().y, fixture:OBBMaxs().y}) do
			for _, z in ipairs({fixture:OBBMins().z, fixture:OBBMaxs().z}) do
				local corner = fixture:LocalToWorld(Vector(x, y, z))

				low = low and Vector(math.min(low.x, corner.x), math.min(low.y, corner.y), math.min(low.z, corner.z)) or corner
				high = high and Vector(math.max(high.x, corner.x), math.max(high.y, corner.y), math.max(high.z, corner.z)) or corner
			end
		end
	end

	for _, spawn in ipairs(ents.FindByClass("info_player_start")) do
		local feet = spawn:GetPos()

		if (feet.x - 16 < high.x and feet.x + 16 > low.x and feet.y - 16 < high.y and feet.y + 16 > low.y
			and feet.z < high.z and feet.z + 72 > low.z) then
			return feet
		end
	end
end

local function StandOnSpawn(bot)
	local spawns = ents.FindByClass("info_player_start")

	if (#spawns == 0) then spawns = ents.FindByClass("info_player_*") end

	-- Extra test bots can fill every spawn. Also try level floor beside each spawn
	-- before falling back to the map's first one.
	local feet
	for _, offset in ipairs({vector_origin, Vector(192, 0, 0), Vector(-192, 0, 0), Vector(0, 192, 0), Vector(0, -192, 0)}) do
		for _, spawn in ipairs(spawns) do
			local spot = spawn:GetPos() + offset
			local floor = util.TraceHull({
				start = spot + Vector(0, 0, 32), endpos = spot - Vector(0, 0, 64),
				mins = bot:OBBMins(), maxs = bot:OBBMaxs(), filter = bot, mask = MASK_PLAYERSOLID
			})
			if (floor.HitWorld and !floor.StartSolid and floor.HitNormal.z > 0.9 and !Occupied(bot, floor.HitPos)) then
				feet = floor.HitPos
				break
			end
		end
		if (feet) then break end
	end

	if (feet or IsValid(spawns[1])) then
		bot:SetPos(feet or spawns[1]:GetPos())
		bot:SetVelocity(-bot:GetVelocity())
	end
end

-- Like ResetBot, and also unties the bot, ends god mode and clears deathTime.
local function ResetBotFully(bot)
	if (!bot:Alive()) then
		bot:Spawn()
	end

	if (bot:IsRestricted()) then
		bot:SetRestricted(false)
	end

	if (IsValid(bot.ixRagdoll)) then
		bot.ixRagdoll.ixWeapons = nil
		bot:SetRagdolled(false)
	end

	if (bot:HasGodMode()) then
		bot:GodDisable()
	end

	bot.ixRagdoll = nil
	bot.ixKnockoutGrace = nil
	bot:SetNetVar("deathTime", nil)
	bot:SetHealth(100)
	bot:SetArmor(0)
	bot:SetLocalVelocity(vector_origin)
end

-- A second player, for "someone else" ("GWH Hygiene", kept in GWH.hygieneBot). Bot characters are created
-- during the join itself. 90_teardown.lua kicks it.
local function OtherBot()
	if (!IsValid(GWH.hygieneBot)) then
		GWH.hygieneBot = player.CreateNextBot("GWH Hygiene")
	end

	local bot = GWH.hygieneBot

	if (!IsValid(bot) or !bot:GetCharacter()) then
		error("could not create a second bot with a character")
	end

	return bot
end

-- Stand-in characters get IDs from 900000001 up, counted across every check that makes them.
local standInCharacterID = 900000000

-- A new, unsaved character for client in its current faction, with its own inventory, loaded but not
-- switched to (see Switch).
local function NewCharacter(client)
	standInCharacterID = standInCharacterID + 1

	local current = client:GetCharacter()
	local id = standInCharacterID
	local character = ix.char.New({
		name = "Hygiene " .. id,
		faction = ix.faction.indices[current:GetFaction()].uniqueID,
		model = current:GetModel()
	}, id, client, client:SteamID64())
	character.isBot = true

	local inventory = ix.inventory.Create(ix.config.Get("inventoryWidth"), ix.config.Get("inventoryHeight"), id)
	inventory:SetOwner(id)
	inventory.noSave = true
	character.vars.inv = {inventory}
	ix.char.loaded[id] = character

	return character
end

-- Switches client to character with the same steps as Helix's ixCharacterChoose receiver. The character is
-- changed even if a hook throws.
local function Switch(client, character)
	local previous = client:GetCharacter()
	local bBefore, beforeFault = xpcall(hook.Run, debug.traceback, "PrePlayerLoadedCharacter", client, character, previous)

	character:Setup(true)
	client:Spawn()
	hook.Run("PlayerLoadedCharacter", client, character, previous)

	if (!bBefore) then error(beforeFault, 0) end
end

-- Adds one item to the inventory and returns the new instance; errors if it does not fit.
local function GiveItem(inventory, uniqueID)
	local before = {}

	for item in inventory:Iter() do before[item.id] = true end

	local x, fault = inventory:Add(uniqueID)

	if (!x) then error("could not add " .. uniqueID .. ": " .. tostring(fault)) end

	for item in inventory:Iter() do
		if (!before[item.id] and item.uniqueID == uniqueID) then return item end
	end

	error(uniqueID .. " was added but is not in the inventory")
end

-- The ix_item entities that exist now, as a set, for NewItemEntities.
local function ItemEntities()
	local result = {}

	for _, v in ipairs(ents.FindByClass("ix_item")) do result[v] = true end

	return result
end

-- The ix_item entities that were not in `before` (from ItemEntities).
local function NewItemEntities(before)
	local result = {}

	for _, v in ipairs(ents.FindByClass("ix_item")) do
		if (!before[v]) then result[#result + 1] = v end
	end

	return result
end

-- Item kinds the stacking and crafting checks use.
local FILLER = "iron3_junk" -- 1x1, not stackable, not used by any recipe
local SCRAP = "metal_scrap" -- resource: kg, 0.1 steps, limit 20
local COAL = "coal" -- resource: kg, 0.1 steps

-- The bot's character inventory.
local function Inventory(bot)
	return bot:GetCharacter():GetInventory()
end

-- Empties the bot's inventory (and slots reserved by pending inserts) and returns it.
local function Fresh(bot)
	local inventory = Inventory(bot)

	for _, item in pairs(inventory:GetItems()) do
		item:Remove()
	end

	for x = 1, inventory.w do
		for y = 1, inventory.h do
			if (inventory.slots[x] and inventory.slots[x][y] == true) then
				inventory.slots[x][y] = nil
			end
		end
	end

	return inventory
end

-- Number of free cells in the inventory.
local function FreeCells(inventory)
	local free = 0

	for x = 1, inventory.w do
		for y = 1, inventory.h do
			if (!(inventory.slots[x] and inventory.slots[x][y])) then
				free = free + 1
			end
		end
	end

	return free
end

-- Fills the inventory with 1x1 filler until only `leave` cells are free (leave is required).
local function Fill(inventory, leave)
	while (FreeCells(inventory) > leave) do
		if (!ix.stack.StockAdd(inventory, FILLER, 1)) then
			break
		end
	end
end

-- One new stack with an exact stored quantity, bypassing merging and the limit.
local function NewStack(inventory, uniqueID, quantity)
	local before = {}

	for _, item in ipairs(ix.stack.GetStacks(inventory, uniqueID)) do
		before[item:GetID()] = true
	end

	ix.stack.StockAdd(inventory, uniqueID, 1, ix.stack.IsStackable(uniqueID) and {quantity = quantity} or nil)

	for _, item in ipairs(ix.stack.GetStacks(inventory, uniqueID)) do
		if (!before[item:GetID()]) then
			return item
		end
	end
end

-- The stored quantities of this kind's stacks, largest first, as "20,3.5".
local function Quantities(inventory, uniqueID)
	local list = {}

	for _, item in ipairs(ix.stack.GetStacks(inventory, uniqueID)) do
		list[#list + 1] = item:GetData("quantity", 1)
	end

	table.sort(list, function(a, b) return a > b end)

	return table.concat(list, ",")
end

-- fail(label: expected X, got Y) unless actual == expected.
local function Expect(fail, label, actual, expected)
	if (actual != expected) then
		fail(label .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
	end
end

-- Records the localized notices, plain notices, net messages and log entries sent to client while fn
-- runs; returns them as strings (notices and nets comma separated, texts separated by " | ").
local function Capture(client, fn)
	local seen = {notices = {}, texts = {}, nets = {}, logs = {}}

	Scoped(function(defer)
		local notifyLocalized, notify = ix.util.NotifyLocalized, ix.util.Notify
		local start, logAdd = net.Start, ix.log.Add

		Replace(defer, ix.util, "NotifyLocalized", function(message, recipient, ...)
			if (recipient == client) then seen.notices[#seen.notices + 1] = message end
			return notifyLocalized(message, recipient, ...)
		end)
		Replace(defer, ix.util, "Notify", function(message, recipient)
			if (recipient == client) then seen.texts[#seen.texts + 1] = message end
			return notify(message, recipient)
		end)
		Replace(defer, net, "Start", function(name, ...)
			seen.nets[#seen.nets + 1] = name
			return start(name, ...)
		end)
		Replace(defer, ix.log, "Add", function(logClient, logType, ...)
			seen.logs[#seen.logs + 1] = logType
			return logAdd(logClient, logType, ...)
		end)

		fn()
	end)

	seen.notices = table.concat(seen.notices, ",")
	seen.texts = table.concat(seen.texts, " | ")
	seen.nets = table.concat(seen.nets, ",")
	seen.logs = table.concat(seen.logs, ",")

	return seen
end

-- Answers a split prompt through the ixStackSplit receiver, clearing the rate limit first.
local function Split(bot, item, text)
	bot.ixStackSplitNext = nil
	ReceiveReads("ixStackSplit", bot, {ReadUInt = {item:GetID()}, ReadString = {text}})
end

Lib.Scoped = Scoped
Lib.ScopedLenient = ScopedLenient
Lib.Replace = Replace
Lib.Receive = Receive
Lib.ReceiveReads = ReceiveReads
Lib.Wire = Wire
Lib.ReceiveWire = ReceiveWire
Lib.Plugin = Plugin
Lib.WithConfig = WithConfig
Lib.RemoveAll = RemoveAll
Lib.Live = Live
Lib.HasNotice = HasNotice
Lib.ResetBot = ResetBot
Lib.ResetBotFully = ResetBotFully
Lib.ClearAround = ClearAround
Lib.StandOnSpawn = StandOnSpawn
Lib.SpawnPointUnder = SpawnPointUnder
Lib.OtherBot = OtherBot
Lib.NewCharacter = NewCharacter
Lib.Switch = Switch
Lib.GiveItem = GiveItem
Lib.ItemEntities = ItemEntities
Lib.NewItemEntities = NewItemEntities
Lib.Inventory = Inventory
Lib.Fresh = Fresh
Lib.FreeCells = FreeCells
Lib.Fill = Fill
Lib.NewStack = NewStack
Lib.Quantities = Quantities
Lib.Expect = Expect
Lib.Capture = Capture
Lib.Split = Split
Lib.FILLER = FILLER
Lib.SCRAP = SCRAP
Lib.COAL = COAL

--- A table for a file's `S` helpers: local S = Lib.NewS(). It looks up the shared S functions below, and
-- functions a file defines on it (function S.Sent) stay in that file.
local SHARED = {}

function Lib.NewS()
	return setmetatable({}, {__index = SHARED})
end

local S = SHARED

-- A second bot ("GWH Target") to act as the target of another player's actions, found by its flag.
-- The uniforms check in 60_schema.lua kicks it.
function S.Target()
	for _, v in ipairs(player.GetBots()) do
		if (v.gwhSchemaTarget and v:GetCharacter()) then return v end
	end

	local bot = player.CreateNextBot("GWH Target")

	if (IsValid(bot)) then
		bot.gwhSchemaTarget = true
		return bot:GetCharacter() and bot
	end
end

-- Another second bot ("GWH Review"), kept apart from S.Target's. The map cleanup check in
-- 60_schema.lua kicks it.
function S.ReviewTarget()
	for _, v in ipairs(player.GetBots()) do
		if (v.gwhReviewTarget and v:GetCharacter()) then return v end
	end

	local bot = player.CreateNextBot("GWH Review")

	if (IsValid(bot)) then
		bot.gwhReviewTarget = true
		return bot:GetCharacter() and bot
	end
end

-- Puts the client's character in a faction, and under a name when given.
function S.Become(client, faction, name)
	local character = client:GetCharacter()

	if (character:GetFaction() != faction) then
		character:SetFaction(faction)
	end

	client:SetTeam(faction)

	if (name and character:GetName() != name) then
		character:SetName(name)
	end
end

-- Faction, name, model, usergroup, money and class, for S.Restore (which does not restore class).
function S.Snapshot(client)
	local character = client:GetCharacter()

	return {
		faction = character:GetFaction(),
		name = character:GetName(),
		model = character:GetModel(),
		usergroup = client:GetUserGroup(),
		money = character:GetMoney(),
		class = character:GetClass()
	}
end

-- Puts back what S.Snapshot recorded.
function S.Restore(client, state)
	if (!IsValid(client) or !client:GetCharacter()) then return end

	local character = client:GetCharacter()

	S.Become(client, state.faction, state.name)
	character:SetModel(state.model)
	character:SetMoney(state.money)
	client:SetUserGroup(state.usergroup)
end

-- Faction, name, model, usergroup, money and flags, for S.RestoreWithFlags.
function S.SnapshotWithFlags(client)
	local character = client:GetCharacter()

	return {
		faction = character:GetFaction(),
		name = character:GetName(),
		model = character:GetModel(),
		usergroup = client:GetUserGroup(),
		money = character:GetMoney(),
		flags = character:GetFlags()
	}
end

-- Puts back what S.SnapshotWithFlags recorded, flags included.
function S.RestoreWithFlags(client, state)
	if (!IsValid(client) or !client:GetCharacter()) then return end

	local character = client:GetCharacter()

	S.Become(client, state.faction, state.name)
	character:SetModel(state.model)
	character:SetMoney(state.money)
	character:SetFlags(state.flags)
	client:SetUserGroup(state.usergroup)
end

-- Runs a net.Receive callback with `values` as the message contents, in read order.
function S.Net(name, sender, values)
	local receiver = net.Receivers[string.lower(name)]
	if (!receiver) then error("no net receiver " .. name) end

	local index = 0
	local originals = {}

	for _, fn in ipairs({"ReadString", "ReadUInt", "ReadInt", "ReadEntity", "ReadBool", "ReadTable", "ReadFloat", "ReadType"}) do
		originals[fn] = net[fn]
		net[fn] = function()
			index = index + 1
			return values[index]
		end
	end

	local ok, err = pcall(receiver, 0, sender)

	for k, v in pairs(originals) do net[k] = v end

	if (!ok) then error(err, 0) end
end

-- Runs a netstream hook as though sender had sent the arguments.
function S.Stream(name, sender, ...)
	local callback = netstream.stored[name]
	if (!callback) then error("no netstream hook " .. name) end

	callback(sender, ...)
end

-- Runs a chat command as the client, clearing the command cooldown first.
function S.Command(client, text)
	client.ixCommandCooldown = nil
	ix.command.Parse(client, text)
end

-- How much of an item the inventory holds (ix.stack.Count when stacking is loaded).
function S.Count(inventory, uniqueID)
	if (ix.stack and ix.stack.Count) then
		return ix.stack.Count(inventory, uniqueID)
	end

	return table.Count(inventory:GetItemsByUniqueID(uniqueID, true) or {})
end

-- Removes every item of this kind from the inventory.
function S.RemoveAll(inventory, uniqueID)
	for _, item in pairs(inventory:GetItemsByUniqueID(uniqueID, true) or {}) do
		item:Remove()
	end
end

-- Errors raised while fn ran, from pcall and the harness's OnLuaError log.
function S.Errors(fn)
	local before = #GWH.errors
	local ok, err = pcall(fn)
	local errors = {}

	if (!ok) then errors[#errors + 1] = tostring(err) end

	for i = before + 1, #GWH.errors do
		errors[#errors + 1] = GWH.errors[i].error
	end

	return errors
end

-- Notices sent to client while fn ran, as text.
function S.Notices(client, fn)
	local meta = FindMetaTable("Player")
	local notify, localized = meta.Notify, meta.NotifyLocalized
	local notices = {}

	meta.Notify = function(self, message, ...)
		if (self == client) then notices[#notices + 1] = tostring(message) end
		return notify(self, message, ...)
	end

	meta.NotifyLocalized = function(self, message, ...)
		if (self == client) then notices[#notices + 1] = L(message, self, ...) end
		return localized(self, message, ...)
	end

	local ok, err = pcall(fn)
	meta.Notify, meta.NotifyLocalized = notify, localized

	if (!ok) then error(err, 0) end

	return notices
end

-- ------------------------------------------------------------------ datanet

-- What the datanet checks share (57_datanet.lua, and a file per layer after it), on Lib.Datanet. Each check
-- runs in one tick, where Remove only takes effect at the end and timers never fire: a removed device is taken
-- out at once with the datanet's own EntityRemoved handler (RemoveNow), and segments are worked out by calling
-- RecomputeTopology rather than waiting for its timer.
do
	-- Takes a device out of the network now, as the end of the tick will: its session goes, and the datanet's own
	-- EntityRemoved handler drops it from the devices and drops its cables. The handler does nothing a second time,
	-- when the entity really goes.
	local function RemoveNow(entity)
		if (!IsValid(entity)) then
			return
		end

		local removed = hook.GetTable().EntityRemoved and hook.GetTable().EntityRemoved.ixDatanetDevices

		ix.datanet.sessions[entity] = nil

		if (removed) then
			removed(entity)
		end

		SafeRemoveEntity(entity)
	end

	-- Registered first, so it runs last: once every device a check placed is gone, the radio links and segments are
	-- worked out again, so the next check starts from what really stands.
	local function Tidy(defer)
		defer(function()
			ix.datanet.ScanRadio()
			ix.datanet.RecomputeTopology()
		end)
	end

	-- The way from the bot with the most open floor: the first yaw along which a hull as wide as the devices' spread
	-- runs `room` units without touching anything, else one a player fits along, else straight on.
	local function OpenYaw(bot, room)
		local origin = bot:GetPos() + Vector(0, 0, 8)

		for _, half in ipairs({40, 16}) do
			for _, yaw in ipairs({0, 90, -90, 180, 45, -45, 135, -135}) do
				local trace = util.TraceHull({
					start = origin, endpos = origin + Angle(0, yaw, 0):Forward() * room,
					mins = Vector(-half, -half, 0), maxs = Vector(half, half, 48), filter = bot, mask = MASK_PLAYERSOLID
				})

				if (!trace.Hit and !trace.StartSolid) then
					return yaw
				end
			end
		end

		return 0
	end

	-- The consoles, locks and hub need a clear patch wider than a player's hull.
	-- Avoid testing at the edge of a spawn platform or inside another bot.
	local function StandOnDeviceFloor(bot)
		for _, spawn in ipairs(ents.FindByClass("info_player_start")) do
			for _, offset in ipairs({Vector(-512, 0, 0), Vector(0, 512, 0), Vector(512, 0, 0), Vector(0, -512, 0)}) do
				local start = spawn:GetPos() + offset + Vector(0, 0, 96)
				local floor = util.TraceHull({start = start, endpos = start - Vector(0, 0, 256),
					mins = Vector(-128, -128, 0), maxs = Vector(128, 128, 80), filter = bot, mask = MASK_PLAYERSOLID})

				if (floor.HitWorld and !floor.StartSolid and floor.HitNormal.z > 0.99) then
					local center = util.TraceLine({start = floor.HitPos + Vector(0, 0, 4),
						endpos = floor.HitPos - Vector(0, 0, 4), mask = MASK_SOLID_BRUSHONLY})
					if (center.HitWorld and !center.StartSolid) then
						bot:SetPos(center.HitPos + Vector(0, 0, 1))
						bot:SetLocalVelocity(vector_origin)
						return
					end
				end
			end
		end
		Lib.StandOnSpawn(bot)
	end

	-- The bot on a spawn point, on its feet, unfrozen, empty-handed, running no cable, facing open floor level.
	-- Returns the yaw it faces; everything is put back when the check ends.
	local function Ready(defer, bot)
		local home, facing = bot:GetPos(), bot:EyeAngles()

		defer(function()
			bot:SetPos(home)
			bot:SetEyeAngles(facing)
		end)

		defer(function()
			Lib.ResetBotFully(bot)
			Fresh(bot)
			ix.datanet.EndRun(bot)
			bot.ixDatanetKeyWindow = nil
			bot.ixDnetBusy = nil
		end)

		Lib.ResetBotFully(bot)

		if (bot:IsFrozen()) then
			bot:Freeze(false)
		end

		StandOnDeviceFloor(bot)
		Lib.ClearAround(bot)
		Fresh(bot)
		ix.datanet.EndRun(bot)
		bot.ixDatanetKeyWindow = nil
		bot.ixDnetBusy = nil

		local yaw = OpenYaw(bot, 110)

		bot:SetEyeAngles(Angle(0, yaw, 0))

		return yaw
	end

	-- A device of `class` `forward` units ahead of the bot along `yaw`, `right` to its right, standing on the floor
	-- there (or `up` units above it), its front to the bot. It's taken out (session, links and all) when the check
	-- ends. `prepare(entity)` runs before it spawns.
	local function Place(defer, bot, yaw, class, forward, right, up, prepare)
		local heading = Angle(0, yaw, 0)
		local spot = bot:GetPos() + heading:Forward() * forward + heading:Right() * right
		local floor = util.TraceLine({start = spot + Vector(0, 0, 40), endpos = spot - Vector(0, 0, 120), mask = MASK_SOLID_BRUSHONLY})
		local ground = (floor.Hit and !floor.StartSolid) and floor.HitPos or spot
		local entity = ents.Create(class)

		if (!IsValid(entity)) then
			error("could not create " .. class)
		end

		entity:SetPos(ground)
		entity:SetAngles(Angle(0, yaw + 180, 0))

		if (prepare) then
			prepare(entity)
		end

		entity:Spawn()
		entity:Activate()
		entity:SetPos(ground + Vector(0, 0, -entity:OBBMins().z + (up or 0)))

		defer(function() RemoveNow(entity) end)

		return entity
	end

	-- What a solid line from the bot's eyes to a device's nearest point meets first, for a failure message.
	local function Blocker(bot, entity)
		local eyes = bot:GetShootPos()
		local trace = util.TraceLine({start = eyes, endpos = entity:NearestPoint(eyes), filter = bot, mask = MASK_SOLID})
		local hit = trace.Entity

		return string.format("%.0f units from the eyes, line meets %s, bot at %s%s",
			eyes:Distance(entity:NearestPoint(eyes)),
			!trace.Hit and "nothing" or (IsValid(hit) and hit:GetClass() or "the world"), tostring(bot:GetPos()),
			bot:IsFrozen() and ", frozen" or "")
	end

	-- Chooses an option of a device as the held-Use menu sends it; returns the notices said meanwhile.
	local function Choose(bot, entity, option, data)
		return S.Notices(bot, function()
			hook.Run("PlayerInteractEntity", bot, entity, option, data)
		end)
	end

	-- Presses one key at a terminal through the ixDatanetKey receiver, read as the client writes it: the entity, the
	-- key in 4 bits, then the letters (KEY_CHAR) or how many presses in 5 bits. The receiver's rate window is
	-- cleared first: these come faster than any hand.
	local function Key(terminal, client, key, value)
		client.ixDatanetKeyWindow = nil

		if (key == ix.datanet.KEY_CHAR) then
			S.Net("ixDatanetKey", client, {terminal, key, value})
		else
			S.Net("ixDatanetKey", client, {terminal, key, value or 1})
		end
	end

	-- The screen a terminal shows now, as one string of plain rows (drawn again first, so a change in the network
	-- that would redraw it at the end of the tick is in it).
	local function Screen(terminal)
		ix.datanet.Render(ix.datanet.GetSession(terminal))

		return table.concat(ix.datanet.ScreenRows(terminal), "\n")
	end

	-- The row of the screen holding every one of the given texts, or nil.
	local function RowWith(terminal, ...)
		local wanted = {...}

		for _, row in ipairs(ix.datanet.ScreenRows(terminal)) do
			local bAll = true

			for _, text in ipairs(wanted) do
				bAll = bAll and row:find(text, 1, true) != nil
			end

			if (bAll) then
				return row
			end
		end
	end

	-- Opens a main-menu app by what its line says, with its figure, as a player reads the menu, so another app
	-- joining the menu doesn't move these keys. Returns whether it was there.
	local function Open(terminal, client, name)
		local figure = Screen(terminal):match("(%d)  " .. name:gsub("%p", "%%%0"))

		if (figure) then
			Key(terminal, client, ix.datanet.KEY_CHAR, figure)
		end

		return figure != nil
	end

	-- A device placed as Place places it, whose slots are emptied just before it's taken out: a device removed with
	-- something fitted drops it at its feet.
	local function Device(defer, bot, yaw, class, forward, right)
		local entity = Place(defer, bot, yaw, class, forward, right)

		defer(function()
			if (IsValid(entity) and entity.dnet) then
				entity.dnet.slots = {}
			end
		end)

		return entity
	end

	-- Registered right after Tidy, so it runs once every device the check placed is gone: every replica made since
	-- that nothing still standing holds is taken out of memory, out of the save queue and out of the database.
	local function Forget(defer)
		local datanet = ix.datanet
		local before = {}

		for id in pairs(datanet.replicas) do
			before[id] = true
		end

		defer(function()
			local held = {}

			for _, entity in pairs(datanet.devices) do
				if (IsValid(entity) and entity.dnet) then
					if (entity.dnet.replica) then
						held[entity.dnet.replica] = true
					end

					for _, fitted in pairs(entity.dnet.slots or {}) do
						if (istable(fitted.data) and fitted.data.replica) then
							held[fitted.data.replica] = true
						end
					end
				end
			end

			for id, replica in pairs(table.Copy(datanet.replicas)) do
				if (!before[id] and !held[id]) then
					datanet.replicas[id] = nil
					datanet.dirtyReplicas[id] = nil

					if (replica.bStored) then
						local query = mysql:Delete("ix_dnet_replicas")
							query:Where("id", id)
						query:Execute()
					end
				end
			end
		end)
	end

	Lib.Datanet = {
		StandOnDeviceFloor = StandOnDeviceFloor,
		RemoveNow = RemoveNow, Tidy = Tidy, OpenYaw = OpenYaw, Ready = Ready, Place = Place, Blocker = Blocker,
		Choose = Choose, Key = Key, Screen = Screen, RowWith = RowWith, Open = Open, Device = Device, Forget = Forget,
	}
end

-- What the datanet checks of layer 3 and after share: the regime's devices and cards, and logging in at a terminal
-- key by key. The regime is put back as it was (Scene().KeepRegime, the same the tours use), so a check may issue
-- cards, open records and even rotate the regime's root.
do
	local Dnet = Lib.Datanet

	-- The scenes the datanet tours share (scenes/datanet.lua), read when a check runs: what restores the regime is
	-- written once, there.
	local function Scene()
		return include("gw_harness/scenes/datanet.lua")
	end

	-- Puts the regime back as it is now when the check ends (registered after Forget, so it runs before it).
	local function KeepRegime(defer)
		defer(Scene().KeepRegime())
	end

	-- A device placed as Device places it and claimed for the regime, as the city's own are. A kind another plugin
	-- spawns (a lock, a safe) is adopted a moment after it appears; here it is adopted at once.
	local function Claimed(defer, bot, yaw, class, forward, right)
		local entity = Dnet.Device(defer, bot, yaw, class, forward, right)

		ix.datanet.Adopt(entity)
		ix.datanet.Claim(entity, ix.datanet.regime.root)

		return entity
	end

	-- A blank card put in the client's pockets and signed by the regime's registry at a tier (1 CITIZEN, 2 UNIT,
	-- 3 COMMAND, 4 ADMINISTRATION), naming `subject` ({char, name, number}) or the client's own character. Returns
	-- the item; it goes with the inventory when the check empties it.
	local function Card(client, tier, subject)
		local datanet = ix.datanet
		local character = client:GetCharacter()
		local item = Lib.GiveItem(character:GetInventory(), "dnet_card")

		subject = subject or {char = character:GetID(), name = character:GetName(),
			number = tostring(character:GetData("cid", ""))}

		datanet.IssueCard(datanet.GetKey(datanet.regime.registry), item, subject, tier, "GWH")

		return item
	end

	-- Logs in at a claimed terminal as its operator does, key by key: steps up, PRESENT A CARD, the card's figure in
	-- the list, the PIN and Enter (twice, the first time a card is used). Returns true, or nil and why not.
	local function Login(terminal, client, item, pin)
		local datanet = ix.datanet
		local Key, Screen = Dnet.Key, Dnet.Screen

		datanet.Operate(terminal, client)

		local session = datanet.sessions[terminal]

		if (!session or session.operator != client) then
			return nil, "Operate did not put " .. client:Name() .. " at " .. datanet.NodeID(terminal)
		end

		datanet.Reset(session)

		if (datanet.Page(session).page != "idle") then
			return nil, "the terminal does not ask for a card:\n" .. Screen(terminal)
		end

		Key(terminal, client, datanet.KEY_CHAR, "1")

		local figure

		for i, held in ipairs(datanet.CardsCarried(client)) do
			if (held.item:GetID() == item:GetID()) then
				figure = i
			end
		end

		if (datanet.Page(session).page != "cards" or !figure or figure > 9) then
			return nil, "PRESENT A CARD did not list the card:\n" .. Screen(terminal)
		end

		Key(terminal, client, datanet.KEY_CHAR, tostring(figure))

		if (datanet.Page(session).page != "pin") then
			return nil, "presenting the card said '" .. tostring(session.message) .. "':\n" .. Screen(terminal)
		end

		Key(terminal, client, datanet.KEY_CHAR, pin)
		Key(terminal, client, datanet.KEY_ENTER)

		if (datanet.Page(session).page == "pin" and datanet.Page(session).state.first) then
			Key(terminal, client, datanet.KEY_CHAR, pin)
			Key(terminal, client, datanet.KEY_ENTER)
		end

		if (!session.cert or session.cert.serial != item:GetData("cert", {}).serial) then
			return nil, "the PIN did not log in: '" .. tostring(session.message) .. "':\n" .. Screen(terminal)
		end

		return true
	end

	Dnet.Scene, Dnet.KeepRegime, Dnet.Claimed, Dnet.Card, Dnet.Login = Scene, KeepRegime, Claimed, Card, Login
end
