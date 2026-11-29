local datanet = ix.datanet

-- Pages: what a console shows. Each draws itself into rows 3 to 14 of the screen (row 1 is the bar, row 2 who's at
-- it and how it's linked, row 15 the message line, row 16 the keys) and takes the operator's keys. The pieces
-- pages are made of come first (adapted from Oebelysk's, #73), then the main menu and the network's own apps.
local COLS, ROWS = datanet.COLS, datanet.ROWS
local NORMAL, BRIGHT, DIM = datanet.STYLE_NORMAL, datanet.STYLE_BRIGHT, datanet.STYLE_DIM
local INVERSE, ALERT, ALERT_INVERSE = datanet.STYLE_INVERSE, datanet.STYLE_ALERT, datanet.STYLE_ALERT_INVERSE
local KEY_UP, KEY_DOWN, KEY_ENTER, KEY_BACK = datanet.KEY_UP, datanet.KEY_DOWN, datanet.KEY_ENTER, datanet.KEY_BACK
local KEY_PAGEUP, KEY_PAGEDOWN, KEY_CHAR, KEY_DELETE = datanet.KEY_PAGEUP, datanet.KEY_PAGEDOWN, datanet.KEY_CHAR,
	datanet.KEY_DELETE
local KEY_ERASE = datanet.KEY_ERASE

local TOP, BOTTOM = 3, ROWS - 2

datanet.TOP, datanet.BOTTOM = TOP, BOTTOM

-- ------------------------------------------------------------------ pieces pages are made of

--- The keys a page takes, on the bottom row; stepping away is always on the right. `text` fits in 44 columns.
function datanet.Hints(screen, text)
	screen:Text(2, ROWS, text, DIM)
	screen:Right(ROWS, "[ESC] STEP AWAY", DIM, 2)
end

--- The keys of a page with a text field (`state.input`): what typing does and what Enter does, then what Backspace
--- does now. While the field holds anything it erases (and Delete clears it); only once it's empty does it go back.
function datanet.InputHints(screen, state, typing, enter)
	local text

	if ((state.input or "") == "") then
		text = typing .. "  " .. (enter and (enter .. "  ") or "") .. "[BKSP] BACK"
	else
		text = (enter and (enter .. "  ") or "") .. "[BKSP] ERASE  [DEL] CLEAR"
	end

	datanet.Hints(screen, #text > 44 and text:gsub("  ", " ") or text)
end

function datanet.Title(screen, text, right)
	screen:Text(2, TOP, text, BRIGHT)

	if (right) then
		screen:Right(TOP, right, DIM, 2)
	end
end

--- Draws a list of {text = , style = } from row y for `rows` rows, the chosen one inverted.
function datanet.DrawList(screen, state, items, y, rows)
	state.sel = math.Clamp(state.sel or 1, 1, math.max(#items, 1))
	state.top = math.Clamp(state.top or 1, 1, math.max(#items, 1))

	if (state.sel < state.top) then
		state.top = state.sel
	elseif (state.sel > state.top + rows - 1) then
		state.top = state.sel - rows + 1
	end

	for i = 0, rows - 1 do
		local index = state.top + i
		local item = items[index]

		if (!item) then
			break
		end

		local bChosen = index == state.sel and !item.bInert
		local text = string.format("%-" .. (COLS - 4) .. "s", (bChosen and "> " or "  ") .. item.text):sub(1, COLS - 4)

		screen:Text(2, y + i, text, bChosen and (item.style == ALERT and ALERT_INVERSE or INVERSE) or (item.style or NORMAL))
	end

	if (state.top > 1) then
		screen:Text(COLS - 1, y, "^", DIM)
	end

	if (state.top + rows - 1 < #items) then
		screen:Text(COLS - 1, y + rows - 1, "v", DIM)
	end
end

--- Moves a list's choice; returns the item chosen with Enter (or with its figure, when numbered).
function datanet.ListKey(state, items, key, char, rows, bNumbered)
	local sel = state.sel or 1

	if (key == KEY_UP) then
		state.sel = math.max(1, sel - 1)
	elseif (key == KEY_DOWN) then
		state.sel = math.min(math.max(#items, 1), sel + 1)
	elseif (key == KEY_PAGEUP) then
		state.sel = math.max(1, sel - rows)
	elseif (key == KEY_PAGEDOWN) then
		state.sel = math.min(math.max(#items, 1), sel + rows)
	elseif (key == KEY_ENTER) then
		local item = items[sel]

		return item and !item.bInert and item or nil
	elseif (key == KEY_CHAR and bNumbered and tonumber(char)) then
		local index = tonumber(char)

		if (items[index] and !items[index].bInert) then
			state.sel = index
			return items[index]
		end
	end
end

--- Edits a typed field in state.input; returns "submit" on Enter, "back" on Backspace in an empty field.
function datanet.InputKey(state, key, char, length, pattern)
	state.input = state.input or ""

	if (key == KEY_CHAR) then
		if (#state.input < length and (!pattern or char:match(pattern))) then
			state.input = state.input .. char
		end
	elseif (key == KEY_BACK or key == KEY_ERASE) then
		if (state.input == "") then
			return key == KEY_BACK and "back" or nil
		end

		state.input = state.input:sub(1, -2)
	elseif (key == KEY_DELETE) then
		state.input = ""
	elseif (key == KEY_ENTER) then
		return "submit"
	end
end

--- Draws a typed field of up to `length` letters from (x, y), wrapped at `width`, with the cursor where the next
--- letter goes. `bMasked` draws each letter as "*" (a PIN).
function datanet.DrawInput(screen, state, x, y, width, length, bMasked)
	local text = state.input or ""

	if (bMasked) then
		text = string.rep("*", #text)
	end

	local lines = datanet.Wrap(text, width)

	if (#text > 0 and #text < length and #lines[#lines] >= width) then
		lines[#lines + 1] = ""
	end

	for i, line in ipairs(lines) do
		screen:Text(x, y + i - 1, line, BRIGHT)
	end

	screen:Cursor(x + #lines[#lines], y + #lines - 1)
end

--- A list page's usual keys, from a function giving the items: Backspace goes back, the rest moves the choice.
--- Returns the item chosen.
function datanet.BrowseKey(session, state, key, char, items, rows, bNumbered)
	if (key == KEY_BACK) then
		datanet.Pop(session)
		return
	end

	return datanet.ListKey(state, items, key, char, rows, bNumbered)
end

--- Columns padded to fixed widths, for a list row: datanet.Columns({"T-4F21", 8}, {"TERMINAL", 10}, ...).
function datanet.Columns(...)
	local out = {}

	for _, column in ipairs({...}) do
		local text, width = datanet.Clean(column[1] or "", column[2]), column[2]

		out[#out + 1] = string.format("%-" .. width .. "s", text)
	end

	return table.concat(out, " ")
end

-- ------------------------------------------------------------------ the main menu

local function MenuItems(session)
	local items = {}

	for i, app in ipairs(datanet.AppsFor(session)) do
		items[#items + 1] = {text = i .. "  " .. app.name, app = app}
	end

	return items
end

datanet.RegisterPage("main", {
	Draw = function(session, state, screen)
		datanet.Title(screen, "MAIN MENU")
		datanet.DrawList(screen, state, MenuItems(session), TOP + 2, BOTTOM - TOP - 1)
		datanet.Hints(screen, "[1-9/ENTER] OPEN")
	end,
	Key = function(session, state, key, char)
		local chosen = datanet.ListKey(state, MenuItems(session), key, char, BOTTOM - TOP - 1, true)

		if (!chosen) then
			return
		else
			chosen.app.Open(session)
		end
	end,
})

-- ------------------------------------------------------------------ NETWORK: everything on this segment

local function LinkWord(device, other)
	for _, link in ipairs(datanet.LinksOf(datanet.NodeID(device))) do
		if (link.other == other) then
			return string.upper(link.kind)
		end
	end

	return ""
end

local function SegmentItems(session)
	local device = session.device
	local id = datanet.NodeID(device)
	local links = datanet.Links()
	local members = datanet.SegmentMembers(device)
	local nodes = {}

	for _, member in ipairs(members) do
		nodes[member] = true
	end

	local hops = datanet.Hops(datanet.Adjacency(nodes, links), id)
	local items = {}

	for _, member in ipairs(members) do
		local entity = datanet.GetDevice(member)

		if (entity) then
			local spec = datanet.KindOf(entity)
			local distance = member == id and "THIS NODE" or ((hops[member] or 0) == 1 and LinkWord(device, member))
				or ((hops[member] or 0) .. " HOPS")

			items[#items + 1] = {
				text = datanet.Columns({member, 7}, {string.upper(spec.kind), 9}, {datanet.Place(entity), 20},
					{distance, 10}),
				id = member,
			}
		end
	end

	table.sort(items, function(a, b)
		return (hops[a.id] or 99) < (hops[b.id] or 99) or ((hops[a.id] or 99) == (hops[b.id] or 99) and a.id < b.id)
	end)

	return items
end

datanet.RegisterPage("network", {
	Draw = function(session, state, screen)
		local items = SegmentItems(session)

		datanet.Title(screen, "NETWORK", #items .. (#items == 1 and " NODE" or " NODES"))
		screen:Text(4, TOP + 1, datanet.Columns({"NODE", 7}, {"KIND", 9}, {"PLACE", 20}, {"REACHED", 10}), DIM)
		datanet.DrawList(screen, state, items, TOP + 2, BOTTOM - TOP - 1)

		if (#items <= 1) then
			screen:Text(4, TOP + 4, "NOTHING ANSWERS ON THIS LINE.", ALERT)
		end

		datanet.Hints(screen, "[ENTER] ITS LINKS  [BKSP] BACK")
	end,
	Key = function(session, state, key, char)
		local chosen = datanet.BrowseKey(session, state, key, char, SegmentItems(session), BOTTOM - TOP - 1)

		if (chosen) then
			datanet.Push(session, "node", {id = chosen.id})
		end
	end,
})

-- ------------------------------------------------------------------ THIS NODE: a device's links

local function NodeItems(id)
	local items = {}

	for _, link in ipairs(datanet.LinksOf(id)) do
		local other = datanet.GetDevice(link.other)
		local spec = other and datanet.KindOf(other)

		items[#items + 1] = {
			text = datanet.Columns({string.upper(link.kind), 6}, {link.other, 7}, {spec and string.upper(spec.kind) or "?", 9},
				{other and datanet.Place(other) or "", 20}, {datanet.FormatMeters(link.meters or 0), 8}),
			bInert = true,
		}
	end

	return items
end

datanet.RegisterPage("node", {
	Draw = function(session, state, screen)
		local id = state.id or datanet.NodeID(session.device)
		local entity = datanet.GetDevice(id)
		local spec = entity and datanet.KindOf(entity)

		if (!entity) then
			datanet.Title(screen, id)
			screen:Text(4, TOP + 2, "THAT NODE NO LONGER ANSWERS.", ALERT)
			datanet.Hints(screen, "[BKSP] BACK")
			return
		end

		local items = NodeItems(id)
		local used = datanet.PortsUsed(id)

		datanet.Title(screen, id .. "  " .. string.upper(spec.name), datanet.Place(entity))
		screen:Text(4, TOP + 1, string.format("PORTS %d OF %d IN USE%s", used, spec.ports,
			spec.radio and string.format("   RADIO %s RANGE", datanet.FormatMeters(spec.radio / datanet.UNITS_PER_METER))
			or ""), DIM)

		local y = TOP + 3

		if (datanet.NodeDataLines) then
			y = datanet.NodeDataLines(session, entity, screen, TOP + 2)
		end

		if (#items == 0) then
			screen:Text(4, y, "NO LINKS.", ALERT)
		else
			datanet.DrawList(screen, state, items, y, BOTTOM - y + 1)
		end

		datanet.Hints(screen, datanet.NodeHints and datanet.NodeHints(session, entity) or "[BKSP] BACK")
	end,
	Key = function(session, state, key, char)
		local entity = datanet.GetDevice(state.id or datanet.NodeID(session.device))

		if (entity and datanet.NodeKey and datanet.NodeKey(session, entity, key, char)) then
			return
		end

		datanet.BrowseKey(session, state, key, char, NodeItems(state.id or datanet.NodeID(session.device)),
			BOTTOM - TOP - 2)
	end,
})

datanet.RegisterApp({
	id = "network",
	name = "NETWORK",
	order = 80,
	Open = function(session)
		datanet.Push(session, "network")
	end,
})

datanet.RegisterApp({
	id = "node",
	name = "THIS NODE",
	order = 81,
	Open = function(session)
		datanet.Push(session, "node", {id = datanet.NodeID(session.device)})
	end,
})
