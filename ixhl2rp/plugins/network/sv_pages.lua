local network = ix.network

-- The terminal's pages. Each draws itself into rows 3 to 14 of the screen (row 1 is the bar, row 2 who's
-- logged in, row 15 the message line, row 16 the keys) and takes the operator's keys.
local COLS, ROWS = network.COLS, network.ROWS
local NORMAL, BRIGHT, DIM = network.STYLE_NORMAL, network.STYLE_BRIGHT, network.STYLE_DIM
local INVERSE, ALERT, ALERT_INVERSE = network.STYLE_INVERSE, network.STYLE_ALERT, network.STYLE_ALERT_INVERSE
local KEY_UP, KEY_DOWN, KEY_ENTER, KEY_BACK = network.KEY_UP, network.KEY_DOWN, network.KEY_ENTER, network.KEY_BACK
local KEY_PAGEUP, KEY_PAGEDOWN, KEY_CHAR, KEY_DELETE = network.KEY_PAGEUP, network.KEY_PAGEDOWN, network.KEY_CHAR,
	network.KEY_DELETE
local KEY_ERASE = network.KEY_ERASE

local TOP, BOTTOM = 3, ROWS - 2

-- ------------------------------------------------------------------ pieces pages are made of

-- The keys a page takes, on the bottom row; stepping away is always on the right. `text` fits in 44
-- columns, so it never runs into it.
function network.Hints(screen, text)
	screen:Text(2, ROWS, text, DIM)
	screen:Right(ROWS, "[ESC] STEP AWAY", DIM, 2)
end

