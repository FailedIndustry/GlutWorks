-- Datanet (datanet), layer 2: data that lives somewhere. A hub answering for its whole segment and its lamps;
-- a notice posted key by key at a terminal landing on the hub; a data module fitted through the device's options
-- answering for its terminal alone when the hub is cut off, and merging both ways when the cable is mended; the
-- source setting cycled on THIS NODE and obeyed; two hubs on one segment kept as one store, drifting apart when
-- cut and merging (newest stamp winning, deletions travelling) when joined; a data stick carrying notices from a
-- served terminal to a lonely one; a hub unbolted and placed again with its store; and replicas saved to, read
-- back from and saved again in the database. How the lamps look and the screens on the glass are seen in play
-- (the datanet tours).
--
-- Every check runs in one tick (Lib.Datanet's header says what that means for devices and segments). Each takes
-- away the replicas it made, in memory and in ix_dnet_replicas, and empties what was fitted to its devices
-- before they go, so nothing drops at their feet.

local Lib = GWH.Lib
local Scoped, Replace, Inventory, GiveItem = Lib.Scoped, Lib.Replace, Lib.Inventory, Lib.GiveItem

local Dnet = Lib.Datanet
local RemoveNow, Tidy, Ready, Place, Blocker = Dnet.RemoveNow, Dnet.Tidy, Dnet.Ready, Dnet.Place, Dnet.Blocker
local Choose, Key, Screen, RowWith, Open = Dnet.Choose, Dnet.Key, Dnet.Screen, Dnet.RowWith, Dnet.Open

local function Missing()
	return !ix.datanet or !ix.datanet.datasets or !ix.datanet.datasets.notices or !ix.datanet.kinds.ix_dnet_hub
		or !Dnet
end

-- A device placed as Lib.Datanet.Place places it, whose slots are emptied just before it's taken out: a device
-- removed with something fitted drops it at its feet.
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

-- The notice of a replica whose text is `text` ({key, data, stamp}), or nil.
local function Notice(replica, text)
	for _, row in ipairs(replica and ix.datanet.ReplicaRows(replica, "notices") or {}) do
		if (row.data.text == text) then
			return row
		end
	end
end

-- Posts a notice at a terminal as its operator does: steps up to it, back to the main menu, NOTICES by its figure,
-- P, the text typed (as many letters to a message as the client sends together), Enter. Returns what the screen's
-- message line said, or nil and why it got nowhere.
local function Post(terminal, bot, text)
	local datanet = ix.datanet

	datanet.Operate(terminal, bot)

	local session = datanet.sessions[terminal]

	if (!session or session.operator != bot) then
		return nil, "Operate did not put the bot at " .. datanet.NodeID(terminal)
	end

	datanet.Reset(session)

	if (!Open(terminal, bot, "NOTICES")) then
		return nil, "no NOTICES on the main menu:\n" .. Screen(terminal)
	end

	if (datanet.Page(session).page != "notices") then
		return nil, "choosing NOTICES opened " .. tostring(datanet.Page(session).page) .. ":\n" .. Screen(terminal)
	end

	Key(terminal, bot, datanet.KEY_CHAR, "p")

	if (datanet.Page(session).page != "postnotice") then
		return nil, "P on NOTICES opened " .. tostring(datanet.Page(session).page) .. ":\n" .. Screen(terminal)
	end

	for i = 1, #text, datanet.keyLetters do
		Key(terminal, bot, datanet.KEY_CHAR, text:sub(i, i + datanet.keyLetters - 1))
	end

	Key(terminal, bot, datanet.KEY_ENTER)

	return tostring(session.message)
end

-- Moves a freshly opened list's choice to the row holding `text`, the list drawn from screen row `first`, with
-- the Down presses a player would make. Returns whether the row was there.
local function Pick(terminal, bot, text, first)
	Screen(terminal)

	local rows = ix.datanet.ScreenRows(terminal)

	for y = first, #rows - 2 do
		if (rows[y]:find(text, 1, true)) then
			if (y > first) then
				Key(terminal, bot, ix.datanet.KEY_DOWN, y - first)
			end

			return true
		end
	end

	return false
end

-- Where THIS NODE says a device reads from ("HUB", "LOCAL", "HUB, ELSE LOCAL"), from the row that says it.
local function ReadsFrom(terminal)
	Screen(terminal)

	local row = RowWith(terminal, "READS FROM ")

	return row and row:match("READS FROM (.-)%s%s+") or row
end

local function Reachable(fail, bot, ...)
	for _, device in ipairs({...}) do
		if (!ix.datanet.CanReach(bot, device)) then
			fail("the bot cannot reach a " .. device:GetClass() .. " placed in front of it: " .. Blocker(bot, device))
			return false
		end
	end

	return true
end

GWH.Check("datanet data: a hub answers for its whole segment and turns its lamps blue; cut off, nothing answers", function(fail)
	if (Missing()) then return {skipped = "datanet layer 2 is not loaded"} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		Tidy(defer)
		Forget(defer)

		local yaw = Ready(defer, bot)
		local hub = Device(defer, bot, yaw, "ix_dnet_hub", 110, -40)
		local junction = Device(defer, bot, yaw, "ix_dnet_junction", 80, 40)
		local terminal = Device(defer, bot, yaw, "ix_dnet_terminal", 50, 0)
		local idJ, idT = datanet.NodeID(junction), datanet.NodeID(terminal)

		if (!datanet.NodeID(hub):match("^H%-%w%w%w%w$")) then fail("a hub's node ID is '" .. datanet.NodeID(hub) .. "', not H- and four letters") end

		-- the terminal reaches the hub through the junction box: two hops, one segment
		datanet.Connect(hub, junction, 3)
		datanet.Connect(junction, terminal, 3)
		datanet.RecomputeTopology()

		local replica, where, holder = datanet.View(terminal, "notices")

		if (!replica) then return fail("nothing answers NOTICES for a terminal two hops from a hub") end
		if (where != "hub") then fail("the terminal reads NOTICES from '" .. tostring(where) .. "', not the hub") end
		if (replica != datanet.HubReplica(hub)) then fail("the terminal reads a replica that is not the hub's own store") end
		if (holder != hub) then fail("View names " .. tostring(holder) .. " as what answers, not the hub") end

		for _, device in ipairs({hub, junction, terminal}) do
			if (datanet.Lamp(device) != datanet.LAMP_SERVED) then
				fail("the " .. device:GetClass() .. "'s lamp is " .. datanet.Lamp(device) .. " on a segment a hub answers for, not served (blue)")
			end
		end

		-- the terminal's cable taken away: nothing answers it, and it is alone; the hub still answers for the rest
		datanet.Disconnect(idJ, idT)
		datanet.RecomputeTopology()

		if (datanet.View(terminal, "notices") != nil) then fail("a terminal cut off from the hub, with no module, still has something answering it") end
		if (datanet.Read(terminal, "notices", "gwh-none") != nil) then fail("Read through a terminal nothing answers gave data") end
		if (datanet.Lamp(terminal) != datanet.LAMP_ALONE) then fail("the cut-off terminal's lamp is " .. datanet.Lamp(terminal) .. ", not alone (red)") end
		if (datanet.Lamp(junction) != datanet.LAMP_SERVED) then fail("the junction box still cabled to the hub has lamp " .. datanet.Lamp(junction)) end
		if (datanet.Lamp(hub) != datanet.LAMP_SERVED) then fail("the hub's own lamp is " .. datanet.Lamp(hub) .. ": a hub answers for itself") end
	end)
end)

