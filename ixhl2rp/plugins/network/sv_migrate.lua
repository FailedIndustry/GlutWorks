local network = ix.network

-- What the record took over, moved into it once (the first start with this plugin, after the records have
-- loaded): the third-party `datafile` plugin's table and the schema's `/ViewData` notes. Neither source is
-- changed or dropped, so nothing is lost if this is ever run against a copy; a flag in Helix's data says
-- it's done.

-- The datafile's civil statuses, as the record's.
local STATUSES = {
	["Anti-Citizen"] = "ANTI-CITIZEN", ["Citizen"] = "CITIZEN", ["Black"] = "MALCOMPLIANT",
	["Brown"] = "MALCOMPLIANT", ["Red"] = "MALCOMPLIANT", ["Blue"] = "CITIZEN", ["Green"] = "CITIZEN",
	["White"] = "LOYALIST", ["Gold"] = "LOYALIST", ["Platinum"] = "LOYALIST",
}

local CATEGORIES = {med = "medical", union = "note", civil = "note"}

local function TableExists(name, callback)
	if (mysql.module == "sqlite") then
		return callback(sql.TableExists(name))
	end

	mysql:RawQuery("SHOW TABLES LIKE '" .. mysql:Escape(name) .. "'", function(result)
		callback(istable(result) and #result > 0)
	end)
end

-- A record for a character that may not be loaded: its posting is unknown (-1), so the first load sets
-- its clearance.
local function RecordFor(id, name)
	local record = network.GetRecord(id)

	if (record) then
		return record
	end

	record = {
		id = id, number = "", name = network.Clean(name, 150), clearance = network.CITIZEN, post = -1,
		status = "CITIZEN", wanted = "", standing = 0, created = os.time()
	}

	network.records[id] = record
	network.SaveRecord(record, true)

	return record
end

-- An entry as it was written then, without moving the standing (the old total is carried over whole).
local function InsertEntry(record, kind, points, text, authorName, stamp)
	local query = mysql:Insert("ix_net_entries")
		query:Insert("record", record.id)
		query:Insert("kind", kind)
		query:Insert("points", math.floor(tonumber(points) or 0))
		query:Insert("text", network.Clean(text, network.maxEntryLength))
		query:Insert("author", 0)
		query:Insert("author_name", network.Clean(authorName or "", 150))
		query:Insert("card", "")
		query:Insert("node", "")
		query:Insert("time", os.time())
		query:Insert("stamp", network.Clean(stamp or "", 32))
	query:Execute()

	network.entries[record.id] = nil
end

local function MigrateDatafile(done)
	TableExists("ix_datafile", function(bExists)
		if (!bExists) then
			return done(0)
		end

		local query = mysql:Select("ix_datafile")
			query:Where("Schema", Schema.folder)
			query:Callback(function(result)
				local count = 0

				for _, row in ipairs(istable(result) and result or {}) do
					local id = tonumber(row.CharacterID)
					local generic = util.JSONToTable(row.GenericData or "") or {}
					local entries = util.JSONToTable(row.Datafile or "") or {}

					if (id) then
						local record = RecordFor(id, row.CharacterName)

						for _, entry in ipairs(entries) do
							if (istable(entry) and isstring(entry.text)) then
								local points = tonumber(entry.points) or 0
								local kind = CATEGORIES[entry.category] or "note"

								if (kind == "note" and points < 0) then
									kind = "infraction"
								elseif (kind == "note" and points > 0) then
									kind = "commendation"
								end

								InsertEntry(record, kind, points, entry.text,
									istable(entry.poster) and entry.poster[1] or "", entry.date)
							end
						end

						-- the record has four statuses where the datafile had ten: keep the old one in words
						local old = isstring(generic.civilStatus) and generic.civilStatus or ""

						if (old != "" and old != "Citizen") then
							InsertEntry(record, "note", 0, "PRIOR STATUS: " .. string.upper(old) .. ".", "DATANET")
						end

						record.status = STATUSES[old] or record.status
						record.standing = record.standing + (tonumber(generic.points) or 0) + (tonumber(generic.sc) or 0)

						if (istable(generic.bol) and generic.bol[1]) then
							record.wanted = network.Clean(generic.bol[2] != "" and generic.bol[2] or "BOL", 80)
						end

						network.SaveRecord(record)
						count = count + 1
					end
				end

				done(count)
			end)
		query:Execute()
	end)
end

local function MigrateViewData(done)
	local query = mysql:Select("ix_characters")
		query:Select("id")
		query:Select("name")
		query:Select("data")
		query:Where("schema", Schema.folder)
		query:WhereLike("data", "\"combineData\"")
		query:Callback(function(result)
			local count = 0

			for _, row in ipairs(istable(result) and result or {}) do
				local data = util.JSONToTable(row.data or "") or {}
				local note = data.combineData
				local id = tonumber(row.id)

				if (id and istable(note) and isstring(note.text) and string.Trim(note.text) != "") then
					InsertEntry(RecordFor(id, row.name), "note", 0, note.text, note.editor or "", "")
					count = count + 1
				end
			end

			done(count)
		end)
	query:Execute()
end

--- Moves what the record took over into it, once.
function network.Migrate()
	local migrated = ix.data.Get("networkMigrated", {}, false, true)

	if (migrated.datafile and migrated.viewdata) then
		return
	end

	MigrateDatafile(function(files)
		MigrateViewData(function(notes)
			ix.data.Set("networkMigrated", {datafile = true, viewdata = true, time = os.time()}, false, true)

			if (files > 0 or notes > 0) then
				MsgC(Color(120, 220, 255), string.format("[network] moved %d datafile(s) and %d /ViewData note(s) into the record.\n",
					files, notes))
			end
		end)
	end)
end
