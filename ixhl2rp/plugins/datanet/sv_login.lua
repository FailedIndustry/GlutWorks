local datanet = ix.datanet

-- Logging in at a console. A device that belongs to a realm asks for a card first, then its PIN; what the session
-- may do after is what the card's certificate grants, checked at this device with what it knows. A device no
-- authority has claimed asks for nothing. The PIN pad on the glass lights the key pressed, so whoever reads the
-- screen over your shoulder can read that too.
local NORMAL, BRIGHT, DIM = datanet.STYLE_NORMAL, datanet.STYLE_BRIGHT, datanet.STYLE_DIM
local INVERSE, ALERT = datanet.STYLE_INVERSE, datanet.STYLE_ALERT
local KEY_BACK, KEY_CHAR = datanet.KEY_BACK, datanet.KEY_CHAR
local TOP, BOTTOM = datanet.TOP, datanet.BOTTOM

datanet.pinLength = 4
datanet.pinTries = 3

--- Whether a device asks who you are: it belongs to a realm.
function datanet.IsClaimed(entity)
	return datanet.DeviceRealm(entity) != ""
end

function datanet.LoginRoot(session)
	return IsValid(session.device) and datanet.IsClaimed(session.device) and "idle" or "main"
end

--- Whether a session may do what a scope names: anything on a device no authority claimed; otherwise what its
--- card grants.
function datanet.SessionHas(session, scope)
	if (!IsValid(session.device) or !datanet.IsClaimed(session.device)) then
		return true
	end

	return session.cert != nil and datanet.HasScope(session.cert.scopes, scope)
end

--- Who a session acts as, for the audit log.
function datanet.By(session)
	if (session.cert) then
		return {name = session.whoName or "", card = session.cert.serial or ""}
	end

	local character = IsValid(session.operator) and session.operator:GetCharacter()

	return {name = character and character:GetName() or "", card = ""}
end

-- The main menu lists only what the card grants.
local AppsFor = datanet.AppsFor

