local PLUGIN = PLUGIN
local records = ix.civilrecords

-- The records' console pages, registered once the datanet is loaded: MY RECORD, CITIZEN RECORDS (search, read, file,
-- status, wanted) and ACCESS LOG. Each says where its data came from; a record read from a module says how old it is.

function PLUGIN:RegisterPages()
	local datanet = ix.datanet
	local NORMAL, BRIGHT, DIM = datanet.STYLE_NORMAL, datanet.STYLE_BRIGHT, datanet.STYLE_DIM
	local ALERT, ALERT_INVERSE = datanet.STYLE_ALERT, datanet.STYLE_ALERT_INVERSE
	local KEY_BACK, KEY_CHAR = datanet.KEY_BACK, datanet.KEY_CHAR
	local KEY_UP, KEY_DOWN, KEY_PAGEUP, KEY_PAGEDOWN = datanet.KEY_UP, datanet.KEY_DOWN, datanet.KEY_PAGEUP,
		datanet.KEY_PAGEDOWN
	local TOP, BOTTOM, COLS = datanet.TOP, datanet.BOTTOM, datanet.COLS

	local function Letter(key, char)
		return key == KEY_CHAR and char and char:lower() or nil
	end

	-- ---------------------------------------------------------------- drawing a record

	local function EntryLine(row, bAuthors)
		local data = row.data
		local points = tonumber(data.points) or 0
		local text = string.format("%s %-12s %4s ", os.date("%d.%m", tonumber(data.time) or 0),
			records.kindNames[data.kind] or "NOTE", points != 0 and string.format("%+d", points) or "")

		-- who filed it, for those who may know, in a column of its own before what they wrote
		if (bAuthors) then
			text = text .. string.format("%-12s ", string.upper(datanet.Clean(data.author or "", 12)))
		end

		text = text .. (data.text or "")

		return {text = datanet.Clean(text, COLS - 6), style = points < 0 and ALERT or (data.kind == "system" and DIM or NORMAL),
			row = row}
	end

	-- the record's head on rows TOP..TOP+3, its entries below; returns nothing
	local function DrawRecord(session, state, screen, id, bAuthors)
		local data, where = records.Get(session.device, id)

		if (!data) then
			screen:Text(4, TOP + 2, where and "NO SUCH RECORD." or "NOTHING ANSWERS FOR THE RECORDS HERE.", ALERT)
			return
		end

		local entries = records.Entries(session.device, id)
		local source, style = datanet.SourceLine(session.device, "records")

		datanet.Title(screen, string.format("#%s  %s", datanet.Clean(data.number or "", 8),
			string.upper(datanet.Clean(data.name or "", 34))), source)
		screen:Text(4, TOP + 1, "STATUS " .. (data.status or "CITIZEN"), BRIGHT)
		screen:Right(TOP + 1, "STANDING " .. string.format("%+d", records.Standing(entries)), BRIGHT, 2)

		if ((data.wanted or "") != "") then
			screen:Bar(TOP + 2, ALERT_INVERSE)
			screen:Text(2, TOP + 2, " WANTED: " .. datanet.Clean(string.upper(data.wanted), COLS - 12), ALERT_INVERSE)
		else
			screen:Text(4, TOP + 2, "NOT WANTED", DIM)
		end

		local items = {}

		for _, row in ipairs(entries) do
			items[#items + 1] = EntryLine(row, bAuthors)
		end

		if (#items == 0) then
			screen:Text(4, TOP + 4, "NO ENTRIES.", DIM)
		end

		state.items = items
		datanet.DrawList(screen, state, items, TOP + 4, BOTTOM - TOP - 3)

		if (style == BRIGHT and where == "local") then
			screen:Text(4, BOTTOM, "READ FROM THIS NODE'S MODULE: IT MAY NOT BE CURRENT.", DIM)
		end
	end

	-- moving through a record's entries; Enter opens the one chosen, whole
	local function Scroll(session, state, key, char, bAuthors)
		local chosen = datanet.ListKey(state, state.items or {}, key, char, BOTTOM - TOP - 3)

		if (chosen) then
			datanet.Push(session, "recordentry", {row = chosen.row, bAuthors = bAuthors})
		end
	end

	datanet.RegisterPage("recordentry", {
		Draw = function(session, state, screen)
			local data = state.row.data
			local points = tonumber(data.points) or 0

			datanet.Title(screen, (records.kindNames[data.kind] or "NOTE") .. (points != 0 and string.format("  %+d", points) or ""),
				os.date("%d.%m.%Y %H:%M", tonumber(data.time) or 0))

			local y = TOP + 2

			if (state.bAuthors) then
				screen:Text(4, y, "FILED BY " .. string.upper(datanet.Clean(data.author or "", 30)) .. "   CARD "
					.. datanet.Clean(data.card or "", 10) .. "   AT " .. datanet.Clean(data.node or "", 8), DIM)
				y = y + 2
			end

			for i, line in ipairs(datanet.Wrap(datanet.Clean(data.text or ""), COLS - 8)) do
				screen:Text(4, y + i - 1, line, points < 0 and ALERT or NORMAL)
			end

			datanet.Hints(screen, "[BKSP] BACK")
		end,
		Key = function(session, state, key)
			if (key == KEY_BACK) then
				datanet.Pop(session)
			end
		end,
	})

	-- ---------------------------------------------------------------- MY RECORD

	datanet.RegisterPage("myrecord", {
		Draw = function(session, state, screen)
			local id = session.cert and session.cert.sub and session.cert.sub.char

			if (!id) then
				datanet.Pop(session)
				return
			end

			DrawRecord(session, state, screen, id, false)
			datanet.Hints(screen, "[ENTER] READ  [BKSP] BACK")
		end,
		Key = function(session, state, key, char)
			if (key == KEY_BACK) then
				datanet.Pop(session)
			else
				Scroll(session, state, key, char, false)
			end
		end,
	})

	datanet.RegisterApp({
		id = "myrecord",
		name = "MY RECORD",
		order = 10,
		scope = "records.own",
		CanOpen = function(session)
			return session.cert != nil
		end,
		Open = function(session)
			datanet.Push(session, "myrecord")
		end,
	})

	-- ---------------------------------------------------------------- CITIZEN RECORDS

	local function Results(session, state)
		local items = {}

		for _, found in ipairs(records.Find(session.device, state.input or "")) do
			items[#items + 1] = {
				text = datanet.Columns({"#" .. tostring(found.data.number or ""), 8}, {string.upper(found.data.name or ""), 30},
					{found.data.status or "", 14}, {(found.data.wanted or "") != "" and "WANTED" or "", 6}),
				id = found.id,
				style = (found.data.wanted or "") != "" and ALERT or NORMAL,
			}
		end

		return items
	end

	datanet.RegisterPage("records", {
		Draw = function(session, state, screen)
			local source, style = datanet.SourceLine(session.device, "records")

			datanet.Title(screen, "CITIZEN RECORDS", source)
			screen:Text(4, TOP + 1, "NAME OR NUMBER:", DIM)
			datanet.DrawInput(screen, state, 20, TOP + 1, 30, 30)

			if (style == ALERT) then
				screen:Text(4, TOP + 3, "NOTHING ANSWERS FOR THE RECORDS HERE.", ALERT)
			end

			local items = Results(session, state)

			datanet.DrawList(screen, state, items, TOP + 3, BOTTOM - TOP - 2)
			datanet.InputHints(screen, state, "[TYPE] SEARCH", "[ENTER] OPEN")
		end,
		Key = function(session, state, key, char)
			if (key == KEY_UP or key == KEY_DOWN or key == KEY_PAGEUP or key == KEY_PAGEDOWN) then
				datanet.ListKey(state, Results(session, state), key, char, BOTTOM - TOP - 2)
				return
			end

			local result = datanet.InputKey(state, key, char, 30)

			if (result == "back") then
				datanet.Pop(session)
			elseif (result == "submit") then
				local chosen = Results(session, state)[state.sel or 1]

				if (chosen) then
					datanet.Push(session, "record", {id = chosen.id})
				end
			else
				state.sel, state.top = 1, 1
			end
		end,
	})

	local function CanWrite(session)
		return datanet.SessionHas(session, "records.write")
	end

	datanet.RegisterPage("record", {
		Draw = function(session, state, screen)
			DrawRecord(session, state, screen, state.id, true)
			datanet.Hints(screen, CanWrite(session) and "[ENTER] READ [F] FILE [S] STATUS [W] WANTED" or "[ENTER] READ  [BKSP] BACK")
		end,
		Key = function(session, state, key, char)
			local letter = Letter(key, char)

			if (key == KEY_BACK) then
				datanet.Pop(session)
			elseif (letter and CanWrite(session) and records.Get(session.device, state.id)) then
				if (letter == "f") then
					datanet.Push(session, "fileentry", {id = state.id, step = "kind"})
				elseif (letter == "s") then
					datanet.Push(session, "setstatus", {id = state.id})
				elseif (letter == "w") then
					local data = records.Get(session.device, state.id)

					datanet.Push(session, "setwanted", {id = state.id, input = data.wanted or ""})
				end
			elseif (letter) then
				datanet.Say(session, "THIS CARD MAY NOT WRITE RECORDS.", ALERT)
			else
				Scroll(session, state, key, char, true)
			end
		end,
	})

	local function Written(session, where, what)
		if (where == "hub") then
			datanet.Say(session, what .. ".")
		elseif (where == "local") then
			datanet.Say(session, what .. " HERE. IT GOES OUT WHEN THIS NODE NEXT MEETS A HUB.")
		else
			datanet.Say(session, "NOTHING ANSWERED. NOTHING WRITTEN.", ALERT)
		end
	end

	local function KindItems()
		local items = {}

		for i, kind in ipairs(records.kinds) do
			items[i] = {text = i .. "  " .. kind.name, kind = kind}
		end

		return items
	end

	datanet.RegisterPage("fileentry", {
		Draw = function(session, state, screen)
			local data = records.Get(session.device, state.id) or {}

			datanet.Title(screen, "FILE AN ENTRY ON #" .. tostring(data.number or "") .. " " .. string.upper(data.name or ""))

			if (state.step == "kind") then
				datanet.DrawList(screen, state, KindItems(), TOP + 2, 4)
				datanet.Hints(screen, "[1-4/ENTER] CHOOSE  [BKSP] BACK")
			elseif (state.step == "points") then
				screen:Text(4, TOP + 2, state.kind.name .. ": HOW MANY POINTS (0-" .. records.maxPoints .. ")?", NORMAL)
				datanet.DrawInput(screen, state, 4, TOP + 3, 4, 2)
				datanet.InputHints(screen, state, "[0-9] POINTS", "[ENTER] NEXT")
			elseif (state.step == "text") then
				screen:Text(4, TOP + 2, state.kind.name .. (state.points != 0 and string.format(" %+d", state.points) or ""), BRIGHT)
				datanet.DrawInput(screen, state, 4, TOP + 4, COLS - 8, records.maxText)
				datanet.InputHints(screen, state, "[TYPE] WRITE", "[ENTER] NEXT")
			else
				screen:Text(4, TOP + 2, state.kind.name .. (state.points != 0 and string.format(" %+d", state.points) or ""), BRIGHT)

				for i, line in ipairs(datanet.Wrap(state.text, COLS - 8)) do
					screen:Text(4, TOP + 3 + i, line, NORMAL)
				end

				screen:Text(4, BOTTOM - 1, "FILE IT, SIGNED AS " .. string.upper(datanet.Clean(datanet.By(session).name, 30)) .. "?",
					BRIGHT)
				datanet.Hints(screen, "[ENTER] FILE  [BKSP] BACK")
			end
		end,
		Key = function(session, state, key, char)
			if (state.step == "kind") then
				if (key == KEY_BACK) then
					datanet.Pop(session)
					return
				end

				local chosen = datanet.ListKey(state, KindItems(), key, char, 4, true)

				if (chosen) then
					state.kind = chosen.kind
					state.step = chosen.kind.sign and "points" or "text"
					state.points, state.input = 0, ""
				end
			elseif (state.step == "points") then
				local result = datanet.InputKey(state, key, char, 2, "%d")

				if (result == "back") then
					state.step, state.input = "kind", nil
				elseif (result == "submit") then
					state.points = math.min(tonumber(state.input) or 0, records.maxPoints) * state.kind.sign
					state.step, state.input = "text", ""
				end
			elseif (state.step == "text") then
				local result = datanet.InputKey(state, key, char, records.maxText)

				if (result == "back") then
					state.step = state.kind.sign and "points" or "kind"
					state.input = state.kind.sign and tostring(math.abs(state.points or 0)) or nil
				elseif (result == "submit" and (state.input or ""):find("%S")) then
					state.text, state.step = state.input, "confirm"
				end
			else
				if (key == KEY_BACK) then
					state.step, state.input = "text", state.text
				elseif (key == datanet.KEY_ENTER) then
					local where = records.File(session.device, state.id, state.kind.id, state.points, state.text,
						datanet.By(session))

					datanet.Audit(session.device, datanet.By(session), "entry filed", records.kindNames[state.kind.id]
						.. " ON RECORD " .. tostring(state.id))
					datanet.Pop(session)
					Written(session, where, "FILED")
				end
			end
		end,
	})

	local function StatusItems()
		local items = {}

		for i, status in ipairs(records.statuses) do
			items[i] = {text = i .. "  " .. status, status = status}
		end

		return items
	end

	datanet.RegisterPage("setstatus", {
		Draw = function(session, state, screen)
			datanet.Title(screen, "CIVIL STATUS")
			datanet.DrawList(screen, state, StatusItems(), TOP + 2, 4)
			datanet.Hints(screen, "[1-4/ENTER] SET  [BKSP] BACK")
		end,
		Key = function(session, state, key, char)
			local chosen = datanet.BrowseKey(session, state, key, char, StatusItems(), 4, true)

			if (!chosen) then
				return
			end

			local data = table.Copy(records.Get(session.device, state.id) or {})

			data.status = chosen.status

			local where = records.Put(session.device, state.id, data)

			if (where) then
				records.File(session.device, state.id, "system", 0, "STATUS SET TO " .. chosen.status, datanet.By(session))
				datanet.Audit(session.device, datanet.By(session), "status set", "RECORD " .. tostring(state.id)
					.. " SET " .. chosen.status)
			end

			datanet.Pop(session)
			Written(session, where, "STATUS SET")
		end,
	})

	datanet.RegisterPage("setwanted", {
		Draw = function(session, state, screen)
			datanet.Title(screen, "WANTED")
			screen:Text(4, TOP + 2, "WHY (EMPTY: NOT WANTED):", NORMAL)
			datanet.DrawInput(screen, state, 4, TOP + 3, COLS - 8, 80)
			datanet.InputHints(screen, state, "[TYPE] REASON", "[ENTER] SET")
		end,
		Key = function(session, state, key, char)
			local result = datanet.InputKey(state, key, char, 80)

			if (result == "back") then
				datanet.Pop(session)
			elseif (result == "submit") then
				local data = table.Copy(records.Get(session.device, state.id) or {})
				local reason = string.Trim and string.Trim(state.input or "") or (state.input or "")

				data.wanted = reason

				local where = records.Put(session.device, state.id, data)

				if (where) then
					records.File(session.device, state.id, "system", 0, reason != "" and ("MARKED WANTED: " .. reason)
						or "NO LONGER WANTED", datanet.By(session))
					datanet.Audit(session.device, datanet.By(session), "wanted", "RECORD " .. tostring(state.id) .. " "
						.. (reason != "" and "MARKED WANTED" or "CLEARED"), reason != "")
				end

				datanet.Pop(session)
				Written(session, where, reason != "" and "MARKED WANTED" or "NO LONGER WANTED")
			end
		end,
	})

	datanet.RegisterApp({
		id = "records",
		name = "CITIZEN RECORDS",
		order = 15,
		scope = "records.read",
		Open = function(session)
			datanet.Push(session, "records")
		end,
	})

	-- ---------------------------------------------------------------- ACCESS LOG

	local function LogItems(session, state)
		local replica = datanet.View(session.device, "audit")
		local filter = string.upper(state.input or "")
		local items = {}

		for _, row in ipairs(replica and datanet.ReplicaRows(replica, "audit") or {}) do
			local data = row.data
			local haystack = string.upper(table.concat({data.node or "", data.who or "", data.card or "", data.detail or "",
				data.action or ""}, " "))

			if (filter == "" or haystack:find(filter, 1, true)) then
				items[#items + 1] = {
					text = datanet.Columns({os.date("%d.%m %H:%M", tonumber(data.time) or 0), 11}, {data.node or "", 6},
						{string.upper(data.who or ""), 14}, {data.action or "", 14}, {data.detail or "", 12}),
					style = data.flagged and ALERT or NORMAL,
					data = data,
				}
			end
		end

		return items
	end

	datanet.RegisterPage("accesslog", {
		Draw = function(session, state, screen)
			local source = datanet.SourceLine(session.device, "audit")

			datanet.Title(screen, "ACCESS LOG", source)
			screen:Text(4, TOP + 1, "NODE, CARD OR NAME:", DIM)
			datanet.DrawInput(screen, state, 24, TOP + 1, 24, 24)
			screen:Text(4, TOP + 2, datanet.Columns({"WHEN", 11}, {"NODE", 6}, {"BY", 14}, {"ACTION", 14}, {"", 12}), DIM)
			datanet.DrawList(screen, state, LogItems(session, state), TOP + 3, BOTTOM - TOP - 2)
			datanet.InputHints(screen, state, "[TYPE] FILTER", "[ENTER] READ")
		end,
		Key = function(session, state, key, char)
			if (key == KEY_UP or key == KEY_DOWN or key == KEY_PAGEUP or key == KEY_PAGEDOWN) then
				datanet.ListKey(state, LogItems(session, state), key, char, BOTTOM - TOP - 2)
				return
			end

			local result = datanet.InputKey(state, key, char, 24)

			if (result == "back") then
				datanet.Pop(session)
			elseif (result == "submit") then
				local chosen = LogItems(session, state)[state.sel or 1]

				if (chosen) then
					datanet.Push(session, "logentry", {data = chosen.data})
				end
			else
				state.sel, state.top = 1, 1
			end
		end,
	})

	datanet.RegisterPage("logentry", {
		Draw = function(session, state, screen)
			local data = state.data
			local lines = {
				{"WHEN", os.date("%d.%m.%Y %H:%M:%S", tonumber(data.time) or 0)},
				{"WHERE", (data.node or "") .. "  " .. (data.place or "")},
				{"BY", string.upper(data.who or "")},
				{"CARD", data.card or ""},
				{"ACTION", data.action or ""},
			}

			datanet.Title(screen, "LOG LINE")

			for i, line in ipairs(lines) do
				screen:Text(4, TOP + 1 + i, line[1], DIM)
				screen:Text(14, TOP + 1 + i, datanet.Clean(line[2], COLS - 16), data.flagged and i == 5 and ALERT or NORMAL)
			end

			for i, line in ipairs(datanet.Wrap(datanet.Clean(data.detail or ""), COLS - 16)) do
				screen:Text(14, TOP + 7 + i, line, BRIGHT)
			end

			datanet.Hints(screen, "[BKSP] BACK")
		end,
		Key = function(session, state, key)
			if (key == KEY_BACK) then
				datanet.Pop(session)
			end
		end,
	})

	datanet.RegisterApp({
		id = "accesslog",
		name = "ACCESS LOG",
		order = 40,
		scope = "audit.read",
		Open = function(session)
			datanet.Push(session, "accesslog")
		end,
	})

end
