local PLUGIN = PLUGIN
local network = ix.network

-- A card issued with a posting is filed in the audit log under the node POST.
local POSTING = {id = "POST", place = ""}

-- Records and cards are few (one per character, a card or two each) and read on every door and login, so
-- they're all kept in memory and written through. Entries are many and read a record at a time, so a
-- record's are loaded when it's first opened and kept. The audit log is only written, and read back by
-- query.
network.records = network.records or {}
network.byNumber = network.byNumber or {}
network.cards = network.cards or {}
network.entries = network.entries or {}
network.entryWaiters = network.entryWaiters or {}

util.AddNetworkString("ixNetworkScreen")
util.AddNetworkString("ixNetworkScreenWant")
util.AddNetworkString("ixNetworkKey")
util.AddNetworkString("ixNetworkText")

ix.log.AddType("networkAudit", function(client, text)
	return text
end, FLAG_NORMAL)

-- ------------------------------------------------------------------ tables

function PLUGIN:DatabaseConnected()
	local query = mysql:Create("ix_net_records")
		query:Create("id", "INT(11) UNSIGNED NOT NULL")
		query:Create("number", "VARCHAR(16) NOT NULL")
		query:Create("name", "VARCHAR(150) NOT NULL")
		query:Create("clearance", "INT(11) NOT NULL")
		query:Create("post", "INT(11) NOT NULL")
		query:Create("status", "VARCHAR(24) NOT NULL")
		query:Create("wanted", "TEXT NOT NULL")
		query:Create("standing", "INT(11) NOT NULL")
		query:Create("created", "INT(11) UNSIGNED NOT NULL")
		query:PrimaryKey("id")
	query:Execute()

	query = mysql:Create("ix_net_entries")
		query:Create("id", "INT(11) UNSIGNED NOT NULL AUTO_INCREMENT")
		query:Create("record", "INT(11) UNSIGNED NOT NULL")
		query:Create("kind", "VARCHAR(16) NOT NULL")
		query:Create("points", "INT(11) NOT NULL")
		query:Create("text", "TEXT NOT NULL")
		query:Create("author", "INT(11) UNSIGNED NOT NULL")
		query:Create("author_name", "VARCHAR(150) NOT NULL")
		query:Create("card", "VARCHAR(16) NOT NULL")
		query:Create("node", "VARCHAR(16) NOT NULL")
		query:Create("time", "INT(11) UNSIGNED NOT NULL")
		query:Create("stamp", "VARCHAR(32) NOT NULL")
		query:PrimaryKey("id")
	query:Execute()

	query = mysql:Create("ix_net_cards")
		query:Create("serial", "VARCHAR(16) NOT NULL")
		query:Create("record", "INT(11) UNSIGNED NOT NULL")
		query:Create("pin", "VARCHAR(64) NOT NULL")
		query:Create("tries", "INT(11) NOT NULL")
		query:Create("state", "VARCHAR(8) NOT NULL")
		query:Create("issued", "INT(11) UNSIGNED NOT NULL")
		query:Create("issuer", "INT(11) UNSIGNED NOT NULL")
		query:PrimaryKey("serial")
	query:Execute()

	query = mysql:Create("ix_net_audit")
		query:Create("id", "INT(11) UNSIGNED NOT NULL AUTO_INCREMENT")
		query:Create("time", "INT(11) UNSIGNED NOT NULL")
		query:Create("stamp", "VARCHAR(32) NOT NULL")
		query:Create("node", "VARCHAR(16) NOT NULL")
		query:Create("place", "VARCHAR(64) NOT NULL")
		query:Create("card", "VARCHAR(16) NOT NULL")
		query:Create("record", "INT(11) UNSIGNED NOT NULL")
		query:Create("action", "VARCHAR(24) NOT NULL")
		query:Create("subject", "INT(11) UNSIGNED NOT NULL")
		query:Create("detail", "TEXT NOT NULL")
		query:Create("flagged", "INT(11) NOT NULL")
		query:PrimaryKey("id")
	query:Execute()

	-- Plugins hear DatabaseConnected before the gamemode makes its own tables, and with SQLite every query
	-- runs at once: loading now would read ix_characters (to take over /ViewData) before it exists, and the
	-- error would stop the gamemode making it.
	timer.Simple(0, network.Load)
end

function PLUGIN:OnWipeTables()
	for _, name in ipairs({"ix_net_records", "ix_net_entries", "ix_net_cards", "ix_net_audit"}) do
		mysql:Drop(name):Execute()
	end

	network.records, network.byNumber, network.cards, network.entries = {}, {}, {}, {}