function datanet.AppsFor(session)
	local list = {}

	for _, app in ipairs(AppsFor(session)) do
		if (!app.scope or datanet.SessionHas(session, app.scope)) then
			list[#list + 1] = app
		end
	end

	return list
end

-- Apps need what they show: the network's own pages need `net.read`, and posting a notice its write scope.
local function Gate(id, scope)
	for _, app in ipairs(datanet.apps) do
		if (app.id == id) then
			app.scope = scope
		end
	end
end

Gate("network", "net.read")
Gate("node", "net.read")
Gate("data", "net.read")
Gate("stick", "net.read")
Gate("notices", "login")

datanet.datasets.notices.write = "notices.post"

-- ------------------------------------------------------------------ logging in and out

local function Bar(session)
	local device = session.device

	session.barName = datanet.IsClaimed(device) and datanet.RealmName(datanet.DeviceRealm(device)) or "OPEN DATANET"
end

function datanet.LogIn(session, held)
	local cert = held.card.cert

	session.cert = cert
	session.chain = held.card.chain
	session.cardItem = held.item:GetID()
	session.loginCharacter = IsValid(session.operator) and session.operator:GetCharacter() and
		session.operator:GetCharacter():GetID() or nil
	session.whoName = cert.sub and cert.sub.name or ""
	session.whoLine = datanet.DescribeCard(held.card)
	session.stack = {{page = "main", state = {}}}
	Bar(session)

	datanet.Audit(session.device, datanet.By(session), "login", datanet.DescribeCard(held.card))
end

function datanet.LogOut(session, why)
	if (session.cert) then
		datanet.Audit(session.device, datanet.By(session), "logout", why or "LOGGED OFF")
	end

	session.cert, session.chain, session.cardItem, session.whoName, session.whoLine = nil, nil, nil, nil, nil
	session.stack = {{page = datanet.RootPage(session), state = {}}}
	Bar(session)
end

-- Someone else stepping up to a session left logged in gets it logged out first: a card's session is its holder's.
-- The bar names the node's realm from the first moment someone stands at it.
hook.Add("DatanetOperatorChanged", "ixDatanetLogin", function(session, client)
	Bar(session)

	local character = IsValid(client) and client:GetCharacter()

	if (session.cert and character and character:GetID() != session.loginCharacter) then
		datanet.LogOut(session, "ANOTHER STEPPED UP")
	end
end)

hook.Add("DatanetSessionReset", "ixDatanetLogin", function(session)
	if (session.cert) then
		datanet.LogOut(session, "TIMED OUT")
	end

	Bar(session)
end)

-- A session left alone while logged in is logged out, even at its main menu.
hook.Add("DatanetSessionIdle", "ixDatanetLogin", function(session)
	if (session.cert) then
		return true
	end
end)

-- A card revoked while it's logged in ends the session at the next key, as soon as the device hears of it.
hook.Add("DatanetBeforeKey", "ixDatanetLogin", function(session)
	Bar(session)

	if (!session.cert) then
		-- a device claimed under someone at its unclaimed menu goes back to asking for a card
		if (datanet.IsClaimed(session.device) and session.stack[1].page != "idle") then
			datanet.Reset(session)
			datanet.Say(session, "THIS NODE NOW BELONGS TO " .. datanet.RealmName(datanet.DeviceRealm(session.device)) .. ".")
			return false
		end

		return
	end

	local ok, reason = datanet.CheckAt(session.device, {cert = session.cert, chain = session.chain}, "login")

	if (!ok and reason != "low") then
		datanet.LogOut(session, "CARD " .. string.upper(reason))
		datanet.Say(session, "THIS CARD IS NO LONGER GOOD HERE: " .. datanet.CARD_REASONS[reason] .. ".", ALERT)
		return false
	end
end)

-- What a key or a change under it leaves a session that may no longer show: the device was claimed by another realm.
hook.Add("DatanetSessionRecheck", "ixDatanetLogin", function(session)
	Bar(session)

	if (session.cert and IsValid(session.device) and session.cert.realm != datanet.DeviceRealm(session.device)
		and !datanet.Trust(session.device)[session.cert.realm]) then
		datanet.LogOut(session, "NOT TRUSTED HERE")
	end
end)

-- ------------------------------------------------------------------ the pages

--- The cards the operator carries, for the screen.
local function CardItems(session)
	local items = {}

	for _, held in ipairs(datanet.CardsCarried(session.operator)) do
		items[#items + 1] = {
			text = (#items + 1) .. "  " .. datanet.DescribeCard(held.card) .. (held.item:GetData("held") and "  HELD" or ""),
			held = held,
			style = held.item:GetData("held") and ALERT or NORMAL,
		}
	end

	return items
end

-- What the first page offers without a card: whatever needs none (a key on a fitted stick, an open casing).
local function IdleItems(session)
	local items = {{text = "1  PRESENT A CARD", bPresent = true}}

	for _, app in ipairs(datanet.apps) do
		if (app.public and (!app.CanOpen or app.CanOpen(session))) then
			items[#items + 1] = {text = (#items + 1) .. "  " .. app.name, app = app}
		end
	end

	return items
end

datanet.RegisterPage("idle", {
	Draw = function(session, state, screen)
		Bar(session)

		local realm = datanet.RealmName(datanet.DeviceRealm(session.device))

		screen:Center(TOP + 1, realm, BRIGHT)
		screen:Center(TOP + 2, "AUTHORISED ACCESS ONLY. EVERY USE IS RECORDED.", DIM)
		datanet.DrawList(screen, state, IdleItems(session), TOP + 5, BOTTOM - TOP - 4)
		datanet.Hints(screen, "[1-9/ENTER] CHOOSE")
	end,
	Key = function(session, state, key, char)
		local chosen = datanet.ListKey(state, IdleItems(session), key, char, BOTTOM - TOP - 4, true)

		if (!chosen) then
			return
		elseif (chosen.bPresent) then
			if (#CardItems(session) == 0) then
				datanet.Say(session, "YOU CARRY NO CARD.", ALERT)
				return
			end

			datanet.Push(session, "cards")
		else
			chosen.app.Open(session)
		end
	end,
})

local function Refuse(session, held, reason)
	datanet.Say(session, "REFUSED: " .. (datanet.CARD_REASONS[reason] or string.upper(reason)) .. ".", ALERT)

	-- a dead card shown anywhere is worth knowing about
	if (reason == "revoked") then
		datanet.Audit(session.device, {name = datanet.Clean(held.card.cert.sub and held.card.cert.sub.name or ""),
			card = held.card.cert.serial}, "dead card", "REVOKED CARD " .. datanet.DescribeCard(held.card)
			.. " PRESENTED", true)
	elseif (reason == "forged" or reason == "unrecorded") then
		datanet.Audit(session.device, {name = "", card = held.card.cert.serial or ""}, "bad card",
			string.upper(reason) .. " CARD " .. datanet.DescribeCard(held.card) .. " PRESENTED", true)
	end
end

datanet.RegisterPage("cards", {
	Draw = function(session, state, screen)
		datanet.Title(screen, "PRESENT WHICH CARD?")
		datanet.DrawList(screen, state, CardItems(session), TOP + 2, BOTTOM - TOP - 1)
		datanet.Hints(screen, "[1-9/ENTER] PRESENT  [BKSP] BACK")
	end,
	Key = function(session, state, key, char)
		local chosen = datanet.BrowseKey(session, state, key, char, CardItems(session), BOTTOM - TOP - 1, true)

		if (!chosen) then
			return
		end

		local held = chosen.held

		if (!held.card) then
			datanet.Say(session, "THAT CARD IS BLANK.", ALERT)
			return
		end

		local ok, reason, info = datanet.CheckAt(session.device, held.card, "login")

		if (!ok) then
			Refuse(session, held, reason)
			return
		end

		-- nothing answers to say whether it was revoked: the terminal's fallback decides (OPEN is taken as
		-- SIGNATURE here: a terminal never lets in no one in particular)
		if (info.revocationUnknown and datanet.Fallback and datanet.Fallback(session.device) == "closed") then
			datanet.Say(session, "NOTHING ANSWERS TO CHECK THE CARD. TRY A NODE ON THE NETWORK.", ALERT)
			return
		end

		if (held.item:GetData("held")) then
			datanet.Say(session, "CARD HELD AFTER WRONG PINS. AN ISSUING OFFICE CAN FREE IT.", ALERT)
			return
		end

		datanet.Push(session, "pin", {item = held.item:GetID(), bSetting = held.item:GetData("pin") == nil})
	end,
})

-- The keypad drawn beside the PIN field: three by four, the key last pressed lit for a moment.
local PAD = {{"1", "2", "3"}, {"4", "5", "6"}, {"7", "8", "9"}, {"", "0", ""}}

local function DrawPad(screen, state, x, y)
	local lit = state.lit and CurTime() - (state.litAt or 0) < 0.35 and state.lit or nil

	for row, keys in ipairs(PAD) do
		for column, label in ipairs(keys) do
			if (label != "") then
				screen:Text(x + (column - 1) * 5, y + (row - 1), "[" .. label .. "]", label == lit and INVERSE or DIM)
			end
		end
	end
end

local function FindCard(session, id)
	for _, held in ipairs(datanet.CardsCarried(session.operator)) do
		if (held.item:GetID() == id) then
			return held
		end
	end
end

datanet.RegisterPage("pin", {
	Draw = function(session, state, screen)
		local held = FindCard(session, state.item)

		if (!held) then
			datanet.Pop(session)
			datanet.Say(session, "THE CARD IS GONE.", ALERT)
			return
		end

		datanet.Title(screen, datanet.DescribeCard(held.card))

		if (state.bSetting) then
			screen:Text(4, TOP + 2, state.first and "THE SAME PIN AGAIN:" or "THIS CARD HAS NO PIN. CHOOSE FOUR FIGURES:", NORMAL)
		else
			screen:Text(4, TOP + 2, "PIN:", NORMAL)

			local tries = tonumber(held.item:GetData("tries", 0)) or 0

			if (tries > 0) then
				screen:Text(4, TOP + 6, (datanet.pinTries - tries) .. " TRIES LEFT", ALERT)
			end
		end

		datanet.DrawInput(screen, state, 4, TOP + 4, 12, datanet.pinLength, true)
		DrawPad(screen, state, 49, TOP + 2)
		datanet.InputHints(screen, state, "[0-9] PIN", "[ENTER] OK")
	end,
	Key = function(session, state, key, char)
		local held = FindCard(session, state.item)

		if (!held) then
			datanet.Pop(session)
			return
		end

		if (key == KEY_CHAR and char and char:match("%d")) then
			state.lit, state.litAt = char, CurTime()

			-- the lit key goes dark again on its own
			timer.Simple(0.4, function()
				if (datanet.sessions[session.device] == session) then
					datanet.Render(session)
				end
			end)
		end

		local result = datanet.InputKey(state, key, char, datanet.pinLength, "%d")

		if (result == "back") then
			datanet.Pop(session)
			return
		elseif (result != "submit") then
			return
		end

		if (#(state.input or "") != datanet.pinLength) then
			datanet.Say(session, "FOUR FIGURES.", ALERT)
			return
		end

		local serial = held.card.cert.serial

		if (state.bSetting) then
			if (!state.first) then
				state.first, state.input = state.input, ""
				return
			elseif (state.first != state.input) then
				state.first, state.input = nil, ""
				datanet.Say(session, "THE TWO DID NOT MATCH. CHOOSE AGAIN.", ALERT)
				return
			end

			held.item:SetData("pin", datanet.PinHash(serial, state.input))
			held.item:SetData("tries", 0)
			datanet.LogIn(session, held)
			datanet.Say(session, "PIN SET. LOGGED IN.")

			return
		end

		if (datanet.PinHash(serial, state.input) == held.item:GetData("pin")) then
			held.item:SetData("tries", 0)
			datanet.LogIn(session, held)

			return
		end

		local tries = (tonumber(held.item:GetData("tries", 0)) or 0) + 1

		held.item:SetData("tries", tries)
		state.input = ""

		if (tries >= datanet.pinTries) then
			held.item:SetData("held", true)
			datanet.Pop(session)
			datanet.Say(session, "WRONG PIN. CARD HELD.", ALERT)
			datanet.Audit(session.device, {name = held.card.cert.sub and held.card.cert.sub.name or "", card = serial},
				"card held", "CARD " .. datanet.DescribeCard(held.card) .. " HELD AFTER " .. tries .. " WRONG PINS",
				(held.card.cert.tier or 1) >= 2)
		else
			datanet.Say(session, "WRONG PIN.", ALERT)
			datanet.Audit(session.device, {name = held.card.cert.sub and held.card.cert.sub.name or "", card = serial},
				"wrong pin", "WRONG PIN FOR " .. serial)
		end
	end,
})

-- The main menu of a logged-in session ends with logging off.
local mainKey = datanet.pages.main.Key
local mainDraw = datanet.pages.main.Draw

datanet.RegisterPage("main", {
	Draw = function(session, state, screen)
		mainDraw(session, state, screen)

		if (session.cert) then
			datanet.Hints(screen, "[1-9/ENTER] OPEN  [BKSP] LOG OFF")
		end
	end,
	Key = function(session, state, key, char)
		if (key == KEY_BACK and session.cert) then
			datanet.LogOut(session)
			datanet.Say(session, "LOGGED OFF.")
			return
		end

		mainKey(session, state, key, char)
	end,
})
