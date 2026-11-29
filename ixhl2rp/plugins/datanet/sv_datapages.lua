local datanet = ix.datanet

-- The console's data pages: DATA (every dataset the device can read, browsed as a table), NOTICES (the board anyone
-- can post on) and DATA STICK (what a fitted stick holds, and moving data on and off it). Every page says where its
-- data came from (HUB or LOCAL) and how old a local copy is, because that is the whole point of it.
local NORMAL, BRIGHT, DIM = datanet.STYLE_NORMAL, datanet.STYLE_BRIGHT, datanet.STYLE_DIM
local ALERT = datanet.STYLE_ALERT
local KEY_BACK, KEY_CHAR = datanet.KEY_BACK, datanet.KEY_CHAR
local TOP, BOTTOM = datanet.TOP, datanet.BOTTOM

--- Whether a session may read a dataset (layer 3 asks the card's scopes; until then, anyone may).
function datanet.CanReadData(session, dataset)
	local spec = datanet.datasets[dataset]

	return spec != nil and (!datanet.SessionHas or !spec.read or datanet.SessionHas(session, spec.read))
end

function datanet.CanWriteData(session, dataset)
	local spec = datanet.datasets[dataset]

	return spec != nil and (!datanet.SessionHas or !spec.write or datanet.SessionHas(session, spec.write))
end

--- Who a session writes as, for a row's author: the card's holder (layer 3), else whoever stands at it.
function datanet.SessionAuthor(session)
	if (session.whoName) then
		return session.whoName
	end

	local character = IsValid(session.operator) and session.operator:GetCharacter()

	return character and character:GetName() or "UNKNOWN"
end

--- "HUB" or "LOCAL, SYNCED 4 MIN AGO" or "NO SOURCE": where a device's view of a dataset came from.
function datanet.SourceLine(device, dataset)
	local replica, where = datanet.View(device, dataset)

	if (!replica) then
		return "NO SOURCE", ALERT
	elseif (where == "hub") then
		return "HUB " .. datanet.NodeID(select(3, datanet.View(device, dataset))), DIM
	end

	return "LOCAL, SYNCED " .. datanet.FormatAge(datanet.SyncAge(replica, dataset)), BRIGHT
end

-- ------------------------------------------------------------------ DATA: the datasets

local function DatasetItems(session)
	local items = {}

	for name, spec in SortedPairsByMemberValue(datanet.datasets, "title") do
		if (spec.browse != false and datanet.CanReadData(session, name)) then
			local replica = datanet.View(session.device, name)

			items[#items + 1] = {
				text = datanet.Columns({spec.title, 16}, {replica and tostring(datanet.ReplicaCount(replica, name)) or "-", 6},
					{(datanet.SourceLine(session.device, name)), 34}),
				dataset = name,
			}
		end
	end

	return items
end

datanet.RegisterPage("datasets", {
	Draw = function(session, state, screen)
		local items = DatasetItems(session)

		datanet.Title(screen, "DATA")
		screen:Text(4, TOP + 1, datanet.Columns({"SET", 16}, {"ROWS", 6}, {"FROM", 34}), DIM)
		datanet.DrawList(screen, state, items, TOP + 2, BOTTOM - TOP - 1)
		datanet.Hints(screen, "[ENTER] OPEN  [BKSP] BACK")
	end,
	Key = function(session, state, key, char)
		local chosen = datanet.BrowseKey(session, state, key, char, DatasetItems(session), BOTTOM - TOP - 1)

		if (chosen) then
			datanet.Push(session, "dataset", {dataset = chosen.dataset})
		end
	end,
})

-- How wide each column of a dataset is drawn: shared out over the screen, the first a little wider.
local function Widths(spec)
	local count = math.max(#spec.columns, 1)
	local width = math.floor((datanet.COLS - 6 - count) / count)

	return width
end

local function RowItems(session, dataset)
	local spec = datanet.datasets[dataset]
	local replica = datanet.View(session.device, dataset)
	local items = {}

	if (!spec or !replica) then
		return items
	end

	local width = Widths(spec)

	for _, row in ipairs(datanet.ReplicaRows(replica, dataset)) do
		local columns = {}

		for i, column in ipairs(spec.columns) do
			columns[i] = {tostring(row.data[column] == nil and "" or row.data[column]), width}
		end

		items[#items + 1] = {text = datanet.Columns(unpack(columns)), key = row.key, data = row.data}
	end

	return items
end

datanet.RegisterPage("dataset", {
	Draw = function(session, state, screen)
		local spec = datanet.datasets[state.dataset]

		if (!spec or !datanet.CanReadData(session, state.dataset)) then
			datanet.Pop(session)
			return
		end

		local items = RowItems(session, state.dataset)
		local source, style = datanet.SourceLine(session.device, state.dataset)
		local width = Widths(spec)
		local heads = {}

		for i, column in ipairs(spec.columns) do
			heads[i] = {string.upper(column), width}
		end

		datanet.Title(screen, spec.title, #items .. " ROWS")
		screen:Right(TOP + 1, source, style, 2)
		screen:Text(4, TOP + 2, datanet.Columns(unpack(heads)), DIM)

		if (!datanet.View(session.device, state.dataset)) then
			screen:Text(4, TOP + 4, "NOTHING ANSWERS FOR THIS DATA HERE.", ALERT)
		end

		datanet.DrawList(screen, state, items, TOP + 3, BOTTOM - TOP - 2)
		datanet.Hints(screen, "[ENTER] READ  [BKSP] BACK")
	end,
	Key = function(session, state, key, char)
		local chosen = datanet.BrowseKey(session, state, key, char, RowItems(session, state.dataset), BOTTOM - TOP - 2)

		if (chosen) then
			datanet.Push(session, "datarow", {dataset = state.dataset, key = chosen.key})
		end
	end,
})

datanet.RegisterPage("datarow", {
	Draw = function(session, state, screen)
		local spec = datanet.datasets[state.dataset]
		local data = spec and datanet.Read(session.device, state.dataset, state.key)

		datanet.Title(screen, (spec and spec.title or "?") .. "  " .. datanet.Clean(state.key, 30))

		if (!data) then
			screen:Text(4, TOP + 2, "THAT ROW IS NOT HERE.", ALERT)
		else
			local y = TOP + 2

			for _, column in ipairs(spec.columns) do
				local lines = datanet.Wrap(datanet.Clean(data[column] == nil and "" or data[column]), datanet.COLS - 20)

				screen:Text(4, y, string.upper(column), DIM)

				for i, line in ipairs(lines) do
					if (y + i - 1 <= BOTTOM) then
						screen:Text(18, y + i - 1, line, NORMAL)
					end
				end

				y = y + #lines
			end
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
	id = "data",
	name = "DATA",
	order = 70,
	Open = function(session)
		datanet.Push(session, "datasets")
	end,
})

-- ------------------------------------------------------------------ NOTICES: the board

local function NoticeItems(session)
	local replica = datanet.View(session.device, "notices")
	local items = {}

	for _, row in ipairs(replica and datanet.ReplicaRows(replica, "notices") or {}) do
		items[#items + 1] = {
			text = datanet.Columns({os.date("%d.%m %H:%M", tonumber(row.data.time) or 0), 11},
				{string.upper(row.data.author or "?"), 16}, {row.data.text or "", 29}),
			key = row.key,
		}
	end

	return items
end

datanet.RegisterPage("notices", {
	Draw = function(session, state, screen)
		local items = NoticeItems(session)
		local source, style = datanet.SourceLine(session.device, "notices")

		datanet.Title(screen, "NOTICES", source)

		if (style == ALERT) then
			screen:Text(4, TOP + 2, "NOTHING ANSWERS FOR THE BOARD HERE.", ALERT)
		elseif (#items == 0) then
			screen:Text(4, TOP + 2, "NOTHING POSTED.", DIM)
		end

		datanet.DrawList(screen, state, items, TOP + 2, BOTTOM - TOP - 1)
		datanet.Hints(screen, "[ENTER] READ  [P] POST  [BKSP] BACK")
	end,
	Key = function(session, state, key, char)
		if (key == KEY_CHAR and char and char:lower() == "p") then
			if (!datanet.View(session.device, "notices")) then
				datanet.Say(session, "NOTHING ANSWERS: NOTHING CAN BE POSTED.", ALERT)
			elseif (!datanet.CanWriteData(session, "notices")) then
				datanet.Say(session, "THIS CARD MAY NOT POST HERE.", ALERT)
			else
				datanet.Push(session, "postnotice")
			end

			return
		end

		local chosen = datanet.BrowseKey(session, state, key, char, NoticeItems(session), BOTTOM - TOP - 1)

		if (chosen) then
			datanet.Push(session, "datarow", {dataset = "notices", key = chosen.key})
		end
	end,
})

datanet.RegisterPage("postnotice", {
	Draw = function(session, state, screen)
		datanet.Title(screen, "POST A NOTICE")
		screen:Text(4, TOP + 2, "SIGNED " .. string.upper(datanet.Clean(datanet.SessionAuthor(session), 40)), DIM)
		datanet.DrawInput(screen, state, 4, TOP + 4, datanet.COLS - 8, 160)
		datanet.InputHints(screen, state, "[TYPE] WRITE", "[ENTER] POST")
	end,
	Key = function(session, state, key, char)
		local result = datanet.InputKey(state, key, char, 160)

		if (result == "back") then
			datanet.Pop(session)
		elseif (result == "submit" and (state.input or ""):find("%S")) then
			local where = datanet.Write(session.device, "notices", tostring(datanet.NextStamp()), {
				author = datanet.SessionAuthor(session), text = state.input, node = datanet.NodeID(session.device),
				time = os.time(),
			})

			datanet.Pop(session)

			if (where == "hub") then
				datanet.Say(session, "POSTED.")
			elseif (where == "local") then
				datanet.Say(session, "POSTED HERE. IT GOES OUT WHEN THIS NODE NEXT MEETS A HUB.")
			else
				datanet.Say(session, "NOTHING ANSWERED. NOT POSTED.", ALERT)
			end
		end
	end,
})

datanet.RegisterApp({
	id = "notices",
	name = "NOTICES",
	order = 20,
	Open = function(session)
		datanet.Push(session, "notices")
	end,
})

-- ------------------------------------------------------------------ DATA STICK

local function StickReplica(session)
	local fitted = datanet.Fitted(session.device, "stick")

	return fitted and datanet.DataReplica(fitted.data, "") or nil
end

datanet.StickReplica = StickReplica

local function StickItems(session)
	local stick = StickReplica(session)
	local items = {}

	if (!stick) then
		return items
	end

	for name, spec in SortedPairsByMemberValue(datanet.datasets, "title") do
		local view = datanet.View(session.device, name)
		local onStick = datanet.ReplicaCount(stick, name)

		if (onStick > 0 or (view and datanet.CanReadData(session, name))) then
			local behind = view and datanet.Behind(stick, view, name) or 0
			local ahead = view and datanet.Behind(view, stick, name) or 0

			items[#items + 1] = {
				text = datanet.Columns({spec.title, 16}, {tostring(onStick), 6}, {view and tostring(datanet.ReplicaCount(view, name))
					or "-", 8}, {view and (behind .. " TO COPY, " .. ahead .. " TO SEND") or "NO SOURCE", 25}),
				dataset = name,
			}
		end
	end

	return items
end

local function StickAction(session, state, action)
	local stick = StickReplica(session)
	local item = StickItems(session)[state.sel or 1]

	if (!stick or !item) then
		return
	end

	local name = item.dataset
	local view, where = datanet.View(session.device, name)

	if (stick.realm != "" and view and stick.realm != view.realm) then
		datanet.Say(session, "THIS STICK BELONGS TO ANOTHER NETWORK.", ALERT)
		return
	end

	if (action == "copy") then
		if (!view or !datanet.CanReadData(session, name)) then
			datanet.Say(session, "NOTHING HERE TO COPY.", ALERT)
			return
		end

		stick.realm = view.realm

		local changed = datanet.MergeInto(stick, view, {[name] = true})

		datanet.ReplicaSet(stick, name).syncedAt = where == "hub" and os.time() or (view.sets[name] and view.sets[name].syncedAt or 0)
		datanet.MarkReplica(stick)
		datanet.Say(session, #changed .. " ROWS COPIED TO THE STICK.")
		hook.Run("DatanetStickMoved", session, name, "copy", #changed)
	elseif (action == "send") then
		if (!view) then
			datanet.Say(session, "NOTHING ANSWERS TO SEND TO.", ALERT)
			return
		elseif (!datanet.CanWriteData(session, name)) then
			datanet.Say(session, "THIS CARD MAY NOT WRITE " .. datanet.datasets[name].title .. ".", ALERT)
			return
		end

		-- what the stick brings goes to every replica the device writes to
		local targets = {view}

		if (where == "hub") then
			targets = {}

			for _, held in ipairs(datanet.OnlineReplicas(datanet.SegmentMembers(session.device))) do
				if (held.replica.realm == view.realm) then
					targets[#targets + 1] = held.replica
				end
			end
		end

		local count = 0

		for _, target in ipairs(targets) do
			count = math.max(count, #datanet.MergeInto(target, stick, {[name] = true}))

			-- what the stick brings is as fresh as when it was copied
			local brought = stick.sets[name] and stick.sets[name].syncedAt or 0
			local set = datanet.ReplicaSet(target, name)

			set.syncedAt = math.max(set.syncedAt or 0, brought)
			datanet.MarkReplica(target)
		end

		datanet.Say(session, count .. " ROWS SENT FROM THE STICK.")
		hook.Run("DatanetStickMoved", session, name, "send", count)
		datanet.RenderAll()
	elseif (action == "erase") then
		stick.sets[name] = nil
		datanet.MarkReplica(stick)
		datanet.Say(session, datanet.datasets[name].title .. " ERASED FROM THE STICK.")
	end
end

datanet.RegisterPage("stick", {
	Draw = function(session, state, screen)
		local stick = StickReplica(session)

		if (!stick) then
			datanet.Pop(session)
			datanet.Say(session, "THE STICK WAS TAKEN OUT.", ALERT)
			return
		end

		local items = StickItems(session)

		datanet.Title(screen, "DATA STICK " .. stick.id)
		screen:Text(4, TOP + 1, datanet.Columns({"SET", 16}, {"STICK", 6}, {"HERE", 8}, {"", 25}), DIM)
		datanet.DrawList(screen, state, items, TOP + 2, BOTTOM - TOP - 1)

		if (#items == 0) then
			screen:Text(4, TOP + 3, "THE STICK IS EMPTY, AND NOTHING ANSWERS HERE.", DIM)
		end

		datanet.Hints(screen, "[R] READ [C] COPY [S] SEND [E] ERASE")
	end,
	Key = function(session, state, key, char)
		local letter = key == KEY_CHAR and char and char:lower()

		if (letter == "r") then
			local item = StickItems(session)[state.sel or 1]

			if (item) then
				datanet.Push(session, "stickrows", {dataset = item.dataset})
			end
		elseif (letter == "c") then
			StickAction(session, state, "copy")
		elseif (letter == "s") then
			StickAction(session, state, "send")
		elseif (letter == "e") then
			StickAction(session, state, "erase")
		else
			datanet.BrowseKey(session, state, key, char, StickItems(session), BOTTOM - TOP - 1)
		end
	end,
})

datanet.RegisterApp({
	id = "stick",
	name = "DATA STICK",
	order = 75,
	CanOpen = function(session)
		return datanet.Fitted(session.device, "stick") != nil
	end,
	Open = function(session)
		datanet.Push(session, "stick")
	end,
})

-- ------------------------------------------------------------------ THIS NODE: where it reads, what it holds

--- Whether a session may change how a device answers (its source; layer 3 adds fallback and trust). Layer 3 asks
--- the card for `net.configure`; until then, anyone at the screen may.
function datanet.CanConfigure(session, entity)
	return !datanet.SessionHas or datanet.SessionHas(session, "net.configure")
end

local function TotalRows(replica)
	local total = 0

	for name in pairs(replica.sets) do
		total = total + datanet.ReplicaCount(replica, name)
	end

	return total
end

-- The lines THIS NODE shows under the ports: where the node reads its data, and what store it holds itself.
function datanet.NodeDataLines(session, entity, screen, y)
	local spec = datanet.KindOf(entity)
	local hub = datanet.HubReplica(entity)

	if (hub) then
		screen:Text(4, y, string.format("STORE %s  %d ROWS  REALM %s", hub.id, TotalRows(hub),
			hub.realm == "" and "OPEN" or datanet.Clean(hub.realm, 16)), NORMAL)

		return y + 2
	end

	local source = datanet.Setting(entity, "source", datanet.SOURCE_EITHER)
	local hubs = datanet.HubsFor(entity)

	screen:Text(4, y, "READS FROM " .. datanet.sourceNames[source], NORMAL)
	screen:Right(y, #hubs > 0 and ("HUB " .. datanet.NodeID(hubs[1].holder) .. " ANSWERS") or "NO HUB ANSWERS",
		#hubs > 0 and DIM or ALERT, 2)

	if (datanet.HasSlot(entity, "module")) then
		local module = datanet.ModuleReplica(entity)

		if (module) then
			local age, bNever = datanet.OldestSync(module)

			screen:Text(4, y + 1, string.format("MODULE %s  %d ROWS  HUB SYNC %s", module.id, TotalRows(module),
				bNever and "NEVER" or datanet.FormatAge(age)), (bNever or (age or 0) > 3600) and ALERT or DIM)
		else
			screen:Text(4, y + 1, "NO MODULE FITTED", DIM)
		end
	elseif (spec) then
		screen:Text(4, y + 1, "NO MODULE SLOT", DIM)
	end

	return y + 3
end

function datanet.NodeHints(session, entity)
	if (!datanet.HubReplica(entity) and datanet.CanConfigure(session, entity)) then
		return "[S] CHANGE WHERE IT READS  [BKSP] BACK"
	end

	return "[BKSP] BACK"
end

function datanet.NodeKey(session, entity, key, char)
	if (key != KEY_CHAR or !char or char:lower() != "s" or datanet.HubReplica(entity)) then
		return false
	end

	if (!datanet.CanConfigure(session, entity)) then
		datanet.Say(session, "THIS CARD MAY NOT CONFIGURE NODES.", ALERT)
		return true
	end

	local current = datanet.Setting(entity, "source", datanet.SOURCE_EITHER)
	local nextSource = datanet.sourceOrder[1]

	for i, source in ipairs(datanet.sourceOrder) do
		if (source == current) then
			nextSource = datanet.sourceOrder[i % #datanet.sourceOrder + 1]
		end
	end

	datanet.SetSetting(entity, "source", nextSource)
	hook.Run("DatanetNodeConfigured", session, entity, "source", nextSource)
	datanet.UpdateLamps()
	datanet.Say(session, datanet.NodeID(entity) .. " NOW READS FROM " .. datanet.sourceNames[nextSource] .. ".")

	return true
end

-- What a stick (or a tap plugged in like one) holds of a dataset, read straight off it: the network has no say in
-- what's on a stick, so nothing here asks for a card's scope beyond reading sticks at all.
local function StickRowItems(session, dataset)
	local stick = StickReplica(session)
	local spec = datanet.datasets[dataset]
	local items = {}

	if (!stick or !spec) then
		return items
	end

	local width = Widths(spec)

	for _, row in ipairs(datanet.ReplicaRows(stick, dataset)) do
		local columns = {}

		for i, column in ipairs(spec.columns) do
			columns[i] = {tostring(row.data[column] == nil and "" or row.data[column]), width}
		end

		items[#items + 1] = {text = datanet.Columns(unpack(columns)), key = row.key, data = row.data}
	end

	return items
end

datanet.RegisterPage("stickrows", {
	Draw = function(session, state, screen)
		local spec = datanet.datasets[state.dataset]

		if (!spec or !StickReplica(session)) then
			datanet.Pop(session)
			return
		end

		local items = StickRowItems(session, state.dataset)
		local heads = {}

		for i, column in ipairs(spec.columns) do
			heads[i] = {string.upper(column), Widths(spec)}
		end

		datanet.Title(screen, spec.title .. " ON THE STICK", #items .. " ROWS")
		screen:Text(4, TOP + 1, datanet.Columns(unpack(heads)), DIM)
		datanet.DrawList(screen, state, items, TOP + 2, BOTTOM - TOP - 1)
		datanet.Hints(screen, "[BKSP] BACK")
	end,
	Key = function(session, state, key, char)
		datanet.BrowseKey(session, state, key, char, StickRowItems(session, state.dataset), BOTTOM - TOP - 1)
	end,
})
