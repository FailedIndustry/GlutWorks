local datanet = ix.datanet

-- A console: the session of a device with a screen. Who stands at it (the operator) and what it shows (a stack of
-- pages) are kept here; the screen is composed as text and sent to everyone near enough to read it. Adapted from
-- Oebelysk's terminal (#73), made to serve any device with a screen.

util.AddNetworkString("ixDatanetScreen")
util.AddNetworkString("ixDatanetScreenWant")
util.AddNetworkString("ixDatanetKey")

datanet.sessions = datanet.sessions or {}
datanet.pages = datanet.pages or {}
datanet.apps = datanet.apps or {}

-- Seconds a session waits, with nobody at it, before it forgets where it was; and with someone at it pressing
-- nothing.
datanet.idleReset = 60
datanet.keyReset = 300

local COLS, ROWS = datanet.COLS, datanet.ROWS

--- The page a session starts on, and goes back to when it's reset: the main menu, or (on a device that belongs to a
--- realm, layer 3) the page asking for a card.
datanet.rootPage = datanet.rootPage or "main"

function datanet.RootPage(session)
	if (datanet.LoginRoot) then
		return datanet.LoginRoot(session)
	end

	return datanet.rootPage
end

--- Registers a page: {Draw = function(session, state, screen), Key = function(session, state, key, char)}.
function datanet.RegisterPage(id, page)
	datanet.pages[id] = page
end

