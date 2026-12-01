-- Generic checks: the framework, schema and every plugin loaded, and all Lua parses.

GWH.Check("framework loaded", function(fail)
	if (!gr) then return fail("global `gr` is missing: the engine did not load") end
	if (!Schema) then return fail("global `Schema` is missing: the schema did not load") end

	if (engine.ActiveGamemode() != (GWH.cfg.gamemode or "glutworks")) then
		fail("active gamemode is " .. engine.ActiveGamemode())
	end

	return {
		schema = Schema.name,
		factions = table.Count(gr.faction.indices),
		classes = table.Count(gr.class.list),
		items = table.Count(gr.item.list),
		itemBases = table.Count(gr.item.base),
		commands = table.Count(gr.command.list),
		plugins = table.Count(gr.plugin.list)
	}
end)

GWH.Check("plugins on disk are loaded", function(fail)
	local loaded = gr.plugin.list
	local missing = {}

	for _, root in ipairs(GWH.cfg.roots or {"gears", engine.ActiveGamemode()}) do
		local files, folders = file.Find("gamemodes/" .. root .. "/plugins/*", "GAME")

		for _, v in ipairs(folders or {}) do
			if (!loaded[v] and !gr.plugin.unloaded[v]) then missing[#missing + 1] = root .. "/plugins/" .. v end
		end

		for _, v in ipairs(files or {}) do
			local id = string.StripExtension(v)

			if (string.GetExtensionFromFilename(v) == "lua" and !loaded[id] and !gr.plugin.unloaded[id]) then
				missing[#missing + 1] = root .. "/plugins/" .. v
			end
		end
	end

	for _, v in ipairs(missing) do fail("not loaded: " .. v) end
end)

-- The server never compiles cl_*.lua, so a syntax error there would only show up on a
-- client. Compiling every file here catches those without needing one.
GWH.Check("all gamemode lua compiles", function(fail)
	local count = 0

	local function Walk(dir)
		local files, folders = file.Find(dir .. "/*", "GAME")

		for _, v in ipairs(files or {}) do
			if (string.GetExtensionFromFilename(v) == "lua") then
				local path = dir .. "/" .. v
				local result = CompileString(file.Read(path, "GAME") or "", path, false)
				count = count + 1

				if (isstring(result)) then fail(result) end
			end
		end

		for _, v in ipairs(folders or {}) do Walk(dir .. "/" .. v) end
	end

	for _, root in ipairs(GWH.cfg.roots or {"gears", "glutworks"}) do
		Walk("gamemodes/" .. root)
	end

	return {files = count}
end)

-- The schema took the server's name (2026-11-30): the server browser's Gamemode column says GlutWorks, with nothing of
-- the engine's in front.
GWH.Check("framework: the server browser shows the server's name", function(fail)
	local description = GAMEMODE:GetGameDescription()

	if (description != "GlutWorks") then fail("the game description is " .. tostring(description)) end
	if (Schema.name != "GlutWorks") then fail("the schema's name is " .. tostring(Schema.name)) end
end)
