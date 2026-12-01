
gr.db = gr.db or {
	schema = {},
	schemaQueue = {},
	type = {
		-- TODO: more specific types, lengths, and defaults
		-- i.e INT(11) UNSIGNED, SMALLINT(4), LONGTEXT, VARCHAR(350), NOT NULL, DEFAULT NULL, etc
		[gr.type.string] = "VARCHAR(255)",
		[gr.type.text] = "TEXT",
		[gr.type.number] = "INT(11)",
		[gr.type.steamid] = "VARCHAR(20)",
		[gr.type.bool] = "TINYINT(1)"
	}
}

gr.db.config = gr.config.server.database or {}

function gr.db.Connect()
	gr.db.config.adapter = gr.db.config.adapter or "sqlite"

	local dbmodule = gr.db.config.adapter
	local hostname = gr.db.config.hostname
	local username = gr.db.config.username
	local password = gr.db.config.password
	local database = gr.db.config.database
	local port = gr.db.config.port

	mysql:SetModule(dbmodule)
	mysql:Connect(hostname, username, password, database, port)
end

function gr.db.AddToSchema(schemaType, field, fieldType)
	if (!gr.db.type[fieldType]) then
		error(string.format("attempted to add field in schema with invalid type '%s'", fieldType))
		return
	end

	if (!mysql:IsConnected() or !gr.db.schema[schemaType]) then
		gr.db.schemaQueue[#gr.db.schemaQueue + 1] = {schemaType, field, fieldType}
		return
	end

	gr.db.InsertSchema(schemaType, field, fieldType)
end

-- this is only ever used internally
function gr.db.InsertSchema(schemaType, field, fieldType)
	local schema = gr.db.schema[schemaType]

	if (!schema) then
		error(string.format("attempted to insert into schema with invalid schema type '%s'", schemaType))
		return
	end

	if (!schema[field]) then
		schema[field] = true

		local query = mysql:Update("gr_schema")
			query:Update("columns", util.TableToJSON(schema))
			query:Where("table", schemaType)
		query:Execute()

		query = mysql:Alter(schemaType)
			query:Add(field, gr.db.type[fieldType])
		query:Execute()
	end
end

--- Points the rows of `gr_schema` saved before every name moved to `gr` (AGENTS.md) at their tables' new names. A row
-- says which columns have been added to a table; one left under the table's old name would have the columns added
-- again. Runs at every start, before the schema is read, and leaves a row whose new name has one already.
-- @realm server
-- @internal
-- @tab tables Names of the tables, each `gr_<name>`
function gr.db.CarrySchemaRows(tables)
	for _, name in ipairs(tables) do
		local query = mysql:Update("gr_schema")
			query:Update("table", name)
			query:Where("table", (name:gsub("^gr_", "ix_")))
		query:Execute()
	end
end

--- Points rows saved under the schema's former folder (`Schema.formerFolder`) at its folder now: `column` of
-- `tableName` names the schema a row belongs to, and rows load where it is the schema's folder (a character, a
-- datafile). The table is carried to its `gr_` name first (mysql:CarryTable), as creating it would: a plugin's table
-- may have no plugin left to create it, and its rows still be read (the regime's records take the datafile's over).
-- Does nothing while the table isn't there. Runs at every start, as the tables load.
-- @realm server
-- @internal
-- @string tableName The table
-- @string column The column naming a row's schema
function gr.db.CarryFolder(tableName, column)
	local former = Schema and Schema.formerFolder

	if (!isstring(former) or former == "" or former == Schema.folder or !mysql:CarryTable(tableName)) then
		return
	end

	local query = mysql:Update(tableName)
		query:Update(column, Schema.folder)
		query:Where(column, former)
	query:Execute()
end

--- Moves each player's whitelists saved under the schema's former folder (`Schema.formerFolder`) to its folder now: a
-- player's data keeps them by schema folder, then faction. A faction the new folder has already keeps its entry. Runs
-- at every start, as the players' table loads; only rows naming the former folder are read.
-- @realm server
-- @internal
function gr.db.CarryWhitelists()
	local former = Schema and Schema.formerFolder

	if (!isstring(former) or former == "" or former == Schema.folder) then
		return
	end

	local query = mysql:Select("gr_players")
		query:Select("steamid")
		query:Select("data")
		query:WhereLike("data", "\"" .. former .. "\"")
		query:Callback(function(result)
			for _, row in ipairs(istable(result) and result or {}) do
				local data = util.JSONToTable(row.data or "")
				local lists = istable(data) and data.whitelists

				if (istable(lists) and istable(lists[former])) then
					local into = istable(lists[Schema.folder]) and lists[Schema.folder] or {}

					for faction, bWhitelisted in pairs(lists[former]) do
						if (into[faction] == nil) then
							into[faction] = bWhitelisted
						end
					end

					lists[Schema.folder], lists[former] = into, nil

					local update = mysql:Update("gr_players")
						update:Update("data", util.TableToJSON(data))
						update:Where("steamid", row.steamid)
					update:Execute()
				end
			end
		end)
	query:Execute()
end