GWH.Check("datanet data: a notice posted key by key at a terminal lands on the hub and is listed on the board", function(fail)
	if (Missing()) then return {skipped = "datanet layer 2 is not loaded"} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local text = "gwh ration queue at the plaza"

	Scoped(function(defer)
		Tidy(defer)
		Forget(defer)

		local yaw = Ready(defer, bot)
		local hub = Device(defer, bot, yaw, "ix_dnet_hub", 110, 0)
		local terminal = Device(defer, bot, yaw, "ix_dnet_terminal", 50, -20)
		local idH, idT = datanet.NodeID(hub), datanet.NodeID(terminal)

		datanet.Connect(hub, terminal, 3)
		datanet.RecomputeTopology()

		local message, why = Post(terminal, bot, text)

		if (!message) then return fail(why) end
		if (message != "POSTED.") then fail("posting through the hub said '" .. message .. "', not POSTED.") end

		local row = Notice(datanet.HubReplica(hub), text)

		if (!row) then return fail("the notice posted at " .. idT .. " is not on the hub " .. idH) end
		if (row.data.author != bot:GetCharacter():GetName()) then fail("the notice is signed '" .. tostring(row.data.author) .. "', not by whoever stood at the terminal") end
		if (row.data.node != idT) then fail("the notice names the node " .. tostring(row.data.node) .. ", not " .. idT) end

		local screen = Screen(terminal)

		if (datanet.Page(datanet.sessions[terminal]).page != "notices") then fail("posting did not go back to the board:\n" .. screen) end
		if (!RowWith(terminal, "NOTICES", "HUB " .. idH)) then fail("the board does not say it reads from HUB " .. idH .. ":\n" .. screen) end
		if (!RowWith(terminal, text, string.upper(row.data.author))) then fail("the board does not list the notice with its author:\n" .. screen) end
	end)
end)