end

local function ReadRecord(row)
	return {
		id = tonumber(row.id),
		number = row.number or "",
		name = row.name or "",
		clearance = tonumber(row.clearance) or network.NONE,
		post = tonumber(row.post) or network.NONE,
		status = row.status or "CITIZEN",
		wanted = row.wanted or "",
		standing = tonumber(row.standing) or 0,
		created = tonumber(row.created) or 0,
	}
end

local function ReadCard(row)
	return {
		serial = row.serial,
		record = tonumber(row.record),
		pin = row.pin or "",
		tries = tonumber(row.tries) or 0,
		state = row.state or "active",
		issued = tonumber(row.issued) or 0,
		issuer = tonumber(row.issuer) or 0,
	}
end

--- Loads every record and card into memory, then runs whatever was waiting on them (the migration, the
-- characters already loaded).
function network.Load()
	local query = mysql:Select("ix_net_records")
		query:Callback(function(result)
			network.records, network.byNumber = {}, {}

			for _, row in ipairs(istable(result) and result or {}) do
				local record = ReadRecord(row)

				network.records[record.id] = record

				if (record.number != "") then
					network.byNumber[record.number] = record.id
				end
			end

			local cards = mysql:Select("ix_net_cards")
				cards:Callback(function(cardRows)
					network.cards = {}

					for _, row in ipairs(istable(cardRows) and cardRows or {}) do
						local card = ReadCard(row)

						network.cards[card.serial] = card
					end

					network.bLoaded = true
					hook.Run("NetworkLoaded")
				end)
			cards:Execute()
		end)
	query:Execute()
end

function PLUGIN:NetworkLoaded()
	network.Migrate()

	for _, client in ipairs(player.GetAll()) do
		local character = client:GetCharacter()

		if (character) then
			network.SyncCharacter(character)
			network.IssuePostingCard(character)
		end
	end
end

-- ------------------------------------------------------------------ records

local function SaveRecord(record, bNew)
	local query = bNew and mysql:Insert("ix_net_records") or mysql:Update("ix_net_records")

	if (bNew) then
		query:Insert("id", record.id)
		query:Insert("created", record.created)
	else
		query:Where("id", record.id)
	end

	local set = bNew and query.Insert or query.Update

	set(query, "number", record.number)
	set(query, "name", record.name)
	set(query, "clearance", record.clearance)
	set(query, "post", record.post)
	set(query, "status", record.status)
	set(query, "wanted", record.wanted)
	set(query, "standing", record.standing)
	query:Execute()

	network.RecordChanged(record)
end

network.SaveRecord = SaveRecord

