-- Saving (ix.data.SaveSoon, CHAR:SaveSoon and the storage money handlers, our changes to Helix in UPSTREAM.md): a
-- saved character var, and the container on the other side of a money transfer, are saved at the end of the tick
-- they change in, once however often they change, and a character's own save doesn't queue another. The checks run
-- the end-of-tick queue themselves (ix.data.SaveQueued), with the saves replaced by counters.
-- What lies in the world (gears/plugins/saveitems.lua) is checked as a crash would leave it: the plugin's LoadData, which
-- the next start runs, is run after changes no save has followed.

local Lib = GWH.Lib
local Scoped, Replace, ReceiveReads, Expect = Lib.Scoped, Lib.Replace, Lib.ReceiveReads, Lib.Expect
local ResetBot, NewCharacter = Lib.ResetBot, Lib.NewCharacter
local ItemEntities, NewItemEntities, FILLER = Lib.ItemEntities, Lib.NewItemEntities, Lib.FILLER

-- A stand-in character of the bot's that counts as a real one (bots' characters are never saved), with Save
-- replaced by a counter: returns the character and a function giving the count.
local function Counted(defer, bot)
	local character = NewCharacter(bot)
	local saves = 0

	character.isBot = false
	character.Save = function() saves = saves + 1 end

	defer(function() ix.char.loaded[character:GetID()] = nil end)

	return character, function() return saves end
end