GWH.Check("datanet data: a module fitted through the options answers when the hub is cut off, and merges both ways when it's back", function(fail)
	if (Missing()) then return {skipped = "datanet layer 2 is not loaded"} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local first, second, third = "gwh c heard everywhere", "gwh c posted while cut off", "gwh c posted on the hub side"

	Scoped(function(defer)
		Tidy(defer)
		Forget(defer)

		-- the module is screwed in for its seconds: the stare is taken as held to the end
		local stared

		Replace(defer, FindMetaTable("Player"), "DoStaredAction", function(client, entity, callback, time)
			stared = time
			callback()
		end)

		local yaw = Ready(defer, bot)
		local inventory = Inventory(bot)

		defer(function() bot:SetAction() end)

		local hub = Device(defer, bot, yaw, "ix_dnet_hub", 110, 0)
		local terminal = Device(defer, bot, yaw, "ix_dnet_terminal", 50, -40)
		local other = Device(defer, bot, yaw, "ix_dnet_terminal", 50, 40)
		local idH, idT = datanet.NodeID(hub), datanet.NodeID(terminal)

		if (!Reachable(fail, bot, terminal)) then return end

		datanet.Connect(hub, terminal, 3)
		datanet.Connect(hub, other, 3)
		datanet.RecomputeTopology()

		-- Fit data module, as held Use offers it
		GiveItem(inventory, "dnet_module")
		Choose(bot, terminal, "Fit data module", {dnet = "fit", slot = "module"})

		local fitted = datanet.Fitted(terminal, "module")

		if (!fitted) then return fail("Fit data module fitted nothing") end
		if (stared != datanet.slotItems.module.seconds) then fail("fitting the module was not a " .. datanet.slotItems.module.seconds .. "-second stared action (" .. tostring(stared) .. ")") end
		if (#inventory:GetItemsByUniqueID("dnet_module") != 0) then fail("the fitted module is still in the bot's hands") end
		if (terminal:GetNW2String("ixDnetSlot_module", "") != "dnet_module") then fail("clients are not told a module is fitted (ixDnetSlot_module is '" .. terminal:GetNW2String("ixDnetSlot_module", "") .. "')") end
		if (bot.ixDnetBusy) then fail("the bot is still busy once the module is in") end

		local module, hubReplica = datanet.ModuleReplica(terminal), datanet.HubReplica(hub)

		if (!module or fitted.data.replica != module.id) then return fail("the fitted module holds no replica of its own") end
		if (module == hubReplica) then return fail("the module's replica is the hub's") end

		-- served: a post reaches the hub and the module both
		local message, why = Post(terminal, bot, first)

		if (!message) then return fail(why) end
		if (!Notice(hubReplica, first) or !Notice(module, first)) then fail("a post through the hub did not reach both the hub and the fitted module") end

		-- the cable pulled: the module answers, for this terminal alone
		datanet.Disconnect(idH, idT)
		datanet.RecomputeTopology()

		local replica, where = datanet.View(terminal, "notices")

		if (replica != module or where != "local") then return fail("cut off from the hub, the terminal reads '" .. tostring(where) .. "', not its module") end
		if (datanet.Lamp(terminal) != datanet.LAMP_ALONE) then fail("the cut-off terminal's lamp is " .. datanet.Lamp(terminal) .. ", not alone") end

		message, why = Post(terminal, bot, second)

		if (!message) then return fail(why) end
		if (message != "POSTED HERE. IT GOES OUT WHEN THIS NODE NEXT MEETS A HUB.") then fail("posting on the module said '" .. message .. "'") end
		if (!Notice(module, second)) then fail("the post made while cut off is not on the module") end
		if (Notice(hubReplica, second)) then fail("the post made while cut off reached the hub") end
		if (!RowWith(terminal, "LOCAL, SYNCED")) then fail("the board does not say it reads a local copy:\n" .. Screen(terminal)) end

		-- meanwhile, on the hub's side
		if (datanet.Write(other, "notices", "gwh-c-third", {author = "GWH", text = third, node = datanet.NodeID(other), time = os.time()}) != "hub") then
			fail("a write at the terminal still on the hub did not go through the hub")
		end

		if (Notice(module, third)) then fail("a write on the hub's side reached the cut-off module") end

		-- the cable run again: both have both
		datanet.Connect(hub, terminal, 3)
		datanet.RecomputeTopology()

		if (!Notice(hubReplica, second)) then fail("the hub did not take the post made on the module once the cable was back") end
		if (!Notice(module, third)) then fail("the module did not take the hub's post once the cable was back") end
		if (!datanet.InStep(hubReplica, module, "notices")) then fail("the hub and the module are not in step once merged") end
		if (select(2, datanet.View(terminal, "notices")) != "hub") then fail("the terminal does not read from the hub again once it's back") end
		if ((datanet.SyncAge(module, "notices") or 60) >= 60) then fail("the module does not count as synced now it met the hub (" .. tostring(datanet.SyncAge(module, "notices")) .. ")") end
	end)
end)

GWH.Check("datanet data: [S] on THIS NODE cycles where a terminal reads, and View obeys HUB, LOCAL and HUB, ELSE LOCAL", function(fail)
	if (Missing()) then return {skipped = "datanet layer 2 is not loaded"} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		Tidy(defer)
		Forget(defer)

		local yaw = Ready(defer, bot)
		local inventory = Inventory(bot)
		local hub = Device(defer, bot, yaw, "ix_dnet_hub", 110, 0)
		local terminal = Device(defer, bot, yaw, "ix_dnet_terminal", 50, 0)
		local idH, idT = datanet.NodeID(hub), datanet.NodeID(terminal)
		local hubReplica = datanet.HubReplica(hub)

		-- the hub holds a notice, which the module takes as it's fitted on the hub's segment
		datanet.ReplicaPut(hubReplica, "notices", "gwh-d", {text = "gwh d"}, datanet.NextStamp(), hubReplica.id)
		datanet.Connect(hub, terminal, 3)
		datanet.RecomputeTopology()

		if (!datanet.Fit(terminal, "module", GiveItem(inventory, "dnet_module"))) then return fail("Fit refused a module in a terminal") end

		local module = datanet.ModuleReplica(terminal)

		if (!Notice(module, "gwh d")) then fail("a module fitted on a hub's segment did not take the hub's data") end

		local function Reads(label, wantWhere)
			local replica, where = datanet.View(terminal, "notices")

			if (where != wantWhere or (wantWhere == "hub" and replica != hubReplica) or (wantWhere == "local" and replica != module)) then
				fail(label .. ": View says '" .. tostring(where) .. "', not '" .. tostring(wantWhere) .. "'")
			end
		end

		datanet.Operate(terminal, bot)
		datanet.Reset(datanet.GetSession(terminal))

		if (!Open(terminal, bot, "THIS NODE")) then return fail("no THIS NODE on the main menu:\n" .. Screen(terminal)) end

		local session = datanet.sessions[terminal]
		local screen = Screen(terminal)

		if (ReadsFrom(terminal) != "HUB, ELSE LOCAL") then fail("THIS NODE does not say READS FROM HUB, ELSE LOCAL at first:\n" .. screen) end
		if (!RowWith(terminal, "HUB " .. idH .. " ANSWERS")) then fail("THIS NODE does not say HUB " .. idH .. " ANSWERS:\n" .. screen) end
		if (!RowWith(terminal, "MODULE " .. module.id, "1 ROWS", "HUB SYNC NOW")) then fail("THIS NODE does not show the module, its row and its sync:\n" .. screen) end
		-- layer 2 says "[S] CHANGE WHERE IT READS"; from layer 3 the row also offers fallback and record: "[S] READS"
		if (!RowWith(terminal, "[S] CHANGE WHERE IT READS") and !RowWith(terminal, "[S] READS")) then
			fail("THIS NODE does not offer [S]:\n" .. screen)
		end

		Reads("HUB, ELSE LOCAL with the hub cabled", "hub")

		-- [S]: HUB
		Key(terminal, bot, datanet.KEY_CHAR, "s")

		if (datanet.Setting(terminal, "source") != datanet.SOURCE_HUB) then return fail("[S] set the source to " .. tostring(datanet.Setting(terminal, "source")) .. ", not hub") end
		if (session.message != idT .. " NOW READS FROM HUB.") then fail("[S] said '" .. tostring(session.message) .. "'") end
		if (ReadsFrom(terminal) != "HUB") then fail("THIS NODE does not say READS FROM HUB:\n" .. Screen(terminal)) end

		Reads("HUB with the hub cabled", "hub")

		-- [S]: LOCAL, though the hub is right there
		Key(terminal, bot, datanet.KEY_CHAR, "s")

		if (datanet.Setting(terminal, "source") != datanet.SOURCE_LOCAL) then return fail("a second [S] set the source to " .. tostring(datanet.Setting(terminal, "source")) .. ", not local") end
		if (ReadsFrom(terminal) != "LOCAL") then fail("THIS NODE does not say READS FROM LOCAL:\n" .. Screen(terminal)) end

		Reads("LOCAL with the hub cabled", "local")

		-- the cable gone
		datanet.Disconnect(idH, idT)
		datanet.RecomputeTopology()

		Reads("LOCAL cut off", "local")

		Screen(terminal)

		if (!RowWith(terminal, "NO HUB ANSWERS")) then fail("THIS NODE does not say NO HUB ANSWERS once cut off:\n" .. Screen(terminal)) end

		-- [S]: back round to HUB, ELSE LOCAL, then HUB
		Key(terminal, bot, datanet.KEY_CHAR, "s")

		if (datanet.Setting(terminal, "source") != datanet.SOURCE_EITHER) then fail("a third [S] set the source to " .. tostring(datanet.Setting(terminal, "source")) .. ", not either") end

		Reads("HUB, ELSE LOCAL cut off", "local")

		Key(terminal, bot, datanet.KEY_CHAR, "s")
		Reads("HUB cut off", nil)

		if (datanet.Write(terminal, "notices", "gwh-d-nowhere", {text = "gwh d nowhere"}) != nil) then fail("a write went somewhere with the source HUB and no hub") end
		if (Notice(module, "gwh d nowhere")) then fail("a write with the source HUB and no hub went to the module") end
	end)
end)

