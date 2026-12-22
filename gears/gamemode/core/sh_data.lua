
--- Helper library for reading/writing files to the data folder.
-- @module gr.data

gr.data = gr.data or {}
gr.data.stored = gr.data.stored or {}

--- Copies the files saved under one folder of `data/` to another, once. A file the destination already has is kept,
-- the source is left as it was, and `carried-over.txt` in the destination records that it was done, so calling it
-- again does nothing.
-- @realm shared
-- @internal
-- @string from Folder in `data/` to copy from
-- @string to Folder in `data/` to copy to
-- @tab[opt] skip The source's top-level folders not to copy, as keys: `{logs = true}`
-- @treturn number How many files were copied, or nil when there is no `from` or it was carried over before
-- @treturn table The files that could not be written, relative to `from`
function gr.data.CarryOver(from, to, skip)
	local record = to .. "/carried-over.txt"

	if (!file.IsDir(from, "DATA") or file.Exists(record, "DATA")) then
		return
	end

	skip = skip or {}

	local copied, failed = 0, {}

	local function Copy(path)
		local files, folders = file.Find(from .. "/" .. path .. "*", "DATA")

		file.CreateDir(to .. "/" .. path)

		for _, name in ipairs(files or {}) do
			local target = to .. "/" .. path .. name

			if (!file.Exists(target, "DATA")) then
				file.Write(target, file.Read(from .. "/" .. path .. name, "DATA") or "")

				if (file.Exists(target, "DATA")) then
					copied = copied + 1
				else
					failed[#failed + 1] = path .. name
				end
			end
		end

		for _, name in ipairs(folders or {}) do
			if (path != "" or !skip[name]) then
				Copy(path .. name .. "/")
			end
		end
	end

	Copy("")

	file.Write(record, os.date("!%Y-%m-%d %H:%M UTC") .. ": copied " .. copied .. " files from data/" .. from ..
		(#failed > 0 and ("; could not write " .. table.concat(failed, ", ")) or "") .. "\n")

	return copied, failed
end

--- Moves the files saved under one folder of `data/` to another, at every start: a file the destination lacks, or
-- has an older copy of, is moved there, and one it has the same or a newer copy of is removed. So each save is in one
-- place: a file deleted after it moved stays deleted (a copy would bring it back at the next start), and a file older
-- code saved under the old folder since (a rollback) moves at the next start. Folders it empties are removed.
-- @realm shared
-- @internal
-- @string from Folder in `data/` to move from
-- @string to Folder in `data/` to move to
-- @treturn number How many files were moved
-- @treturn table The files that could not be moved, relative to `from`
function gr.data.CarryFolder(from, to)
	local moved, failed = 0, {}

	if (!file.IsDir(from, "DATA")) then
		return moved, failed
	end

	local function Move(path)
		local files, folders = file.Find(from .. "/" .. path .. "*", "DATA")

		for _, name in ipairs(folders or {}) do
			Move(path .. name .. "/")
		end

		if (files and #files > 0) then
			file.CreateDir(to .. "/" .. path)
		end

		for _, name in ipairs(files or {}) do
			local source, target = from .. "/" .. path .. name, to .. "/" .. path .. name

			if (file.Exists(target, "DATA") and file.Time(target, "DATA") >= file.Time(source, "DATA")) then
				file.Delete(source)
			else
				if (file.Exists(target, "DATA")) then
					file.Delete(target)
				end

				file.Rename(source, target)

				if (file.Exists(target, "DATA") and !file.Exists(source, "DATA")) then
					moved = moved + 1
				else
					failed[#failed + 1] = path .. name
				end
			end
		end

		-- the folder, if that emptied it
		file.Delete(path == "" and from or (from .. "/" .. path:sub(1, -2)))
	end

	Move("")

	return moved, failed
end

-- The engine was called Helix until 2026-11 and saved under data/helix. What it reads back (config, plugin data, a
-- player's options) is carried over to data/gears; its logs, which it never reads, and its icon cache, drawn again
-- when missing, stay where they are.
do
	local copied, failed = gr.data.CarryOver("helix", "gears", {logs = true, icons = true})

	if (copied) then
		MsgC(Color(0, 255, 100), "[Gears] carried " .. copied .. " saved files over from data/helix to data/gears\n")

		if (#failed > 0) then
			ErrorNoHalt("[Gears] could not carry over " .. table.concat(failed, ", ") .. " from data/helix\n")
		end
	end
end

-- Create a folder to store data in.
file.CreateDir("gears")

--- Populates a file in the `data/gears` folder with some serialized data.
-- @realm shared
-- @string key Name of the file to save
-- @param value Some sort of data to save
-- @bool[opt=false] bGlobal Whether or not to write directly to the `data/gears` folder, or the `data/gears/schema` folder,
-- where `schema` is the name of the current schema.
-- @bool[opt=false] bIgnoreMap Whether or not to ignore the map and save in the schema folder, rather than
-- `data/gears/schema/map`, where `map` is the name of the current map.
function gr.data.Set(key, value, bGlobal, bIgnoreMap)
	-- Get the base path to write to.
	local path = "gears/" .. (bGlobal and "" or Schema.folder .. "/") .. (bIgnoreMap and "" or game.GetMap() .. "/")

	-- Create the schema folder if the data is not global.
	if (!bGlobal) then
		file.CreateDir("gears/" .. Schema.folder .. "/")
	end

	-- If we're not ignoring the map, create a folder for the map.
	file.CreateDir(path)
	-- Write the data using JSON encoding.
	file.Write(path .. key .. ".txt", util.TableToJSON({value}))

	-- Cache the data value here.
	gr.data.stored[key] = value

	return path
end

--- Retrieves the contents of a saved file in the `data/gears` folder.
-- @realm shared
-- @string key Name of the file to load
-- @param default Value to return if the file could not be loaded successfully
-- @bool[opt=false] bGlobal Whether or not the data is in the `data/gears` folder, or the `data/gears/schema` folder,
-- where `schema` is the name of the current schema.
-- @bool[opt=false] bIgnoreMap Whether or not to ignore the map and load from the schema folder, rather than
-- `data/gears/schema/map`, where `map` is the name of the current map.
-- @bool[opt=false] bRefresh Whether or not to skip the cache and forcefully load from disk.
-- @return Value associated with the key, or the default that was given if it doesn't exists
function gr.data.Get(key, default, bGlobal, bIgnoreMap, bRefresh)
	-- If it exists in the cache, return the cached value so it is faster.
	if (!bRefresh) then
		local stored = gr.data.stored[key]

		if (stored != nil) then
			return stored
		end
	end

	-- Get the path to read from.
	local path = "gears/" .. (bGlobal and "" or Schema.folder .. "/") .. (bIgnoreMap and "" or game.GetMap() .. "/")
	-- Read the data from a local file.
	local contents = file.Read(path .. key .. ".txt", "DATA")

	if (contents and contents != "") then
		local status, decoded = pcall(util.JSONToTable, contents)

		if (status and decoded) then
			local value = decoded[1]

			if (value != nil) then
				return value
			end
		end

		-- Backwards compatibility.
		-- This may be removed in the future.
		status, decoded = pcall(pon.decode, contents)

		if (status and decoded) then
			local value = decoded[1]

			if (value != nil) then
				return value
			end
		end
	end

	return default
end

--- Deletes the contents of a saved file in the `data/gears` folder.
-- @realm shared
-- @string key Name of the file to delete
-- @bool[opt=false] bGlobal Whether or not the data is in the `data/gears` folder, or the `data/gears/schema` folder,
-- where `schema` is the name of the current schema.
-- @bool[opt=false] bIgnoreMap Whether or not to ignore the map and delete from the schema folder, rather than
-- `data/gears/schema/map`, where `map` is the name of the current map.
-- @treturn bool Whether or not the deletion has succeeded
function gr.data.Delete(key, bGlobal, bIgnoreMap)
	-- Get the path to read from.
	local path = "gears/" .. (bGlobal and "" or Schema.folder .. "/") .. (bIgnoreMap and "" or game.GetMap() .. "/")
	-- Read the data from a local file.
	local contents = file.Read(path .. key .. ".txt", "DATA")

	if (contents and contents != "") then
		file.Delete(path .. key .. ".txt")
		gr.data.stored[key] = nil
		return true
	end

	return false
end

if (SERVER) then
	timer.Create("grSaveData", 600, 0, function()
		hook.Run("SaveData")
	end)

	local queued, order = {}, {}

	--- Saves something at the end of this tick, once, however many times it is asked for before then. Both sides of a
	-- trade (a character's money and the container or character it came from) are saved in the same tick as the
	-- items that moved, which are written at once, so a crash can't keep one side and lose the other; and a value
	-- changed every frame is still saved only once a tick.
	-- @realm server
	-- @string key What is being saved, e.g. `"character 12"`: a later request under the same key replaces the earlier
	-- @func callback Function that saves it
	function gr.data.SaveSoon(key, callback)
		if (!queued[key]) then
			order[#order + 1] = key

			if (#order == 1) then
				timer.Simple(0, function() gr.data.SaveQueued() end)
			end
		end

		queued[key] = callback
	end

	--- Runs the saves queued with `gr.data.SaveSoon` now, in the order they were first asked for. Called at the end of
	-- each tick that queued any; an error in one is reported and the rest still run.
	-- @realm server
	-- @internal
	function gr.data.SaveQueued()
		local keys, callbacks = order, queued
		order, queued = {}, {}

		for _, key in ipairs(keys) do
			local bSaved, fault = xpcall(callbacks[key], debug.traceback)

			if (!bSaved) then
				ErrorNoHalt("[Helix] saving " .. tostring(key) .. " failed: " .. tostring(fault) .. "\n")
			end
		end
	end

	-- The classes no scripted entity or weapon has any more, each with the class that took its place: the old prefix
	-- and `<name>` for every `gr_<name>` registered while that is not.
	local function MovedClasses()
		local moved, classes = {}, {}

		for class in pairs(scripted_ents.GetList()) do
			classes[#classes + 1] = class
		end

		for _, weapon in ipairs(weapons.GetList()) do
			classes[#classes + 1] = weapon.ClassName
		end

		for _, class in ipairs(classes) do
			if (isstring(class) and class:sub(1, 3) == "gr_") then
				local old = class:gsub("^gr_", "ix_")

				if (!scripted_ents.GetStored(old) and !weapons.GetStored(old)) then
					moved[old] = class
				end
			end
		end

		return moved
	end

	--- Carries saved files over to the classes that replaced the ones they name. Every name is `gr` (AGENTS.md), where
	-- Helix's were `ix_`, so a save made before the rename (a persisted prop, a container, an ore node) still names its
	-- class with the old prefix. In every `.txt` file under `root` but its `logs`, a JSON string that is exactly the old
	-- prefix and a name becomes `gr_<name>` when no scripted entity or weapon has the old class and one is
	-- `gr_<name>`; a string that only contains such a name is left as it is. It runs at every start, so a save that
	-- older code wrote after it last ran (a rollback) is carried too.
	-- @realm server
	-- @internal
	-- @string[opt="gears/"] root Folder in `data/` to carry over, ending in `/`
	-- @treturn number How many files were rewritten
	-- @treturn number How many strings were changed
	-- @treturn number How many files were read
	function gr.data.CarryClasses(root)
		root = root or "gears/"

		local moved = MovedClasses()

		if (!next(moved)) then
			return 0, 0, 0
		end

		local rewritten, changed, read = 0, 0, 0

		local function Carry(path)
			local files, folders = file.Find(path .. "*", "DATA")

			for _, name in ipairs(files or {}) do
				if (name:sub(-4) == ".txt") then
					local contents = file.Read(path .. name, "DATA")
					read = read + 1

					if (contents and contents:find("\"ix_", 1, true)) then
						local count = 0

						-- a quote with a backslash before it is inside a string: the name is only part of that string
						local result = contents:gsub("()\"(ix_[%w_]+)\"", function(at, class)
							if (moved[class] and contents:sub(at - 1, at - 1) != "\\") then
								count = count + 1
								return "\"" .. moved[class] .. "\""
							end
						end)

						if (count > 0) then
							file.Write(path .. name, result)
							rewritten, changed = rewritten + 1, changed + count

							-- the cache holds what Get read before: drop it under every key this file could have
							local key = (path .. name):sub(#root + 1, -5)

							while (key) do
								gr.data.stored[key] = nil
								key = key:match("^[^/]+/(.+)$")
							end
						end
					end
				end
			end

			for _, name in ipairs(folders or {}) do
				if (path != root or name != "logs") then
					Carry(path .. name .. "/")
				end
			end
		end

		Carry(root)

		return rewritten, changed, read
	end

	--- Carries the engine's persisted entities (`data/persist/<map>_<page>.txt`) over to the page they're saved under now:
	-- named `gr_`, and with the schema's folder as it is now. For each map the new page has no file for, the newest of
	-- its old pages' files is copied to it (the old are kept), and the classes in every persisted file are carried as
	-- `gr.data.CarryClasses` does. Nothing here marks an entity persistent the engine's way, so the files are all but
	-- always empty; an admin could have. Every map's are carried, at every start, before the engine loads any: it loads
	-- the page by itself after a map change, and at shutdown saves the map's page even when it's empty, which would hide
	-- an old one not carried yet for good.
	-- @realm server
	-- @internal
	-- @string page The page this server persists to
	-- @string[opt] former The folder the page was named for before (`Schema.formerFolder`)
	-- @treturn number How many maps' files were copied from an old page
	function gr.data.CarryPersist(page, former)
		-- each page it was: its name before every name was gr, and the schema's under its former folder, in both
		local olds = {(page:gsub("^gr_", "ix_"))}

		if (former) then
			olds[#olds + 1] = "gr_" .. former
			olds[#olds + 1] = (olds[#olds]:gsub("^gr_", "ix_"))
		end

		local newest, copied = {}, 0

		for _, old in ipairs(olds) do
			local ending = "_" .. old .. ".txt"

			for _, name in ipairs(old != page and file.Find("persist/*" .. ending, "DATA") or {}) do
				local map, path = name:sub(1, -#ending - 1), "persist/" .. name
				local time = file.Time(path, "DATA")

				if (!newest[map] or time > newest[map].time) then
					newest[map] = {path = path, time = time}
				end
			end
		end

		for map, from in pairs(newest) do
			local to = "persist/" .. map .. "_" .. page .. ".txt"

			if (!file.Exists(to, "DATA")) then
				file.Write(to, file.Read(from.path, "DATA") or "")
				copied = copied + (file.Exists(to, "DATA") and 1 or 0)
			end
		end

		gr.data.CarryClasses("persist/")

		return copied
	end
end
