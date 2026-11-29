-- Network (network): records made and posted, cards and their PINs, who may read and write which record,
-- a whole session at a terminal driven key by key as the operator's client sends them, who is sent the
-- screen, and the datafile and /ViewData rows taken over. The screen's look is client-side and is seen in
-- play.

local Lib = GWH.Lib
local Scoped, Replace, GiveItem, Inventory = Lib.Scoped, Lib.Replace, Lib.GiveItem, Lib.Inventory

local S = Lib.NewS()

local function N() return ix.network end

-- A bot posted as given, its record brought up to date (the store's own hook waits a tick).
local function Post(bot, faction, name)
	S.Become(bot, faction, name)

	return N().SyncCharacter(bot:GetCharacter())
end

-- A card on the bot, issued on its record.
local function Card(bot)
	local network = N()
	local record = network.GetCharacterRecord(bot:GetCharacter())
	local card = network.IssueCard(record)
	local item = GiveItem(Inventory(bot), "cid")

	for key, value in pairs(network.CardData(card)) do
		item:SetData(key, value)
	end

	return card, item
end

-- The screen a terminal shows now, as plain text rows.
local function Screen(terminal)
	local text = util.Decompress(terminal.ixScreen and terminal.ixScreen.data or "") or ""

	return (text:gsub("[\1-\6]", ""))
end

-- Sends keys as the operator's client would: a key constant, a string (its letters together in runs of up
-- to keyLetters a message), or {key, presses} for one key struck again before the client sent it.
local function Keys(terminal, client, ...)
	local network = N()

	for _, key in ipairs({...}) do
		if (istable(key)) then
			client.ixNetworkKeyWindow = nil
			S.Net("ixNetworkKey", client, {terminal, key[1], key[2]})
		elseif (isstring(key)) then
			for i = 1, #key, network.keyLetters do
				client.ixNetworkKeyWindow = nil
				S.Net("ixNetworkKey", client, {terminal, network.KEY_CHAR, key:sub(i, i + network.keyLetters - 1)})
			end
		else
			client.ixNetworkKeyWindow = nil
			S.Net("ixNetworkKey", client, {terminal, key})
		end
	end
end

-- The row of the screen (from 1) that has `text` on it, or nil.
local function RowOf(terminal, text)
	for i, row in ipairs(string.Explode("\n", Screen(terminal))) do
		if (row:find(text, 1, true)) then
			return i
		end
	end
end

-- Chooses a numbered line on the screen by what it says, as a player reads the menu, so a new app
-- doesn't move every check's keys. Returns whether it was there.
local function Choose(terminal, client, text)
	local figure = Screen(terminal):match("(%d)  " .. text:gsub("%p", "%%%0"))

	if (figure) then
		Keys(terminal, client, figure)
	end

	return figure != nil
end

-- A terminal in front of the bot, and its session, removed afterwards.
local function Terminal(defer, bot)
	local terminal = ents.Create("ix_network_terminal")

	terminal:SetPos(bot:GetPos() + bot:GetForward() * 40)
	terminal:SetAngles(Angle(0, bot:EyeAngles().y + 180, 0))
	terminal:Spawn()

	defer(function()
		N().sessions[terminal] = nil
		SafeRemoveEntity(terminal)
	end)

	return terminal
end

-- Keeps the network's tables as they are while fn runs: records, cards and entries made in it are taken
-- out of memory and the database afterwards.
local function Kept(defer)
	local network = N()
	local records, cards = table.Copy(network.records), table.Copy(network.cards)
	local byNumber = table.Copy(network.byNumber)
	local marks = {}

	local function Key(tableName) return tableName == "ix_net_cards" and "serial" or "id" end

	for _, tableName in ipairs({"ix_net_records", "ix_net_entries", "ix_net_cards", "ix_net_audit"}) do
		local query = mysql:Select(tableName)
			query:Select(Key(tableName))
			query:Callback(function(result)
				local seen = {}

				for _, row in ipairs(istable(result) and result or {}) do
					seen[tostring(row[Key(tableName)])] = true
				end

				marks[tableName] = seen
			end)
		query:Execute()
	end

	defer(function()
		for tableName, seen in pairs(marks) do
			local key = Key(tableName)
			local query = mysql:Select(tableName)
				query:Select(key)
				query:Callback(function(result)
					for _, row in ipairs(istable(result) and result or {}) do
						if (!seen[tostring(row[key])]) then
							local delete = mysql:Delete(tableName)
								delete:Where(key, row[key])
							delete:Execute()
						end
					end
				end)
			query:Execute()
		end

		network.records, network.cards, network.byNumber = records, cards, byNumber
		network.entries = {}

		for _, record in pairs(records) do network.SaveRecord(record) end
	end)
end