GWH.Check("datanet data: two hubs on one segment get the same writes; cut apart they drift; joined they merge, newest first", function(fail)
	if (Missing()) then return {skipped = "datanet layer 2 is not loaded"} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		Tidy(defer)
		Forget(defer)

		local yaw = Ready(defer, bot)
		local a = Device(defer, bot, yaw, "ix_dnet_hub", 110, -60)
		local b = Device(defer, bot, yaw, "ix_dnet_hub", 110, 60)
		local terminalA = Device(defer, bot, yaw, "ix_dnet_terminal", 50, -40)
		local terminalB = Device(defer, bot, yaw, "ix_dnet_terminal", 50, 40)
		local idA, idB = datanet.NodeID(a), datanet.NodeID(b)

		datanet.Connect(a, terminalA, 2)
		datanet.Connect(b, terminalB, 2)
		datanet.Connect(a, b, 3)
		datanet.RecomputeTopology()

		local ra, rb = datanet.HubReplica(a), datanet.HubReplica(b)

		if (ra == rb) then return fail("two hubs hold one replica table") end
		if (#datanet.HubsFor(terminalA) != 2) then fail("a terminal on a segment with two hubs finds " .. #datanet.HubsFor(terminalA) .. " hubs") end

		local function Write(terminal, key, text)
			return datanet.Write(terminal, "notices", key, text and {author = "GWH", text = text, node = datanet.NodeID(terminal), time = os.time()})
		end

		-- joined: one write, both stores
		if (Write(terminalA, "gwh-e-one", "gwh e one") != "hub") then return fail("a write at a served terminal did not go through a hub") end
		if (!Notice(ra, "gwh e one") or !Notice(rb, "gwh e one")) then fail("a write on a segment with two hubs did not reach both") end
		if (!datanet.InStep(ra, rb, "notices")) then fail("two hubs on one segment are not in step after a write") end

		-- cut apart: each side writes, one row on both, and one deleted
		datanet.Disconnect(idA, idB)
		datanet.RecomputeTopology()

		if (datanet.SameSegment(a, b)) then return fail("the hubs are still one segment once their cable is gone") end

		Write(terminalB, "gwh-e-two", "gwh e two")
		Write(terminalA, "gwh-e-three", "gwh e three")
		Write(terminalB, "gwh-e-same", "gwh e same, older")
		Write(terminalA, "gwh-e-same", "gwh e same, newer")
		Write(terminalB, "gwh-e-one", nil)

		if (Notice(ra, "gwh e two") or Notice(rb, "gwh e three")) then fail("a write on one side of the cut reached the other side's hub") end
		if (!Notice(ra, "gwh e one")) then fail("deleting a row on one side of the cut deleted it on the other") end
		if (datanet.InStep(ra, rb, "notices")) then fail("the hubs are still in step after writes on both sides of the cut") end

		-- joined again: both hold everything, the newer of the two rows written under one key, and the deletion
		datanet.Connect(a, b, 3)
		datanet.RecomputeTopology()

		for name, replica in pairs({[idA] = ra, [idB] = rb}) do
			if (!Notice(replica, "gwh e two") or !Notice(replica, "gwh e three")) then fail(name .. " does not hold both sides' writes once joined") end
			if ((datanet.ReplicaGet(replica, "notices", "gwh-e-same") or {}).text != "gwh e same, newer") then
				fail(name .. " holds '" .. tostring((datanet.ReplicaGet(replica, "notices", "gwh-e-same") or {}).text) .. "' for a row written on both sides, not the newer")
			end
			if (Notice(replica, "gwh e one")) then fail(name .. " still holds a row deleted on one side once joined") end
		end

		if (!datanet.InStep(ra, rb, "notices")) then fail("the hubs are not in step once joined again") end
	end)
end)

