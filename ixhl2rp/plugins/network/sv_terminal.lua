local network = ix.network

-- A terminal's session: who stands at it (the operator) and who it's logged in as, which aren't always
-- the same person. Stepping away leaves the session logged in for `idleLogout` seconds, for whoever steps
-- up next. The screen is composed here as text and sent to everyone near enough to read it.
network.sessions = network.sessions or {}
network.pages = network.pages or {}
network.apps = network.apps or {}

network.idleLogout = 60
network.keyLogout = 300

local COLS, ROWS = network.COLS, network.ROWS

-- ------------------------------------------------------------------ the screen

local SCREEN = {}
SCREEN.__index = SCREEN

function network.NewScreen()
	local screen = setmetatable({chars = {}, styles = {}}, SCREEN)

	for y = 1, ROWS do
		screen.chars[y], screen.styles[y] = {}, {}

		for x = 1, COLS do
			screen.chars[y][x], screen.styles[y][x] = " ", network.STYLE_NORMAL
		end
	end

	return screen
end

--- Writes text from column x of row y (both from 1), clipped at the edge.
function SCREEN:Text(x, y, text, style)
	local row, styles = self.chars[y], self.styles[y]

	if (!row) then
		return
	end

	text = tostring(text)
	style = style or network.STYLE_NORMAL

	for i = 1, #text do
		local column = x + i - 1

		if (column >= 1 and column <= COLS) then
			row[column] = text:sub(i, i)
			styles[column] = style
		end
	end
end

