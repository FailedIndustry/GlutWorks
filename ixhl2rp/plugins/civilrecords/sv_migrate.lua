local PLUGIN = PLUGIN
local records = ix.civilrecords

-- What the records took over, moved into them once, on the first start with this plugin: the third-party
-- `datafile` plugin's table and the schema's `/ViewData` notes. They go into the regime's archive and every regime
-- hub, as the registry writes. Neither source is changed or dropped; a flag in Helix's data says it's done.
-- Adapted from Oebelysk's migration for the network record (#73).

-- The datafile's civil statuses, as the records'.
local STATUSES = {
	["Anti-Citizen"] = "ANTI-CITIZEN", ["Citizen"] = "CITIZEN", ["Black"] = "MALCOMPLIANT",
	["Brown"] = "MALCOMPLIANT", ["Red"] = "MALCOMPLIANT", ["Blue"] = "CITIZEN", ["Green"] = "CITIZEN",
	["White"] = "LOYALIST", ["Gold"] = "LOYALIST", ["Platinum"] = "LOYALIST",
}

local CATEGORIES = {med = "medical", union = "note", civil = "note"}

local function TableExists(name, callback)
	if (mysql.module == "sqlite" or !mysql.module) then
		return callback(sql and sql.TableExists(name) or false)
	end

	mysql:RawQuery("SHOW TABLES LIKE '" .. mysql:Escape(name) .. "'", function(result)
		callback(istable(result) and #result > 0)
	end)
end

local function Realm()
	return ix.datanet and ix.datanet.regime and ix.datanet.regime.root
end

local function Archived(id)
	local archive = ix.datanet.Archive(Realm())

	return archive and ix.datanet.ReplicaGet(archive, "records", tostring(id))
end

local function Record(id, fields)
	local data = table.Copy(Archived(id) or {number = "", name = "", status = "CITIZEN", wanted = ""})

	for key, value in pairs(fields) do
		data[key] = value
	end

	ix.datanet.WriteRealm(Realm(), "records", tostring(id), data)
end

local function Entry(id, kind, points, text, author, time)
	ix.datanet.WriteRealm(Realm(), "entries", tostring(ix.datanet.NextStamp()), {
		record = tostring(id), kind = kind, points = math.Clamp(math.floor(tonumber(points) or 0), -records.maxPoints,
			records.maxPoints), text = ix.datanet.Clean(text, records.maxText), author = ix.datanet.Clean(author or "", 60),
		card = "", node = "", time = tonumber(time) or os.time(),
	})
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
						local old = isstring(generic.civilStatus) and generic.civilStatus or ""
						local fields = {name = ix.datanet.Clean(row.CharacterName or "", 60), status = STATUSES[old] or "CITIZEN"}

						if (istable(generic.bol) and generic.bol[1]) then
							fields.wanted = ix.datanet.Clean(generic.bol[2] != "" and generic.bol[2] or "BOL", 80)
						end

						Record(id, fields)

						for _, entry in ipairs(entries) do
							if (istable(entry) and isstring(entry.text)) then
								local points = tonumber(entry.points) or 0
								local kind = CATEGORIES[entry.category] or "note"

								if (kind == "note" and points < 0) then
									kind = "infraction"
								elseif (kind == "note" and points > 0) then
									kind = "commendation"
								end

								Entry(id, kind, points, entry.text, istable(entry.poster) and entry.poster[1] or "")
							end
						end

						-- the records have four statuses where the datafile had ten: the old one is kept in words, and
						-- the datafile's running totals are carried over as one entry
						if (old != "" and old != "Citizen") then
							Entry(id, "system", 0, "PRIOR STATUS: " .. string.upper(old) .. ".", "REGISTRY")
						end

						local carried = (tonumber(generic.points) or 0) + (tonumber(generic.sc) or 0)

						if (carried != 0) then
							Entry(id, "system", carried, "STANDING CARRIED OVER FROM THE OLD DATAFILE.", "REGISTRY")
						end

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

				if (id and istable(note) and isstring(note.text) and note.text:find("%S")) then
					if (!Archived(id)) then
						Record(id, {name = ix.datanet.Clean(row.name or "", 60)})
					end

					Entry(id, "note", 0, note.text, note.editor or "")
					count = count + 1
				end
			end

			done(count)
		end)
	query:Execute()
end

--- Moves what the records took over into them, once.
function records.Migrate()
	local migrated = ix.data.Get("civilRecordsMigrated", {}, false, true)

	if (migrated.done or !Realm() or !ix.datanet.Archive(Realm())) then
		return
	end

	MigrateDatafile(function(files)
		MigrateViewData(function(notes)
			ix.data.Set("civilRecordsMigrated", {done = true, files = files, notes = notes, time = os.time()}, false, true)

			if (files > 0 or notes > 0) then
				MsgC(Color(120, 220, 255), string.format("[civilrecords] moved %d datafile(s) and %d /ViewData note(s) into the records.\n",
					files, notes))
			end
		end)
	end)
end

-- once the database, the keys and the replicas are up
function PLUGIN:LoadData()
	timer.Simple(4, function()
		if (ix.datanet and ix.datanet.bKeysLoaded and ix.datanet.bReplicasLoaded) then
			records.Migrate()
		end
	end)
end
