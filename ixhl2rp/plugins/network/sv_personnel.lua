local network = ix.network

-- Personnel and the access log: who holds which cards, at what clearance, and everything the network saw.
-- Personnel works on any record below the operator's clearance (never their own), so a unit looks after
-- citizens' cards and a commander sets who is a unit; the access log is for command.
local COLS, ROWS = network.COLS, network.ROWS
local NORMAL, BRIGHT, DIM = network.STYLE_NORMAL, network.STYLE_BRIGHT, network.STYLE_DIM
local ALERT = network.STYLE_ALERT
local KEY_UP, KEY_DOWN, KEY_ENTER, KEY_BACK = network.KEY_UP, network.KEY_DOWN, network.KEY_ENTER, network.KEY_BACK
local KEY_PAGEUP, KEY_PAGEDOWN, KEY_CHAR = network.KEY_PAGEUP, network.KEY_PAGEDOWN, network.KEY_CHAR

local TOP, BOTTOM = 3, ROWS - 2

-- ------------------------------------------------------------------ asking once more

-- A question with one answer: Enter does it, Backspace doesn't. `Do` is called with the session and
-- decides for itself whether it's still allowed, since things may have changed while it was asked.
network.pages.confirm = {
	Draw = function(session, state, screen)
		network.Title(screen, state.title)

		-- the question bright, then what it means a line below
		local y = TOP + 2

		for i, paragraph in ipairs(string.Explode("\n", state.text)) do
			for _, line in ipairs(network.Wrap(paragraph, COLS - 4)) do
				screen:Text(2, y, line, i == 1 and BRIGHT or NORMAL)
				y = y + 1
			end

			y = y + 1
		end

		network.Hints(screen, "[ENTER] " .. state.verb .. "   [BKSP] BACK")
	end,
	Key = function(session, state, key)
		if (key == KEY_BACK) then
			return network.Pop(session)
		elseif (key == KEY_ENTER) then
			network.Pop(session)
			state.Do(session)
		end
	end,
}

local function Confirm(session, title, text, verb, Do)
	network.Push(session, "confirm", {title = title, text = text, verb = verb, Do = Do})
end

-- ------------------------------------------------------------------ personnel

--- Prints a new card for a record at a terminal, and files it. Returns the card, or nil and why not.
function network.PrintCard(session, record)
	local terminal = session.terminal

	if (!IsValid(terminal)) then
		return nil, "NO TERMINAL."
	end

	local by = network.By(session)
	local card = network.IssueCard(record, session.record)

	-- out of the slot at the front, onto whatever is below it
	ix.item.Spawn("cid", terminal:GetPos() + terminal:GetForward() * 16 + terminal:GetUp() * 36, nil,
		terminal:GetAngles(), network.CardData(card))
	terminal:EmitSound("buttons/combine_button1.wav", 60)

	network.AddEntry(record, "system", 0, "CARD " .. card.serial .. " ISSUED.", by)
	network.Audit(by, "card issued", record, "CARD " .. card.serial .. " ISSUED ON " .. network.Describe(record))

	return card
end

local function CardLine(card)
	local issuer = card.issuer != 0 and network.GetRecord(card.issuer)

	return {
		text = string.format("%-9s  %-7s  %-7s  %-7s  %s", card.serial, string.upper(card.state),
			card.pin == "" and "NO PIN" or "PIN SET", card.tries > 0 and (card.tries .. " WRONG") or "",
			issuer and network.Describe(issuer) or "THE NETWORK"),
		style = card.state == "active" and NORMAL or (card.state == "held" and ALERT or DIM),
		card = card,
	}
end