function SCREEN:Right(y, text, style, margin)
	self:Text(COLS - (margin or 1) - #tostring(text) + 1, y, text, style)
end

function SCREEN:Center(y, text, style)
	self:Text(math.floor((COLS - #tostring(text)) / 2) + 1, y, text, style)
end

--- Gives a whole row a style (a bar), keeping its text.
function SCREEN:Bar(y, style)
	for x = 1, COLS do
		self.styles[y][x] = style
	end
end

function SCREEN:Cursor(x, y)
	self.cursorX, self.cursorY = x, y
end

--- Wraps text to `width` columns, at spaces where it can. Returns the lines.
function network.Wrap(text, width)
	local lines = {}

	text = tostring(text or "")

	while (#text > width) do
		local cut = width

		for i = width + 1, math.floor(width * 0.6), -1 do
			if (text:sub(i, i) == " ") then
				cut = i - 1
				break
			end
		end

		lines[#lines + 1] = text:sub(1, cut)
		text = string.TrimLeft(text:sub(cut + 1))
	end

	lines[#lines + 1] = text

	return lines
end

--- The screen as it's sent: rows joined by newlines, with a style byte (1 + style) wherever the style
-- changes, then the cursor.
function SCREEN:Encode()
	local rows = {}

	for y = 1, ROWS do
		local out, current = {}, -1

		for x = 1, COLS do
			local style = self.styles[y][x]

			if (style != current) then
				out[#out + 1] = string.char(1 + style)
				current = style
			end

			out[#out + 1] = self.chars[y][x]
		end

		rows[y] = table.concat(out)
	end

	return table.concat(rows, "\n"), self.cursorX or 0, self.cursorY or 0
end

-- ------------------------------------------------------------------ sessions and pages

--- A terminal's session, made the first time it's asked for.
function network.GetSession(terminal)
	local session = network.sessions[terminal]

	if (!session) then
		session = {terminal = terminal, stack = {{page = "idle", state = {}}}}
		network.sessions[terminal] = session
	end

	session.node = network.Node(terminal, "T")

	return session
end

--- Who a session acts as, for entries and the audit log.
function network.By(session)
	return {record = session.record, card = session.card and session.card.serial or "", node = session.node}
end

function network.Page(session)
	return session.stack[#session.stack]
end

function network.Push(session, page, state)
	session.stack[#session.stack + 1] = {page = page, state = state or {}}
end

function network.Pop(session)
	if (#session.stack > 1) then
		session.stack[#session.stack] = nil
	end
end

--- Says one line on the screen's message row until the next key.
function network.Say(session, text, style)
	session.message = text
	session.messageStyle = style or network.STYLE_BRIGHT
end

--- Logs a session in as a card's record, at the main menu.
function network.LogIn(session, card, record)
	session.card, session.record, session.bAuthed = card, record, true
	session.clearance = record.clearance
	session.stack = {{page = "main", state = {}}}

	network.Audit(network.By(session), "login", record, "LOGIN")
end

--- Logs a session out, back to the screen asking for a card.
function network.LogOut(session, why)
	if (session.bAuthed) then
		network.Audit(network.By(session), "logout", session.record, why or "LOGOUT")
	end

	session.card, session.record, session.bAuthed = nil, nil, false
	session.stack = {{page = "idle", state = {}}}
end

--- Adds an application to the main menu: {id, name, clearance, page, order}.
function network.RegisterApp(app)
	for i, other in ipairs(network.apps) do
		if (other.id == app.id) then
			network.apps[i] = app
			return
		end
	end

	network.apps[#network.apps + 1] = app
	table.sort(network.apps, function(a, b) return (a.order or 50) < (b.order or 50) end)
end

-- ------------------------------------------------------------------ drawing and sending

local function Compose(session)
	local screen = network.NewScreen()
	local current = network.Page(session)
	local page = network.pages[current.page] or network.pages.idle

	-- the bar: the network, the terminal, the time
	screen:Bar(1, network.STYLE_INVERSE)
	screen:Text(2, 1, "CIVIL DATANET", network.STYLE_INVERSE)
	screen:Center(1, session.node.id .. (session.node.place != "" and ("  " .. string.upper(session.node.place)) or ""),
		network.STYLE_INVERSE)
	screen:Right(1, ix.date.GetFormatted("%d.%m.%Y %H:%M"), network.STYLE_INVERSE)

	if (session.bAuthed and session.record) then
		screen:Text(2, 2, network.Describe(session.record), network.STYLE_DIM)
		screen:Right(2, "CLEARANCE " .. network.clearanceNames[session.record.clearance], network.STYLE_DIM)
	end

	page.Draw(session, current.state, screen)

	if (session.message) then
		screen:Text(2, ROWS - 1, network.Clean(session.message, COLS - 2), session.messageStyle)
	end

	return screen
end

--- A point a hand's width in front of a terminal's glass, where whoever can read it sees from: always in
--- the open air, where its origin can sit inside the wall or floor it was set against (and so see nothing).
function network.ScreenFront(terminal)
	local corners = network.screenModels[terminal:GetModel()]

	if (!corners) then
		return terminal:WorldSpaceCenter()
	end

	local tl, tr, bl = corners[1], corners[2], corners[4]
	local centre = (corners[1] + corners[2] + corners[3] + corners[4]) / 4

	return terminal:LocalToWorld(centre + (bl - tl):Cross(tr - tl):GetNormalized() * 8)
end

--- Redraws a terminal's screen and sends it to everyone near enough to read it.
function network.Render(session)
	local terminal = session.terminal

	session.bStale = nil

	if (!IsValid(terminal)) then
		return
	end

	session.minute = ix.date.GetFormatted("%H:%M")

	local text, cursorX, cursorY = Compose(session):Encode()
	local data = util.Compress(text) or ""

	terminal.ixScreen = {data = data, cursorX = cursorX, cursorY = cursorY}

	local filter = RecipientFilter()

	filter:AddPVS(network.ScreenFront(terminal))

	for _, client in ipairs(filter:GetPlayers()) do
		if (client:GetPos():DistToSqr(terminal:GetPos()) > network.readRange ^ 2) then
			filter:RemovePlayer(client)
		end
	end

	if (filter:GetCount() > 0) then
		network.SendScreen(terminal, filter)
	end
end

function network.SendScreen(terminal, receivers)
	local screen = terminal.ixScreen

	net.Start("ixNetworkScreen")
		net.WriteEntity(terminal)
		net.WriteUInt(#screen.data, 16)
		net.WriteData(screen.data, #screen.data)
		net.WriteUInt(screen.cursorX, 7)
		net.WriteUInt(screen.cursorY, 5)
	net.Send(receivers)
end

-- A client that comes near a terminal asks for what's on it.
net.Receive("ixNetworkScreenWant", function(_, client)
	local terminal = net.ReadEntity()

	if (!IsValid(terminal) or terminal:GetClass() != "ix_network_terminal"
		or client:GetPos():DistToSqr(terminal:GetPos()) > network.readRange ^ 2) then
		return
	end

	client.ixNetworkWants = client.ixNetworkWants or {}

	if ((client.ixNetworkWants[terminal] or 0) > CurTime()) then
		return
	end

	client.ixNetworkWants[terminal] = CurTime() + 1

	if (!terminal.ixScreen) then
		network.Render(network.GetSession(terminal))
	else
		network.SendScreen(terminal, client)
	end
end)

-- ------------------------------------------------------------------ the operator

local function CanWork(client, terminal)
	return IsValid(client) and client:Alive() and client:GetCharacter() != nil and IsValid(terminal)
		and client:GetPos():DistToSqr(terminal:GetPos()) <= (network.workRange * 1.6) ^ 2
		and !client:IsRestricted() and !IsValid(client.ixRagdoll)
end

--- A player steps up to a terminal (Use). Refused while someone else is at it.
function network.Operate(terminal, client)
	local session = network.GetSession(terminal)

	if (IsValid(session.operator) and session.operator != client and CanWork(session.operator, terminal)) then
		client:Notify("Someone is using that terminal.")
		return
	end

	session.operator = client
	session.lastKey = CurTime()
	session.leftAt = nil
	terminal:SetNWEntity("ixOperator", client)
	terminal:EmitSound("buttons/combine_button1.wav", 55, 110)

	network.Render(session)
end

--- The operator steps away. The session stays logged in for a while.
function network.StepAway(session)
	if (IsValid(session.terminal)) then
		session.terminal:SetNWEntity("ixOperator", NULL)
	end

	session.operator = nil
	session.leftAt = CurTime()
end

net.Receive("ixNetworkKey", function(_, client)
	local terminal = net.ReadEntity()
	local key = net.ReadUInt(4)
	local letters, presses

	if (key == network.KEY_CHAR) then
		letters = net.ReadString():sub(1, network.keyLetters)
	else
		presses = math.Clamp(net.ReadUInt(5) or 1, 1, network.keyRun)
	end

	local session = IsValid(terminal) and network.sessions[terminal]

	if (!session or session.operator != client) then
		return
	end

	-- a person types at most so fast
	local now = CurTime()
	local window = client.ixNetworkKeyWindow or {at = now, count = 0}

	client.ixNetworkKeyWindow = window

	if (now - window.at > 1) then
		window.at, window.count = now, 0
	end

	window.count = window.count + 1

	if (window.count > network.keyRate) then
		return
	end

	if (key == network.KEY_LEAVE) then
		network.StepAway(session)
		return
	end

	if (!CanWork(client, terminal)) then
		network.StepAway(session)
		return
	end

	if (letters) then
		letters = letters:gsub("[^\32-\126]", "")

		if (letters == "") then
			return
		end
	end

	session.lastKey = now
	session.message = nil

	terminal:EmitSound("buttons/lightswitch2.wav", 40, math.random(150, 170), 0.35)

	-- a card revoked or held while it's logged in is logged out at the next key
	if (session.bAuthed and (!session.card or session.card.state != "active")) then
		network.LogOut(session, "CARD " .. string.upper(session.card and session.card.state or "gone"))
		network.Say(session, "THIS CARD IS NO LONGER VALID. SESSION ENDED.", network.STYLE_ALERT)
		network.Render(session)

		return
	end

	-- letters typed together are taken one by one, and a key struck again in between is pressed as often,
	-- each by whatever page the one before left
	for i = 1, letters and #letters or presses do
		local current = network.Page(session)
		local page = network.pages[current.page] or network.pages.idle

		page.Key(session, current.state, key, letters and letters:sub(i, i))
	end

	network.Render(session)
end)

-- ------------------------------------------------------------------ records changing under a screen

-- What a session may no longer show once a record changed: the pages above the main menu when its own
-- clearance fell (what they opened was opened at the old one), and any open record it can't read now.
local function Recheck(session)
	if (!session.bAuthed or !session.record) then
		return
	end

	local lowered = session.record.clearance < (session.clearance or session.record.clearance)

	session.clearance = session.record.clearance

	if (lowered) then
		session.stack = {{page = "main", state = {}}}
		network.Say(session, "CLEARANCE NOW " .. network.clearanceNames[session.clearance] .. ".", network.STYLE_ALERT)

		return
	end

	-- the main menu, at the bottom, opens nothing itself
	for i = 2, #session.stack do
		local entry = session.stack[i]

		if (entry.state.record and !network.CanRead(session.record, entry.state.record)) then
			for j = #session.stack, i, -1 do
				session.stack[j] = nil
			end

			network.Say(session, "RECORD RESTRICTED.", network.STYLE_ALERT)

			return
		end
	end
end

--- Draws again the screens a change left behind, once whatever changed them is done.
function network.RenderStale()
	for _, session in pairs(network.sessions) do
		if (session.bStale) then
			Recheck(session)
			network.Render(session)
		end
	end
end

--- A record changed (saved): every screen logged in is drawn again at the end of the tick, so one showing
--- it (its menu, its head, the record open on it) never shows it as it was. A key's own change is drawn
--- with the key, and a screen is drawn once however many records changed.
function network.RecordChanged(record)
	local bAny = false

	for _, session in pairs(network.sessions) do
		if (session.bAuthed) then
			session.bStale, bAny = true, true
		end
	end

	if (bAny) then
		timer.Create("ixNetworkStale", 0, 1, network.RenderStale)
	end
end

-- Operators who walked off, sessions left logged in, terminals removed, clocks a minute on.
timer.Create("ixNetworkSessions", 1, 0, function()
	local now = CurTime()
	local minute = ix.date.GetFormatted("%H:%M")

	for terminal, session in pairs(network.sessions) do
		if (!IsValid(terminal)) then
			network.sessions[terminal] = nil
		else
			if (session.operator and !CanWork(session.operator, terminal)) then
				network.StepAway(session)
			end

			if (session.bAuthed) then
				if (!session.operator and session.leftAt and now - session.leftAt > network.idleLogout) then
					network.LogOut(session, "TIMED OUT")
					network.Render(session)
				elseif (session.operator and now - (session.lastKey or now) > network.keyLogout) then
					network.LogOut(session, "TIMED OUT")
					network.StepAway(session)
					network.Render(session)
				end
			elseif (!session.operator and #session.stack > 1) then
				-- someone walked off halfway through logging in: start over
				session.stack = {{page = "idle", state = {}}}
				network.Render(session)
			end

			if (session.minute != minute) then
				network.Render(session)
			end
		end
	end
end)