GWH.Check("network: a record follows its character, and posting sets clearance", function(fail)
	local network = N()
	if (!network or !network.bLoaded) then return {skipped = "network not loaded"} end

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local state = S.Snapshot(bot)

	Scoped(function(defer)
		defer(function() S.Restore(bot, state) N().SyncCharacter(bot:GetCharacter()) end)
		Kept(defer)

		local record = Post(bot, FACTION_CITIZEN, "Gwh Citizen")

		if (!record) then return fail("a loaded character has no record") end
		if (record.clearance != network.CITIZEN) then fail("a citizen's clearance is " .. record.clearance) end
		if (record.name != "Gwh Citizen") then fail("the record's name is " .. record.name .. ", not the character's") end

		Post(bot, FACTION_MPF, "MPF-RCT.31415")
		if (record.clearance != network.UNIT) then fail("a Civil Protection recruit's clearance is " .. record.clearance) end

		Post(bot, FACTION_MPF, "MPF-OfC.31415")
		if (record.clearance != network.COMMAND) then fail("an OfC's clearance is " .. record.clearance) end

		-- clearance given at a terminal holds until the posting itself changes
		network.SetClearance(record, network.ADMINISTRATION)
		network.SyncCharacter(bot:GetCharacter())
		if (record.clearance != network.ADMINISTRATION) then fail("a sync with the same posting undid a clearance given") end

		Post(bot, FACTION_CITIZEN, "Gwh Citizen")
		if (record.clearance != network.CITIZEN) then fail("a posting back to citizen left clearance " .. record.clearance) end

		local texts = {}

		network.entries[record.id] = nil
		network.GetEntries(record, function(result)
			for _, entry in ipairs(result or {}) do texts[#texts + 1] = entry.text end
		end)

		for _, want in ipairs({"RECORD OPENED", "POSTED. CLEARANCE UNIT.", "POSTED. CLEARANCE COMMAND.", "POSTED. CLEARANCE CITIZEN."}) do
			local bFound = false

			for _, text in ipairs(texts) do bFound = bFound or text:find(want, 1, true) != nil end
			if (!bFound) then fail("the record has no entry '" .. want .. "': " .. table.concat(texts, " | ")) end
		end
	end)
end)

GWH.Check("network: a posting from unit clearance up comes with a card once, printed with its serial when the record has no number", function(fail)
	local network = N()
	if (!network or !network.bLoaded) then return {skipped = "network not loaded"} end

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local state = S.Snapshot(bot)
	local character = bot:GetCharacter()
	local number = character:GetData("cid")

	Scoped(function(defer)
		defer(function()
			character:SetData("cid", number)
			S.Restore(bot, state)
			N().SyncCharacter(character)
		end)
		Kept(defer)

		local before = {}

		for _, item in pairs(Inventory(bot):GetItemsByUniqueID("cid") or {}) do before[item.id] = true end

		local function Given()
			local given = {}

			for _, item in pairs(Inventory(bot):GetItemsByUniqueID("cid") or {}) do
				if (!before[item.id]) then given[#given + 1] = item end
			end

			return given
		end

		defer(function() for _, item in ipairs(Given()) do item:Remove() end end)

		-- a record with no number and no card: a unit's, as one made with the posting is
		local record = Post(bot, FACTION_CITIZEN, "Gwh Posted")

		if (network.byNumber[record.number] == record.id) then network.byNumber[record.number] = nil end
		record.number = ""
		character:SetData("cid", "")

		for serial, card in pairs(network.cards) do
			if (card.record == record.id) then network.cards[serial] = nil end
		end

		if (network.IssuePostingCard(character)) then fail("a citizen's posting came with a card") end

		Post(bot, FACTION_MPF, "MPF-RCT.57721")

		local card = network.IssuePostingCard(character)
		local given = Given()

		if (!card) then return fail("a unit whose record has never had a card was given none") end
		if (#given != 1) then return fail(#given .. " cards were put in the unit's pockets, not 1") end
		if (given[1]:GetData("serial") != card.serial) then fail("the card in the pockets is not the one issued") end
		if (given[1]:GetData("id") != card.serial) then
			fail("a card for a record with no number reads ID #" .. tostring(given[1]:GetData("id")) .. ", not its serial")
		end
		if (given[1]:GetData("name") != "MPF-RCT.57721") then fail("the card is printed to " .. tostring(given[1]:GetData("name"))) end

		local carried = network.CardsCarried(character)[1]

		if (!carried or carried.card != card or carried.record != record) then fail("the posting's card does not read as the unit's record") end

		if (network.IssuePostingCard(character) or #Given() != 1) then fail("a second load gave the unit another card") end

		network.RevokeCard(card)
		if (network.IssuePostingCard(character)) then fail("a unit whose only card was revoked was given another by the posting") end

		local texts = {}

		network.entries[record.id] = nil
		network.GetEntries(record, function(result)
			for _, entry in ipairs(result or {}) do texts[#texts + 1] = entry.text end
		end)

		if (!table.concat(texts, " | "):find("CARD " .. card.serial .. " ISSUED WITH THE POSTING.", 1, true)) then
			fail("the record has no entry for the posting's card: " .. table.concat(texts, " | "))
		end
	end)
end)

GWH.Check("network: cards hold their PIN, hold after three wrong tries, and lend their record's clearance", function(fail)
	local network = N()
	if (!network or !network.bLoaded) then return {skipped = "network not loaded"} end

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local state = S.Snapshot(bot)

	Scoped(function(defer)
		defer(function() S.Restore(bot, state) N().SyncCharacter(bot:GetCharacter()) end)
		Kept(defer)

		local record = Post(bot, FACTION_CITIZEN, "Gwh Holder")
		local card, item = Card(bot)

		defer(function() if (item) then item:Remove() end end)

		local read, onRecord = network.ReadCard(item)

		if (read != card or onRecord != record) then fail("a card's item does not read as its card and record") end

		network.SetPIN(card, "4821")
		if (card.pin == "4821" or card.pin == "") then fail("a PIN is stored as given, or not at all") end
		if (!network.CheckPIN(card, "4821")) then fail("the right PIN was refused") end

		for i = 1, network.pinTries - 1 do
			local ok, bHeld = network.CheckPIN(card, "0000")

			if (ok or bHeld) then fail("wrong PIN " .. i .. " was taken, or held the card early") end
		end

		if (!network.CheckPIN(card, "4821")) then fail("the right PIN after two wrong ones was refused") end
		if (card.tries != 0) then fail("the right PIN left " .. card.tries .. " tries counted") end

		for _ = 1, network.pinTries do network.CheckPIN(card, "1111") end

		if (card.state != "held") then fail("three wrong PINs left the card " .. card.state) end
		if (network.CheckPIN(card, "4821")) then fail("a held card took its right PIN") end

		network.ResetPIN(card)
		if (card.state != "active" or card.pin != "") then fail("a reset left the card " .. card.state .. " with a PIN") end

		-- the record lends the card its clearance: a promotion reaches cards already printed
		network.SetClearance(record, network.UNIT)

		local carried = network.CardsCarried(bot:GetCharacter())
		local best = carried[1]

		if (!best or best.card != card or best.record.clearance != network.UNIT) then
			fail("a carried card does not carry its record's new clearance")
		end

		-- papers printed before the network are registered the first time they're read
		local old = GiveItem(Inventory(bot), "cid")

		defer(function() old:Remove() end)
		old:SetData("id", record.number != "" and record.number or "31415")

		if (record.number == "") then
			network.byNumber["31415"] = record.id
		end

		local legacy, legacyRecord = network.ReadCard(old)

		if (!legacy or legacyRecord != record or old:GetData("serial") != legacy.serial) then
			fail("papers from before the network were not registered on their number's record")
		end

		-- and a number on no record is no card
		local stray = GiveItem(Inventory(bot), "cid")

		defer(function() stray:Remove() end)
		stray:SetData("id", "99999-not-a-number")

		if (network.ReadCard(stray)) then fail("papers with a number on no record read as a card") end
	end)
end)

GWH.Check("network: records are read below your clearance and your own, and written only below it", function(fail)
	local network = N()
	if (!network or !network.bLoaded) then return {skipped = "network not loaded"} end

	local citizen = {id = 1, clearance = network.CITIZEN}
	local other = {id = 2, clearance = network.CITIZEN}
	local unit = {id = 3, clearance = network.UNIT}
	local otherUnit = {id = 4, clearance = network.UNIT}
	local command = {id = 5, clearance = network.COMMAND}

	local function Expect(label, actual, expected)
		if (tobool(actual) != expected) then fail(label .. ": " .. tostring(actual) .. ", expected " .. tostring(expected)) end
	end

	Expect("a citizen reads their own record", network.CanRead(citizen, citizen), true)
	Expect("a citizen reads another citizen's", network.CanRead(citizen, other), false)
	Expect("a citizen writes their own", network.CanWrite(citizen, citizen), false)
	Expect("a unit reads a citizen's", network.CanRead(unit, citizen), true)
	Expect("a unit writes a citizen's", network.CanWrite(unit, citizen), true)
	Expect("a unit reads another unit's", network.CanRead(unit, otherUnit), false)
	Expect("a unit writes another unit's", network.CanWrite(unit, otherUnit), false)
	Expect("a unit writes their own", network.CanWrite(unit, unit), false)
	Expect("command reads a unit's", network.CanRead(command, unit), true)
	Expect("command writes a unit's", network.CanWrite(command, unit), true)
	Expect("a unit reads command's", network.CanRead(unit, command), false)
end)

GWH.Check("network: a unit logs in at a terminal and files on a citizen; the citizen reads it and the log has it all", function(fail)
	local network = N()
	if (!network or !network.bLoaded) then return {skipped = "network not loaded"} end

	local bot, target = GWH.Bot(), S.Target()
	if (!bot or !target) then return fail("no bots") end

	local state, targetState = S.Snapshot(bot), S.Snapshot(target)

	Scoped(function(defer)
		defer(function()
			S.Restore(bot, state)
			S.Restore(target, targetState)
			N().SyncCharacter(bot:GetCharacter())
			N().SyncCharacter(target:GetCharacter())
		end)
		Kept(defer)
		Lib.ResetBot(bot)

		local unit = Post(bot, FACTION_MPF, "MPF-RCT.27182")
		local citizen = Post(target, FACTION_CITIZEN, "Gwh Filed")
		local card, item = Card(bot)

		defer(function() if (item) then item:Remove() end end)

		-- the session's audit, and the Combine visors told, while it runs
		local audit, alerts = {}, {}

		Replace(defer, network, "Audit", (function(audited)
			return function(by, action, subject, detail, bFlagged)
				audit[#audit + 1] = action .. (bFlagged and "!" or "")
				return audited(by, action, subject, detail, bFlagged)
			end
		end)(network.Audit))
		Replace(defer, Schema, "AddCombineDisplayMessage", function(_, text) alerts[#alerts + 1] = text end)

		local terminal = Terminal(defer, bot)

		terminal:Use(bot, bot)

		local session = network.sessions[terminal]

		if (!session or session.operator != bot) then return fail("Use did not put the bot at the terminal") end
		if (!Screen(terminal):find("PRESENT CARD", 1, true)) then fail("an idle terminal does not ask for a card") end

		-- a new card chooses its PIN, twice
		Keys(terminal, bot, network.KEY_ENTER)
		if (!Screen(terminal):find("CHOOSE A PIN", 1, true)) then return fail("a new card was not asked to choose a PIN:\n" .. Screen(terminal)) end

		Keys(terminal, bot, "2718")
		if (!Screen(terminal):find("AGAIN", 1, true)) then fail("a chosen PIN was not asked for again") end

		Keys(terminal, bot, "2718")
		if (!session.bAuthed or session.record != unit) then return fail("choosing a PIN did not log in:\n" .. Screen(terminal)) end
		if (!Screen(terminal):find("CITIZEN RECORDS", 1, true)) then fail("a unit's menu has no CITIZEN RECORDS:\n" .. Screen(terminal)) end

		-- a record changed under a screen is drawn again once the change is done (RenderStale is the next
		-- tick): a clearance lowered says so and leaves only what it reaches, and one raised offers it again
		network.SetClearance(unit, network.CITIZEN)
		if (!session.bStale) then fail("a clearance changed did not leave the screen logged in on it to be drawn again") end

		network.RenderStale()
		if (Screen(terminal):find("CITIZEN RECORDS", 1, true) or !Screen(terminal):find("CLEARANCE NOW CITIZEN", 1, true)) then
			fail("a clearance lowered under the menu was not drawn again:\n" .. Screen(terminal))
		end

		network.SetClearance(unit, network.UNIT)
		network.RenderStale()
		if (!Screen(terminal):find("CITIZEN RECORDS", 1, true)) then
			fail("a clearance raised under the menu was not drawn again:\n" .. Screen(terminal))
		end

		-- the screen goes to who is near enough to read it, not further
		local sentTo

		Replace(defer, network, "SendScreen", (function(send)
			return function(entity, receivers)
				sentTo = istable(receivers) and receivers
					or (type(receivers) == "CRecipientFilter" and receivers:GetPlayers() or {receivers})
				return send(entity, receivers)
			end
		end)(network.SendScreen))

		local targetPos = target:GetPos()

		defer(function() if (IsValid(target)) then target:SetPos(targetPos) end end)
		-- at the operator's shoulder: the one place sure to be in the world wherever the bot spawned (a step
		-- further back is inside the wall when the bot spawned with its back to one, and out of the PVS)
		target:SetPos(bot:GetPos())
		network.Render(session)
		if (!sentTo or !table.HasValue(sentTo, target)) then
			local pvs = RecipientFilter()
			local function Names(list)
				local names = {}

				for _, client in ipairs(list or {}) do names[#names + 1] = tostring(client) end

				return table.concat(names, ", ")
			end

			pvs:AddPVS(terminal:GetPos())
			fail(string.format("someone at the operator's shoulder was not sent the screen: sent to %s; PVS %s; terminal %s, "
				.. "them %s (%.0f away), alive %s, ragdoll %s, in world %s",
				Names(sentTo), Names(pvs:GetPlayers()),
				tostring(terminal:GetPos()), tostring(target:GetPos()), target:GetPos():Distance(terminal:GetPos()),
				tostring(target:Alive()), tostring(IsValid(target.ixRagdoll)), tostring(util.IsInWorld(target:GetPos()))))
		end

		target:SetPos(terminal:GetPos() + Vector(network.readRange * 3, 0, 0))
		sentTo = nil
		network.Render(session)
		if (sentTo and table.HasValue(sentTo, target)) then fail("someone across the map was sent the screen") end

		target:SetPos(targetPos)

		-- find the citizen, open them, file an infraction
		if (!Choose(terminal, bot, "CITIZEN RECORDS") or !Screen(terminal):find("FIND A RECORD", 1, true)) then
			return fail("CITIZEN RECORDS did not open:\n" .. Screen(terminal))
		end

		Keys(terminal, bot, "Gwh Filed", network.KEY_ENTER)
		if (!Screen(terminal):find("GWH FILED", 1, true)) then return fail("the search did not find the citizen:\n" .. Screen(terminal)) end

		Keys(terminal, bot, network.KEY_ENTER)
		if (network.Page(session).page != "record" or network.Page(session).state.record != citizen) then
			return fail("Enter on the result did not open the citizen's record:\n" .. Screen(terminal))
		end

		-- the record open, raised to the viewer's clearance: it closes, back to the search it came from
		network.SetClearance(citizen, network.UNIT)
		network.RenderStale()
		if (network.Page(session).page != "search" or !Screen(terminal):find("RECORD RESTRICTED", 1, true)) then
			fail("a record raised out of reach stayed open (" .. network.Page(session).page .. "):\n" .. Screen(terminal))
		end

		network.SetClearance(citizen, network.CITIZEN)
		Keys(terminal, bot, network.KEY_ENTER)
		if (network.Page(session).state.record != citizen) then return fail("the citizen's record did not open again:\n" .. Screen(terminal)) end

		local standing = citizen.standing

		-- a full field keeps its cursor on its row; Backspace held (its key repeating) clears it and stays
		Keys(terminal, bot, "a", "1", "15")
		if (terminal.ixScreen.cursorY != RowOf(terminal, "POINTS")) then
			fail("a full points field put its cursor on row " .. terminal.ixScreen.cursorY .. ", not its own "
				.. tostring(RowOf(terminal, "POINTS")) .. ":\n" .. Screen(terminal))
		end

		Keys(terminal, bot, {network.KEY_ERASE, network.keyRun})
		if (network.Page(session).state.step != "points" or (network.Page(session).state.input or "") != "") then
			fail("Backspace held on the points left the step " .. tostring(network.Page(session).state.step) .. " holding '"
				.. tostring(network.Page(session).state.input) .. "'")
		end

		Keys(terminal, bot, "5", network.KEY_ENTER)

		-- letters typed together come in one message, are all taken, and draw the screen once; Backspace struck
		-- twice before the client sent it is pressed twice, drawn once
		local render, draws = network.Render, 0

		Replace(defer, network, "Render", function(...) draws = draws + 1 return render(...) end)
		Keys(terminal, bot, "Loitering at the plaza.xx")

		if (draws != 1) then fail("a run of letters drew the screen " .. draws .. " times") end

		Keys(terminal, bot, {network.KEY_BACK, 2})
		if (network.Page(session).state.input != "Loitering at the plaza.") then
			fail("Backspace twice in one message left '" .. tostring(network.Page(session).state.input) .. "'")
		end
		if (draws != 2) then fail("Backspace twice in one message drew the screen " .. (draws - 1) .. " times") end

		Keys(terminal, bot, network.KEY_ENTER)
		if (!Screen(terminal):find("FILE THIS ENTRY", 1, true)) then return fail("the entry was not put up to confirm:\n" .. Screen(terminal)) end

		Keys(terminal, bot, network.KEY_ENTER)
		if (citizen.standing != standing - 5) then fail("a -5 infraction moved standing from " .. standing .. " to " .. citizen.standing) end

		local entries

		network.GetEntries(citizen, function(result) entries = result end)

		local last = entries and entries[#entries]

		if (!last or last.kind != "infraction" or last.points != -5 or last.text != "Loitering at the plaza."
			or last.author != unit.id or last.card != card.serial or last.node != session.node.id) then
			fail("the filed entry is " .. util.TableToJSON(last or {}))
		end

		-- marked wanted, on the record and on the screen; "w" opens the page the rest of the run is typed into
		Keys(terminal, bot, "wAssault", network.KEY_ENTER)
		if (citizen.wanted != "Assault") then fail("marking wanted left the record's wanted as '" .. citizen.wanted .. "', not as typed") end
		if (!Screen(terminal):find("WANTED: ASSAULT", 1, true)) then fail("the record does not show it's wanted:\n" .. Screen(terminal)) end

		-- logging off, then the citizen's own card: they read their own record, and the records app isn't theirs
		-- Backspace leaves the record; in the search it edits the name first, so Delete clears it
		Keys(terminal, bot, network.KEY_BACK, network.KEY_DELETE, network.KEY_BACK)
		if (network.Page(session).page != "main") then fail("Back, clear, Back did not reach the menu: " .. network.Page(session).page) end

		Choose(terminal, bot, "LOG OFF")
		if (session.bAuthed) then fail("LOG OFF left the session logged in") end

		-- someone else's card, presented by the bot: it's the card that logs in, not the person
		local citizenCard, citizenItem = Card(target)

		defer(function() citizenItem:Remove() end)
		network.SetPIN(citizenCard, "1234")
		item:Remove()
		item = nil

		local stolen = GiveItem(Inventory(bot), "cid")

		defer(function() stolen:Remove() end)

		for key, value in pairs(network.CardData(citizenCard)) do stolen:SetData(key, value) end

		Keys(terminal, bot, network.KEY_ENTER, "1234")
		if (session.record != citizen) then return fail("a citizen's card, with its PIN, did not log in as the citizen:\n" .. Screen(terminal)) end
		if (Screen(terminal):find("CITIZEN RECORDS", 1, true)) then fail("a citizen's card offers CITIZEN RECORDS") end

		Choose(terminal, bot, "MY RECORD")
		if (!Screen(terminal):find("LOITERING AT THE PLAZA", 1, true) and !Screen(terminal):find("Loitering at the plaza", 1, true)) then
			fail("MY RECORD does not show the infraction filed:\n" .. Screen(terminal))
		end

		-- a card revoked while it's logged in ends the session at the next key; presented again it's refused,
		-- and the visors are told
		Keys(terminal, bot, network.KEY_BACK)
		network.RevokeCard(citizenCard)
		Keys(terminal, bot, network.KEY_DOWN)
		if (session.bAuthed or session.card) then fail("a revoked card left a session logged in") end

		Keys(terminal, bot, network.KEY_ENTER)
		if (!Screen(terminal):find("REVOKED", 1, true)) then fail("a revoked card presented was not told so:\n" .. Screen(terminal)) end
		if (#alerts == 0) then fail("a revoked card presented told no Combine visor") end

		local log = table.concat(audit, ",")

		for _, action in ipairs({"pin set", "login", "record opened", "entry filed", "wanted set", "logout", "dead card!"}) do
			if (!table.HasValue(audit, action)) then fail("the audit log has no '" .. action .. "': " .. log) end
		end

		-- stepping away leaves it logged in for whoever is next; walking off ends it
		Keys(terminal, bot, network.KEY_LEAVE)
		if (session.operator or terminal:GetNWEntity("ixOperator") == bot) then fail("Escape did not step away from the terminal") end
	end)
end)

GWH.Check("network: wrong PINs at a terminal hold the card and tell the visors when it's a unit's", function(fail)
	local network = N()
	if (!network or !network.bLoaded) then return {skipped = "network not loaded"} end

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local state = S.Snapshot(bot)

	Scoped(function(defer)
		defer(function() S.Restore(bot, state) N().SyncCharacter(bot:GetCharacter()) end)
		Kept(defer)
		Lib.ResetBot(bot)

		Post(bot, FACTION_MPF, "MPF-RCT.16180")

		local card, item = Card(bot)
		local alerts = {}
		local logged = {}

		defer(function() item:Remove() end)
		network.SetPIN(card, "1618")
		Replace(defer, Schema, "AddCombineDisplayMessage", function(_, text) alerts[#alerts + 1] = text end)
		Replace(defer, network, "Audit", (function(audited)
			return function(by, action, ...)
				logged[#logged + 1] = action
				return audited(by, action, ...)
			end
		end)(network.Audit))

		local terminal = Terminal(defer, bot)

		terminal:Use(bot, bot)
		Keys(terminal, bot, network.KEY_ENTER, "0000")
		if (!Screen(terminal):find("2 TRIES LEFT", 1, true)) then fail("a wrong PIN did not say how many tries are left:\n" .. Screen(terminal)) end

		Keys(terminal, bot, "0000", "0000")
		if (card.state != "held") then fail("three wrong PINs at a terminal left the card " .. card.state) end
		if (#alerts == 0) then fail("a unit's card held after wrong PINs told no visor") end

		-- the log shows when the card was held: two wrong PINs, then its holding
		if (table.concat(logged, ",") != "pin failure,pin failure,card held") then
			fail("three wrong PINs were logged as " .. table.concat(logged, ","))
		end

		Keys(terminal, bot, network.KEY_ENTER)
		if (!Screen(terminal):find("CARD HELD", 1, true)) then fail("a held card presented was not told so:\n" .. Screen(terminal)) end

		-- keys sent faster than anyone types are dropped
		local taken = 0

		Replace(defer, network, "Render", function() taken = taken + 1 end)
		bot.ixNetworkKeyWindow = nil

		for _ = 1, 60 do S.Net("ixNetworkKey", bot, {terminal, network.KEY_DOWN}) end

		if (taken != 30) then fail("sixty keys in a moment took " .. taken .. ", the limit is 30 a second") end
	end)
end)

GWH.Check("network: personnel issues, resets and revokes cards and sets clearance below the operator's; command reads the access log", function(fail)
	local network = N()
	if (!network or !network.bLoaded) then return {skipped = "network not loaded"} end

	local bot, target = GWH.Bot(), S.Target()
	if (!bot or !target) then return fail("no bots") end

	local state, targetState = S.Snapshot(bot), S.Snapshot(target)

	Scoped(function(defer)
		defer(function()
			S.Restore(bot, state)
			S.Restore(target, targetState)
			N().SyncCharacter(bot:GetCharacter())
			N().SyncCharacter(target:GetCharacter())
		end)
		Kept(defer)
		Lib.ResetBot(bot)

		local commander = Post(bot, FACTION_MPF, "MPF-RCT.14142")
		local cid = target:GetCharacter():GetData("cid")

		defer(function() if (IsValid(target) and target:GetCharacter()) then target:GetCharacter():SetData("cid", cid) end end)
		target:GetCharacter():SetData("cid", "71828")

		local citizen = Post(target, FACTION_CITIZEN, "Gwh Staffed")

		network.SetClearance(commander, network.COMMAND)

		local card, item = Card(bot)
		local citizenCard, citizenItem = Card(target)

		defer(function() item:Remove() citizenItem:Remove() end)
		network.SetPIN(card, "1414")

		-- cards printed at the terminal, caught as they come out
		local printed = {}

		Replace(defer, ix.item, "Spawn", (function(spawn)
			return function(uniqueID, position, callback, angles, data)
				return spawn(uniqueID, position, function(spawnedItem, entity)
					printed[#printed + 1] = {uniqueID = uniqueID, data = data, entity = entity, item = spawnedItem}

					if (callback) then callback(spawnedItem, entity) end
				end, angles, data)
			end
		end)(ix.item.Spawn))
		defer(function()
			for _, one in ipairs(printed) do
				if (IsValid(one.entity)) then one.entity:Remove() end
			end
		end)

		local terminal = Terminal(defer, bot)

		terminal:Use(bot, bot)

		local session = network.sessions[terminal]

		-- two wrong digits, cleared with Delete, then the PIN
		Keys(terminal, bot, network.KEY_ENTER, "99", network.KEY_DELETE, "1414")
		if (session.record != commander) then return fail("Delete did not clear the PIN typed, or the card did not log in:\n" .. Screen(terminal)) end
		if (!Screen(terminal):find("PERSONNEL", 1, true) or !Screen(terminal):find("ACCESS LOG", 1, true)) then
			fail("a commander's menu lacks PERSONNEL or ACCESS LOG:\n" .. Screen(terminal))
		end

		if (!Choose(terminal, bot, "PERSONNEL") or !Screen(terminal):find("PERSONNEL: FIND A RECORD", 1, true)) then
			return fail("PERSONNEL did not open:\n" .. Screen(terminal))
		end

		-- its search names the column it shows: clearance, not the civil status (both can say CITIZEN)
		if (!Screen(terminal):find("[BKSP] BACK", 1, true)) then fail("an empty search does not say Backspace goes back:\n" .. Screen(terminal)) end

		Keys(terminal, bot, "Gwh Staffed", network.KEY_ENTER)
		if (!Screen(terminal):find("[BKSP] ERASE  [DEL] CLEAR", 1, true) or Screen(terminal):find("[BKSP] BACK", 1, true)) then
			fail("a search holding text does not say Backspace erases and Delete clears:\n" .. Screen(terminal))
		end
		if (!Screen(terminal):find("RECORD%s+CLEARANCE") or Screen(terminal):find("RECORD%s+STATUS")) then
			fail("PERSONNEL's search does not head its column CLEARANCE:\n" .. Screen(terminal))
		end

		Keys(terminal, bot, network.KEY_ENTER)
		if (network.Page(session).page != "personnel" or network.Page(session).state.record != citizen) then
			return fail("the search did not open the citizen in PERSONNEL:\n" .. Screen(terminal))
		end
		if (!Screen(terminal):find(citizenCard.serial, 1, true)) then fail("PERSONNEL does not list the citizen's card:\n" .. Screen(terminal)) end
		if (!Screen(terminal):find("[P] CLEAR ITS PIN", 1, true) or !Screen(terminal):find("[BKSP] BACK", 1, true)) then
			fail("PERSONNEL does not show how to choose a card and go back:\n" .. Screen(terminal))
		end

		-- a new card, printed at the terminal on the citizen's record, signed by whoever issued it
		Keys(terminal, bot, "i")
		if (!Screen(terminal):find("ISSUE A NEW CARD", 1, true)) then return fail("[I] did not ask to issue a card:\n" .. Screen(terminal)) end

		Keys(terminal, bot, network.KEY_ENTER)

		local cards = network.GetCards(citizen)
		local issued = cards[1] == citizenCard and cards[2] or cards[1]

		if (#cards != 2 or !issued or issued.issuer != commander.id or issued.state != "active" or issued.pin != "") then
			return fail("issuing made the cards " .. util.TableToJSON(cards))
		end
		if (#printed != 1 or printed[1].uniqueID != "cid" or printed[1].data.serial != issued.serial
			or printed[1].data.id != citizen.number) then
			fail("the printed card is " .. util.TableToJSON(printed[1] and printed[1].data or {}))
		elseif (!IsValid(printed[1].entity) or printed[1].entity:GetPos():Distance(terminal:GetPos()) > 80) then
			fail("the new card was not printed at the terminal")
		end

		-- the citizen's own card: held after wrong PINs, cleared and released, then revoked
		network.SetPIN(citizenCard, "9999")
		citizenCard.state = "held"

		-- choose it in the list: live cards first, each newest first, and neither is revoked yet, so that's the
		-- store's order
		network.Page(session).state.sel = 1

		for _ = 2, table.KeyFromValue(network.GetCards(citizen), citizenCard) do Keys(terminal, bot, network.KEY_DOWN) end

		Keys(terminal, bot, "p")
		if (!Screen(terminal):find("CLEAR THE PIN ON CARD " .. citizenCard.serial, 1, true)) then
			return fail("[P] on the second card did not ask to clear its PIN:\n" .. Screen(terminal))
		end

		Keys(terminal, bot, network.KEY_ENTER)
		if (citizenCard.pin != "" or citizenCard.state != "active") then fail("clearing the PIN left the card " .. util.TableToJSON(citizenCard)) end

		-- cleared, it has no PIN to clear again
		Keys(terminal, bot, "p")
		if (!Screen(terminal):find("CARD " .. citizenCard.serial .. " HAS NO PIN TO CLEAR", 1, true)
			or Screen(terminal):find("CLEAR THE PIN", 1, true)) then
			fail("[P] on a card with no PIN asked to clear it:\n" .. Screen(terminal))
		end

		Keys(terminal, bot, "r", network.KEY_ENTER)
		if (citizenCard.state != "revoked") then fail("revoking left the card " .. citizenCard.state) end
		if (issued.state != "active") then fail("revoking one card touched the other") end

		-- revoked, it moves below the live card and stays the one chosen, so the next key isn't on the live one
		local screen = Screen(terminal)
		local liveAt, revokedAt = screen:find(issued.serial, 1, true), screen:find(citizenCard.serial, 1, true)

		if (!liveAt or !revokedAt or revokedAt < liveAt) then fail("a revoked card is listed above a live one:\n" .. screen) end

		Keys(terminal, bot, "p")
		if (!Screen(terminal):find("THAT CARD IS REVOKED", 1, true) or Screen(terminal):find("CLEAR THE PIN", 1, true)) then
			fail("after revoking, [P] did not stay on the revoked card:\n" .. Screen(terminal))
		end

		-- opened afresh, the record chooses its live card, even when a revoked one is newer
		citizenCard.issued = issued.issued + 1

		Keys(terminal, bot, network.KEY_BACK, network.KEY_ENTER)
		if (network.Page(session).page != "personnel") then return fail("the search did not reopen the citizen:\n" .. Screen(terminal)) end

		Keys(terminal, bot, "p")
		if (!Screen(terminal):find("CARD " .. issued.serial .. " HAS NO PIN TO CLEAR", 1, true)) then
			fail("reopened, the record did not choose its live card first:\n" .. Screen(terminal))
		end

		-- clearance: any level below the commander's, never theirs
		Keys(terminal, bot, "c")
		if (!Screen(terminal):find("3  UNIT", 1, true)) then fail("a commander was not offered UNIT to give:\n" .. Screen(terminal)) end
		if (Screen(terminal):find("4  COMMAND", 1, true)) then fail("a commander was offered their own clearance to give") end

		Keys(terminal, bot, "3")
		if (citizen.clearance != network.UNIT) then fail("choosing UNIT set clearance " .. citizen.clearance) end

		-- as a unit the same list stops at citizen, and choosing past it does nothing
		commander.clearance = network.UNIT
		citizen.clearance = network.CITIZEN
		Keys(terminal, bot, "c", "3")
		if (citizen.clearance != network.CITIZEN) then fail("a unit gave a citizen clearance " .. citizen.clearance) end

		Keys(terminal, bot, network.KEY_BACK)
		commander.clearance = network.COMMAND

		-- something done by a record above the commander's, which the log keeps from them; and something done
		-- to the citizen by a unit with no number, which a row names by the end of its designation
		local above = {id = 990917, number = "", name = "Gwh Above", clearance = network.ADMINISTRATION}
		local unit = {id = 990918, number = "", name = "MPF-RCT.31415", clearance = network.UNIT}

		network.records[above.id] = above
		network.records[unit.id] = unit
		defer(function() network.records[above.id] = nil network.records[unit.id] = nil end)
		network.Audit({record = above, card = "", node = session.node}, "login", above, "LOGIN")
		network.Audit({record = unit, card = "", node = session.node}, "status set", citizen, "STATUS CHECKED")

		-- the access log, filtered to the citizen: what was done to them, and nothing from above. Back on the way
		-- passes the kept search, whose results go once Delete empties its field
		Keys(terminal, bot, network.KEY_BACK, network.KEY_DELETE)
		if (network.Page(session).page != "search" or network.Page(session).state.results
			or Screen(terminal):find(citizen.number, 1, true)) then
			fail("Delete emptied the search but left its results listed:\n" .. Screen(terminal))
		end

		Keys(terminal, bot, network.KEY_BACK)
		if (network.Page(session).page != "main") then return fail("Back, clear, Back did not reach the menu: " .. network.Page(session).page) end

		Choose(terminal, bot, "ACCESS LOG")
		if (network.Page(session).page != "audit" or !network.Page(session).state.events) then
			return fail("the ACCESS LOG did not open:\n" .. Screen(terminal))
		end

		local function Actions()
			local actions = {}

			for _, line in ipairs(network.Page(session).state.events or {}) do actions[#actions + 1] = line.event.action end

			return actions
		end

		for _, line in ipairs(network.Page(session).state.events) do
			if (line.event.record == above.id) then
				fail("the access log shows a commander what an administrator did")
				break
			end
		end

		Keys(terminal, bot, citizen.number, network.KEY_ENTER)

		local actions = Actions()

		for _, action in ipairs({"card issued", "pin cleared", "card revoked", "clearance set"}) do
			if (!table.HasValue(actions, action)) then fail("the citizen's access log has no '" .. action .. "': " .. table.concat(actions, ",")) end
		end

		for _, line in ipairs(network.Page(session).state.events) do
			if (line.event.record != citizen.id and line.event.subject != citizen.id) then
				fail("filtering by the citizen's number kept " .. util.TableToJSON(line.event))
				break
			end
		end

		-- a row says who did what to whom, under the columns' names: a record by its number (the commander's
		-- has one when the arriving checks ran first, and keeps it), a unit with none by the end of its
		-- designation, the part that tells units apart
		if (!Screen(terminal):find("BY%s+ACTION%s+ON")) then fail("the access log has no column names:\n" .. Screen(terminal)) end

		local revoker = commander.number != "" and ("#" .. commander.number .. " ") or " RCT.14142 "
		local rows = {}

		for _, line in ipairs(network.Page(session).state.events) do
			rows[line.event.action] = rows[line.event.action] or line.text
		end

		if (!rows["card revoked"] or !rows["card revoked"]:find("CARD REVOKED%s+#" .. citizen.number)
			or !rows["card revoked"]:find(revoker, 1, true)) then
			fail("a revoking's row doesn't say whose card it was, and who by: " .. tostring(rows["card revoked"]))
		end

		if (!rows["status set"] or !rows["status set"]:find(" RCT%.31415%s+STATUS SET")) then
			fail("a row by a unit with no number doesn't end its designation whole: " .. tostring(rows["status set"]))
		end

		-- filtered to the citizen's old card: what was done to it as well (its PIN cleared, its revoking), which
		-- the commander's own card did
		Keys(terminal, bot, network.KEY_DELETE, citizenCard.serial, network.KEY_ENTER)
		actions = Actions()

		for _, action in ipairs({"pin cleared", "card revoked"}) do
			if (!table.HasValue(actions, action)) then fail("the old card's access log has no '" .. action .. "': " .. table.concat(actions, ",")) end
		end

		-- an event opened, and something happens meanwhile: back on the log it's there, the event opened is
		-- still the one chosen, and coming back isn't logged as reading the log again
		local log = network.Page(session).state

		log.sel = math.min(2, #log.events)

		local opened = log.events[log.sel].event

		Keys(terminal, bot, network.KEY_ENTER)
		if (!Screen(terminal):find("ACCESS LOG: EVENT", 1, true)) then fail("Enter on an event did not open it:\n" .. Screen(terminal)) end

		local reads = 0

		Replace(defer, network, "Audit", (function(audited)
			return function(by, action, ...)
				if (action == "log read") then reads = reads + 1 end
				return audited(by, action, ...)
			end
		end)(network.Audit))
		network.Audit({record = citizen, card = citizenCard.serial, node = session.node}, "login", citizen, "LOGIN")

		Keys(terminal, bot, network.KEY_BACK)

		local newest = log.events and log.events[1]

		if (network.Page(session).state != log or !newest or newest.event.action != "login" or newest.event.card != citizenCard.serial) then
			fail("back on the access log, what happened meanwhile is not on it: " .. util.TableToJSON(newest and newest.event or {}))
		elseif (log.events[log.sel].event.id != opened.id) then
			fail("back on the access log, the event opened is no longer the one chosen")
		end
		if (reads != 0) then fail("coming back to the access log logged it as read " .. reads .. " more times") end

		-- the filter kept: Delete clears it in one press, and then Backspace goes back
		Keys(terminal, bot, network.KEY_DELETE, network.KEY_BACK)
		if (network.Page(session).page != "main") then fail("Delete then Backspace on a filtered log reached " .. network.Page(session).page .. ", not the menu") end

		Keys(terminal, bot, network.KEY_LEAVE)
	end)
end)

GWH.Check("network: Combine locks and forcefields read the cards carried, not the uniform, and log who worked them", function(fail)
	local network = N()
	if (!network or !network.bLoaded) then return {skipped = "network not loaded"} end
	if (!network.ReaderCheck) then return fail("the network has no card readers") end

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local state = S.Snapshot(bot)
	local character = bot:GetCharacter()
	local number = character:GetData("cid")

	Scoped(function(defer)
		defer(function()
			character:SetData("cid", number)
			S.Restore(bot, state)
			N().SyncCharacter(character)
		end)
		Kept(defer)
		Lib.ResetBot(bot)

		local events, alerts = {}, {}

		hook.Add("NetworkAudited", "gwh_network_readers", function(event) events[#events + 1] = event end)
		defer(function() hook.Remove("NetworkAudited", "gwh_network_readers") end)
		Replace(defer, Schema, "AddCombineDisplayMessage", function(_, text) alerts[#alerts + 1] = text end)
		Replace(defer, Schema, "SaveForceFields", function() end)
		Replace(defer, Schema, "SaveCombineLocks", function() end)

		local function Logged(action)
			local found = {}

			for _, event in ipairs(events) do
				if (event.action == action) then found[#found + 1] = event end
			end

			return found
		end

		-- the bot's own record bare: no number, no card, whatever it carries
		local own = Post(bot, FACTION_MPF, "MPF-RCT.66260")

		if (network.byNumber[own.number] == own.id) then network.byNumber[own.number] = nil end
		own.number = ""
		character:SetData("cid", "")

		for serial, card in pairs(network.cards) do
			if (card.record == own.id) then network.cards[serial] = nil end
		end

		-- someone else's unit record, and its card
		local unit = {id = 990766, number = "66261", name = "MPF-RCT.66261", clearance = network.UNIT, post = network.UNIT,
			status = "CITIZEN", wanted = "", standing = 0, created = os.time()}

		network.records[unit.id] = unit
		network.byNumber[unit.number] = unit.id
		network.SaveRecord(unit, true)

		local function Carry(record)
			local card = network.IssueCard(record)
			local item = GiveItem(Inventory(bot), "cid")

			for key, value in pairs(network.CardData(card)) do item:SetData(key, value) end
			defer(function() if (item) then item:Remove() end end)

			return card, item
		end

		local lock = ents.Create("ix_combinelock")
		lock:SetPos(bot:GetPos() + Vector(0, 0, 300))
		lock:Spawn()
		defer(function() SafeRemoveEntity(lock) end)

		local field = ents.Create("ix_forcefield")
		field:SetPos(bot:GetPos() + Vector(0, 0, 400))
		field:Spawn()
		defer(function() SafeRemoveEntity(field) end)

		local collide = hook.GetTable().ShouldCollide and hook.GetTable().ShouldCollide.ix_forcefields

		if (!collide) then return fail("the forcefields' collision hook is gone") end

		local function Blocks(mode)
			field:SetMode(mode)
			bot.ixNetworkCarried = nil

			return collide(bot, field) == true
		end

		local function Toggle()
			lock.nextUseTime = 0
			lock:Toggle(bot)
		end

		-- a unit's uniform with no card opens nothing
		Toggle()
		if (lock:GetLocked()) then fail("a unit's uniform with no card shut a Combine lock") end
		if (!lock:GetDisplayError()) then fail("a lock that refused showed no error") end
		if (!Blocks(3)) then fail("a unit's uniform with no card passed a unit-only forcefield") end
		if (!Blocks(2)) then fail("no card at all passed a forcefield that wants a live one") end
		if (Blocks(1)) then fail("a forcefield that is off stopped someone") end

		-- a citizen carrying a unit's card opens what the unit could
		Post(bot, FACTION_CITIZEN, "Gwh Carrier")

		local unitCard = Carry(unit)

		Toggle()
		if (!lock:GetLocked()) then fail("a citizen carrying a unit's live card could not shut a Combine lock") end
		if (Blocks(3)) then fail("a unit's live card did not pass a unit-only forcefield") end

		local shut = Logged("door locked")[1]

		if (!shut) then
			fail("shutting a lock was not logged")
		else
			if (shut.card != unitCard.serial or shut.record != unit.id) then
				fail("the lock logged card " .. shut.card .. " on record " .. shut.record .. ", not the card that shut it")
			end
			if (!shut.node:find("^L%-")) then fail("a lock logged itself as node " .. shut.node) end
		end

		-- its node is named by its door's key, wherever the door has swung it
		local before = network.Node(lock, "L", "door 7").id

		lock:SetPos(lock:GetPos() + Vector(30, 0, 0))
		if (network.Node(lock, "L", "door 7").id != before) then fail("a lock's node changed as it moved with its door") end

		-- the posts' lights follow the mode however it's set: dark while the field is off
		field:SetMode(3)
		if (field:GetSkin() != 0 or field.dummy:GetSkin() != 0) then fail("a field set to stop people has dark posts") end

		field:SetMode(1)
		if (field:GetSkin() != 1 or field.dummy:GetSkin() != 1) then fail("a field set off has lit posts") end

		-- the field's mode is set by a unit's card, never by a citizen's
		field:SetMode(1)
		field.nextUse = 0
		field:Use(bot, bot)
		if (field:GetMode() != 2) then fail("a unit's card did not set a forcefield's mode (" .. field:GetMode() .. ")") end

		-- the reader is on the post, which stays solid for someone the field lets through (the unit's card
		-- passes mode 2): pressed from in front, wherever the post has a surface (it's a frame, so the aim
		-- sweeps its face for one), the press lands on it, and works the field; and the post standing there
		-- doesn't end the wall a client traces once it stands
		local _, far = field:Wall()

		if (far:Distance(field.dummy:GetPos()) > 0.1) then
			fail("with its posts standing, a field's wall ends " .. math.Round(far:Distance(field.dummy:GetPos()), 1)
				.. " units from its far post")
		end

		local mins, maxs = field:GetModelBounds()
		local aim

		for y = mins.y, maxs.y, 4 do
			for z = mins.z, maxs.z, 8 do
				local hit = util.TraceLine({start = field:LocalToWorld(Vector(maxs.x + 60, y, z)),
					endpos = field:LocalToWorld(Vector(mins.x - 1, y, z)), filter = bot})

				if (IsValid(hit.Entity) and hit.Entity == field.post) then
					aim = hit
					break
				end
			end

			if (aim) then break end
		end

		if (!aim) then
			fail("no press aimed at a field's post, by someone it lets through, lands on it")
		else
			field.nextUse = 0
			if (hook.Run("PlayerUse", bot, aim.Entity) == false) then fail("Helix refuses a press on a field's post") end
			aim.Entity:Use(bot, bot)
			if (field:GetMode() != 3) then fail("pressing a field's post did not work the field (" .. field:GetMode() .. ")") end
			field:SetMode(2)
		end

		-- the action says which mode, so the log's list shows it without opening the row
		local set = Logged("field units")[1]

		if (!set or set.card != unitCard.serial or !set.node:find("^F%-")) then fail("setting a forcefield was not logged with the card and its mode") end

		-- leaning on a field with a live card reports nothing, and so holds back no report that follows
		local mode = field:GetMode()

		field:SetMode(3)
		field:StartTouch(bot)
		field:SetMode(mode)

		-- revoked, the same card opens nothing and raises the alarm
		network.RevokeCard(unitCard)
		alerts = {}

		Toggle()
		if (!lock:GetLocked()) then fail("a revoked card opened a Combine lock") end
		if (#Logged("dead card") == 0) then fail("a revoked card at a lock was not logged") end
		if (#alerts == 0) then fail("a revoked card at a lock told no visor") end
		if (!Blocks(3)) then fail("a revoked card passed a unit-only forcefield") end

		-- leaning on a field shows it the dead card, once a minute
		local dead = #Logged("dead card")

		field:SetMode(3)
		field:StartTouch(bot)
		field:StartTouch(bot)
		if (#Logged("dead card") != dead + 1) then fail("leaning on a forcefield with a revoked card logged " .. (#Logged("dead card") - dead) .. " times, not once") end

		-- a citizen's own live card passes a field that wants any live card, and no more
		Carry(own)

		own.clearance = network.CITIZEN
		if (Blocks(2)) then fail("a citizen's live card did not pass a forcefield that wants any live card") end
		if (!Blocks(3)) then fail("a citizen's card passed a unit-only forcefield") end

		field.nextUse = 0
		field:Use(bot, bot)
		if (field:GetMode() != 3) then fail("a citizen's card set a forcefield's mode") end

		Toggle()
		if (!lock:GetLocked()) then fail("a citizen's card opened a Combine lock") end
		if (#Logged("dead card") != dead + 3) then fail("tries with a revoked card still carried were logged " .. (#Logged("dead card") - dead) .. " times, not 3") end

		-- from its door, sprinting: an open lock that won't read leaves the door to open as any door does
		lock:SetLocked(false)
		dead = #Logged("dead card")
		if (lock:Reads(bot)) then fail("a lock reads a citizen's card as one it opens to") end

		Carry(unit)

		if (!lock:Reads(bot)) then fail("a lock does not read a unit's live card as one it opens to") end
		if (#Logged("dead card") != dead) then fail("a lock asked quietly whether it reads logged the dead card") end
		if (lock:GetLocked()) then fail("asking a lock whether it reads worked it") end

		-- Source hands a press to the usable thing nearest the crosshair, which by a door's handle is its lock:
		-- a press the lock gets is its own only when aimed at it, and its door's otherwise
		local door = ents.Create("prop_door_rotating")
		door:SetModel("models/props_c17/door01_left.mdl")
		door:SetKeyValue("hardware", "1")
		door:SetKeyValue("distance", "90")
		door:SetKeyValue("speed", "100")
		door:SetKeyValue("spawnflags", "8192")
		door:SetPos(bot:GetPos() + Vector(0, 0, 1000))
		door:Spawn()
		door:Activate()
		defer(function() SafeRemoveEntity(door) end)

		local fitted = ents.Create("ix_combinelock")
		fitted:SetPos(door:GetPos())
		fitted:Spawn()
		fitted:Activate()
		fitted:SetDoor(door, fitted:GetLockPosition(door, door:GetForward():Angle()))

		-- a spawned door has no map ID, and the lock rides on it: its node must stay one as the door swings
		local closedNode, hinge = fitted:Node().id, door:GetAngles()
		door:SetAngles(hinge + Angle(0, 80, 0))
		local swungNode = fitted:Node().id
		door:SetAngles(hinge)
		if (swungNode != closedNode) then
			fail("a lock on a spawned door is another node once its door swings (" .. closedNode .. ", " .. swungNode .. ")")
		end

		-- from the handle's side, past the door's edge, as a press there found the lock; later checks look around
		-- the bot, so it goes back to the ground after
		local home, facing = bot:GetPos(), bot:EyeAngles()

		defer(function()
			bot:SetPos(home)
			bot:SetEyeAngles(facing)
		end)

		bot:SetPos(door:LocalToWorld(Vector(28, 90, -54)))

		-- a door moves only on a later tick, so what shows the press reached it is the door's Use being called
		local doorUsed = false
		local use = FindMetaTable("Entity").Use

		Replace(defer, FindMetaTable("Entity"), "Use", function(entity, ...)
			if (entity == door) then doorUsed = true end

			return use(entity, ...)
		end)

		local function Press(target)
			bot:SetEyeAngles((target - bot:EyePos()):Angle())
			fitted.nextUseTime = 0
			doorUsed = false
			fitted:Use(bot, bot)
		end

		Press(door:LocalToWorld(Vector(0, 10, 30)))
		if (fitted:GetLocked()) then fail("a press aimed at a door worked the lock on it") end
		if (!doorUsed) then fail("a press aimed at a door with a lock on it did not reach the door") end

		Press(fitted:GetPos())
		if (!fitted:GetLocked()) then fail("a press aimed at a lock on a door did not work it") end

		Press(door:LocalToWorld(Vector(0, 10, 30)))
		if (!fitted:GetLocked()) then fail("a press aimed at a locked door opened its lock") end

		-- sprinting, a press at the door works its lock instead: Gears' KeyPress runs the door's PlayerUse, then
		-- the engine hands the same press to the lock, which must leave the door alone
		local keyDown = FindMetaTable("Player").KeyDown

		Replace(defer, FindMetaTable("Player"), "KeyDown", function(client, key)
			if (client == bot and key == IN_SPEED) then return true end

			return keyDown(client, key)
		end)

		bot:SetEyeAngles((door:LocalToWorld(Vector(0, 10, 30)) - bot:EyePos()):Angle())
		fitted.nextUseTime = 0
		doorUsed = false
		hook.Run("PlayerUse", bot, door)
		fitted:Use(bot, bot)
		if (fitted:GetLocked()) then fail("a sprinting press at a locked door did not open its lock") end
		if (doorUsed) then fail("a sprinting press at a door worked its lock and the door as well") end
	end)
end)

GWH.Check("network: the datafile's rows and /ViewData notes are taken into the record once", function(fail)
	local network = N()
	if (!network or !network.bLoaded) then return {skipped = "network not loaded"} end

	Scoped(function(defer)
		Kept(defer)

		local flag = ix.data.Get("networkMigrated", nil, false, true)

		defer(function() ix.data.Set("networkMigrated", flag or {}, false, true) end)

		-- a datafile row for a character with no record yet, as the old plugin wrote it
		local id = 900311

		if (mysql.module == "sqlite" and !sql.TableExists("ix_datafile")) then
			sql.Query("CREATE TABLE ix_datafile (CharacterID INTEGER, CharacterName TEXT, SteamID TEXT, Schema TEXT, GenericData TEXT, Datafile TEXT)")
			defer(function() sql.Query("DROP TABLE ix_datafile") end)
		end

		local insert = mysql:Insert("ix_datafile")
			insert:Insert("CharacterID", id)
			insert:Insert("CharacterName", "Gwh Migrated")
			insert:Insert("SteamID", "BOT")
			insert:Insert("Schema", Schema.folder)
			insert:Insert("GenericData", util.TableToJSON({civilStatus = "Black", points = -12, sc = 3, bol = {true, "theft"}}))
			insert:Insert("Datafile", util.TableToJSON({
				{category = "civil", text = "Caught stealing.", points = -10, date = "2026-01-02", poster = {"MPF-01"}},
				{category = "med", text = "Broken arm.", points = 0, date = "2026-01-03", poster = {"Doc"}},
			}))
		insert:Execute()

		defer(function()
			local delete = mysql:Delete("ix_datafile")
				delete:Where("CharacterID", id)
			delete:Execute()
		end)

		-- and a /ViewData note on a saved character (bots' characters are never saved)
		local noted = 900312
		local character = mysql:Insert("ix_characters")
			character:Insert("id", noted)
			character:Insert("name", "Gwh Noted")
			character:Insert("schema", Schema.folder)
			character:Insert("data", util.TableToJSON({combineData = {text = "Seen near the canals.", editor = "MPF-02"}}))
		character:Execute()

		defer(function()
			local delete = mysql:Delete("ix_characters")
				delete:Where("id", noted)
			delete:Execute()
		end)

		ix.data.Set("networkMigrated", {}, false, true)
		network.Migrate()

		local record = network.GetRecord(id)

		if (!record) then return fail("a datafile row made no record") end
		if (record.status != "MALCOMPLIANT") then fail("civil status Black became " .. record.status) end
		if (record.standing != -9) then fail("points -12 and sc 3 became standing " .. record.standing) end
		if (record.wanted != "theft") then fail("a BOL for theft became wanted '" .. record.wanted .. "'") end

		local entries, texts = nil, {}

		network.entries[id] = nil
		network.GetEntries(record, function(result) entries = result end)

		for _, entry in ipairs(entries or {}) do texts[#texts + 1] = entry.kind .. ":" .. entry.text end

		local joined = table.concat(texts, " | ")

		for _, want in ipairs({"infraction:Caught stealing.", "medical:Broken arm.", "note:PRIOR STATUS: BLACK."}) do
			if (!table.HasValue(texts, want)) then fail("the record has no '" .. want .. "': " .. joined) end
		end

		local note

		network.entries[noted] = nil

		if (network.GetRecord(noted)) then
			network.GetEntries(network.GetRecord(noted), function(result)
				for _, entry in ipairs(result or {}) do
					if (entry.text == "Seen near the canals.") then note = entry end
				end
			end)
		end

		if (!note) then fail("the /ViewData note was not taken into the character's record")
		elseif (note.author_name != "MPF-02") then fail("the note's editor became '" .. note.author_name .. "'") end

		-- once only
		local count = #(entries or {})

		network.Migrate()
		network.entries[id] = nil
		network.GetEntries(record, function(result) entries = result end)

		if (#(entries or {}) != count) then fail("a second start took the datafile over again") end
	end)
end)