--- The record with that ID (a character's ID), or nil.
function network.GetRecord(id)
	return network.records[tonumber(id) or -1]
end

--- The record that a citizen number is on, or nil.
function network.GetRecordByNumber(number)
	return network.GetRecord(network.byNumber[tostring(number or "")])
end

--- The record of a loaded character, made if it has none.
function network.GetCharacterRecord(character)
	return network.records[character:GetID()] or network.SyncCharacter(character)
end

--- Records whose number starts with, or whose name contains, `text` (most recent first), at most `limit`.
function network.FindRecords(text, limit)
	text = string.Trim(string.lower(tostring(text or "")))

	local found = {}

	if (text == "") then
		return found
	end

	for _, record in pairs(network.records) do
		if ((record.number != "" and record.number:sub(1, #text) == text)
			or string.find(string.lower(record.name), text, 1, true)) then
			found[#found + 1] = record
		end
	end

	table.sort(found, function(a, b) return a.id > b.id end)

	while (#found > (limit or 50)) do
		found[#found] = nil
	end

	return found
end

--- The clearance a character's posting gives them: their faction, and for Civil Protection a command rank
-- in their name.
function network.PostClearance(character)
	local faction = character:GetFaction()

	if (faction == FACTION_ADMIN) then
		return network.ADMINISTRATION
	elseif (faction == FACTION_OTA) then
		return network.COMMAND
	elseif (faction == FACTION_MPF) then
		local name = character:GetName() or ""

		for _, rank in ipairs(Schema.commandRanks or {}) do
			if (Schema:IsCombineRank(name, rank)) then
				return network.COMMAND
			end
		end

		return network.UNIT
	end

	return network.CITIZEN
end

--- Brings a character's record up to date with them: made the first time, with their name and number,
-- and their clearance set by their posting whenever the posting changes. Returns the record.
function network.SyncCharacter(character)
	if (!network.bLoaded) then
		return
	end

	local id = character:GetID()
	local record = network.records[id]
	local number = tostring(character:GetData("cid", "") or "")
	local name = network.Clean(character:GetName(), 150)
	local post = network.PostClearance(character)

	if (!record) then
		record = {
			id = id, number = number, name = name, clearance = post, post = post, status = "CITIZEN",
			wanted = "", standing = 0, created = os.time()
		}

		network.records[id] = record

		if (number != "") then
			network.byNumber[number] = id
		end

		SaveRecord(record, true)
		network.AddEntry(record, "system", 0, "RECORD OPENED. CLEARANCE " .. network.clearanceNames[post] .. ".")

		return record
	end

	local bChanged = false

	if (record.number != number and number != "") then
		if (network.byNumber[record.number] == id) then
			network.byNumber[record.number] = nil
		end

		record.number = number
		network.byNumber[number] = id
		bChanged = true
	end

	if (record.name != name and name != "") then
		record.name = name
		bChanged = true
	end

	if (record.post != post) then
		record.post = post
		bChanged = true

		if (record.clearance != post) then
			record.clearance = post
			network.AddEntry(record, "system", 0, "POSTED. CLEARANCE " .. network.clearanceNames[post] .. ".")
		end
	end

	if (bChanged) then
		SaveRecord(record)
	end

	return record
end

--- How a record is named on a screen: its number and name.
function network.Describe(record)
	if (!record) then
		return "UNKNOWN"
	end

	return (record.number != "" and ("#" .. record.number .. " ") or "") .. string.upper(record.name)
end

-- ------------------------------------------------------------------ entries

--- In-game time as a record writes it.
function network.Stamp()
	return ix.date.GetFormatted("%Y-%m-%d %H:%M")
end

--- Files an entry on a record. `by` is who filed it: {record = <record>, card = <serial>, node = <node>},
-- or nil for the network itself. Points move the record's standing.
function network.AddEntry(record, kind, points, text, by)
	points = math.Clamp(math.floor(tonumber(points) or 0), -network.maxPoints, network.maxPoints)

	local entry = {
		record = record.id,
		kind = kind,
		points = points,
		text = network.Clean(text, network.maxEntryLength),
		author = by and by.record and by.record.id or 0,
		author_name = by and by.record and network.Describe(by.record) or "DATANET",
		card = by and by.card or "",
		node = by and by.node and by.node.id or "",
		time = os.time(),
		stamp = by and by.stamp or network.Stamp(),
	}

	local query = mysql:Insert("ix_net_entries")
		for _, key in ipairs({"record", "kind", "points", "text", "author", "author_name", "card", "node", "time", "stamp"}) do
			query:Insert(key, entry[key])
		end
	query:Execute()

	if (network.entries[record.id]) then
		table.insert(network.entries[record.id], entry)
	end

	if (points != 0) then
		record.standing = record.standing + points
		SaveRecord(record)
	end

	hook.Run("NetworkEntryFiled", record, entry)

	return entry
end

--- Calls back with a record's entries, oldest first, loading them the first time.
function network.GetEntries(record, callback)
	local loaded = network.entries[record.id]

	if (loaded) then
		return callback(loaded)
	end

	local waiting = network.entryWaiters[record.id]

	if (waiting) then
		waiting[#waiting + 1] = callback
		return
	end

	network.entryWaiters[record.id] = {callback}

	local query = mysql:Select("ix_net_entries")
		query:Where("record", record.id)
		query:OrderByAsc("id")
		query:Callback(function(result)
			local entries = {}

			for _, row in ipairs(istable(result) and result or {}) do
				entries[#entries + 1] = {
					record = tonumber(row.record), kind = row.kind, points = tonumber(row.points) or 0,
					text = row.text or "", author = tonumber(row.author) or 0, author_name = row.author_name or "",
					card = row.card or "", node = row.node or "", time = tonumber(row.time) or 0,
					stamp = row.stamp or "",
				}
			end

			network.entries[record.id] = entries

			local callbacks = network.entryWaiters[record.id] or {}

			network.entryWaiters[record.id] = nil

			for _, waiter in ipairs(callbacks) do
				waiter(entries)
			end
		end)
	query:Execute()
end

--- Sets a record's civil status, filing it as an entry.
function network.SetStatus(record, status, by)
	if (!table.HasValue(network.statuses, status) or record.status == status) then
		return false
	end

	record.status = status
	SaveRecord(record)
	network.AddEntry(record, "system", 0, "STATUS SET: " .. status .. ".", by)

	return true
end

--- Marks a record wanted (with a reason) or, with an empty reason, no longer wanted.
function network.SetWanted(record, reason, by)
	reason = network.Clean(reason, 80)

	if (record.wanted == reason) then
		return false
	end

	record.wanted = reason
	SaveRecord(record)
	network.AddEntry(record, "system", 0, reason != "" and ("WANTED: " .. reason) or "NO LONGER WANTED.", by)

	return true
end

--- Sets a record's clearance, filing it as an entry.
function network.SetClearance(record, clearance, by)
	clearance = math.Clamp(math.floor(tonumber(clearance) or 0), network.NONE, network.ADMINISTRATION)

	if (record.clearance == clearance) then
		return false
	end

	record.clearance = clearance
	SaveRecord(record)
	network.AddEntry(record, "system", 0, "CLEARANCE SET: " .. network.clearanceNames[clearance] .. ".", by)

	return true
end

--- Whether `viewer` may read `record`: their own, or any below their clearance.
function network.CanRead(viewer, record)
	return viewer and record and (viewer.id == record.id or record.clearance < viewer.clearance)
end

--- Whether `viewer` may write on `record` (entries, status, wanted, cards): any record below their
-- clearance, never their own.
function network.CanWrite(viewer, record)
	return viewer and record and viewer.id != record.id and record.clearance < viewer.clearance
		and viewer.clearance >= network.UNIT
end

-- ------------------------------------------------------------------ cards

local function SaveCard(card, bNew)
	local query = bNew and mysql:Insert("ix_net_cards") or mysql:Update("ix_net_cards")

	if (bNew) then
		query:Insert("serial", card.serial)
		query:Insert("record", card.record)
		query:Insert("issued", card.issued)
		query:Insert("issuer", card.issuer)
	else
		query:Where("serial", card.serial)
	end

	local set = bNew and query.Insert or query.Update

	set(query, "pin", card.pin)
	set(query, "tries", card.tries)
	set(query, "state", card.state)
	query:Execute()
end

local function NewSerial()
	for _ = 1, 100 do
		local serial = string.format("%04d-%04d", math.random(1000, 9999), math.random(0, 9999))

		if (!network.cards[serial]) then
			return serial
		end
	end
end

--- Registers a new card for a record and returns it. The caller makes the item (`network.CardData`).
function network.IssueCard(record, issuer)
	local card = {
		serial = NewSerial(), record = record.id, pin = "", tries = 0, state = "active", issued = os.time(),
		issuer = issuer and issuer.id or 0,
	}

	network.cards[card.serial] = card
	SaveCard(card, true)

	return card
end

--- The item data a card is printed with: the record's number, or for a record with none (a unit's
-- designation is in its name) the card's serial.
function network.CardData(card)
	local record = network.GetRecord(card.record)
	local number = record and record.number or ""

	return {id = number != "" and number or card.serial, name = record and record.name or "", serial = card.serial}
end

--- The cards on a record, newest first.
function network.GetCards(record)
	local cards = {}

	for _, card in pairs(network.cards) do
		if (card.record == record.id) then
			cards[#cards + 1] = card
		end
	end

	-- by serial when issued in the same second, so a list of them keeps its order
	table.sort(cards, function(a, b)
		if (a.issued != b.issued) then
			return a.issued > b.issued
		end

		return a.serial > b.serial
	end)

	return cards
end

--- The card an item is, and the record it's on. Papers from before the network (no serial) are
-- registered now if their number is on a record. Returns nil for an item that is no card anyone issued.
function network.ReadCard(item)
	if (!item or item.uniqueID != "cid") then
		return
	end

	local serial = item:GetData("serial")
	local card = serial and network.cards[serial]

	if (!card and !serial) then
		local record = network.GetRecordByNumber(item:GetData("id"))

		if (!record) then
			return
		end

		card = network.IssueCard(record)
		item:SetData("serial", card.serial)
	end

	if (!card) then
		return
	end

	return card, network.GetRecord(card.record)
end

--- Every card a character carries, as {item = , card = , record = }, live ones with the most clearance
-- first.
function network.CardsCarried(character)
	local carried = {}
	local inventory = character and character:GetInventory()

	if (!inventory) then
		return carried
	end

	for _, item in pairs(inventory:GetItemsByUniqueID("cid") or {}) do
		local card, record = network.ReadCard(item)

		carried[#carried + 1] = {item = item, card = card, record = record}
	end

	table.sort(carried, function(a, b)
		local aLive = a.card and a.card.state == "active" and a.record and 1 or 0
		local bLive = b.card and b.card.state == "active" and b.record and 1 or 0

		if (aLive != bLive) then
			return aLive > bLive
		end

		local aClearance = a.record and a.record.clearance or -1
		local bClearance = b.record and b.record.clearance or -1

		if (aClearance != bClearance) then
			return aClearance > bClearance
		end

		return (a.item.id or 0) < (b.item.id or 0)
	end)

	return carried
end

--- A posting from unit clearance up comes with a card, once: a unit, a soldier or the administrator whose
-- record has never had one is given one, in their pockets or at their feet. Lost or taken, it's not
-- replaced by the posting: a new one is issued at a terminal like anyone's. Returns the card when one was
-- issued.
function network.IssuePostingCard(character)
	local record = network.GetCharacterRecord(character)
	local client = character:GetPlayer()
	local inventory = character:GetInventory()

	if (!record or record.post < network.UNIT or !inventory or !IsValid(client)) then
		return
	end

	-- papers carried from before the network are registered first, and count
	network.CardsCarried(character)

	if (#network.GetCards(record) > 0) then
		return
	end

	local card = network.IssueCard(record)
	local data = network.CardData(card)

	if (!inventory:Add("cid", 1, data)) then
		ix.item.Spawn("cid", client:GetPos() + Vector(0, 0, 16), nil, angle_zero, data)
	end

	network.AddEntry(record, "system", 0, "CARD " .. card.serial .. " ISSUED WITH THE POSTING.")
	network.Audit({node = POSTING}, "card issued", record, "CARD " .. card.serial .. " ISSUED WITH THE POSTING TO "
		.. network.Describe(record))

	return card
end

local function HashPIN(card, pin)
	return util.SHA256(card.serial .. ":" .. pin)
end

--- Sets a card's PIN (four figures) and clears its wrong tries.
function network.SetPIN(card, pin)
	card.pin = HashPIN(card, pin)
	card.tries = 0
	SaveCard(card)
end

--- Checks a PIN typed for a card. A wrong one counts against it; the last wrong try holds the card.
-- Returns true, or false and whether the card is now held.
function network.CheckPIN(card, pin)
	if (card.state != "active") then
		return false, card.state == "held"
	end

	if (card.pin != "" and card.pin == HashPIN(card, pin)) then
		if (card.tries != 0) then
			card.tries = 0
			SaveCard(card)
		end

		return true
	end

	card.tries = card.tries + 1

	if (card.tries >= network.pinTries) then
		card.state = "held"
	end

	SaveCard(card)

	return false, card.state == "held"
end

--- Clears a card's PIN and frees it if held, so its holder sets a new PIN at the next terminal.
function network.ResetPIN(card)
	card.pin = ""
	card.tries = 0

	if (card.state == "held") then
		card.state = "active"
	end

	SaveCard(card)
end

--- Revokes a card for good.
function network.RevokeCard(card)
	if (card.state == "revoked") then
		return false
	end

	card.state = "revoked"
	SaveCard(card)

	return true
end

-- ------------------------------------------------------------------ nodes and the audit log

--- Which area a position is in, by name, or "".
function network.PlaceOf(pos)
	for name, area in pairs(ix.area and ix.area.stored or {}) do
		if (pos:WithinAABox(area.startPosition, area.endPosition)) then
			return name
		end
	end

	return ""
end

--- The node an entity is on the network as: a short ID that stays while it stays where it is (a terminal,
-- a forcefield), and where it is. What moves (a lock rides its door) gives a `key` that names it instead.
function network.Node(entity, prefix, key)
	local pos = entity:GetPos()
	key = key or string.format("%d %d %d", math.Round(pos.x), math.Round(pos.y), math.Round(pos.z))

	local crc = tonumber(util.CRC(game.GetMap() .. " " .. key)) or 0

	return {id = string.format("%s-%04X", prefix, crc % 65536), place = network.PlaceOf(pos), entity = entity}
end

--- Writes an event to the audit log. `by` is {record = , card = , node = }. A flagged event is told to
-- every Combine visor at once.
function network.Audit(by, action, subject, detail, bFlagged)
	local record = by and by.record
	local node = by and by.node
	local event = {
		time = os.time(), stamp = network.Stamp(), node = node and node.id or "", place = node and node.place or "",
		card = by and by.card or "", record = record and record.id or 0, action = action,
		subject = subject and subject.id or 0, detail = network.Clean(detail or "", 200),
		flagged = bFlagged and 1 or 0,
	}

	local query = mysql:Insert("ix_net_audit")
		for _, key in ipairs({"time", "stamp", "node", "place", "card", "record", "action", "subject", "detail", "flagged"}) do
			query:Insert(key, event[key])
		end
	query:Execute()

	ix.log.Add(nil, "networkAudit", string.format("[network] %s %s card %s by %s: %s %s", event.node, event.place,
		event.card, record and network.Describe(record) or "-", action, event.detail))

	if (bFlagged and Schema.AddCombineDisplayMessage) then
		local where = event.node .. (event.place != "" and (" (" .. event.place .. ")") or "")

		Schema:AddCombineDisplayMessage("DATANET ALERT: " .. event.detail .. " AT " .. where, Color(255, 60, 60))
	end

	hook.Run("NetworkAudited", event)

	return event
end

local function ReadEvent(row)
	return {
		id = tonumber(row.id) or 0, time = tonumber(row.time) or 0, stamp = row.stamp or "", node = row.node or "",
		place = row.place or "", card = row.card or "", record = tonumber(row.record) or 0, action = row.action or "",
		subject = tonumber(row.subject) or 0, detail = row.detail or "", flagged = tonumber(row.flagged) == 1,
	}
end

--- Calls back with audit events, newest first: at most `limit`, and if `filter` is given only those it
-- names: a record's number (what it did, and what was done to it), a card serial (what was done with it,
-- and to it: the events whose words name it), or a node ID.
function network.QueryAudit(filter, limit, callback)
	filter = string.Trim(tostring(filter or ""))
	limit = limit or 100

	local record = filter != "" and network.GetRecordByNumber(filter)
	local wheres

	if (filter == "") then
		wheres = {{}}
	elseif (record) then
		-- the query builder ANDs its conditions, so the two sides are asked for apart and merged
		wheres = {{"record", record.id}, {"subject", record.id}}
	elseif (filter:find("-", 1, true) and filter:match("^%d")) then
		wheres = {{"card", filter}, {"detail", "CARD " .. filter, true}}
	else
		wheres = {{"node", string.upper(filter)}}
	end

	local found, waiting = {}, #wheres

	for _, where in ipairs(wheres) do
		local query = mysql:Select("ix_net_audit")
			if (where[3]) then
				query:WhereLike(where[1], where[2])
			elseif (where[1]) then
				query:Where(where[1], where[2])
			end

			query:OrderByDesc("id")
			query:Limit(limit)
			query:Callback(function(result)
				for _, row in ipairs(istable(result) and result or {}) do
					local event = ReadEvent(row)

					found[event.id] = event
				end

				waiting = waiting - 1

				if (waiting == 0) then
					local events = table.ClearKeys(found)

					table.sort(events, function(a, b) return a.id > b.id end)

					while (#events > limit) do
						events[#events] = nil
					end

					callback(events)
				end
			end)
		query:Execute()
	end
end

-- ------------------------------------------------------------------ keeping records up to date

function PLUGIN:PlayerLoadedCharacter(client, character)
	network.SyncCharacter(character)
	network.IssuePostingCard(character)
end

function PLUGIN:CharacterVarChanged(character, key)
	if (SERVER and (key == "name" or key == "faction" or key == "data")) then
		-- the name and the posting settle at the end of the tick (a transfer sets faction then name)
		timer.Simple(0, function()
			if (character and ix.char.loaded[character:GetID()]) then
				network.SyncCharacter(character)

				if (key == "faction") then
					network.IssuePostingCard(character)
				end
			end
		end)
	end
end

-- The intake desk's papers become the character's first card.
function PLUGIN:CharacterRegistered(client, character, name, number)
	local record = network.SyncCharacter(character)
	local inventory = character:GetInventory()

	if (!record or !inventory) then
		return
	end

	for _, item in pairs(inventory:GetItemsByUniqueID("cid") or {}) do
		if (!item:GetData("serial") and tostring(item:GetData("id")) == tostring(number)) then
			local card = network.IssueCard(record)

			item:SetData("serial", card.serial)
		end
	end
end