--- Adds an app to a console's main menu: {id, name, order, CanOpen = function(session) (nil: always),
--- Open = function(session)}.
function datanet.RegisterApp(app)
	for i, other in ipairs(datanet.apps) do
		if (other.id == app.id) then
			datanet.apps[i] = app
			table.sort(datanet.apps, function(a, b) return (a.order or 50) < (b.order or 50) end)
			return
		end
	end

	datanet.apps[#datanet.apps + 1] = app
	table.sort(datanet.apps, function(a, b) return (a.order or 50) < (b.order or 50) end)
end

--- The apps a session may open, in order.
function datanet.AppsFor(session)
	local list = {}

	for _, app in ipairs(datanet.apps) do
		if (!app.CanOpen or app.CanOpen(session)) then
			list[#list + 1] = app
		end
	end

	return list
end

-- ------------------------------------------------------------------ sessions and pages

--- A device's session, made the first time it's asked for.
function datanet.GetSession(device)
	local session = datanet.sessions[device]

	if (!session) then
		session = {device = device}
		session.stack = {{page = datanet.RootPage(session), state = {}}}
		datanet.sessions[device] = session
	end

	return session
end

function datanet.Page(session)
	return session.stack[#session.stack]
end

function datanet.Push(session, page, state)
	session.stack[#session.stack + 1] = {page = page, state = state or {}}
end

function datanet.Pop(session)
	if (#session.stack > 1) then
		session.stack[#session.stack] = nil
	end
end

--- Back to the session's first page, forgetting the rest.
function datanet.Reset(session)
	session.stack = {{page = datanet.RootPage(session), state = {}}}

	hook.Run("DatanetSessionReset", session)
end

--- Says one line on the screen's message row until the next key.
function datanet.Say(session, text, style)
	session.message = text
	session.messageStyle = style or datanet.STYLE_BRIGHT
end

-- ------------------------------------------------------------------ drawing and sending

--- What a screen's bar names on its left: the realm the device answers to (layer 3), or the plain network.
function datanet.BarName(session)
	return session.barName or "DATANET"
end

local function Compose(session)
	local screen = datanet.NewScreen()
	local current = datanet.Page(session)
	local page = datanet.pages[current.page] or datanet.pages[datanet.rootPage]
	local device = session.device
	local place = datanet.Place(device)

	-- the bar: whose network, which node and where, the time
	screen:Bar(1, datanet.STYLE_INVERSE)
	screen:Text(2, 1, datanet.Clean(datanet.BarName(session), 20), datanet.STYLE_INVERSE)
	screen:Center(1, datanet.NodeID(device) .. (place != "" and ("  " .. datanet.Clean(place, 20)) or ""),
		datanet.STYLE_INVERSE)
	screen:Right(1, ix.date.GetFormatted("%d.%m.%Y %H:%M"), datanet.STYLE_INVERSE)

	-- the second row: who works it (layer 3), else how it's linked
	if (session.whoLine) then
		screen:Text(2, 2, datanet.Clean(session.whoLine, 40), datanet.STYLE_DIM)
	end

	local members = #datanet.SegmentMembers(device)

	screen:Right(2, members <= 1 and "NO LINK" or ("SEGMENT " .. members .. " NODES"),
		members <= 1 and datanet.STYLE_ALERT or datanet.STYLE_DIM)

	if (page) then
		page.Draw(session, current.state, screen)
	end

	if (session.message) then
		screen:Text(2, ROWS - 1, datanet.Clean(session.message, COLS - 2), session.messageStyle)
	end

	return screen
end

datanet.Compose = Compose

--- A point a hand's width in front of a device's glass, where whoever can read it sees from: always in the open
--- air, where its origin can sit inside the wall or floor it was set against.
function datanet.ScreenFront(device)
	local corners = datanet.screenModels[device:GetModel()]

	if (!corners) then
		return device:WorldSpaceCenter()
	end

	local tl, tr, bl = corners[1], corners[2], corners[4]
	local centre = (corners[1] + corners[2] + corners[3] + corners[4]) / 4

	return device:LocalToWorld(centre + (bl - tl):Cross(tr - tl):GetNormalized() * 8)
end

function datanet.SendScreen(device, receivers)
	local screen = device.ixScreen

	net.Start("ixDatanetScreen")
		net.WriteEntity(device)
		net.WriteUInt(#screen.data, 16)
		net.WriteData(screen.data, #screen.data)
		net.WriteUInt(screen.cursorX, 7)
		net.WriteUInt(screen.cursorY, 5)
	net.Send(receivers)
end

--- Redraws a device's screen and sends it to everyone near enough to read it.
function datanet.Render(session)
	local device = session.device

	session.bStale = nil

	if (!IsValid(device)) then
		return
	end

	session.minute = ix.date.GetFormatted("%H:%M")

	local screen = Compose(session)
	local text, cursorX, cursorY = screen:Encode()

	device.ixScreen = {data = util.Compress(text) or "", cursorX = cursorX, cursorY = cursorY, text = text}

	local filter = RecipientFilter()

	filter:AddPVS(datanet.ScreenFront(device))

	for _, client in ipairs(filter:GetPlayers()) do
		if (client:GetPos():DistToSqr(device:GetPos()) > datanet.readRange ^ 2) then
			filter:RemovePlayer(client)
		end
	end

	if (filter:GetCount() > 0) then
		datanet.SendScreen(device, filter)
	end
end

--- A device's screen as plain rows of text, for checks and the harness.
function datanet.ScreenRows(device)
	if (!device.ixScreen) then
		datanet.Render(datanet.GetSession(device))
	end

	return datanet.ScreenText(device.ixScreen.text)
end

--- Draws again, at the end of the tick, every screen showing something that may have changed: what the network
--- did reaches every console, once however many things changed.
function datanet.RenderAll()
	for _, session in pairs(datanet.sessions) do
		session.bStale = true
	end

	timer.Create("ixDatanetStale", 0, 1, datanet.RenderStale)
end

function datanet.RenderStale()
	for device, session in pairs(datanet.sessions) do
		if (!IsValid(device)) then
			datanet.sessions[device] = nil
		elseif (session.bStale) then
			hook.Run("DatanetSessionRecheck", session)
			datanet.Render(session)
		end
	end
end

hook.Add("DatanetTopologyChanged", "ixDatanetConsoles", function()
	datanet.RenderAll()
end)

-- A client that comes near a device with a screen asks for what's on it.
net.Receive("ixDatanetScreenWant", function(_, client)
	local device = net.ReadEntity()
	local spec = datanet.KindOf(device)

	if (!spec or !spec.screen or client:GetPos():DistToSqr(device:GetPos()) > datanet.readRange ^ 2) then
		return
	end

	client.ixDatanetWants = client.ixDatanetWants or {}

	if ((client.ixDatanetWants[device] or 0) > CurTime()) then
		return
	end

	client.ixDatanetWants[device] = CurTime() + 1

	if (!device.ixScreen) then
		datanet.Render(datanet.GetSession(device))
	else
		datanet.SendScreen(device, client)
	end
end)

-- ------------------------------------------------------------------ the operator

local function CanWork(client, device)
	return IsValid(client) and client:Alive() and client:GetCharacter() != nil and IsValid(device)
		and client:GetPos():DistToSqr(device:GetPos()) <= (datanet.workRange * 1.6) ^ 2
		and !client:IsRestricted() and !IsValid(client.ixRagdoll)
end

datanet.CanWork = CanWork

--- A player steps up to a device's screen (Use). Refused while someone else is at it, or while it's broken.
function datanet.Operate(device, client)
	local session = datanet.GetSession(device)

	if (datanet.IsBroken(device)) then
		client:Notify("Its screen is dead.")
		return
	end

	if (IsValid(session.operator) and session.operator != client and CanWork(session.operator, device)) then
		client:Notify("Someone is using that.")
		return
	end

	session.operator = client
	session.lastKey = CurTime()
	session.leftAt = nil
	device:SetNWEntity("ixOperator", client)
	device:EmitSound("buttons/combine_button1.wav", 55, 110)

	hook.Run("DatanetOperatorChanged", session, client)

	datanet.Render(session)
end

--- The operator steps away. The session stays where it was for a while.
function datanet.StepAway(session)
	if (IsValid(session.device)) then
		session.device:SetNWEntity("ixOperator", NULL)
	end

	session.operator = nil
	session.leftAt = CurTime()

	hook.Run("DatanetOperatorChanged", session, nil)
end

--- Takes one key at a session as its operator pressed it, then draws the screen again.
function datanet.PressKey(session, key, letters, presses)
	session.lastKey = CurTime()
	session.message = nil

	if (IsValid(session.device)) then
		session.device:EmitSound("buttons/lightswitch2.wav", 40, math.random(150, 170), 0.35)
	end

	-- a session may be ended by something that changed under it (a card revoked, layer 3)
	if (hook.Run("DatanetBeforeKey", session) == false) then
		datanet.Render(session)
		return
	end

	-- letters typed together are taken one by one, and a key struck again in between is pressed as often, each
	-- by whatever page the one before left
	for i = 1, letters and #letters or presses or 1 do
		local current = datanet.Page(session)
		local page = datanet.pages[current.page] or datanet.pages[datanet.rootPage]

		page.Key(session, current.state, key, letters and letters:sub(i, i))
	end

	datanet.Render(session)
end

net.Receive("ixDatanetKey", function(_, client)
	local device = net.ReadEntity()
	local key = net.ReadUInt(4)
	local letters, presses

	if (key == datanet.KEY_CHAR) then
		letters = net.ReadString():sub(1, datanet.keyLetters)
	else
		presses = math.Clamp(net.ReadUInt(5) or 1, 1, datanet.keyRun)
	end

	local session = IsValid(device) and datanet.sessions[device]

	if (!session or session.operator != client) then
		return
	end

	-- a person types at most so fast
	local now = CurTime()
	local window = client.ixDatanetKeyWindow or {at = now, count = 0}

	client.ixDatanetKeyWindow = window

	if (now - window.at > 1) then
		window.at, window.count = now, 0
	end

	window.count = window.count + 1

	if (window.count > datanet.keyRate) then
		return
	end

	if (key == datanet.KEY_LEAVE or !CanWork(client, device) or datanet.IsBroken(device)) then
		datanet.StepAway(session)
		return
	end

	if (letters) then
		letters = letters:gsub("[^\32-\126]", "")

		if (letters == "") then
			return
		end
	end

	datanet.PressKey(session, key, letters, presses)
end)

-- Operators who walked off, sessions left alone, devices gone, clocks a minute on.
timer.Create("ixDatanetSessions", 1, 0, function()
	local now = CurTime()
	local minute = ix.date.GetFormatted("%H:%M")

	for device, session in pairs(datanet.sessions) do
		if (!IsValid(device)) then
			datanet.sessions[device] = nil
		else
			if (session.operator and (!CanWork(session.operator, device) or datanet.IsBroken(device))) then
				datanet.StepAway(session)
			end

			local bIdle = !session.operator and session.leftAt and now - session.leftAt > datanet.idleReset
			local bAsleep = session.operator and now - (session.lastKey or now) > datanet.keyReset

			if ((bIdle or bAsleep) and (#session.stack > 1 or session.stack[1].page != datanet.RootPage(session)
				or hook.Run("DatanetSessionIdle", session) == true)) then
				if (bAsleep) then
					datanet.StepAway(session)
				end

				session.leftAt = nil
				datanet.Reset(session)
				datanet.Render(session)
			elseif (session.minute != minute) then
				datanet.Render(session)
			end
		end
	end
end)