GWH.Check("datanet data: a data stick copies the board at a served terminal and sends it to a lonely one's module", function(fail)
	if (Missing()) then return {skipped = "datanet layer 2 is not loaded"} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local text = "gwh curfew at nine"

	Scoped(function(defer)
		Tidy(defer)
		Forget(defer)

		local yaw = Ready(defer, bot)
		local inventory = Inventory(bot)
		local hub = Device(defer, bot, yaw, "ix_dnet_hub", 110, -40)
		local served = Device(defer, bot, yaw, "ix_dnet_terminal", 50, -40)
		local lonely = Device(defer, bot, yaw, "ix_dnet_terminal", 50, 40)
		local list = datanet.TOP + 2

		if (!Reachable(fail, bot, served, lonely)) then return end

		datanet.Connect(hub, served, 3)
		datanet.RecomputeTopology()

		local message, why = Post(served, bot, text)

		if (!message) then return fail(why) end

		-- the lonely terminal runs on a module that never met a hub
		if (!datanet.Fit(lonely, "module", GiveItem(inventory, "dnet_module"))) then return fail("Fit refused a module in a terminal") end

		local module = datanet.ModuleReplica(lonely)

		if (Notice(module, text)) then return fail("a module nowhere near the hub already holds its notice") end

		-- in at the served terminal: DATA STICK, [C]
		GiveItem(inventory, "dnet_stick")
		Choose(bot, served, "Insert data stick", {dnet = "fit", slot = "stick"})

		if (!datanet.Fitted(served, "stick")) then return fail("Insert data stick fitted nothing") end
		if (#inventory:GetItemsByUniqueID("dnet_stick") != 0) then fail("the inserted stick is still in the bot's hands") end

		datanet.Operate(served, bot)
		datanet.Reset(datanet.GetSession(served))

		if (!Open(served, bot, "DATA STICK")) then return fail("no DATA STICK on the main menu with a stick in:\n" .. Screen(served)) end

		local session = datanet.sessions[served]
		local stick = datanet.StickReplica(session)

		if (datanet.Page(session).page != "stick" or !stick) then return fail("choosing DATA STICK opened " .. tostring(datanet.Page(session).page) .. ":\n" .. Screen(served)) end
		if (!RowWith(served, "DATA STICK " .. stick.id)) then fail("the page does not name the stick " .. stick.id .. ":\n" .. Screen(served)) end
		if (!Pick(served, bot, "NOTICES", list)) then return fail("DATA STICK does not list NOTICES:\n" .. Screen(served)) end

		Key(served, bot, datanet.KEY_CHAR, "c")

		if (!Notice(stick, text)) then return fail("[C] copied nothing to the stick: '" .. tostring(session.message) .. "'") end
		if (!tostring(session.message):find("ROWS COPIED TO THE STICK", 1, true)) then fail("[C] said '" .. tostring(session.message) .. "'") end

		-- out again, into the bot's hands, carrying its replica
		Choose(bot, served, "Take out data stick", {dnet = "unfit", slot = "stick"})

		local item = inventory:GetItemsByUniqueID("dnet_stick")[1]

		if (datanet.Fitted(served, "stick")) then return fail("Take out data stick left it in") end
		if (!item) then return fail("the stick taken out is not in the bot's hands") end
		if (item:GetData("replica") != stick.id) then fail("the stick taken out names the replica " .. tostring(item:GetData("replica")) .. ", not " .. stick.id) end

		-- in at the lonely one: a terminal waits for [S] rather than merging as the stick goes in
		Choose(bot, lonely, "Insert data stick", {dnet = "fit", slot = "stick"})

		if (!datanet.Fitted(lonely, "stick")) then return fail("Insert data stick at the lonely terminal fitted nothing") end
		if (Notice(module, text)) then fail("a stick going into a terminal merged with its module before anyone sent it") end

		datanet.Operate(lonely, bot)
		datanet.Reset(datanet.GetSession(lonely))

		if (!Open(lonely, bot, "DATA STICK")) then return fail("no DATA STICK on the lonely terminal's menu:\n" .. Screen(lonely)) end
		if (!Pick(lonely, bot, "NOTICES", list)) then return fail("the lonely terminal's DATA STICK does not list NOTICES:\n" .. Screen(lonely)) end

		local lonelySession = datanet.sessions[lonely]

		Key(lonely, bot, datanet.KEY_CHAR, "s")

		if (!Notice(module, text)) then return fail("[S] did not bring the notice to the lonely terminal's module: '" .. tostring(lonelySession.message) .. "'") end
		if (!tostring(lonelySession.message):find("ROWS SENT FROM THE STICK", 1, true)) then fail("[S] said '" .. tostring(lonelySession.message) .. "'") end

		-- and its board lists it, read from the module
		Key(lonely, bot, datanet.KEY_BACK)

		if (!Open(lonely, bot, "NOTICES")) then return fail("no NOTICES on the lonely terminal's menu:\n" .. Screen(lonely)) end
		if (!RowWith(lonely, text)) then fail("the lonely terminal's board does not list the notice the stick brought:\n" .. Screen(lonely)) end
		if (!RowWith(lonely, "NOTICES", "LOCAL")) then fail("the lonely terminal's board does not say it reads locally:\n" .. Screen(lonely)) end
	end)
end)

GWH.Check("datanet data: an unbolted hub carries its store in its item, and placed again answers with the same store", function(fail)
	if (Missing()) then return {skipped = "datanet layer 2 is not loaded"} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		Tidy(defer)
		Forget(defer)

		local yaw = Ready(defer, bot)
		local inventory = Inventory(bot)
		local hub = Device(defer, bot, yaw, "ix_dnet_hub", 60, -70)
		local id = datanet.NodeID(hub)
		local replica = datanet.HubReplica(hub)

		if (!replica) then return fail("a hub holds no replica") end

		datanet.ReplicaPut(replica, "notices", "gwh-g", {text = "gwh g kept"}, datanet.NextStamp(), replica.id)

		if (!datanet.Pack(hub, bot)) then return fail("Pack refused a hub") end

		local item = inventory:GetItemsByUniqueID("dnet_hub")[1]

		if (!item) then return fail("packing a hub put no dnet_hub in the bot's " .. inventory.w .. "x" .. inventory.h .. " inventory") end

		local state = item:GetData("dnet")

		if (!istable(state) or state.replica != replica.id) then
			fail("the packed hub's data.dnet.replica is " .. tostring(istable(state) and state.replica) .. ", not its store " .. replica.id)
		end

		RemoveNow(hub)

		if (datanet.GetReplica(replica.id) != replica) then return fail("the packed hub's store is gone from memory") end

		-- placed on the floor ahead, clear of where it stood
		bot:SetEyeAngles(Angle(50, yaw, 0))

		local placed, why = datanet.PlaceFromItem(bot, item)

		if (!IsValid(placed)) then return fail("PlaceFromItem placed nothing: " .. tostring(why)) end

		defer(function()
			if (placed.dnet) then placed.dnet.slots = {} end
			RemoveNow(placed)
		end)

		if (datanet.NodeID(placed) != id) then fail("the placed hub is " .. datanet.NodeID(placed) .. ", not " .. id) end
		if (datanet.HubReplica(placed) != replica) then return fail("the placed hub holds " .. tostring((datanet.HubReplica(placed) or {}).id) .. ", not its store " .. replica.id) end
		if ((datanet.ReplicaGet(replica, "notices", "gwh-g") or {}).text != "gwh g kept") then fail("the placed hub's store lost its row") end
	end)
end)

