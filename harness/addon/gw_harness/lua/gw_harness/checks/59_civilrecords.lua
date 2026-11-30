-- Civil records (civilrecords), datanet layer 4: the regime's records as data of its realm. The registry opening a
-- record at the intake desk and for a character loading without one, into the realm's archive, which seeds a hub
-- claimed later; a unit logged in at a hub-cabled terminal with a real card and PIN finding a citizen by name,
-- filing an infraction (standing and the filer's column), setting civil status and marking them wanted, all key by
-- key through the ixDatanetKey receiver; the citizen (S.Target's bot) reading MY RECORD without who filed what; a
-- terminal cut off from its hub reading nothing, and one with a data module reading its copy and saying so; entries
-- filed on both sides of a cut cable all counting once the two meet; ACCESS LOG listing a lock's DOOR LOCKED and
-- filtering by its node; the old datafile's rows moved in once; and the datafile's commands gone.
--
-- Every check runs in one tick (Lib.Datanet's header says what that means). Each puts back the regime as it found
-- it (Lib.Datanet.KeepRegime: the archive's and hubs' rows it wrote, cards issued, keys), takes away the replicas
-- it made, and empties its devices' slots before they go. Sorts before 60_schema.lua, which kicks S.Target's bot.

local Lib = GWH.Lib
local Scoped, Replace, Inventory, GiveItem = Lib.Scoped, Lib.Replace, Lib.Inventory, Lib.GiveItem

local S = Lib.NewS()

local Dnet = Lib.Datanet
local Tidy, Ready = Dnet.Tidy, Dnet.Ready
local Key, Screen, RowWith, Open = Dnet.Key, Dnet.Screen, Dnet.RowWith, Dnet.Open
local Device, Forget, KeepRegime, Claimed, Card, Login = Dnet.Device, Dnet.Forget, Dnet.KeepRegime, Dnet.Claimed,
	Dnet.Card, Dnet.Login

local function Missing()
	return !ix.civilrecords or !ix.datanet or !ix.datanet.datasets or !ix.datanet.datasets.records
		or !ix.datanet.regime or !ix.datanet.regime.root or !ix.datanet.IssueCard or !Login
end

-- Moves a freshly drawn list's choice to the row holding `text`, the list drawn from screen row `first`, with the
-- Down presses a player would make. Returns whether the row was there.
local function Pick(terminal, client, text, first)
	Screen(terminal)

	local rows = ix.datanet.ScreenRows(terminal)

	for y = first, #rows - 2 do
		if (rows[y]:find(text, 1, true)) then
			if (y > first) then
				Key(terminal, client, ix.datanet.KEY_DOWN, y - first)
			end

			return true
		end
	end

	return false
end

-- Types text at a terminal as the client sends it: as many letters to a message as it sends together.
local function Type(terminal, client, text)
	for i = 1, #text, ix.datanet.keyLetters do
		Key(terminal, client, ix.datanet.KEY_CHAR, text:sub(i, i + ix.datanet.keyLetters - 1))
	end
end

-- A hub and a terminal claimed for the regime and cabled together, the terminal within the bot's reach.
local function Office(defer, bot, yaw)
	local hub = Claimed(defer, bot, yaw, "ix_dnet_hub", 110, 0)
	local terminal = Claimed(defer, bot, yaw, "ix_dnet_terminal", 50, -30)

	ix.datanet.Connect(hub, terminal, 3)
	ix.datanet.RecomputeTopology()

	return hub, terminal
end

-- The bot's character's record taken out of the archive (the rows go back with the regime), as for a character
-- that never had one.
local function Unrecorded(id)
	local archive = ix.datanet.Archive(ix.datanet.regime.root)
	local set = archive and archive.sets.records
	local row = set and set.rows[id]

	if (row) then
		if (row.d != nil) then
			set.count = set.count - 1
		end

		set.rows[id] = nil
	end
end

GWH.Check("civil records: the registry opens a record at the intake desk and at a load without one; a hub claimed later is seeded with it", function(fail)
	if (Missing()) then return {skipped = "civilrecords is not loaded"} end

	local datanet = ix.datanet
	local plugin = ix.plugin.list.civilrecords
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end
	if (!plugin) then return fail("civilrecords is not loaded as a plugin") end

	Scoped(function(defer)
		Tidy(defer)
		Forget(defer)
		KeepRegime(defer)

		local yaw = Ready(defer, bot)
		local character = bot:GetCharacter()
		local id = tostring(character:GetID())
		local archive = datanet.Archive(datanet.regime.root)

		if (!archive) then return fail("the regime's realm has no archive") end

		-- a character loading with no record anywhere the registry keeps gets one (two seconds on: run at once here)
		Unrecorded(id)

		Scoped(function(inner)
			Replace(inner, timer, "Simple", function(_, callback) callback() end)
			plugin:PlayerLoadedCharacter(bot, character)
		end)

		local loaded = datanet.ReplicaGet(archive, "records", id)

		if (!loaded) then return fail("PlayerLoadedCharacter opened no record for a character without one") end
		if (loaded.name != character:GetName() or loaded.status != "CITIZEN" or loaded.wanted != "") then
			fail("the record opened at load is " .. util.TableToJSON(loaded) .. ", not the character's name, CITIZEN, not wanted")
		end

		-- the intake desk gives a number: the registry opens the record with it
		plugin:CharacterRegistered(bot, character, character:GetName(), "90417")

		local row = datanet.ReplicaGet(archive, "records", id)

		if (!row or row.number != "90417") then return fail("CharacterRegistered did not open the record with its number: " .. util.TableToJSON(row or {})) end

		-- a hub claimed for the realm now starts from the archive
		local hub = Device(defer, bot, yaw, "ix_dnet_hub", 90, 0)
		local replica = datanet.HubReplica(hub)

		if (datanet.ReplicaGet(replica, "records", id)) then fail("an unclaimed hub already held the regime's record") end

		datanet.Claim(hub, datanet.regime.root)
		replica = datanet.HubReplica(hub)

		local seeded = replica and datanet.ReplicaGet(replica, "records", id)

		if (!seeded) then return fail("a hub claimed for the regime was not seeded from its archive") end
		if (seeded.number != "90417" or seeded.name != character:GetName()) then fail("the seeded record is " .. util.TableToJSON(seeded)) end
	end)
end)

GWH.Check("civil records: a unit finds a citizen by name, files an infraction, sets status and marks them wanted; the citizen reads MY RECORD without authors", function(fail)
	if (Missing()) then return {skipped = "civilrecords is not loaded"} end

	local datanet, records = ix.datanet, ix.civilrecords
	local bot, citizen = GWH.Bot(), S.Target()
	if (!bot) then return fail("no bot") end
	if (!citizen) then return fail("no second bot to be the citizen") end

	Scoped(function(defer)
		Tidy(defer)
		Forget(defer)
		KeepRegime(defer)

		local yaw = Ready(defer, bot)
		local hub, terminal = Office(defer, bot, yaw)
		local person = citizen:GetCharacter()
		local id = tostring(person:GetID())
		local name, filer = person:GetName(), bot:GetCharacter():GetName()
		local column = string.upper(datanet.Clean(filer, 12))

		records.OpenRecord(person, "77341")

		if (!datanet.ReplicaGet(datanet.HubReplica(hub), "records", id)) then return fail("the registry's record did not reach the regime's hub") end

		-- whatever the realm already held of this character counts too: what's filed here is measured from it
		local before = records.Entries(terminal, id)
		local base = records.Standing(before)
		local standing = string.format("STANDING %+d", base - 15)

		local unit = Card(bot, 2)
		local ok, why = Login(terminal, bot, unit, "4711")

		if (!ok) then return fail("the unit could not log in: " .. why) end
		if (!Open(terminal, bot, "CITIZEN RECORDS")) then return fail("a UNIT card's menu has no CITIZEN RECORDS:\n" .. Screen(terminal)) end

		local session = datanet.sessions[terminal]

		if (datanet.Page(session).page != "records") then return fail("CITIZEN RECORDS opened " .. tostring(datanet.Page(session).page)) end
		if (!RowWith(terminal, "CITIZEN RECORDS", "HUB " .. datanet.NodeID(hub))) then fail("CITIZEN RECORDS does not say it reads from the hub:\n" .. Screen(terminal)) end

		-- by name, as typed
		Type(terminal, bot, string.lower(name):sub(1, 24))

		if (!Pick(terminal, bot, "#77341", datanet.TOP + 3)) then return fail("searching '" .. name .. "' does not list #77341:\n" .. Screen(terminal)) end

		Key(terminal, bot, datanet.KEY_ENTER)

		if (datanet.Page(session).page != "record") then return fail("Enter on the result opened " .. tostring(datanet.Page(session).page)) end
		if (!RowWith(terminal, "#77341", string.upper(datanet.Clean(name, 34)))) then fail("the record is not headed with its number and name:\n" .. Screen(terminal)) end
		if (!RowWith(terminal, "STATUS CITIZEN", string.format("STANDING %+d", base))) then fail("a new record does not read STATUS CITIZEN and its standing:\n" .. Screen(terminal)) end
		if (!RowWith(terminal, "NOT WANTED")) then fail("a new record does not read NOT WANTED:\n" .. Screen(terminal)) end

		-- [F] an infraction of 15
		Key(terminal, bot, datanet.KEY_CHAR, "f")
		Key(terminal, bot, datanet.KEY_CHAR, "1")

		if (datanet.Page(session).page != "fileentry" or datanet.Page(session).state.step != "points") then
			return fail("[F] then 1 did not ask for an infraction's points:\n" .. Screen(terminal))
		end

		Type(terminal, bot, "15")
		Key(terminal, bot, datanet.KEY_ENTER)
		Type(terminal, bot, "gwh loitering at the checkpoint")
		Key(terminal, bot, datanet.KEY_ENTER)

		if (!RowWith(terminal, "FILE IT, SIGNED AS " .. string.upper(datanet.Clean(filer, 30)))) then fail("filing does not ask to sign it as the card's holder:\n" .. Screen(terminal)) end

		Key(terminal, bot, datanet.KEY_ENTER)

		if (tostring(session.message) != "FILED.") then fail("filing through the hub said '" .. tostring(session.message) .. "', not FILED.") end
		if (!RowWith(terminal, standing)) then fail("the record does not read " .. standing .. " once the infraction is filed:\n" .. Screen(terminal)) end
		if (!RowWith(terminal, "INFRACTION", "-15", column, "gwh loitering")) then fail("the entry is not listed with its points and the filer's column:\n" .. Screen(terminal)) end

		local entries = records.Entries(terminal, id)
		local entry = entries[1] and entries[1].data

		if (#entries != #before + 1 or !entry) then return fail(#entries - #before .. " entries on the record after filing one") end
		if (entry.kind != "infraction" or entry.points != -15 or entry.author != filer) then fail("the entry filed is " .. util.TableToJSON(entry)) end
		if (entry.card != unit:GetData("cert").serial or entry.node != datanet.NodeID(terminal)) then fail("the entry is not signed with the card and the node: " .. util.TableToJSON(entry)) end

		-- [S] civil status, 3 MALCOMPLIANT
		Key(terminal, bot, datanet.KEY_CHAR, "s")
		Key(terminal, bot, datanet.KEY_CHAR, "3")

		if (tostring(session.message) != "STATUS SET.") then fail("setting status said '" .. tostring(session.message) .. "'") end
		if (!RowWith(terminal, "STATUS MALCOMPLIANT")) then fail("the record does not read STATUS MALCOMPLIANT:\n" .. Screen(terminal)) end

		-- [W] wanted, and why
		Key(terminal, bot, datanet.KEY_CHAR, "w")
		Type(terminal, bot, "fled a search")
		Key(terminal, bot, datanet.KEY_ENTER)

		if (tostring(session.message) != "MARKED WANTED.") then fail("marking wanted said '" .. tostring(session.message) .. "'") end
		if (!RowWith(terminal, "WANTED: FLED A SEARCH")) then fail("the record has no WANTED bar:\n" .. Screen(terminal)) end

		local row = datanet.ReplicaGet(datanet.HubReplica(hub), "records", id)

		if (!row or row.wanted != "fled a search" or row.status != "MALCOMPLIANT") then fail("the hub's record is " .. util.TableToJSON(row or {})) end
		if (records.Standing(records.Entries(terminal, id)) != base - 15) then fail("the system's notes changed the standing") end

		datanet.StepAway(session)

		-- the citizen, at the same terminal with their own card
		local home = citizen:GetPos()

		defer(function()
			if (IsValid(citizen)) then
				citizen:SetPos(home)
				citizen.ixDatanetKeyWindow = nil
			end
		end)

		Lib.ResetBot(citizen)
		citizen:SetPos(bot:GetPos() + Angle(0, yaw, 0):Right() * -36)

		local papers = Card(citizen, 1)

		defer(function()
			if (ix.item.instances[papers:GetID()]) then
				papers:Remove()
			end
		end)

		ok, why = Login(terminal, citizen, papers, "2580")

		if (!ok) then return fail("the citizen could not log in: " .. why) end
		if (RowWith(terminal, "CITIZEN RECORDS")) then fail("a CITIZEN card's menu offers CITIZEN RECORDS:\n" .. Screen(terminal)) end
		if (!Open(terminal, citizen, "MY RECORD")) then return fail("a CITIZEN card's menu has no MY RECORD:\n" .. Screen(terminal)) end
		if (datanet.Page(session).page != "myrecord") then return fail("MY RECORD opened " .. tostring(datanet.Page(session).page)) end

		local screen = Screen(terminal)

		if (!RowWith(terminal, "#77341", string.upper(datanet.Clean(name, 34)))) then fail("MY RECORD is not the citizen's record:\n" .. screen) end
		if (!RowWith(terminal, standing) or !RowWith(terminal, "INFRACTION", "gwh loitering")) then fail("MY RECORD does not show the infraction and its standing:\n" .. screen) end
		if (!RowWith(terminal, "WANTED: FLED A SEARCH")) then fail("MY RECORD does not show the WANTED bar:\n" .. screen) end
		if (RowWith(terminal, "INFRACTION", column)) then fail("MY RECORD shows who filed the infraction:\n" .. screen) end

		Key(terminal, citizen, datanet.KEY_BACK)

		if (datanet.Page(session).page != "main") then fail("Backspace on MY RECORD did not go back to the menu") end
	end)
end)

GWH.Check("civil records: a terminal cut off from its hub reads no records; one with a data module reads its copy and says so", function(fail)
	if (Missing()) then return {skipped = "civilrecords is not loaded"} end

	local datanet, records = ix.datanet, ix.civilrecords
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		Tidy(defer)
		Forget(defer)
		KeepRegime(defer)

		local yaw = Ready(defer, bot)
		local hub, terminal = Office(defer, bot, yaw)
		local character = bot:GetCharacter()
		local id = tostring(character:GetID())
		local idH, idT = datanet.NodeID(hub), datanet.NodeID(terminal)
		local header = string.upper(datanet.Clean(character:GetName(), 34))

		records.OpenRecord(character, "52206")

		local unit = Card(bot, 2)
		local ok, why = Login(terminal, bot, unit, "1357")

		if (!ok) then return fail("the unit could not log in: " .. why) end

		local session = datanet.sessions[terminal]

		-- cut off, with no module: nothing answers
		datanet.Disconnect(idH, idT)
		datanet.RecomputeTopology()

		if (records.Get(terminal, id) != nil) then fail("a terminal cut off from its hub, with no module, read a record") end
		if (!Open(terminal, bot, "CITIZEN RECORDS")) then return fail("no CITIZEN RECORDS on the menu once cut off:\n" .. Screen(terminal)) end
		if (!session.cert) then return fail("cutting the cable logged the unit out") end
		if (!RowWith(terminal, "NOTHING ANSWERS FOR THE RECORDS HERE.")) then fail("CITIZEN RECORDS cut off does not say NOTHING ANSWERS FOR THE RECORDS HERE.:\n" .. Screen(terminal)) end
		if (!RowWith(terminal, "NO SOURCE")) then fail("CITIZEN RECORDS cut off does not say NO SOURCE:\n" .. Screen(terminal)) end

		Key(terminal, bot, datanet.KEY_BACK)

		-- the cable back, a module fitted on the hub's segment (it takes the hub's data), and cut off again
		datanet.Connect(hub, terminal, 3)
		datanet.RecomputeTopology()

		if (!datanet.Fit(terminal, "module", GiveItem(Inventory(bot), "dnet_module"))) then return fail("Fit refused a module in a claimed terminal") end

		local module = datanet.ModuleReplica(terminal)

		if (!module or !datanet.ReplicaGet(module, "records", id)) then return fail("a module fitted on the hub's segment did not take the records") end

		datanet.Disconnect(idH, idT)
		datanet.RecomputeTopology()

		local data, where = records.Get(terminal, id)

		if (!data or where != "local") then return fail("a terminal on its module read the record from '" .. tostring(where) .. "'") end
		if (!Open(terminal, bot, "CITIZEN RECORDS")) then return fail("no CITIZEN RECORDS on the menu on the module:\n" .. Screen(terminal)) end

		Type(terminal, bot, "52206")

		if (!Pick(terminal, bot, "#52206", datanet.TOP + 3)) then return fail("searching the module's copy does not list #52206:\n" .. Screen(terminal)) end

		Key(terminal, bot, datanet.KEY_ENTER)

		local screen = Screen(terminal)

		if (!RowWith(terminal, "#52206", header)) then fail("the module's copy of the record is not shown:\n" .. screen) end
		if (!RowWith(terminal, "LOCAL, SYNCED")) then fail("the record read from the module does not say LOCAL, SYNCED:\n" .. screen) end
		if (!RowWith(terminal, "READ FROM THIS NODE'S MODULE: IT MAY NOT BE CURRENT.")) then fail("the record read from the module does not say it may not be current:\n" .. screen) end
	end)
end)

GWH.Check("civil records: entries filed on both sides of a cut cable all count once the two sides meet", function(fail)
	if (Missing()) then return {skipped = "civilrecords is not loaded"} end

	local datanet, records = ix.datanet, ix.civilrecords
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		Tidy(defer)
		Forget(defer)
		KeepRegime(defer)

		local yaw = Ready(defer, bot)
		local hub, terminal = Office(defer, bot, yaw)
		local other = Claimed(defer, bot, yaw, "ix_dnet_terminal", 50, 30)
		local character = bot:GetCharacter()
		local id = tostring(character:GetID())

		datanet.Connect(hub, other, 3)
		records.OpenRecord(character, "61180")
		datanet.RecomputeTopology()

		if (!datanet.Fit(terminal, "module", GiveItem(Inventory(bot), "dnet_module"))) then return fail("Fit refused a module in a claimed terminal") end

		local base = records.Standing(records.Entries(terminal, id))

		datanet.Disconnect(datanet.NodeID(hub), datanet.NodeID(terminal))
		datanet.RecomputeTopology()

		local here = records.File(terminal, id, "infraction", -5, "gwh filed on the module", {name = "GWH A", card = ""})
		local there = records.File(other, id, "infraction", -7, "gwh filed on the hub", {name = "GWH B", card = ""})

		if (here != "local") then fail("filing on the cut-off terminal went to '" .. tostring(here) .. "', not its module") end
		if (there != "hub") then fail("filing on the hub's side went to '" .. tostring(there) .. "', not the hub") end
		if (records.Standing(records.Entries(terminal, id)) != base - 5) then fail("the cut-off side does not count only its own entry") end
		if (records.Standing(records.Entries(other, id)) != base - 7) then fail("the hub's side does not count only its own entry") end

		datanet.Connect(hub, terminal, 3)
		datanet.RecomputeTopology()

		local joined, far = records.Standing(records.Entries(terminal, id)), records.Standing(records.Entries(other, id))

		if (joined != base - 12 or far != base - 12) then
			fail(string.format("once joined the standing is %+d here and %+d there, not %+d on both", joined - base, far - base, -12))
		end
	end)
end)

GWH.Check("civil records: ACCESS LOG lists a lock's DOOR LOCKED and, filtered by its node, only its lines", function(fail)
	if (Missing()) then return {skipped = "civilrecords is not loaded"} end
	if (!scripted_ents.GetStored("ix_combinelock")) then return {skipped = "no ix_combinelock entity"} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		Tidy(defer)
		Forget(defer)
		KeepRegime(defer)

		local yaw = Ready(defer, bot)
		local hub, terminal = Office(defer, bot, yaw)
		local lock = Claimed(defer, bot, yaw, "ix_combinelock", 50, 40)
		local idL, idT = datanet.NodeID(lock), datanet.NodeID(terminal)

		datanet.Connect(hub, lock, 3)
		datanet.RecomputeTopology()

		local command = Card(bot, 3)

		if (!datanet.UseLock(lock, bot)) then return fail("a COMMAND card did not work a regime lock on the hub's segment") end
		if (!lock:GetLocked()) then fail("working the lock did not lock it") end

		local ok, why = Login(terminal, bot, command, "8642")

		if (!ok) then return fail("the commander could not log in: " .. why) end
		if (!Open(terminal, bot, "ACCESS LOG")) then return fail("a COMMAND card's menu has no ACCESS LOG:\n" .. Screen(terminal)) end

		local session = datanet.sessions[terminal]

		if (datanet.Page(session).page != "accesslog") then return fail("ACCESS LOG opened " .. tostring(datanet.Page(session).page)) end
		if (!RowWith(terminal, idL, "DOOR LOCKED")) then fail("ACCESS LOG does not list the lock's DOOR LOCKED:\n" .. Screen(terminal)) end
		if (!RowWith(terminal, idT, "LOGIN")) then fail("ACCESS LOG does not list the login at the terminal:\n" .. Screen(terminal)) end

		Type(terminal, bot, idL)

		if (!RowWith(terminal, idL, "DOOR LOCKED")) then fail("filtered by " .. idL .. ", ACCESS LOG lost the lock's line:\n" .. Screen(terminal)) end
		if (RowWith(terminal, idT, "LOGIN")) then fail("filtered by " .. idL .. ", ACCESS LOG still lists the terminal's login:\n" .. Screen(terminal)) end

		Key(terminal, bot, datanet.KEY_ENTER)

		if (datanet.Page(session).page != "logentry") then return fail("Enter on the line opened " .. tostring(datanet.Page(session).page)) end
		if (!RowWith(terminal, "LOG LINE") or !RowWith(terminal, "WHERE", idL) or !RowWith(terminal, "ACTION", "DOOR LOCKED")) then
			fail("the log line read does not say where and what:\n" .. Screen(terminal))
		end

		local by = RowWith(terminal, "BY")

		if (!by or !by:find(string.upper(datanet.Clean(bot:GetCharacter():GetName(), 30)), 1, true)) then fail("the log line does not name the card's holder:\n" .. Screen(terminal)) end
	end)
end)