GWH.Check("saving: the end-of-tick queue runs each save once, in order, past an error", function(fail)
	Scoped(function(defer)
		local ran, errors = {}, {}

		Replace(defer, _G, "ErrorNoHalt", function(text) errors[#errors + 1] = text end)
		ix.data.SaveQueued()

		ix.data.SaveSoon("gwh first", function() ran[#ran + 1] = "first, early" end)
		ix.data.SaveSoon("gwh broken", function() error("a broken save") end)
		ix.data.SaveSoon("gwh second", function() ran[#ran + 1] = "second" end)
		ix.data.SaveSoon("gwh first", function() ran[#ran + 1] = "first" end)
		ix.data.SaveQueued()

		Expect(fail, "saves run", table.concat(ran, ", "), "first, second")
		Expect(fail, "errors reported", #errors, 1)

		ix.data.SaveQueued()
		Expect(fail, "saves run by a second flush", #ran, 2)
	end)
end)

GWH.Check("saving: a character's saved vars are saved in the tick they change, once", function(fail)
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		ResetBot(bot)
		ix.data.SaveQueued()

		local character, saves = Counted(defer, bot)

		-- A field var through its RegisterVar setter. Not SetMoney: money is physical token
		-- items now (cityeconomy), saved as item data, so it no longer writes the character row.
		character:SetDescription("gwh 77")
		Expect(fail, "saves before the tick ends", saves(), 0)
		ix.data.SaveQueued()
		Expect(fail, "saves after a saved var changes", saves(), 1)

		for i = 1, 50 do
			character:SetDescription("gwh " .. i)
			character:SetData("gwhSaving", i)
		end

		ix.data.SaveQueued()
		Expect(fail, "saves after 100 changes in one tick", saves(), 2)

		-- a var with no database field (CHAR:SetVar) isn't saved for
		character:SetVar("gwhSaving", 1)
		ix.data.SaveQueued()
		Expect(fail, "saves after a var that isn't kept", saves(), 2)

		-- a bot's character is never saved
		character.isBot = true
		character:SetDescription("gwh bot")
		ix.data.SaveQueued()
		Expect(fail, "saves of a bot's character", saves(), 2)
	end)
end)

GWH.Check("saving: what a character's own save sets doesn't queue another", function(fail)
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		ResetBot(bot)
		ix.data.SaveQueued()

		-- the real Save, of a stand-in with no database row: its CharacterPreSave hooks set position, health,
		-- stamina and ammo
		local character = NewCharacter(bot)
		character.isBot = false
		defer(function() ix.char.loaded[character:GetID()] = nil end)

		local queued = 0
		local saveSoon = ix.data.SaveSoon

		Replace(defer, ix.data, "SaveSoon", function(key, callback)
			if (key == "character " .. character:GetID()) then queued = queued + 1 end
			return saveSoon(key, callback)
		end)

		character:Save()
		Expect(fail, "saves queued by its own save", queued, 0)
		Expect(fail, "health set by CharacterPreSave", character:GetData("health") != nil, true)
	end)
end)

GWH.Check("saving: a container's money is saved in the tick a player moves it", function(fail)
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local plugin = ix.plugin.list.containers
	if (!plugin) then return fail("the containers plugin isn't loaded") end

	Scoped(function(defer)
		ResetBot(bot)
		ix.data.SaveQueued()

		local saves = 0
		Replace(defer, plugin, "SaveContainer", function() saves = saves + 1 end)

		local inventory = ix.inventory.Create(4, 4, 2100400001)
		local container = ents.Create("ix_container")
		container:SetModel("models/props_junk/wood_crate001a.mdl")
		container:SetPos(bot:GetPos() + Vector(50, 0, 10))
		container:Spawn()
		container:SetInventory(inventory)
		container:SetMoney(100)

		defer(function()
			if (inventory.storageInfo) then ix.storage.Close(inventory) end

			-- ixIsSafe: removed without its OnRemove deleting any inventory rows
			if (IsValid(container)) then
				container.ixIsSafe = true
				container:Remove()
			end

			ix.item.inventories[inventory:GetID()] = nil
		end)

		local money = bot:GetCharacter():GetMoney()
		defer(function() bot:GetCharacter():SetMoney(money) end)

		ix.storage.Open(bot, inventory, {entity = container, name = "crate", searchTime = 0})

		bot.ixStorageMoneyTimer = nil
		ReceiveReads("ixStorageMoneyTake", bot, {ReadUInt = {inventory:GetID(), 30}})
		Expect(fail, "the container's money after taking 30", container:GetMoney(), 70)

		ix.data.SaveQueued()
		Expect(fail, "container saves at the end of the tick", saves, 1)

		bot.ixStorageMoneyTimer = nil
		ReceiveReads("ixStorageMoneyGive", bot, {ReadUInt = {inventory:GetID(), 10}})
		ix.data.SaveQueued()
		Expect(fail, "container saves after paying 10 back in", saves, 2)
	end)
end)

-- The engine's rename (Helix to Gears, UPSTREAM.md): what it saved under data/helix is copied to data/gears once, at
-- load (ix.data.CarryOver). Tried on folders of its own under data/gw_harness/carryover, removed before and after.
GWH.Check("saving: data saved under the engine's old name is carried over once, keeping what is there", function(fail)
	local from, to = "gw_harness/carryover/helix", "gw_harness/carryover/gears"
	local files = {
		from .. "/config.txt", from .. "/ixhl2rp/config.txt", from .. "/ixhl2rp/gm_construct/doors.txt",
		from .. "/logs/01-01-26.txt", from .. "/later.txt",
		to .. "/config.txt", to .. "/ixhl2rp/config.txt", to .. "/ixhl2rp/gm_construct/doors.txt", to .. "/carried-over.txt"
	}
	local folders = {
		from .. "/ixhl2rp/gm_construct", from .. "/ixhl2rp", from .. "/logs", from,
		to .. "/ixhl2rp/gm_construct", to .. "/ixhl2rp", to, "gw_harness/carryover"
	}

	local function Clear()
		for _, path in ipairs(files) do file.Delete(path) end
		for _, path in ipairs(folders) do file.Delete(path) end
	end

	local function Write(path, text)
		file.CreateDir(string.GetPathFromFilename(path))
		file.Write(path, text)
	end

	Scoped(function(defer)
		Clear()
		defer(Clear)

		Write(from .. "/config.txt", "global")
		Write(from .. "/ixhl2rp/config.txt", "older")
		Write(from .. "/ixhl2rp/gm_construct/doors.txt", "doors")
		Write(from .. "/logs/01-01-26.txt", "a log")
		Write(to .. "/ixhl2rp/config.txt", "newer")

		local copied, failed = ix.data.CarryOver(from, to, {logs = true})

		Expect(fail, "files copied", copied, 2)
		Expect(fail, "files that could not be written", failed and #failed, 0)
		Expect(fail, "a global file", file.Read(to .. "/config.txt", "DATA"), "global")
		Expect(fail, "a map's file", file.Read(to .. "/ixhl2rp/gm_construct/doors.txt", "DATA"), "doors")
		Expect(fail, "a file already there", file.Read(to .. "/ixhl2rp/config.txt", "DATA"), "newer")
		Expect(fail, "a skipped folder copied", file.Exists(to .. "/logs", "DATA"), false)
		Expect(fail, "the source", file.Read(from .. "/ixhl2rp/config.txt", "DATA"), "older")

		Write(from .. "/later.txt", "later")
		Expect(fail, "a second carry-over", ix.data.CarryOver(from, to, {logs = true}), nil)
		Expect(fail, "a file saved after it copied", file.Exists(to .. "/later.txt", "DATA"), false)
	end)
end)

GWH.Check("saving: the engine saves under data/gears", function(fail)
	Scoped(function(defer)
		defer(function() ix.data.Delete("gwh_probe", true, true) end)

		Expect(fail, "the folder saved to", ix.data.Set("gwh_probe", true, true, true), "gears/")
		Expect(fail, "the saved file", file.Exists("gears/gwh_probe.txt", "DATA"), true)
	end)
end)

-- Runs fn(Lay, Start, inventory). Lay(uniqueID) puts a new item in the world; Start() loads what a server starting now
-- would put there, and returns those entities by item ID.
local function InWorld(bot, fn)
	Scoped(function(defer)
		ResetBot(bot)

		local inventory, before, items = Lib.Fresh(bot), ItemEntities(), {}

		-- An item loaded again has two entities, and Item:Remove() finds only one, so they all go first.
		defer(function()
			for _, v in ipairs(NewItemEntities(before)) do
				v.ixIsSafe = true
				v:Remove()
			end

			for _, item in ipairs(items) do item:Remove() end
			inventory.slots = {}
		end)

		Replace(defer, inventory, "noSave", nil) -- a bot's inventory isn't saved, a player's is
		inventory:AddReceiver(bot)

		fn(function(uniqueID)
			local laid
			ix.item.Spawn(uniqueID, bot:GetPos() + Vector(0, 0, 4000), function(item) laid = item end)
			items[#items + 1] = laid

			-- a new item can have the ID of one removed before it, whose place still stands
			sql.Query("DELETE FROM ix_world_items WHERE item_id = " .. laid:GetID())

			return laid
		end, function()
			local running, loaded = ItemEntities(), {}
			ix.plugin.list.saveitems:LoadData()

			for _, v in ipairs(NewItemEntities(running)) do loaded[v.ixItemID] = v end

			return loaded
		end, inventory)
	end)
end

GWH.Check("saving: after a crash, what lay in the world is there and what was picked up isn't", function(fail)
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	InWorld(bot, function(Lay, Start, inventory)
		local taken, moved, bag = Lay(FILLER), Lay(FILLER), Lay("suitcase")
		local inside = Lib.GiveItem(bag:GetInventory(), FILLER)

		hook.Run("SaveData")

		for _, item in ipairs({taken, moved}) do
			local entity = item:GetEntity()
			Expect(fail, "the pickup", item:Transfer(inventory:GetID(), nil, nil, bot), true)
			entity.ixIsSafe = true
			entity:Remove()
		end

		local spot = bot:GetPos() + Vector(300, 0, 4000)
		moved:Transfer(nil, nil, nil, bot):SetPos(spot)

		local dropped, frozen, temporary = Lay(FILLER), Lay(FILLER), Lay(FILLER)
		frozen:GetEntity():GetPhysicsObject():EnableMotion(false)
		temporary:GetEntity().bTemporary = true
		ix.data.SaveQueued()

		local loaded = Start()

		Expect(fail, "what was picked up since the last save is in the world", IsValid(loaded[taken:GetID()]), false)
		Expect(fail, "what was dropped since the last save is in the world", IsValid(loaded[dropped:GetID()]), true)
		Expect(fail, "a temporary item is in the world", IsValid(loaded[temporary:GetID()]), false)
		Expect(fail, "a bag is in the world", IsValid(loaded[bag:GetID()]), true)
		Expect(fail, "the bag holds what it held", bag:GetInventory():GetItemByID(inside:GetID()) != nil, true)

		local entity = loaded[moved:GetID()]
		Expect(fail, "what was picked up and dropped again is where it was dropped last",
			IsValid(entity) and math.Round(entity:GetPos():Distance(spot)), 0)

		entity = loaded[frozen:GetID()]
		Expect(fail, "a frozen item is there, still frozen", IsValid(entity) and !entity:GetPhysicsObject():IsMoveable(), true)
	end)
end)

GWH.Check("saving: the old list of what lies in the world is read once, less what was picked up", function(fail)
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	InWorld(bot, function(Lay, Start, inventory)
		local plugin = ix.plugin.list.saveitems
		local lying, taken = Lay(FILLER), Lay(FILLER)
		local spot = lying:GetEntity():GetPos() + Vector(0, 0, 50)

		taken:Transfer(inventory:GetID(), nil, nil, bot)
		plugin:SetData({{lying:GetID(), spot, Angle(0, 90, 0), false}, {taken:GetID(), spot, Angle(0, 90, 0)}})

		local loaded = Start()
		local entity = loaded[lying:GetID()]

		Expect(fail, "an item on the list is in the world", IsValid(entity), true)
		Expect(fail, "one that was picked up is in the world", IsValid(loaded[taken:GetID()]), false)
		Expect(fail, "the list after it was read", #plugin:GetData(nil, nil, nil, true), 0)

		if (IsValid(entity)) then
			Expect(fail, "its distance from its place", math.Round(entity:GetPos():Distance(spot)), 0)
			Expect(fail, "its yaw", math.Round(entity:GetAngles().y), 90)
			Expect(fail, "it can move", entity:GetPhysicsObject():IsMoveable(), false)
		end
	end)
end)