GWH.Check("datanet data: a replica is saved to the database, read back as it was, and saved again in place", function(fail)
	if (Missing()) then return {skipped = "datanet layer 2 is not loaded"} end
	if (!mysql or mysql.module != "sqlite") then return {skipped = "the database answers in this tick only with sqlite"} end

	local datanet = ix.datanet
	local plugin = ix.plugin.list.datanet
	if (!plugin or !plugin.DatabaseConnected) then return fail("datanet has no DatabaseConnected to load its replicas") end

	Scoped(function(defer)
		Forget(defer)

		local replica = datanet.CreateReplica("")
		local id = replica.id
		-- keyed as NOTICES keys a post: by a stamp, written out
		local key = tostring(datanet.NextStamp())
		local stamp = datanet.NextStamp()

		datanet.ReplicaPut(replica, "notices", key, {author = "GWH", text = "gwh h kept"}, stamp, id)

		-- saves this replica alone: whatever else waits to be saved goes on waiting
		local function Save()
			local waiting = datanet.dirtyReplicas

			datanet.dirtyReplicas = {[id] = true}

			local ok, err = pcall(datanet.SaveReplicas)

			waiting[id] = nil
			datanet.dirtyReplicas = waiting

			return ok, err
		end

		local function Rows()
			local found = {}
			local query = mysql:Select("ix_dnet_replicas")
				query:Where("id", id)
				query:Callback(function(result)
					found = istable(result) and result or {}
				end)
			query:Execute()

			return found
		end

		local function Stored(row)
			local stored = util.JSONToTable(row and row.data or "", false, true) or {}

			return istable(stored.sets) and istable(stored.sets.notices) and stored.sets.notices.rows or {}
		end

		local ok, err = Save()

		if (!ok) then return fail("saving a new replica failed: " .. tostring(err)) end

		local rows = Rows()

		if (#rows != 1) then return fail("saving a new replica left " .. #rows .. " rows for " .. id .. " in ix_dnet_replicas, not 1") end
		if (rows[1].realm != "") then fail("the replica's row has the realm '" .. tostring(rows[1].realm) .. "'") end
		if (!Stored(rows[1])[key]) then fail("the saved row does not hold the replica's notice under its key") end

		-- read back as the server does when it starts, into a store of its own so the live one is left alone
		local live = datanet.replicas

		datanet.replicas = {}

		local bLoaded, loadErr = pcall(plugin.DatabaseConnected, plugin)
		local loaded = datanet.replicas[id]

		datanet.replicas = live

		if (!bLoaded) then return fail("loading the replicas failed: " .. tostring(loadErr)) end
		if (!loaded) then return fail("the saved replica " .. id .. " did not load") end
		if (!loaded.bStored) then fail("a loaded replica is not marked as stored, so its next save would insert a second row") end

		local set = loaded.sets.notices or {rows = {}}
		local row = set.rows[key]

		if (!row and set.rows[tonumber(key)]) then
			fail("the notice keyed '" .. key .. "' came back keyed by the number " .. key .. ": the JSON turned its key into a number, so a write under the same key makes a second row")
		elseif (!row) then
			fail("the loaded replica lacks the notice saved under '" .. key .. "'")
		else
			if (row.s != stamp) then fail("the loaded notice's stamp is " .. tostring(row.s) .. ", not " .. stamp) end
			if (row.o != id) then fail("the loaded notice's origin is " .. tostring(row.o) .. ", not " .. id) end
			if (!istable(row.d) or row.d.text != "gwh h kept") then fail("the loaded notice's text is " .. tostring(istable(row.d) and row.d.text)) end
		end

		if (datanet.ReplicaCount(loaded, "notices") != 1) then fail("the loaded replica counts " .. datanet.ReplicaCount(loaded, "notices") .. " notices, not 1") end

		-- changed and saved again: the same row, now holding the change
		datanet.ReplicaPut(replica, "notices", "gwh-h-second", {text = "gwh h second"}, datanet.NextStamp(), id)
		ok, err = Save()

		if (!ok) then return fail("saving a stored replica again failed: " .. tostring(err)) end

		rows = Rows()

		if (#rows != 1) then return fail("a second save left " .. #rows .. " rows for " .. id .. ", not 1") end
		if (!Stored(rows[1])["gwh-h-second"]) then fail("a second save did not write the change into the replica's row") end
	end)
end)