function gr.db.LoadTables()
	local query

	query = mysql:Create("gr_schema")
		query:Create("table", "VARCHAR(64) NOT NULL")
		query:Create("columns", "TEXT NOT NULL")
		query:PrimaryKey("table")
	query:Execute()

	gr.db.CarrySchemaRows({"gr_characters"})

	-- table structure will be populated with more fields when vars
	-- are registered using gr.char.RegisterVar
	query = mysql:Create("gr_characters")
		query:Create("id", "INT(11) UNSIGNED NOT NULL AUTO_INCREMENT")
		query:PrimaryKey("id")
	query:Execute()

	query = mysql:Create("gr_inventories")
		query:Create("inventory_id", "INT(11) UNSIGNED NOT NULL AUTO_INCREMENT")
		query:Create("character_id", "INT(11) UNSIGNED NOT NULL")
		query:Create("inventory_type", "VARCHAR(150) DEFAULT NULL")
		query:PrimaryKey("inventory_id")
	query:Execute()

	query = mysql:Create("gr_items")
		query:Create("item_id", "INT(11) UNSIGNED NOT NULL AUTO_INCREMENT")
		query:Create("inventory_id", "INT(11) UNSIGNED NOT NULL")
		query:Create("unique_id", "VARCHAR(60) NOT NULL")
		query:Create("character_id", "INT(11) UNSIGNED DEFAULT NULL")
		query:Create("player_id", "VARCHAR(20) DEFAULT NULL")
		query:Create("data", "TEXT DEFAULT NULL")
		query:Create("x", "SMALLINT(4) NOT NULL")
		query:Create("y", "SMALLINT(4) NOT NULL")
		query:PrimaryKey("item_id")
	query:Execute()

	query = mysql:Create("gr_players")
		query:Create("steamid", "VARCHAR(20) NOT NULL")
		query:Create("steam_name", "VARCHAR(32) NOT NULL")
		query:Create("play_time", "INT(11) UNSIGNED DEFAULT NULL")
		query:Create("address", "VARCHAR(15) DEFAULT NULL")
		query:Create("last_join_time", "INT(11) UNSIGNED DEFAULT NULL")
		query:Create("data", "TEXT")
		query:PrimaryKey("steamid")
	query:Execute()

	-- populate schema table if rows don't exist
	query = mysql:InsertIgnore("gr_schema")
		query:Insert("table", "gr_characters")
		query:Insert("columns", util.TableToJSON({}))
	query:Execute()

	-- load schema from database
	query = mysql:Select("gr_schema")
		query:Callback(function(result)
			if (!istable(result)) then
				return
			end

			for _, v in pairs(result) do
				gr.db.schema[v.table] = util.JSONToTable(v.columns)
			end

			-- update schema if needed
			for i = 1, #gr.db.schemaQueue do
				local entry = gr.db.schemaQueue[i]
				gr.db.InsertSchema(entry[1], entry[2], entry[3])
			end

			-- characters, datafiles and whitelists saved under the schema's former folder are its (once the characters'
			-- column is there). The datafile plugin's table is carried here, not by the plugin, so its rows are the
			-- schema's for whatever takes them over once the plugin is gone.
			gr.db.CarryFolder("gr_characters", "schema")
			gr.db.CarryFolder("gr_datafile", "Schema")
			gr.db.CarryWhitelists()
		end)
	query:Execute()
end

function gr.db.WipeTables(callback)
	local query

	query = mysql:Drop("gr_schema")
	query:Execute()

	query = mysql:Drop("gr_characters")
	query:Execute()

	query = mysql:Drop("gr_inventories")
	query:Execute()

	query = mysql:Drop("gr_items")
	query:Execute()

	query = mysql:Drop("gr_players")
		query:Callback(callback)
	query:Execute()
end

hook.Add("InitPostEntity", "grDatabaseConnect", function()
	-- Connect to the database using SQLite, mysqoo, or tmysql4.
	gr.db.Connect()
end)

local resetCalled = 0

concommand.Add("gr_wipedb", function(client, cmd, arguments)
	-- can only be ran through the server's console
	if (!IsValid(client)) then
		if (resetCalled < RealTime()) then
			resetCalled = RealTime() + 3

			MsgC(Color(255, 0, 0),
				"[Helix] WIPING THE DATABASE WILL PERMENANTLY REMOVE ALL PLAYER, CHARACTER, ITEM, AND INVENTORY DATA.\n")
			MsgC(Color(255, 0, 0), "[Helix] THE SERVER WILL RESTART TO APPLY THESE CHANGES WHEN COMPLETED.\n")
			MsgC(Color(255, 0, 0), "[Helix] TO CONFIRM DATABASE RESET, RUN 'gr_wipedb' AGAIN WITHIN 3 SECONDS.\n")
		else
			resetCalled = 0
			MsgC(Color(255, 0, 0), "[Helix] DATABASE WIPE IN PROGRESS...\n")

			hook.Run("OnWipeTables")
			gr.db.WipeTables(function()
				MsgC(Color(255, 255, 0), "[Helix] DATABASE WIPE COMPLETED!\n")
				RunConsoleCommand("changelevel", game.GetMap())
			end)
		end
	end
end)
