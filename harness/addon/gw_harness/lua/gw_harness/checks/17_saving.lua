-- Saving (gr.data.SaveSoon, CHAR:SaveSoon and the storage money handlers, our changes to Helix in UPSTREAM.md): a
-- saved character var, and the container on the other side of a money transfer, are saved at the end of the tick
-- they change in, once however often they change, and a character's own save doesn't queue another. The checks run
-- the end-of-tick queue themselves (gr.data.SaveQueued), with the saves replaced by counters.

local Lib = GWH.Lib
local Scoped, Replace, ReceiveReads, Expect = Lib.Scoped, Lib.Replace, Lib.ReceiveReads, Lib.Expect
local ResetBot, NewCharacter = Lib.ResetBot, Lib.NewCharacter

-- A stand-in character of the bot's that counts as a real one (bots' characters are never saved), with Save
-- replaced by a counter: returns the character and a function giving the count.
local function Counted(defer, bot)
	local character = NewCharacter(bot)
	local saves = 0

	character.isBot = false
	character.Save = function() saves = saves + 1 end

	defer(function() gr.char.loaded[character:GetID()] = nil end)

	return character, function() return saves end
end

GWH.Check("saving: the end-of-tick queue runs each save once, in order, past an error", function(fail)
	Scoped(function(defer)
		local ran, errors = {}, {}

		Replace(defer, _G, "ErrorNoHalt", function(text) errors[#errors + 1] = text end)
		gr.data.SaveQueued()

		gr.data.SaveSoon("gwh first", function() ran[#ran + 1] = "first, early" end)
		gr.data.SaveSoon("gwh broken", function() error("a broken save") end)
		gr.data.SaveSoon("gwh second", function() ran[#ran + 1] = "second" end)
		gr.data.SaveSoon("gwh first", function() ran[#ran + 1] = "first" end)
		gr.data.SaveQueued()

		Expect(fail, "saves run", table.concat(ran, ", "), "first, second")
		Expect(fail, "errors reported", #errors, 1)

		gr.data.SaveQueued()
		Expect(fail, "saves run by a second flush", #ran, 2)
	end)
end)

GWH.Check("saving: a character's saved vars are saved in the tick they change, once", function(fail)
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		ResetBot(bot)
		gr.data.SaveQueued()

		local character, saves = Counted(defer, bot)

		-- A field var through its RegisterVar setter. Not SetMoney: money is physical token
		-- items now (cityeconomy), saved as item data, so it no longer writes the character row.
		character:SetDescription("gwh 77")
		Expect(fail, "saves before the tick ends", saves(), 0)
		gr.data.SaveQueued()
		Expect(fail, "saves after a saved var changes", saves(), 1)

		for i = 1, 50 do
			character:SetDescription("gwh " .. i)
			character:SetData("gwhSaving", i)
		end

		gr.data.SaveQueued()
		Expect(fail, "saves after 100 changes in one tick", saves(), 2)

		-- a var with no database field (CHAR:SetVar) isn't saved for
		character:SetVar("gwhSaving", 1)
		gr.data.SaveQueued()
		Expect(fail, "saves after a var that isn't kept", saves(), 2)

		-- a bot's character is never saved
		character.isBot = true
		character:SetDescription("gwh bot")
		gr.data.SaveQueued()
		Expect(fail, "saves of a bot's character", saves(), 2)
	end)
end)

GWH.Check("saving: what a character's own save sets doesn't queue another", function(fail)
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		ResetBot(bot)
		gr.data.SaveQueued()

		-- the real Save, of a stand-in with no database row: its CharacterPreSave hooks set position, health,
		-- stamina and ammo
		local character = NewCharacter(bot)
		character.isBot = false
		defer(function() gr.char.loaded[character:GetID()] = nil end)

		local queued = 0
		local saveSoon = gr.data.SaveSoon

		Replace(defer, gr.data, "SaveSoon", function(key, callback)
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

	local plugin = gr.plugin.list.containers
	if (!plugin) then return fail("the containers plugin isn't loaded") end

	Scoped(function(defer)
		ResetBot(bot)
		gr.data.SaveQueued()

		local saves = 0
		Replace(defer, plugin, "SaveContainer", function() saves = saves + 1 end)

		local inventory = gr.inventory.Create(4, 4, 2100400001)
		local container = ents.Create("gr_container")
		container:SetModel("models/props_junk/wood_crate001a.mdl")
		container:SetPos(bot:GetPos() + Vector(50, 0, 10))
		container:Spawn()
		container:SetInventory(inventory)
		container:SetMoney(100)

		defer(function()
			if (inventory.storageInfo) then gr.storage.Close(inventory) end

			-- grIsSafe: removed without its OnRemove deleting any inventory rows
			if (IsValid(container)) then
				container.grIsSafe = true
				container:Remove()
			end

			gr.item.inventories[inventory:GetID()] = nil
		end)

		local money = bot:GetCharacter():GetMoney()
		defer(function() bot:GetCharacter():SetMoney(money) end)

		gr.storage.Open(bot, inventory, {entity = container, name = "crate", searchTime = 0})

		bot.grStorageMoneyTimer = nil
		ReceiveReads("grStorageMoneyTake", bot, {ReadUInt = {inventory:GetID(), 30}})
		Expect(fail, "the container's money after taking 30", container:GetMoney(), 70)

		gr.data.SaveQueued()
		Expect(fail, "container saves at the end of the tick", saves, 1)

		bot.grStorageMoneyTimer = nil
		ReceiveReads("grStorageMoneyGive", bot, {ReadUInt = {inventory:GetID(), 10}})
		gr.data.SaveQueued()
		Expect(fail, "container saves after paying 10 back in", saves, 2)
	end)
end)

-- The engine's rename (Helix to Gears, UPSTREAM.md): what it saved under data/helix is copied to data/gears once, at
-- load (gr.data.CarryOver). Tried on folders of its own under data/gw_harness/carryover, removed before and after.
GWH.Check("saving: data saved under the engine's old name is carried over once, keeping what is there", function(fail)
	local from, to = "gw_harness/carryover/helix", "gw_harness/carryover/gears"
	local files = {
		from .. "/config.txt", from .. "/glutworks/config.txt", from .. "/glutworks/gm_construct/doors.txt",
		from .. "/logs/01-01-26.txt", from .. "/later.txt",
		to .. "/config.txt", to .. "/glutworks/config.txt", to .. "/glutworks/gm_construct/doors.txt", to .. "/carried-over.txt"
	}
	local folders = {
		from .. "/glutworks/gm_construct", from .. "/glutworks", from .. "/logs", from,
		to .. "/glutworks/gm_construct", to .. "/glutworks", to, "gw_harness/carryover"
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
		Write(from .. "/glutworks/config.txt", "older")
		Write(from .. "/glutworks/gm_construct/doors.txt", "doors")
		Write(from .. "/logs/01-01-26.txt", "a log")
		Write(to .. "/glutworks/config.txt", "newer")

		local copied, failed = gr.data.CarryOver(from, to, {logs = true})

		Expect(fail, "files copied", copied, 2)
		Expect(fail, "files that could not be written", failed and #failed, 0)
		Expect(fail, "a global file", file.Read(to .. "/config.txt", "DATA"), "global")
		Expect(fail, "a map's file", file.Read(to .. "/glutworks/gm_construct/doors.txt", "DATA"), "doors")
		Expect(fail, "a file already there", file.Read(to .. "/glutworks/config.txt", "DATA"), "newer")
		Expect(fail, "a skipped folder copied", file.Exists(to .. "/logs", "DATA"), false)
		Expect(fail, "the source", file.Read(from .. "/glutworks/config.txt", "DATA"), "older")

		Write(from .. "/later.txt", "later")
		Expect(fail, "a second carry-over", gr.data.CarryOver(from, to, {logs = true}), nil)
		Expect(fail, "a file saved after it copied", file.Exists(to .. "/later.txt", "DATA"), false)
	end)
end)

-- A class's name in saves made before the rename. It is written as the substitution the carry makes: a literal old
-- name is one harness/names.py would move with the code.
local function Before(name) return (name:gsub("^gr_", "ix_")) end

-- Every class moved to gr_ (AGENTS.md), and saves made before then still name it with the old prefix: at every start,
-- gr.data.CarryClasses rewrites a JSON string that is exactly such a class, and nothing else. Tried on a folder of its
-- own under data/gw_harness/classes, removed before and after. gr_barrel stands for a class of ours and gr_item for one
-- of Helix's; gr_gwh_kept is a weapon registered here under both names, as an addon beside ours could have the old one
-- (weapons can't be unregistered, and no check walks them), and gr_gwh_gone a class nothing registers.
GWH.Check("saving: a save naming a class by its old name loads as its gr_ class, and nothing else changes", function(fail)
	local root = "gw_harness/classes/"
	local saves = root .. "glutworks/gm_construct/plugins/gwh_classes.txt"
	local lookalikes = root .. "glutworks/gwh_lookalikes.txt"
	local log = root .. "logs/01-01-26.txt"
	local files = {saves, lookalikes, log}
	local folders = {root .. "glutworks/gm_construct/plugins", root .. "glutworks/gm_construct", root .. "glutworks",
		root .. "logs", root:sub(1, -2)}
	local moved, old = "gr_barrel", Before("gr_barrel")
	local kept, gone = "gr_gwh_kept", Before("gr_gwh_gone")

	for _, class in ipairs({moved, "gr_item"}) do
		if (!scripted_ents.GetStored(class) or scripted_ents.GetStored(Before(class))) then
			return fail("the classes this check stands on changed: " .. class .. " should be registered, " ..
				Before(class) .. " not")
		end
	end

	for _, class in ipairs({kept, Before(kept)}) do
		if (!weapons.GetStored(class)) then
			weapons.Register({Base = "weapon_base", PrintName = "gw_harness carry check"}, class)
		end
	end

	local function Clear()
		for _, path in ipairs(files) do file.Delete(path) end
		for _, path in ipairs(folders) do file.Delete(path) end
	end

	local function Write(path, value)
		file.CreateDir(string.GetPathFromFilename(path))
		file.Write(path, util.TableToJSON({value}))
	end

	local function Read(path)
		return (util.JSONToTable(file.Read(path, "DATA") or "") or {})[1] or {}
	end

	Scoped(function(defer)
		Clear()
		defer(Clear)
		defer(function() gr.data.stored["plugins/gwh_classes"] = nil end)

		Write(saves, {
			{class = old, pos = Vector(1, 2, 3), damage = 2},
			{class = Before("gr_item"), pos = Vector(4, 5, 6)},
			{class = Before(kept)},
			{class = gone}
		})
		Write(lookalikes, {
			sentence = "an " .. old .. " stood here",
			quoted = "the label said \"" .. old .. "\"",
			ending = "it read \"" .. old,
			longer = old .. "_old",
			upper = old:upper(),
			counts = {[old] = 3}
		})
		Write(log, {old})
		gr.data.stored["plugins/gwh_classes"] = {{class = old}}

		local rewritten, changed = gr.data.CarryClasses(root)

		Expect(fail, "files rewritten", rewritten, 2)
		Expect(fail, "names carried", changed, 3)

		local records = Read(saves)
		Expect(fail, "a class of ours", records[1] and records[1].class, moved)
		Expect(fail, "what else the record held", records[1] and records[1].damage, 2)
		Expect(fail, "a class of Helix's", records[2] and records[2].class, "gr_item")
		Expect(fail, "a class still registered under its old name", records[3] and records[3].class, Before(kept))
		Expect(fail, "a class nothing registers", records[4] and records[4].class, gone)
		Expect(fail, "the cached value read before it carried", gr.data.stored["plugins/gwh_classes"], nil)

		local text = Read(lookalikes)
		Expect(fail, "a sentence naming the class", text.sentence, "an " .. old .. " stood here")
		Expect(fail, "the class quoted inside a string", text.quoted, "the label said \"" .. old .. "\"")
		Expect(fail, "a string ending in a quoted class", text.ending, "it read \"" .. old)
		Expect(fail, "a longer name", text.longer, old .. "_old")
		Expect(fail, "another spelling", text.upper, old:upper())
		Expect(fail, "a key that is the class", text.counts and text.counts[moved], 3)
		Expect(fail, "the logs", Read(log)[1], old)

		Expect(fail, "a second run's rewrites", gr.data.CarryClasses(root), 0)

		-- a save older code writes after a start had carried the rest
		Write(saves, {{class = old}})
		gr.data.CarryClasses(root)
		Expect(fail, "a save written after an earlier run", Read(saves)[1] and Read(saves)[1].class, moved)
	end)
end)

-- What gr.data.CarryClasses costs at a start: the server's own data/gears as this run left it, and 200 files of 70
-- records each (about 1 MB, more than a live server's saves) with a moved class in half of them, carried and then read
-- again as every later start reads them. Measured 2026-11-30: 10 ms to carry them, 2.4 ms at each later start.
GWH.Check("saving: carrying classes at a start costs little", function(fail)
	local root = "gw_harness/classload/"
	local count, detail = 200, {}
	local old = Before("gr_barrel")

	local function Clear()
		for i = 1, count do file.Delete(root .. "f" .. i .. ".txt") end
		file.Delete(root:sub(1, -2))
	end

	Scoped(function(defer)
		Clear()
		defer(Clear)

		local start = SysTime()
		local _, _, read = gr.data.CarryClasses()
		detail.ownFiles, detail.ownMs = read, math.Round((SysTime() - start) * 1000, 2)

		file.CreateDir(root)

		for i = 1, count do
			local records = {}

			for j = 1, 70 do
				records[j] = {class = (i % 2 == 0 and j == 1) and old or "gr_station_smelter",
					pos = Vector(i, j, 0), ang = angle_zero, stage = j}
			end

			file.Write(root .. "f" .. i .. ".txt", util.TableToJSON({records}))
		end

		start = SysTime()
		local rewritten = gr.data.CarryClasses(root)
		detail.firstMs = math.Round((SysTime() - start) * 1000, 2)

		start = SysTime()
		local again, _, read2 = gr.data.CarryClasses(root)
		detail.laterMs = math.Round((SysTime() - start) * 1000, 2)

		local bytes = 0
		for i = 1, count do bytes = bytes + file.Size(root .. "f" .. i .. ".txt", "DATA") end
		detail.files, detail.kilobytes = read2, math.Round(bytes / 1024)

		Expect(fail, "files carried", rewritten, count / 2)
		Expect(fail, "files carried at a later start", again, 0)

		if (detail.laterMs > 100) then
			fail("reading " .. detail.kilobytes .. " KB of saves took " .. detail.laterMs .. " ms")
		end
	end)

	return detail
end)

-- Every table moved to gr_ too: mysql:Create("gr_<name>") renames the old table first when it exists and gr_<name>
-- doesn't, so its rows come along. Tried on gwh_ tables of its own, dropped before and after.
GWH.Check("saving: a table keeps its rows when it moves to gr_", function(fail)
	if (mysql.module != "sqlite") then
		return fail("this check runs on SQLite; the database here is " .. tostring(mysql.module))
	end

	local new = "gr_gwh_carry"
	local old = Before(new)

	local function Drop()
		sql.Query("DROP TABLE IF EXISTS " .. old)
		sql.Query("DROP TABLE IF EXISTS " .. new)
	end

	local function Create()
		local query = mysql:Create(new)
			query:Create("id", "INTEGER")
			query:Create("note", "TEXT")
		query:Execute()
	end

	local function Count(name)
		return tonumber(sql.QueryValue("SELECT COUNT(*) FROM " .. name))
	end

	Scoped(function(defer)
		Drop()
		defer(Drop)

		sql.Query("CREATE TABLE " .. old .. " (id INTEGER, note TEXT)")
		sql.Query("INSERT INTO " .. old .. " VALUES (1, 'kept'), (2, 'kept too')")

		Create()
		Expect(fail, "the old table", sql.TableExists(old), false)
		Expect(fail, "rows in the new table", Count(new), 2)
		Expect(fail, "a row's text", sql.QueryValue("SELECT note FROM " .. new .. " WHERE id = 2"), "kept too")

		Create()
		Expect(fail, "rows after a second start", Count(new), 2)

		-- an old table made again beside the new one (older code run after the move) is left for a person
		sql.Query("CREATE TABLE " .. old .. " (id INTEGER, note TEXT)")
		sql.Query("INSERT INTO " .. old .. " VALUES (3, 'older code')")
		Create()
		Expect(fail, "the new table when both exist", Count(new), 2)
		Expect(fail, "the old table when both exist", Count(old), 1)
	end)
end)

-- A row of gr_schema lists the columns added to a table, and one saved before the rename names the table by its old
-- name: gr.db.CarrySchemaRows points it at the new name, keeping the columns, so they aren't added again. Tried on a
-- gwh_ row of its own, deleted before and after.
GWH.Check("saving: a schema row saved under a table's old name moves to its gr_ name", function(fail)
	if (mysql.module != "sqlite") then
		return fail("this check runs on SQLite; the database here is " .. tostring(mysql.module))
	end

	local new = "gr_gwh_schema"
	local old = Before(new)

	local function Delete()
		sql.Query("DELETE FROM gr_schema WHERE `table` IN (" .. sql.SQLStr(old) .. ", " .. sql.SQLStr(new) .. ")")
	end

	local function Columns(name)
		return sql.QueryValue("SELECT columns FROM gr_schema WHERE `table` = " .. sql.SQLStr(name))
	end

	Expect(fail, "the characters' row under its old name", Columns(Before("gr_characters")), nil)
	Expect(fail, "the characters' row", Columns("gr_characters") != nil, true)

	Scoped(function(defer)
		Delete()
		defer(Delete)

		sql.Query("INSERT INTO gr_schema (`table`, columns) VALUES (" .. sql.SQLStr(old) .. ", '{\"note\":true}')")

		gr.db.CarrySchemaRows({new})
		Expect(fail, "the row under the old name", Columns(old), nil)
		Expect(fail, "the columns under the new name", Columns(new), "{\"note\":true}")

		gr.db.CarrySchemaRows({new})
		Expect(fail, "the row after a second start", Columns(new), "{\"note\":true}")
	end)
end)

-- The engine's persisted entities are saved per page (sbox_persist), and the page was named with the old prefix:
-- gr.data.CarryPersist copies each map's file to the gr_ page when that has none, and carries the classes in it. Tried on
-- a page of its own, its files removed before and after.
GWH.Check("saving: the engine's persisted entities move to the gr_ page", function(fail)
	local page = "gr_gwh_persist"
	local from = "persist/" .. game.GetMap() .. "_" .. Before(page) .. ".txt"
	local to = "persist/" .. game.GetMap() .. "_" .. page .. ".txt"
	local moved = "gr_barrel"

	local function Clear()
		file.Delete(from)
		file.Delete(to)
	end

	local function Save(path, class)
		file.Write(path, util.TableToJSON({Entities = {{Class = class, Pos = Vector(1, 2, 3)}}, Constraints = {}}))
	end

	local function Class(path)
		local saved = util.JSONToTable(file.Read(path, "DATA") or "") or {}
		local _, entity = next(saved.Entities or {})

		return entity and entity.Class
	end

	Expect(fail, "the page this server persists to", GetConVar("sbox_persist"):GetString(), "gr_" .. Schema.folder)

	Scoped(function(defer)
		Clear()
		defer(Clear)

		file.CreateDir("persist")
		Save(from, Before(moved))

		Expect(fail, "copied", gr.data.CarryPersist(page), 1)
		Expect(fail, "the class in the new page's file", Class(to), moved)
		Expect(fail, "the old page's file", file.Exists(from, "DATA"), true)

		Save(to, "gr_item")
		Expect(fail, "copied over the new page's own file", gr.data.CarryPersist(page), 0)
		Expect(fail, "the new page's own file", Class(to), "gr_item")
	end)
end)

-- A map the server comes to by a map change loads its page with no change of sbox_persist, and leaving it saves the page,
-- empty or not: so a start carries the page of every map, not only its own. Tried on a map of no such name.
GWH.Check("saving: a start carries the persisted entities of every map, not only its own", function(fail)
	local page = "gr_" .. Schema.folder
	local from, to = "persist/gwh_nomap_" .. Before("gr_" .. Schema.formerFolder) .. ".txt", "persist/gwh_nomap_" .. page .. ".txt"

	local function Clear()
		file.Delete(from)
		file.Delete(to)
	end

	Scoped(function(defer)
		Clear()
		defer(Clear)

		file.CreateDir("persist")
		file.Write(from, util.TableToJSON({Entities = {{Class = Before("gr_barrel")}}, Constraints = {}}))

		-- as a start does once the plugins are in, without setting each of them up again
		GAMEMODE:InitializedPlugins()

		local saved = util.JSONToTable(file.Read(to, "DATA") or "") or {}
		local _, entity = next(saved.Entities or {})

		Expect(fail, "the class on the other map's new page", entity and entity.Class, "gr_barrel")
	end)
end)

GWH.Check("saving: the engine saves under data/gears", function(fail)
	Scoped(function(defer)
		defer(function() gr.data.Delete("gwh_probe", true, true) end)

		Expect(fail, "the folder saved to", gr.data.Set("gwh_probe", true, true, true), "gears/")
		Expect(fail, "the saved file", file.Exists("gears/gwh_probe.txt", "DATA"), true)
	end)
end)

-- The schema took the server's name (2026-11-30), and what it saved under its former folder moves to the folder it has
-- now at every start (gr.data.CarryFolder): a file the new folder lacks moves, one it has a copy of at least as new is
-- dropped, a file deleted after it moved stays deleted, and one saved under the old folder later (a rollback) moves at
-- the next start. Tried on folders of its own under data/gw_harness/carryfolder, removed before and after; a file older
-- than its copy can't be made here, so the db-copy proof (the package) tries that.
GWH.Check("saving: files saved under the schema's former folder move to its folder, at every start", function(fail)
	local root = "gw_harness/carryfolder"
	local from, to = root .. "/then", root .. "/now"
	local files = {"config.txt", "kept.txt", "later.txt", "gm_construct/doors.txt"}

	local function Clear()
		for _, base in ipairs({from, to}) do
			for _, name in ipairs(files) do file.Delete(base .. "/" .. name) end
			file.Delete(base .. "/gm_construct")
			file.Delete(base)
		end

		file.Delete(root)
	end

	local function Write(path, text)
		file.CreateDir(string.GetPathFromFilename(path))
		file.Write(path, text)
	end

	Scoped(function(defer)
		Clear()
		defer(Clear)

		Write(from .. "/config.txt", "config")
		Write(from .. "/gm_construct/doors.txt", "doors")
		Write(from .. "/kept.txt", "older")
		Write(to .. "/kept.txt", "newer")

		local moved, failed = gr.data.CarryFolder(from, to)

		Expect(fail, "files moved", moved, 2)
		Expect(fail, "files that could not be moved", #failed, 0)
		Expect(fail, "a file", file.Read(to .. "/config.txt", "DATA"), "config")
		Expect(fail, "a map's file", file.Read(to .. "/gm_construct/doors.txt", "DATA"), "doors")
		Expect(fail, "a file the folder had as new", file.Read(to .. "/kept.txt", "DATA"), "newer")
		Expect(fail, "the former folder", file.IsDir(from, "DATA"), false)

		Expect(fail, "files moved at a second start", (gr.data.CarryFolder(from, to)), 0)

		file.Delete(to .. "/config.txt")
		Write(from .. "/later.txt", "later")
		Expect(fail, "files moved after a rollback saved one", (gr.data.CarryFolder(from, to)), 1)
		Expect(fail, "the file saved under the former folder later", file.Read(to .. "/later.txt", "DATA"), "later")
		Expect(fail, "a file deleted after it moved", file.Exists(to .. "/config.txt", "DATA"), false)
	end)
end)

-- Which plugins are unloaded is saved by plugin ID, and crafting's changed with the folder: gr.plugin.CarryIDs moves an
-- entry to the ID a plugin has now, keeping one the new ID has. The schema's own declaration of what moved must name
-- its folder before and plugins that load now.
GWH.Check("saving: a plugin unloaded under its former ID stays unloaded", function(fail)
	local moves = {gwh_then = "gwh_now", gwh_both_then = "gwh_both_now"}
	local saved = {gwh_then = true, gwh_kept = true, gwh_both_then = true, gwh_both_now = false}

	Expect(fail, "anything moved", gr.plugin.CarryIDs(saved, moves), true)
	Expect(fail, "under the new ID", saved.gwh_now, true)
	Expect(fail, "under the former ID", saved.gwh_then, nil)
	Expect(fail, "another plugin's", saved.gwh_kept, true)
	Expect(fail, "the new ID's own entry", saved.gwh_both_now, false)
	Expect(fail, "anything moved at a second start", gr.plugin.CarryIDs(saved, moves), false)

	Expect(fail, "the schema's former folder is another", isstring(Schema.formerFolder) and Schema.formerFolder != "" and
		Schema.formerFolder != Schema.folder, true)

	for old, new in SortedPairs(Schema.formerPlugins or {}) do
		Expect(fail, "plugin " .. new .. " is loaded", gr.plugin.list[new] != nil, true)
		Expect(fail, "a plugin under the former ID " .. old, gr.plugin.list[old], nil)
	end
end)

-- Characters and datafiles say which schema they belong to (they load where it is the schema's folder), and those saved
-- before the schema took the server's name say its former folder: gr.db.CarryFolder points them at the folder it has
-- now, and leaves another schema's. Tried on rows of its own, deleted before and after.
GWH.Check("saving: characters and datafiles saved under the schema's former folder are the schema's", function(fail)
	local former, folder = Schema.formerFolder, Schema.folder
	local bDatafile = sql.TableExists("gr_datafile")

	local function Delete()
		sql.Query("DELETE FROM gr_characters WHERE id IN (990001, 990002)")

		if (bDatafile) then
			sql.Query("DELETE FROM gr_datafile WHERE SteamID = 'gwh_carry'")
		end
	end

	local function CharacterSchema(id)
		return sql.QueryValue("SELECT `schema` FROM gr_characters WHERE id = " .. id)
	end

	local function DatafileSchema(id)
		return sql.QueryValue("SELECT `Schema` FROM gr_datafile WHERE SteamID = 'gwh_carry' AND CharacterID = '" .. id .. "'")
	end

	local function Carry()
		gr.db.CarryFolder("gr_characters", "schema")

		if (bDatafile) then
			gr.db.CarryFolder("gr_datafile", "Schema")
		end
	end

	Scoped(function(defer)
		Delete()
		defer(Delete)

		for id, schema in pairs({[990001] = former, [990002] = "gwh_other"}) do
			sql.Query("INSERT INTO gr_characters (id, name, `schema`) VALUES (" .. id .. ", 'gwh', " .. sql.SQLStr(schema) .. ")")

			if (bDatafile) then
				sql.Query("INSERT INTO gr_datafile (CharacterID, CharacterName, SteamID, `Schema`, GenericData, Datafile) " ..
					"VALUES ('" .. id .. "', 'gwh', 'gwh_carry', " .. sql.SQLStr(schema) .. ", '{}', '{}')")
			end
		end

		Carry()
		Expect(fail, "a character saved under the former folder", CharacterSchema(990001), folder)
		Expect(fail, "another schema's character", CharacterSchema(990002), "gwh_other")
		Expect(fail, "the datafiles' table", bDatafile, true)

		if (bDatafile) then
			Expect(fail, "a datafile saved under the former folder", DatafileSchema(990001), folder)
			Expect(fail, "another schema's datafile", DatafileSchema(990002), "gwh_other")
		end

		Carry()
		Expect(fail, "the character after a second start", CharacterSchema(990001), folder)
	end)
end)

-- A plugin's table keyed by schema folder is carried with its rows when no plugin is left to create it (the regime's
-- records take the datafile's rows over once that plugin is gone): gr.db.CarryFolder carries the table to its gr_ name
-- first, and does nothing while there is no table. Tried on a table of its own, dropped before and after.
GWH.Check("saving: a table no plugin creates any more is carried with its rows to the schema's folder", function(fail)
	local name = "gwh_folderrows"
	local old, new = Before("gr_" .. name), "gr_" .. name

	local function Drop()
		sql.Query("DROP TABLE IF EXISTS " .. old)
		sql.Query("DROP TABLE IF EXISTS " .. new)
	end

	Scoped(function(defer)
		Drop()
		defer(Drop)

		gr.db.CarryFolder(new, "Schema")
		Expect(fail, "a table made with no table there", sql.TableExists(new), false)

		sql.Query("CREATE TABLE " .. old .. " (id INTEGER, `Schema` TEXT)")
		sql.Query("INSERT INTO " .. old .. " VALUES (1, " .. sql.SQLStr(Schema.formerFolder) .. ")")
		gr.db.CarryFolder(new, "Schema")

		Expect(fail, "the table under its gr_ name", sql.TableExists(new), true)
		Expect(fail, "the table under its old name", sql.TableExists(old), false)
		Expect(fail, "its row's schema", sql.QueryValue("SELECT `Schema` FROM " .. new .. " WHERE id = 1"), Schema.folder)
	end)
end)

-- A player's whitelists are saved in their data by schema folder, then faction: gr.db.CarryWhitelists moves those under
-- the former folder to the folder it has now, keeping a faction it has already, and leaves another schema's and the
-- rest of the player's data. Tried on a row of its own, deleted before and after.
GWH.Check("saving: whitelists saved under the schema's former folder are the schema's", function(fail)
	local former, folder = Schema.formerFolder, Schema.folder
	local steamid = sql.SQLStr("gwh_whitelists")

	local function Delete()
		sql.Query("DELETE FROM gr_players WHERE steamid = " .. steamid)
	end

	local function Saved()
		return util.JSONToTable(sql.QueryValue("SELECT data FROM gr_players WHERE steamid = " .. steamid) or "") or {}
	end

	local function Check(when)
		local saved = Saved()
		local lists = saved.whitelists or {}
		local now = lists[folder] or {}

		Expect(fail, "a faction whitelisted under the former folder" .. when, now.citizen, true)
		Expect(fail, "a faction the folder had already" .. when, now.metropolice, false)
		Expect(fail, "the former folder's" .. when, lists[former], nil)
		Expect(fail, "another schema's" .. when, lists.gwh_other and lists.gwh_other.citizen, true)
		Expect(fail, "the rest of the player's data" .. when, saved.gwhNote, 7)
	end

	Scoped(function(defer)
		Delete()
		defer(Delete)

		local data = {
			whitelists = {[former] = {citizen = true, metropolice = true}, [folder] = {metropolice = false},
				gwh_other = {citizen = true}},
			gwhNote = 7
		}

		sql.Query("INSERT INTO gr_players (steamid, steam_name, data) VALUES (" .. steamid .. ", 'gwh', " ..
			sql.SQLStr(util.TableToJSON(data)) .. ")")

		gr.db.CarryWhitelists()
		Check("")
		gr.db.CarryWhitelists()
		Check(", after a second start")
	end)
end)

-- The schema's persisted entities were saved on a page named for its former folder: gr.data.CarryPersist copies the
-- newest of those pages' files to the page it persists to now when that has none. Tried on pages of its own, their files
-- removed before and after.
GWH.Check("saving: the engine's persisted entities move to the page of the schema's folder", function(fail)
	local page, then_ = "gr_gwh_persistnow", "gwh_persistthen"
	local function Path(name) return "persist/" .. game.GetMap() .. "_" .. name .. ".txt" end
	local olds = {Path("gr_" .. then_), Path(Before("gr_" .. then_))}

	local function Clear()
		file.Delete(Path(page))

		for _, path in ipairs(olds) do file.Delete(path) end
	end

	local function Class(path)
		local saved = util.JSONToTable(file.Read(path, "DATA") or "") or {}
		local _, entity = next(saved.Entities or {})

		return entity and entity.Class
	end

	Scoped(function(defer)
		Clear()
		defer(Clear)

		file.CreateDir("persist")

		for _, old in ipairs(olds) do
			Clear()
			file.Write(old, util.TableToJSON({Entities = {{Class = Before("gr_barrel")}}, Constraints = {}}))

			Expect(fail, "copied from " .. old, gr.data.CarryPersist(page, then_), 1)
			Expect(fail, "the class on the new page, from " .. old, Class(Path(page)), "gr_barrel")
			Expect(fail, "copied again", gr.data.CarryPersist(page, then_), 0)
		end
	end)
end)

-- What carrying the schema's former folder costs at every start once it has been carried: no folder of files left to
-- move, and the rows already the schema's, with 2,000 characters, players and datafiles of its own (more than a live
-- server will have for a while) to look through.
GWH.Check("saving: carrying the schema's former folder costs little", function(fail)
	local count, detail = 2000, {}
	local folder = Schema.folder
	local bDatafile = sql.TableExists("gr_datafile")

	local function Delete()
		sql.Query("DELETE FROM gr_characters WHERE id > 980000 AND id <= " .. (980000 + count))
		sql.Query("DELETE FROM gr_players WHERE steamid LIKE 'gwh_cost_%'")

		if (bDatafile) then
			sql.Query("DELETE FROM gr_datafile WHERE SteamID LIKE 'gwh_cost_%'")
		end
	end

	Scoped(function(defer)
		Delete()
		defer(Delete)

		local whitelists = sql.SQLStr(util.TableToJSON({whitelists = {[folder] = {citizen = true}}}))

		sql.Begin()

		for i = 1, count do
			sql.Query("INSERT INTO gr_characters (id, name, `schema`) VALUES (" .. (980000 + i) .. ", 'gwh', " ..
				sql.SQLStr(folder) .. ")")
			sql.Query("INSERT INTO gr_players (steamid, steam_name, data) VALUES ('gwh_cost_" .. i .. "', 'gwh', " ..
				whitelists .. ")")

			if (bDatafile) then
				sql.Query("INSERT INTO gr_datafile (CharacterID, CharacterName, SteamID, `Schema`, GenericData, Datafile) " ..
					"VALUES ('" .. i .. "', 'gwh', 'gwh_cost_" .. i .. "', " .. sql.SQLStr(folder) .. ", '{}', '{}')")
			end
		end

		sql.Commit()

		local start = SysTime()
		gr.data.CarryFolder("gears/" .. Schema.formerFolder, "gears/" .. folder)
		detail.filesMs = math.Round((SysTime() - start) * 1000, 3)

		start = SysTime()
		gr.db.CarryFolder("gr_characters", "schema")
		gr.db.CarryWhitelists()

		if (bDatafile) then
			gr.db.CarryFolder("gr_datafile", "Schema")
		end

		detail.rowsMs = math.Round((SysTime() - start) * 1000, 2)
		detail.rows = count

		if (detail.rowsMs > 100) then
			fail("looking through " .. count .. " rows of each took " .. detail.rowsMs .. " ms")
		end
	end)

	return detail
end)