--- The keys of a page with a text field (`state.input`): what typing does and what Enter does, then what
-- Backspace does now. While the field holds anything it erases (and Delete clears it at once, which saves
-- erasing a kept search letter by letter); only once it's empty does it go back.
function network.InputHints(screen, state, typing, enter)
	local text

	if ((state.input or "") == "") then
		text = typing .. "  " .. (enter and (enter .. "  ") or "") .. "[BKSP] BACK"
	else
		text = (enter and (enter .. "  ") or "") .. "[BKSP] ERASE  [DEL] CLEAR"
	end

	network.Hints(screen, #text > 44 and text:gsub("  ", " ") or text)
end

function network.Title(screen, text)
	screen:Text(2, TOP, text, BRIGHT)
end

--- Draws a list of {text = , style = } from row y for `rows` rows, the chosen one inverted.
function network.DrawList(screen, state, items, y, rows)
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

		local bChosen = index == state.sel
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
function network.ListKey(state, items, key, char, rows, bNumbered)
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
		return items[sel]
	elseif (key == KEY_CHAR and bNumbered and tonumber(char)) then
		local index = tonumber(char)

		if (items[index]) then
			state.sel = index
			return items[index]
		end
	end
end

--- Edits a typed field in state.input; returns "submit" on Enter, "back" on Backspace in an empty field.
function network.InputKey(state, key, char, length, pattern)
	state.input = state.input or ""

	if (key == KEY_CHAR) then
		if (#state.input < length and (!pattern or char:match(pattern))) then
			state.input = state.input .. char
			state.bDirty = true
		end
	elseif (key == KEY_BACK or key == KEY_ERASE) then
		if (state.input == "") then
			return key == KEY_BACK and "back" or nil
		end

		state.input = state.input:sub(1, -2)
		state.bDirty = true
	elseif (key == KEY_DELETE) then
		state.input = ""
		state.bDirty = true
	elseif (key == KEY_ENTER) then
		return "submit"
	end
end

--- Draws a typed field of up to `length` letters from (x, y), wrapped at `width` over as many rows as it
--- needs, with the cursor where the next letter goes: on a new row when the last is full and more can
--- come, just after the last letter once the field is full.
function network.DrawInput(screen, state, x, y, width, length)
	local text = state.input or ""
	local lines = network.Wrap(text, width)

	if (#text > 0 and #text < length and #lines[#lines] >= width) then
		lines[#lines + 1] = ""
	end

	for i, line in ipairs(lines) do
		screen:Text(x, y + i - 1, line, BRIGHT)
	end

	screen:Cursor(x + #lines[#lines], y + #lines - 1)
end

--- Opens a record on a page, loading its entries.
function network.OpenRecord(session, page, record, extra)
	local state = extra or {}

	state.record = record
	network.Push(session, page, state)

	network.GetEntries(record, function(entries)
		state.entries = entries

		if (network.Page(session).state == state) then
			network.Render(session)
		end
	end)
end

-- The record's head and its entries, newest first, scrolled by state.scroll.
local function DrawRecord(session, state, screen, bAuthors)
	local record = state.record
	local statusStyle = (record.status == "ANTI-CITIZEN" or record.status == "MALCOMPLIANT") and ALERT or BRIGHT

	screen:Text(2, TOP, network.Describe(record), BRIGHT)
	screen:Right(TOP, "STATUS " .. record.status, statusStyle)
	screen:Text(2, TOP + 1, "CLEARANCE " .. network.clearanceNames[record.clearance])
	screen:Text(26, TOP + 1, string.format("STANDING %+d", record.standing))

	-- a wanted record says why across a bar of its own, under the head
	local head = TOP + 2

	if (record.wanted != "") then
		screen:Right(TOP + 1, "WANTED", ALERT)
		screen:Bar(head, ALERT_INVERSE)
		screen:Text(2, head, "WANTED: " .. string.upper(record.wanted), ALERT_INVERSE)
		head = head + 1
	else
		screen:Right(TOP + 1, "NOT WANTED", DIM)
	end

	screen:Text(1, head, string.rep("-", COLS), DIM)

	local first, rows = head + 1, BOTTOM - head

	state.rows = rows

	if (!state.entries) then
		screen:Text(2, first, "RETRIEVING...", DIM)
		return
	end

	local lines = {}

	for i = #state.entries, 1, -1 do
		local entry = state.entries[i]
		local kind = network.kindNames[entry.kind] or string.upper(entry.kind)
		local points = entry.points != 0 and string.format("%+d", entry.points) or ""
		local stamp = entry.stamp != "" and entry.stamp:sub(6) or "--"
		local style = entry.points < 0 and ALERT or (entry.kind == "system" and DIM or NORMAL)

		lines[#lines + 1] = {
			text = string.format("%-12s %-13s %4s", stamp:sub(1, 11), kind, points), style = style,
			author = bAuthors and entry.author_name or nil
		}

		for _, line in ipairs(network.Wrap(entry.text, COLS - 7)) do
			lines[#lines + 1] = {text = "    " .. line}
		end
	end

	if (#lines == 0) then
		screen:Text(2, first, "NO ENTRIES.", DIM)
		return
	end

	state.scroll = math.Clamp(state.scroll or 1, 1, math.max(1, #lines - rows + 1))

	for i = 0, rows - 1 do
		local line = lines[state.scroll + i]

		if (!line) then
			break
		end

		screen:Text(2, first + i, line.text, line.style or NORMAL)

		if (line.author) then
			screen:Right(first + i, line.author:sub(1, 26), DIM, 3)
		end
	end

	-- where you are in a long record, on the rule above it (the right edge below holds the authors)
	if (#lines > rows) then
		screen:Right(head, string.format(" %s LINES %d-%d OF %d ", state.scroll > 1 and "^" or " ",
			state.scroll, math.min(#lines, state.scroll + rows - 1), #lines)
			.. (state.scroll + rows - 1 < #lines and "v " or "  "), DIM, 2)
	end

	state.lineCount = #lines
end

local function ScrollKey(state, key)
	local rows = state.rows or BOTTOM - TOP - 2

	if (key == KEY_UP) then
		state.scroll = math.max(1, (state.scroll or 1) - 1)
	elseif (key == KEY_DOWN) then
		state.scroll = (state.scroll or 1) + 1
	elseif (key == KEY_PAGEUP) then
		state.scroll = math.max(1, (state.scroll or 1) - rows)
	elseif (key == KEY_PAGEDOWN) then
		state.scroll = (state.scroll or 1) + rows
	else
		return false
	end

	return true
end

-- ------------------------------------------------------------------ logging in

-- DATANET in block letters, built from its letters so every row lines up.
local LETTERS = {
	D = {[[ ___  ]], [[|   \ ]], [[| |) |]], [[|___/ ]]},
	A = {[[   _   ]], [[  /_\  ]], [[ / _ \ ]], [[/_/ \_\]]},
	T = {[[ _____ ]], [[|_   _|]], [[  | |  ]], [[  |_|  ]]},
	N = {[[ _  _ ]], [[| \| |]], [[| .` |]], [[|_|\_|]]},
	E = {[[ ___ ]], [[| __|]], [[| _| ]], [[|___|]]},
}

local BANNER = {}

for row = 1, 4 do
	local parts = {}

	for letter in ("DATANET"):gmatch(".") do
		parts[#parts + 1] = LETTERS[letter][row]
	end

	BANNER[row] = table.concat(parts)
end

-- Tries a card the operator presented: on to its PIN, or refused, and why.
local function PresentCard(session, held)
	local card, record = held.card, held.record

	if (!card or !record) then
		network.Say(session, "CARD NOT RECOGNISED.", ALERT)
		network.Audit({node = session.node, card = held.item:GetData("serial", "")}, "unknown card", nil,
			"UNRECOGNISED CARD #" .. tostring(held.item:GetData("id", "?")))
		session.stack = {{page = "idle", state = {}}}

		return
	end

	local by = {record = record, card = card.serial, node = session.node}

	if (card.state == "revoked") then
		network.Say(session, "CARD REVOKED. THIS ATTEMPT HAS BEEN LOGGED.", ALERT)
		network.Audit(by, "dead card", record, "REVOKED CARD " .. card.serial .. " (" .. network.Describe(record) .. ") PRESENTED", true)
		session.stack = {{page = "idle", state = {}}}
	elseif (card.state == "held") then
		network.Say(session, "CARD HELD. REPORT TO CIVIL PROTECTION.", ALERT)
		network.Audit(by, "dead card", record, "HELD CARD " .. card.serial .. " (" .. network.Describe(record) .. ") PRESENTED",
			record.clearance >= network.UNIT)
		session.stack = {{page = "idle", state = {}}}
	elseif (record.clearance <= network.NONE) then
		network.Say(session, "CARD NOT VALID ON THIS NETWORK.", ALERT)
		network.Audit(by, "refused", record, "NO CLEARANCE")
		session.stack = {{page = "idle", state = {}}}
	else
		session.stack = {{page = "idle", state = {}}, {page = "pin", state = {
			card = card, record = record, mode = card.pin == "" and "choose" or "enter", input = ""
		}}}
	end
end

network.pages.idle = {
	Draw = function(session, state, screen)
		for row, line in ipairs(BANNER) do
			screen:Center(TOP + row, line, BRIGHT)
		end

		screen:Center(TOP + 6, "CIVIL AUTHORITY RECORDS NETWORK", DIM)
		screen:Center(TOP + 9, "PRESENT CARD", BRIGHT)
		network.Hints(screen, "[ENTER] PRESENT CARD")
	end,
	Key = function(session, state, key, char)
		if (key != KEY_ENTER or !IsValid(session.operator)) then
			return
		end

		local carried = network.CardsCarried(session.operator:GetCharacter())

		if (#carried == 0) then
			network.Say(session, "NO CARD PRESENTED.", ALERT)
		elseif (#carried == 1) then
			PresentCard(session, carried[1])
		else
			network.Push(session, "cards", {carried = carried})
		end
	end,
}

-- More than one card on you: which one goes in the reader. Shown as each is printed.
network.pages.cards = {
	Draw = function(session, state, screen)
		network.Title(screen, "PRESENT WHICH CARD?")

		local items = {}

		for _, held in ipairs(state.carried) do
			items[#items + 1] = {text = string.format("CARD %-11s #%-7s %s", held.item:GetData("serial", "----"),
				tostring(held.item:GetData("id", "?")), string.upper(network.Clean(held.item:GetData("name", ""), 30)))}
		end

		network.DrawList(screen, state, items, TOP + 2, BOTTOM - TOP - 1)
		network.Hints(screen, "[UP/DN] CHOOSE  [ENTER] PRESENT  [BKSP] BACK")
	end,
	Key = function(session, state, key, char)
		if (key == KEY_BACK) then
			return network.Pop(session)
		end

		local chosen = network.ListKey(state, state.carried, key, char, BOTTOM - TOP - 1)

		if (chosen) then
			-- the card has to still be on you
			if (!IsValid(session.operator) or chosen.item:GetOwner() != session.operator) then
				network.Say(session, "NO CARD PRESENTED.", ALERT)
				return network.Pop(session)
			end

			PresentCard(session, chosen)
		end
	end,
}

-- The PIN pad. Each key lights as it's pressed, so whoever is watching over your shoulder sees it too.
local PAD = {{"1", "2", "3"}, {"4", "5", "6"}, {"7", "8", "9"}, {nil, "0", nil}}

network.pages.pin = {
	Draw = function(session, state, screen)
		local card, record = state.card, state.record

		screen:Text(2, TOP, "CARD " .. card.serial, DIM)
		screen:Right(TOP, network.Describe(record), DIM)

		local prompt = state.mode == "choose" and "CHOOSE A PIN FOR THIS CARD"
			or state.mode == "confirm" and "ENTER THE NEW PIN AGAIN" or "ENTER PIN"

		screen:Center(TOP + 2, prompt, BRIGHT)

		local shown = {}

		for i = 1, network.pinLength do
			shown[i] = i <= #state.input and "*" or "_"
		end

		screen:Center(TOP + 3, "[ " .. table.concat(shown, " ") .. " ]", BRIGHT)

		local lit = (state.litUntil or 0) > CurTime() and state.lit

		for row, keys in ipairs(PAD) do
			for column = 1, 3 do
				local digit = keys[column]

				if (digit) then
					screen:Text(26 + (column - 1) * 5, TOP + 4 + row, "[" .. digit .. "]", digit == lit and INVERSE or NORMAL)
				end
			end
		end

		network.InputHints(screen, state, "[0-9] PIN")
	end,
	Key = function(session, state, key, char)
		if (key == KEY_BACK or key == KEY_ERASE) then
			if (state.input == "") then
				return key == KEY_BACK and network.Pop(session) or nil
			end

			state.input = state.input:sub(1, -2)

			return
		elseif (key == KEY_DELETE) then
			state.input = ""

			return
		end

		if (key != KEY_CHAR or !char:match("%d") or #state.input >= network.pinLength) then
			return
		end

		state.input = state.input .. char
		state.lit, state.litUntil = char, CurTime() + 0.3

		session.terminal:EmitSound("buttons/blip1.wav", 45, 120 + tonumber(char) * 4)

		-- the key goes dark again
		timer.Simple(0.32, function()
			if (IsValid(session.terminal) and network.Page(session).state == state) then
				network.Render(session)
			end
		end)

		if (#state.input < network.pinLength) then
			return
		end

		local card, record = state.card, state.record
		local by = {record = record, card = card.serial, node = session.node}

		if (state.mode == "choose") then
			state.first, state.input, state.mode = state.input, "", "confirm"
		elseif (state.mode == "confirm") then
			if (state.input == state.first) then
				network.SetPIN(card, state.input)
				network.Audit(by, "pin set", record, "PIN CHOSEN")
				network.LogIn(session, card, record)
				network.Say(session, "PIN SET. REMEMBER IT: NOBODY CAN TELL YOU IT AGAIN.")
			else
				state.first, state.input, state.mode = nil, "", "choose"
				network.Say(session, "THE PINS DID NOT MATCH. CHOOSE AGAIN.", ALERT)
			end
		elseif (network.CheckPIN(card, state.input)) then
			network.LogIn(session, card, record)
		else
			local left = network.pinTries - card.tries

			state.input = ""

			-- the wrong PIN that holds the card is logged as its holding, so the log shows when it happened
			if (card.state == "held") then
				network.Audit(by, "card held", record, "CARD " .. card.serial .. " (" .. network.Describe(record) .. ") HELD AFTER "
					.. network.pinTries .. " WRONG PINS", record.clearance >= network.UNIT)
				network.Say(session, "CARD HELD AFTER " .. network.pinTries .. " WRONG PINS. REPORT TO CIVIL PROTECTION.", ALERT)
				session.stack = {{page = "idle", state = {}}}
			else
				network.Audit(by, "pin failure", record, "WRONG PIN")
				network.Say(session, "WRONG PIN. " .. left .. (left == 1 and " TRY" or " TRIES") .. " LEFT BEFORE THE CARD IS HELD.", ALERT)
			end
		end
	end,
}

-- ------------------------------------------------------------------ the main menu

local function AppsFor(record)
	local items = {}

	for _, app in ipairs(network.apps) do
		if (record.clearance >= app.clearance) then
			items[#items + 1] = {text = app.name, app = app}
		end
	end

	items[#items + 1] = {text = "LOG OFF", bLogOff = true}

	for i, item in ipairs(items) do
		item.text = i .. "  " .. item.text
	end

	return items
end

network.pages.main = {
	Draw = function(session, state, screen)
		network.Title(screen, "MAIN MENU")
		network.DrawList(screen, state, AppsFor(session.record), TOP + 2, BOTTOM - TOP - 1)
		network.Hints(screen, "[1-9/ENTER] OPEN")
	end,
	Key = function(session, state, key, char)
		local chosen = network.ListKey(state, AppsFor(session.record), key, char, BOTTOM - TOP - 1, true)

		if (!chosen) then
			return
		elseif (chosen.bLogOff) then
			network.LogOut(session)
			network.Say(session, "LOGGED OFF.")
		else
			chosen.app.Open(session)
		end
	end,
}

-- ------------------------------------------------------------------ your own record

network.pages.myrecord = {
	Draw = function(session, state, screen)
		DrawRecord(session, state, screen, session.record.clearance >= network.UNIT)
		network.Hints(screen, "[UP/DN] SCROLL   [BKSP] BACK")
	end,
	Key = function(session, state, key)
		if (key == KEY_BACK) then
			return network.Pop(session)
		end

		ScrollKey(state, key)
	end,
}

network.RegisterApp({
	id = "myrecord", name = "MY RECORD", clearance = network.CITIZEN, order = 10,
	Open = function(session)
		network.Audit(network.By(session), "record opened", session.record, "OWN RECORD")
		network.OpenRecord(session, "myrecord", session.record)
	end,
})

-- ------------------------------------------------------------------ citizen records

network.pages.search = {
	Draw = function(session, state, screen)
		network.Title(screen, state.title or "FIND A RECORD")
		screen:Text(2, TOP + 1, "NUMBER OR NAME:", DIM)
		screen:Text(18, TOP + 1, ">", BRIGHT)
		network.DrawInput(screen, state, 20, TOP + 1, 40, 40)

		if (state.results) then
			if (#state.results == 0) then
				screen:Text(2, TOP + 3, "NO RECORD FOUND.", DIM)
			else
				local items = {}
				local bClearance = state.shows == "clearance"

				-- the third column is what the app opening them cares about, named, since CITIZEN is both a
				-- status and a clearance
				screen:Text(4, TOP + 2, string.format("%-32s %s", "RECORD", bClearance and "CLEARANCE" or "STATUS"), DIM)

				for _, record in ipairs(state.results) do
					local bRead = network.CanRead(session.record, record)

					items[#items + 1] = {
						-- 58 columns in all: what a list row holds after its "> "
						text = string.format("%-32s %-14s %s", network.Describe(record):sub(1, 32),
							bClearance and network.clearanceNames[record.clearance] or record.status, bRead and "" or "RESTRICTED"),
						style = !bRead and DIM or (record.wanted != "" and network.STYLE_ALERT or nil)
					}
				end

				network.DrawList(screen, state, items, TOP + 3, BOTTOM - TOP - 2)
			end
		end

		network.InputHints(screen, state, "[TYPE] NAME", "[ENTER] FIND/OPEN")
	end,
	Key = function(session, state, key, char)
		if (state.results and #state.results > 0 and (key == KEY_UP or key == KEY_DOWN or key == KEY_PAGEUP
			or key == KEY_PAGEDOWN)) then
			return network.ListKey(state, state.results, key, char, BOTTOM - TOP - 2)
		end

		local result = network.InputKey(state, key, char, 40)

		-- an emptied field has nothing found under it: the last search's results go with its text
		if (state.input == "") then
			state.results = nil
		end

		if (result == "back") then
			return network.Pop(session)
		elseif (result != "submit") then
			return
		end

		if (state.bDirty or !state.results) then
			state.results = network.FindRecords(state.input, 60)
			state.sel, state.top, state.bDirty = 1, 1, false

			return
		end

		local record = state.results[state.sel or 1]

		if (!record) then
			return
		end

		if (!network.CanRead(session.record, record)) then
			network.Audit(network.By(session), "restricted", record, "RESTRICTED RECORD REFUSED")
			network.Say(session, "RECORD RESTRICTED.", ALERT)

			return
		end

		network.Audit(network.By(session), "record opened", record, "RECORD " .. network.Describe(record))
		network.OpenRecord(session, state.opens or "record", record)
	end,
}

network.pages.record = {
	Draw = function(session, state, screen)
		DrawRecord(session, state, screen, true)

		if (network.CanWrite(session.record, state.record)) then
			network.Hints(screen, "[A] ENTRY [S] STATUS [W] WANTED [BKSP] BACK")
		else
			network.Hints(screen, "[UP/DN] SCROLL   [BKSP] BACK")
		end
	end,
	Key = function(session, state, key, char)
		if (key == KEY_BACK) then
			return network.Pop(session)
		elseif (ScrollKey(state, key) or key != KEY_CHAR) then
			return
		end

		local record = state.record

		if (!network.CanWrite(session.record, record)) then
			return
		end

		char = char:lower()

		if (char == "a") then
			network.Push(session, "addentry", {record = record, step = "kind"})
		elseif (char == "s") then
			network.Push(session, "status", {record = record, sel = table.KeyFromValue(network.statuses, record.status)})
		elseif (char == "w") then
			network.Push(session, "wanted", {record = record, input = ""})
		end
	end,
}

network.RegisterApp({
	id = "records", name = "CITIZEN RECORDS", clearance = network.UNIT, order = 20,
	Open = function(session)
		network.Push(session, "search", {title = "CITIZEN RECORDS: FIND A RECORD", input = ""})
	end,
})

-- Filing an entry: what kind, how many points, the words, then once more to be sure.
network.pages.addentry = {
	Draw = function(session, state, screen)
		local record = state.record

		network.Title(screen, "NEW ENTRY ON " .. network.Describe(record))

		if (state.step == "kind") then
			local items = {}

			for i, kind in ipairs(network.kinds) do
				items[i] = {text = i .. "  " .. kind.name}
			end

			network.DrawList(screen, state, items, TOP + 2, #items)
			network.Hints(screen, "[1-4/ENTER] CHOOSE   [BKSP] CANCEL")

			return
		end

		screen:Text(2, TOP + 1, "KIND", DIM)
		screen:Text(10, TOP + 1, state.kind.name, BRIGHT)

		if (state.kind.sign) then
			screen:Text(2, TOP + 2, "POINTS", DIM)

			if (state.step == "points") then
				screen:Text(10, TOP + 2, state.kind.sign < 0 and "-" or "+", BRIGHT)
				network.DrawInput(screen, state, 11, TOP + 2, 2, 2)
				screen:Text(16, TOP + 2, "(1 TO " .. network.maxPoints .. ")", DIM)
				network.InputHints(screen, state, "[0-9] POINTS", "[ENTER] NEXT")

				return
			end

			screen:Text(10, TOP + 2, string.format("%+d", state.points), BRIGHT)
		end

		screen:Text(2, TOP + 4, "ENTRY", DIM)

		if (state.step == "text") then
			network.DrawInput(screen, state, 10, TOP + 4, COLS - 12, network.maxEntryLength)
			screen:Right(TOP + 8, #(state.input or "") .. "/" .. network.maxEntryLength, DIM)
			network.InputHints(screen, state, "[TYPE] ENTRY", "[ENTER] NEXT")

			return
		end

		for i, line in ipairs(network.Wrap(state.text, COLS - 12)) do
			screen:Text(10, TOP + 3 + i, line, BRIGHT)
		end

		screen:Text(2, TOP + 9, "FILE THIS ENTRY, SIGNED AS " .. network.Describe(session.record) .. "?", BRIGHT)
		network.Hints(screen, "[ENTER] FILE   [BKSP] BACK")
	end,
	Key = function(session, state, key, char)
		if (state.step == "kind") then
			if (key == KEY_BACK) then
				return network.Pop(session)
			end

			local chosen = network.ListKey(state, network.kinds, key, char, #network.kinds, true)

			if (chosen) then
				state.kind = chosen
				state.step = chosen.sign and "points" or "text"
				state.input = ""
			end
		elseif (state.step == "points") then
			local result = network.InputKey(state, key, char, 2, "%d")
			local points = tonumber(state.input or "")

			if (result == "back") then
				state.step = "kind"
			elseif (result == "submit" and points and points >= 1 and points <= network.maxPoints) then
				state.points = points * state.kind.sign
				state.step, state.input = "text", ""
			elseif (result == "submit") then
				network.Say(session, "POINTS ARE 1 TO " .. network.maxPoints .. ".", ALERT)
			end
		elseif (state.step == "text") then
			local result = network.InputKey(state, key, char, network.maxEntryLength)

			if (result == "back") then
				state.step = state.kind.sign and "points" or "kind"
				state.input = state.kind.sign and tostring(math.abs(state.points or 0)) or ""
			elseif (result == "submit" and string.Trim(state.input) != "") then
				state.text, state.step = string.Trim(state.input), "confirm"
			end
		elseif (key == KEY_BACK) then
			state.step, state.input = "text", state.text
		elseif (key == KEY_ENTER) then
			local record = state.record

			if (!network.CanWrite(session.record, record)) then
				network.Say(session, "RECORD RESTRICTED.", ALERT)
				return network.Pop(session)
			end

			local by = network.By(session)

			network.AddEntry(record, state.kind.id, state.points or 0, state.text, by)
			network.Audit(by, "entry filed", record, state.kind.name .. " " .. (state.points and string.format("%+d ", state.points) or "")
				.. "ON " .. network.Describe(record))
			network.Pop(session)
			network.Say(session, state.kind.name .. " FILED.")
		end
	end,
}

network.pages.status = {
	Draw = function(session, state, screen)
		network.Title(screen, "CIVIL STATUS OF " .. network.Describe(state.record))

		local items = {}

		for i, status in ipairs(network.statuses) do
			items[i] = {text = i .. "  " .. status .. (status == state.record.status and "  (NOW)" or "")}
		end

		network.DrawList(screen, state, items, TOP + 2, #items)
		network.Hints(screen, "[1-4/ENTER] SET   [BKSP] BACK")
	end,
	Key = function(session, state, key, char)
		if (key == KEY_BACK) then
			return network.Pop(session)
		end

		local chosen = network.ListKey(state, network.statuses, key, char, #network.statuses, true)

		if (!chosen) then
			return
		end

		local record = state.record

		if (!network.CanWrite(session.record, record)) then
			network.Say(session, "RECORD RESTRICTED.", ALERT)
			return network.Pop(session)
		end

		local by = network.By(session)

		if (network.SetStatus(record, chosen, by)) then
			network.Audit(by, "status set", record, "STATUS " .. chosen .. " ON " .. network.Describe(record))
		end

		network.Pop(session)
		network.Say(session, "STATUS: " .. chosen .. ".")
	end,
}

network.pages.wanted = {
	Draw = function(session, state, screen)
		local record = state.record

		network.Title(screen, "WANTED: " .. network.Describe(record))

		if (record.wanted != "") then
			screen:Text(2, TOP + 2, "WANTED FOR:", DIM)
			screen:Text(14, TOP + 2, record.wanted, ALERT)
			screen:Text(2, TOP + 4, "LIFT IT?", BRIGHT)
			network.Hints(screen, "[ENTER] LIFT   [BKSP] BACK")
		else
			screen:Text(2, TOP + 2, "WANTED FOR:", DIM)
			network.DrawInput(screen, state, 14, TOP + 2, 48, 48)
			network.InputHints(screen, state, "[TYPE] REASON", "[ENTER] MARK")
		end
	end,
	Key = function(session, state, key, char)
		local record = state.record
		local reason

		if (record.wanted != "") then
			if (key == KEY_BACK) then
				return network.Pop(session)
			elseif (key != KEY_ENTER) then
				return
			end

			reason = ""
		else
			local result = network.InputKey(state, key, char, 48)

			if (result == "back") then
				return network.Pop(session)
			elseif (result != "submit" or string.Trim(state.input) == "") then
				return
			end

			reason = string.Trim(state.input)
		end

		if (!network.CanWrite(session.record, record)) then
			network.Say(session, "RECORD RESTRICTED.", ALERT)
			return network.Pop(session)
		end

		local by = network.By(session)

		if (network.SetWanted(record, reason, by)) then
			network.Audit(by, "wanted set", record, (reason != "" and ("WANTED: " .. reason) or "NO LONGER WANTED") .. " ON "
				.. network.Describe(record))
		end

		network.Pop(session)
		network.Say(session, reason != "" and "MARKED WANTED." or "NO LONGER WANTED.")
	end,
}