-- The cards that can still be worked on come first, newest first, so opening a record chooses its newest live
-- card; the revoked ones, its history, follow.
local function CardLines(record)
	local live, revoked = {}, {}

	for _, card in ipairs(network.GetCards(record)) do
		local lines = card.state == "revoked" and revoked or live

		lines[#lines + 1] = CardLine(card)
	end

	for _, line in ipairs(revoked) do
		live[#live + 1] = line
	end

	return live
end

-- Whether the operator may still do what they asked to the record, saying why not if they may not.
local function MayWrite(session, record)
	if (network.CanWrite(session.record, record)) then
		return true
	end

	network.Say(session, "RECORD RESTRICTED.", ALERT)
end

network.pages.personnel = {
	Draw = function(session, state, screen)
		local record = state.record
		local cards = CardLines(record)

		network.Title(screen, "PERSONNEL: " .. network.Describe(record))
		screen:Text(2, TOP + 1, "CLEARANCE " .. network.clearanceNames[record.clearance], BRIGHT)
		screen:Right(TOP + 1, "POSTED AS " .. network.clearanceNames[record.post], DIM)

		local bWrite = network.CanWrite(session.record, record)

		if (bWrite and #cards > 0) then
			screen:Text(2, TOP + 2, "CARDS: [UP/DN] CHOOSE  [P] CLEAR ITS PIN  [R] REVOKE IT", DIM)
		end

		screen:Text(2, TOP + 3, string.format("  %-9s  %-7s  %-7s  %-7s  %s", "CARD", "STATE", "PIN", "TRIES", "ISSUED BY"),
			DIM)

		if (#cards == 0) then
			screen:Text(4, TOP + 4, "NO CARDS ISSUED.", DIM)
		else
			network.DrawList(screen, state, cards, TOP + 4, BOTTOM - TOP - 3)
		end

		if (bWrite) then
			network.Hints(screen, "[C] CLEARANCE  [I] ISSUE A CARD  [BKSP] BACK")
		else
			network.Hints(screen, "[UP/DN] CHOOSE   [BKSP] BACK")
		end
	end,
	Key = function(session, state, key, char)
		local record = state.record
		local cards = CardLines(record)

		if (key == KEY_BACK) then
			return network.Pop(session)
		elseif (key != KEY_CHAR) then
			return network.ListKey(state, cards, key, char, BOTTOM - TOP - 3)
		elseif (!network.CanWrite(session.record, record)) then
			return
		end

		char = char:lower()

		local chosen = cards[state.sel or 1]
		local card = chosen and chosen.card

		if (char == "c") then
			network.Push(session, "clearance", {record = record, sel = record.clearance + 1})
		elseif (char == "i") then
			Confirm(session, "ISSUE A CARD", "ISSUE A NEW CARD ON " .. network.Describe(record) .. "?\nIT IS PRINTED AT "
				.. "THIS TERMINAL, AND ASKS WHOEVER USES IT FIRST TO CHOOSE ITS PIN.", "ISSUE", function()
				if (!MayWrite(session, record)) then
					return
				end

				local printed, why = network.PrintCard(session, record)

				network.Say(session, printed and ("CARD " .. printed.serial .. " PRINTED.") or why, !printed and ALERT or nil)
			end)
		elseif ((char == "p" or char == "r") and (!card or card.state == "revoked")) then
			network.Say(session, card and "THAT CARD IS REVOKED." or "NO CARD CHOSEN.", ALERT)
		elseif (char == "p" and card.pin == "" and card.state != "held") then
			network.Say(session, "CARD " .. card.serial .. " HAS NO PIN TO CLEAR.")
		elseif (char == "p") then
			Confirm(session, "CLEAR A PIN", "CLEAR THE PIN ON CARD " .. card.serial .. "?\nWHOEVER HOLDS IT CHOOSES A NEW "
				.. "ONE AT THE NEXT TERMINAL" .. (card.state == "held" and ", AND THE CARD IS RELEASED." or "."), "CLEAR",
				function()
					if (!MayWrite(session, record) or card.state == "revoked") then
						return
					end

					local by = network.By(session)

					network.ResetPIN(card)
					network.AddEntry(record, "system", 0, "PIN CLEARED ON CARD " .. card.serial .. ".", by)
					network.Audit(by, "pin cleared", record, "PIN CLEARED ON CARD " .. card.serial .. " (" .. network.Describe(record) .. ")")
					network.Say(session, "PIN CLEARED ON CARD " .. card.serial .. ".")
				end)
		elseif (char == "r") then
			Confirm(session, "REVOKE A CARD", "REVOKE CARD " .. card.serial .. " FOR GOOD?\nIT WILL OPEN NOTHING AGAIN, AND "
				.. "WHEREVER IT IS PRESENTED IS REPORTED.", "REVOKE", function()
				if (!MayWrite(session, record)) then
					return
				end

				local by = network.By(session)

				if (network.RevokeCard(card)) then
					network.AddEntry(record, "system", 0, "CARD " .. card.serial .. " REVOKED.", by)
					network.Audit(by, "card revoked", record, "CARD " .. card.serial .. " (" .. network.Describe(record) .. ") REVOKED")
				end

				-- it moves down among the revoked: it stays the card chosen, so the next key isn't on another
				for i, line in ipairs(CardLines(record)) do
					if (line.card == card) then
						state.sel = i
						break
					end
				end

				network.Say(session, "CARD " .. card.serial .. " REVOKED.")
			end)
		end
	end,
}

-- Setting a record's clearance: any level below the operator's own.
network.pages.clearance = {
	Draw = function(session, state, screen)
		network.Title(screen, "CLEARANCE OF " .. network.Describe(state.record))

		local items = {}

		for level = network.NONE, session.record.clearance - 1 do
			items[#items + 1] = {text = (level + 1) .. "  " .. network.clearanceNames[level]
				.. (level == state.record.clearance and "  (NOW)" or "")}
		end

		network.DrawList(screen, state, items, TOP + 2, #items)
		network.Hints(screen, "[1-" .. #items .. "/ENTER] SET   [BKSP] BACK")
	end,
	Key = function(session, state, key, char)
		if (key == KEY_BACK) then
			return network.Pop(session)
		end

		local levels = {}

		for level = network.NONE, session.record.clearance - 1 do
			levels[#levels + 1] = level
		end

		local level = network.ListKey(state, levels, key, char, #levels, true)
		local record = state.record

		if (!level) then
			return
		end

		network.Pop(session)

		if (!MayWrite(session, record) or level >= session.record.clearance) then
			return
		end

		local by = network.By(session)

		if (network.SetClearance(record, level, by)) then
			network.Audit(by, "clearance set", record, "CLEARANCE " .. network.clearanceNames[level] .. " ON "
				.. network.Describe(record))
		end

		network.Say(session, "CLEARANCE: " .. network.clearanceNames[level] .. ".")
	end,
}

network.RegisterApp({
	id = "personnel", name = "PERSONNEL", clearance = network.UNIT, order = 30,
	Open = function(session)
		network.Push(session, "search", {title = "PERSONNEL: FIND A RECORD", input = "", opens = "personnel", shows = "clearance"})
	end,
})

-- ------------------------------------------------------------------ the access log

-- Whether the operator may see an event: the network's own, their own, or done by a record below them.
local function MaySee(viewer, event)
	if (event.record == 0 or event.record == viewer.id) then
		return true
	end

	local record = network.GetRecord(event.record)

	return !record or record.clearance < viewer.clearance
end

-- A record as a log row names it, in 12 columns: its number and surname (the number says who, the surname
-- helps the eye), or else its name, which loses its front when it's too long, a part at a time, since a
-- name's end tells it apart (MPF-RCT.14142 is RCT.14142).
local function Short(record)
	local name = string.upper(record.name)

	if (record.number != "") then
		return ("#" .. record.number .. " " .. (name:match("(%S+)$") or "")):sub(1, 12)
	end

	while (#name > 12) do
		local rest = name:match("^[^%s%-%.:]*[%s%-%.:]+(.+)$")

		if (!rest) then
			return name:sub(-12)
		end

		name = rest
	end

	return name
end

-- The log's columns: when, where, who, what, and on whom (when that isn't who did it). A row fills the list's
-- width exactly (58 columns); the event's page has it all.
local LOG_ROW = "%-11s %-6s %-12s %-13s %s"

local function EventLine(event)
	local who = event.record != 0 and network.GetRecord(event.record)
	local subject = event.subject != 0 and event.subject != event.record and network.GetRecord(event.subject)

	return {
		text = string.format(LOG_ROW, event.stamp:sub(6, 16), event.node:sub(1, 6),
			who and Short(who) or (event.card != "" and event.card or "-"), string.upper(event.action):sub(1, 13),
			subject and Short(subject) or ""),
		style = event.flagged and ALERT or nil,
		event = event,
	}
end

-- Reads the log for the page's filter. Read again (`bAgain`: coming back to it from one of its events) it
-- takes in what happened since, keeps the event that was chosen, and isn't logged as a second reading.
local function LoadLog(session, state, bAgain)
	local filter = string.Trim(state.input or "")
	local viewer = session.record
	local chosen = bAgain and state.events and state.events[state.sel or 1]
	local chosenID = chosen and chosen.event.id

	state.bDirty = false

	if (!bAgain) then
		state.events, state.sel, state.top = nil, 1, 1

		network.Audit(network.By(session), "log read", nil, "ACCESS LOG" .. (filter != "" and (" FOR " .. string.upper(filter)) or ""))
	end

	network.QueryAudit(filter, 200, function(events)
		local lines = {}

		for _, event in ipairs(events) do
			if (MaySee(viewer, event) and #lines < 100) then
				lines[#lines + 1] = EventLine(event)

				if (event.id == chosenID) then
					state.sel = #lines
				end
			end
		end

		state.events = lines

		if (network.Page(session).state == state) then
			network.Render(session)
		end
	end)
end

network.pages.audit = {
	Draw = function(session, state, screen)
		network.Title(screen, "ACCESS LOG")
		screen:Text(2, TOP + 1, "NUMBER, CARD OR NODE:", DIM)
		screen:Text(24, TOP + 1, ">", BRIGHT)
		network.DrawInput(screen, state, 26, TOP + 1, 20, 20)

		if (!state.events) then
			screen:Text(2, TOP + 3, "RETRIEVING...", DIM)
		elseif (#state.events == 0) then
			screen:Text(2, TOP + 3, "NOTHING LOGGED.", DIM)
		else
			screen:Text(2, TOP + 2, "  " .. string.format(LOG_ROW, "WHEN", "NODE", "BY", "ACTION", "ON"), DIM)
			network.DrawList(screen, state, state.events, TOP + 3, BOTTOM - TOP - 2)
		end

		network.InputHints(screen, state, "[TYPE] FILTER", "[ENTER] FIND/OPEN")
	end,
	Key = function(session, state, key, char)
		if (state.events and #state.events > 0 and (key == KEY_UP or key == KEY_DOWN or key == KEY_PAGEUP
			or key == KEY_PAGEDOWN)) then
			return network.ListKey(state, state.events, key, char, BOTTOM - TOP - 2)
		end

		local result = network.InputKey(state, key, char, 20)

		if (result == "back") then
			return network.Pop(session)
		elseif (result != "submit") then
			return
		end

		if (state.bDirty or !state.events) then
			return LoadLog(session, state)
		end

		local chosen = state.events[state.sel or 1]

		if (chosen) then
			network.Push(session, "auditevent", {event = chosen.event})
		end
	end,
}

-- One event, all of it.
network.pages.auditevent = {
	Draw = function(session, state, screen)
		local event = state.event
		local who = event.record != 0 and network.GetRecord(event.record)
		local subject = event.subject != 0 and network.GetRecord(event.subject)
		local rows = {
			{"WHEN", event.stamp},
			{"WHERE", event.node .. (event.place != "" and ("  " .. string.upper(event.place)) or "")},
			{"CARD", event.card != "" and event.card or "-"},
			{"BY", who and network.Describe(who) or "-"},
			{"ACTION", string.upper(event.action) .. (event.flagged and "  (REPORTED)" or "")},
			{"ON", subject and network.Describe(subject) or "-"},
		}

		network.Title(screen, "ACCESS LOG: EVENT")

		for i, row in ipairs(rows) do
			screen:Text(2, TOP + 1 + i, row[1], DIM)
			screen:Text(10, TOP + 1 + i, row[2], i == 5 and event.flagged and ALERT or BRIGHT)
		end

		for i, line in ipairs(network.Wrap(event.detail, COLS - 11)) do
			if (TOP + 8 + i > BOTTOM) then
				break
			end

			screen:Text(10, TOP + 8 + i, line, NORMAL)
		end

		network.Hints(screen, "[BKSP] BACK")
	end,
	Key = function(session, state, key)
		if (key != KEY_BACK) then
			return
		end

		network.Pop(session)

		local below = network.Page(session)

		if (below.page == "audit") then
			LoadLog(session, below.state, true)
		end
	end,
}

network.RegisterApp({
	id = "audit", name = "ACCESS LOG", clearance = network.COMMAND, order = 40,
	Open = function(session)
		local state = {input = ""}

		network.Push(session, "audit", state)
		LoadLog(session, state)
	end,
})