GWH.Check("civil records: the old datafile's table is moved into the records once: status, wanted and standing", function(fail)
	if (Missing()) then return {skipped = "civilrecords is not loaded"} end
	if (mysql.module != "sqlite" or !sql) then return {skipped = "the database is not sqlite"} end

	local datanet, records = ix.datanet, ix.civilrecords
	local id = "990000777"

	Scoped(function(defer)
		Tidy(defer)
		Forget(defer)
		KeepRegime(defer)

		-- the flag that says it's done, cleared for the check and put back
		local flag = ix.data.Get("civilRecordsMigrated", nil, false, true)

		flag = istable(flag) and table.Copy(flag) or flag

		defer(function()
			if (flag == nil) then
				ix.data.Delete("civilRecordsMigrated", false, true)
			else
				ix.data.Set("civilRecordsMigrated", flag, false, true)
			end
		end)

		ix.data.Set("civilRecordsMigrated", {}, false, true)

		-- the datafile's table as the plugin left it, with one character's file
		local bTable = sql.TableExists("ix_datafile")

		defer(function()
			if (bTable) then
				sql.Query("DELETE FROM ix_datafile WHERE CharacterID = " .. sql.SQLStr(id))
			else
				sql.Query("DROP TABLE ix_datafile")
			end
		end)

		if (!bTable and sql.Query("CREATE TABLE ix_datafile (CharacterID VARCHAR(50), CharacterName TEXT, SteamID TEXT, "
			.. "`Schema` TEXT, GenericData TEXT, Datafile TEXT)") == false) then
			return fail("could not make ix_datafile: " .. tostring(sql.LastError()))
		end

		local generic = util.TableToJSON({civilStatus = "Black", points = -20, sc = 5, bol = {true, "arson"}})
		local filed = util.TableToJSON({{category = "civil", text = "gwh caught out after curfew", points = -10,
			poster = {"Unit 1"}}})

		if (sql.Query(string.format("INSERT INTO ix_datafile (CharacterID, CharacterName, SteamID, `Schema`, GenericData, "
			.. "Datafile) VALUES (%s, %s, %s, %s, %s, %s)", sql.SQLStr(id), sql.SQLStr("Old Timer"), sql.SQLStr("GWH"),
			sql.SQLStr(Schema.folder), sql.SQLStr(generic), sql.SQLStr(filed))) == false) then
			return fail("could not fill ix_datafile: " .. tostring(sql.LastError()))
		end

		local archive = datanet.Archive(datanet.regime.root)

		local function Entries()
			local list = {}

			for _, row in ipairs(datanet.ReplicaRows(archive, "entries")) do
				if (row.data.record == id) then
					list[#list + 1] = row
				end
			end

			return list
		end

		records.Migrate()

		local row = datanet.ReplicaGet(archive, "records", id)

		if (!row) then return fail("the datafile's character has no record after the migration") end
		if (row.name != "Old Timer") then fail("the migrated record is named '" .. tostring(row.name) .. "'") end
		if (row.status != "MALCOMPLIANT") then fail("civil status Black became '" .. tostring(row.status) .. "', not MALCOMPLIANT") end
		if (row.wanted != "arson") then fail("the BOL became wanted '" .. tostring(row.wanted) .. "', not arson") end

		local entries = Entries()

		if (records.Standing(entries) != -25) then fail("the migrated standing is " .. records.Standing(entries) .. ", not -25 (-10 filed, -20 + 5 carried)") end
		if (#entries != 3) then fail(#entries .. " entries migrated, not 3 (the infraction, the prior status, the carried standing)") end

		local done = ix.data.Get("civilRecordsMigrated", {}, false, true)

		if (!done.done or (tonumber(done.files) or 0) < 1) then fail("the migration did not record that it was done: " .. util.TableToJSON(done)) end

		-- once
		records.Migrate()

		if (#Entries() != #entries) then fail("a second migration moved the datafile in again: " .. #Entries() .. " entries") end
	end)
end)

GWH.Check("civil records: the datafile plugin and its commands, /ViewData among them, are gone", function(fail)
	if (Missing()) then return {skipped = "civilrecords is not loaded"} end

	if (ix.plugin.list.datafile) then fail("the datafile plugin is still loaded") end

	for _, name in ipairs({"viewdata", "datafile", "cleardatafile", "managedatafile", "restrictdatafile"}) do
		if (ix.command.list[name]) then fail("/" .. name .. " is still a command") end
	end

	for _, app in ipairs({"myrecord", "records", "accesslog"}) do
		local found = false

		for _, registered in ipairs(ix.datanet.apps) do
			found = found or registered.id == app
		end

		if (!found) then fail("the " .. app .. " app is not registered") end
	end
end)
