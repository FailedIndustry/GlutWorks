local PLUGIN = PLUGIN
local network = ix.network

-- A terminal's screen, as the server sent it, painted into a texture of its own and drawn over the
-- model's display: phosphor on dark glass, a soft glow, scanlines, a bar rolling down it, a light on
-- whoever stands at it. Stepping up eases the view onto the glass and the keyboard goes to the terminal.
local COLS, ROWS = network.COLS, network.ROWS
local RT_W, RT_H = 1024, 512

network.screens = network.screens or {}

local PALETTE = {
	background = Color(4, 11, 16),
	[network.STYLE_NORMAL] = Color(96, 196, 228),
	[network.STYLE_BRIGHT] = Color(196, 244, 255),
	[network.STYLE_DIM] = Color(44, 102, 128),
	[network.STYLE_INVERSE] = Color(4, 11, 16),
	[network.STYLE_ALERT] = Color(255, 96, 72),
	[network.STYLE_ALERT_INVERSE] = Color(16, 4, 4),
}

local BACKS = {
	[network.STYLE_INVERSE] = Color(96, 196, 228),
	[network.STYLE_ALERT_INVERSE] = Color(255, 96, 72),
}

-- The text keeps off the tube's edge, as a terminal's does: the grid sits inside a margin of dark glass
-- (6% of the width at each side, 8% of the height at top and bottom), and the scanlines and shading
-- still cover the whole of it.
local MARGIN_X, MARGIN_Y = 64, 40

-- The font is the largest whose line fits a cell's height, and its letters are stretched across to fill
-- a cell's width, so a run of text lands on the grid. How wide a font draws for its size differs by
-- platform (PT Mono at size 32 is 11 pixels across on Linux), so both are measured, not assumed.
local cellW, cellH = (RT_W - MARGIN_X * 2) / COLS, (RT_H - MARGIN_Y * 2) / ROWS
local stretch, offsetY = 1, 0

local function CreateFonts()
	local best

	for size = 20, 48, 2 do
		-- a font made again under the same name can keep its old measures: one name per size
		surface.CreateFont("ixNetworkProbe" .. size, {font = "PT Mono", size = size, weight = 500, antialias = true})
		surface.SetFont("ixNetworkProbe" .. size)

		local width, height = surface.GetTextSize(string.rep("M", 10))

		if (height > cellH - 2) then
			break
		end

		best = {size = size, advance = width / 10, height = height}
	end

	best = best or {size = 26, advance = 11, height = 22}

	surface.CreateFont("ixNetworkScreen", {font = "PT Mono", size = best.size, weight = 500, antialias = true})
	surface.CreateFont("ixNetworkScreenGlow", {font = "PT Mono", size = best.size, weight = 500, antialias = true,
		blursize = 6, additive = true})

	stretch = cellW / best.advance
	offsetY = math.floor((cellH - best.height) / 2)
end

CreateFonts()

-- ------------------------------------------------------------------ receiving

-- Rows of runs {column, text, style}, from the server's text with its style bytes.
local function Decode(text)
	local rows = {}

	for line in (text .. "\n"):gmatch("(.-)\n") do
		local spans, style, run = {}, network.STYLE_NORMAL, {}
		local column, start = 1, 1

		for i = 1, #line do
			local byte = line:byte(i)

			if (byte >= 1 and byte <= 6) then
				if (#run > 0) then
					spans[#spans + 1] = {column = start, text = table.concat(run), style = style}
					run = {}
				end

				style, start = byte - 1, column
			else
				run[#run + 1] = string.char(byte)
				column = column + 1
			end
		end

		if (#run > 0) then
			spans[#spans + 1] = {column = start, text = table.concat(run), style = style}
		end

		rows[#rows + 1] = spans
	end

	return rows
end

net.Receive("ixNetworkScreen", function()
	local terminal = net.ReadEntity()
	local length = net.ReadUInt(16)
	local data = net.ReadData(length)
	local cursorX, cursorY = net.ReadUInt(7), net.ReadUInt(5)
	local text = IsValid(terminal) and util.Decompress(data or "")

	if (!text) then
		return
	end

	local screen = network.screens[terminal] or {}

	screen.rows = Decode(text)
	screen.cursorX, screen.cursorY = cursorX, cursorY
	screen.bDirty = true
	network.screens[terminal] = screen
end)

-- ------------------------------------------------------------------ painting

local edge = Material("vgui/gradient-d")

local function CursorShown(screen)
	return screen.cursorX > 0 and (RealTime() * 2) % 2 < 1.3
end

local function Paint(terminal, screen)
	if (!screen.texture) then
		local name = "ixNetworkScreen" .. terminal:EntIndex()

		screen.texture = GetRenderTarget(name, RT_W, RT_H)
		screen.material = CreateMaterial(name .. "Mat", "UnlitGeneric", {
			["$basetexture"] = screen.texture:GetName(),
			["$vertexcolor"] = 1,
		})
	end

	local bCursor = CursorShown(screen)
	local rows = screen.rows

	render.PushRenderTarget(screen.texture)
	cam.Start2D()
		render.Clear(PALETTE.background.r, PALETTE.background.g, PALETTE.background.b, 255, true, true)

		-- the backs of inverted runs, then the glow, then the letters
		for y, spans in ipairs(rows) do
			for _, span in ipairs(spans) do
				local back = BACKS[span.style]

				if (back) then
					surface.SetDrawColor(back)
					surface.DrawRect(MARGIN_X + (span.column - 1) * cellW, MARGIN_Y + (y - 1) * cellH + 2,
						#span.text * cellW, cellH - 4)
				end
			end
		end

		-- the letters drawn stretched across, so each advance is one cell
		local matrix = Matrix()

		matrix:Scale(Vector(stretch, 1, 1))
		cam.PushModelMatrix(matrix)

		for _, font in ipairs({"ixNetworkScreenGlow", "ixNetworkScreen"}) do
			surface.SetFont(font)

			for y, spans in ipairs(rows) do
				for _, span in ipairs(spans) do
					if ((font == "ixNetworkScreen" or !BACKS[span.style]) and span.text:find("[^ ]")) then
						surface.SetTextColor(PALETTE[span.style] or PALETTE[network.STYLE_NORMAL])
						surface.SetTextPos((MARGIN_X + (span.column - 1) * cellW) / stretch,
							MARGIN_Y + (y - 1) * cellH + offsetY)
						surface.DrawText(span.text)
					end
				end
			end
		end

		cam.PopModelMatrix()

		if (bCursor) then
			surface.SetDrawColor(PALETTE[network.STYLE_BRIGHT])
			surface.DrawRect(MARGIN_X + (screen.cursorX - 1) * cellW + 1, MARGIN_Y + screen.cursorY * cellH - 7,
				cellW - 2, 4)
		end

		-- scanlines, and the glass darker at its top and bottom
		surface.SetDrawColor(0, 0, 0, 70)

		for y = 0, RT_H, 4 do
			surface.DrawRect(0, y, RT_W, 1)
		end

		surface.SetMaterial(edge)
		surface.SetDrawColor(0, 0, 0, 120)
		surface.DrawTexturedRect(0, 0, RT_W, 40)
		surface.DrawTexturedRectRotated(RT_W / 2, RT_H - 20, RT_W, 40, 180)
	cam.End2D()
	render.PopRenderTarget()

	screen.bDirty = false
	screen.cursorShown = bCursor
end

-- ------------------------------------------------------------------ drawing in the world

--- A terminal's display in the world: its corners (top left, top right, bottom right, bottom left), just
-- off the model's glass, and the way the glass faces.
function network.Corners(terminal)
	local corners = network.screenModels[terminal:GetModel()]

	if (!corners) then
		return
	end

	local tl, tr, br, bl = terminal:LocalToWorld(corners[1]), terminal:LocalToWorld(corners[2]),
		terminal:LocalToWorld(corners[3]), terminal:LocalToWorld(corners[4])
	local out = (bl - tl):Cross(tr - tl):GetNormalized()
	local lift = out * 0.2

	return tl + lift, tr + lift, br + lift, bl + lift, out
end

local band = Material("vgui/gradient-u")

--- Draws a terminal's screen over its display (from the terminal's DrawTranslucent).
function network.DrawScreen(terminal)
	local screen = network.screens[terminal]

	if (!screen or !screen.rows or EyePos():DistToSqr(terminal:GetPos()) > (network.readRange * 1.5) ^ 2) then
		return
	end

	local tl, tr, br, bl = network.Corners(terminal)

	if (!tl) then
		return
	end

	if (screen.bDirty or CursorShown(screen) != screen.cursorShown) then
		Paint(terminal, screen)
	end

	-- the tube's faint flicker
	local now = RealTime()
	local flicker = 235 + math.sin(now * 37) * 6 + math.sin(now * 3.1) * 6 + (math.random() < 0.01 and -30 or 0)

	render.SetMaterial(screen.material)
	render.DrawQuad(tl, tr, br, bl, Color(flicker, flicker, flicker))

	-- a bright bar rolling slowly down the glass
	local t = (now * 0.12 + terminal:EntIndex() * 0.37) % 1.3
	local top, bottom = math.min(t, 1), math.min(t + 0.08, 1)

	if (top < 1) then
		render.SetMaterial(band)
		render.DrawQuad(LerpVector(top, tl, bl), LerpVector(top, tr, br), LerpVector(bottom, tr, br),
			LerpVector(bottom, tl, bl), Color(120, 210, 255, 10))
	end
end

-- Terminals near enough to read: ask for what's on them on coming near (what was sent while you were
-- away is stale).
timer.Create("ixNetworkNear", 0.5, 0, function()
	local client = LocalPlayer()

	if (!IsValid(client)) then
		return
	end

	local eye = client:EyePos()

	for _, terminal in ipairs(ents.FindByClass("ix_network_terminal")) do
		local bNear = eye:DistToSqr(terminal:GetPos()) < network.readRange ^ 2

		if (bNear and !terminal.ixNear) then
			net.Start("ixNetworkScreenWant")
				net.WriteEntity(terminal)
			net.SendToServer()
		end

		terminal.ixNear = bNear
	end

	for terminal in pairs(network.screens) do
		if (!IsValid(terminal)) then
			network.screens[terminal] = nil
		end
	end
end)

-- The glass lights whoever stands at it.
function PLUGIN:Think()
	local eye = EyePos()

	for terminal, screen in pairs(network.screens) do
		if (IsValid(terminal) and screen.rows and eye:DistToSqr(terminal:GetPos()) < 700 ^ 2) then
			local tl, _, br, _, out = network.Corners(terminal)
			local light = tl and DynamicLight(terminal:EntIndex() + 4096)

			if (light) then
				light.pos = (tl + br) / 2 + out * 10
				light.r, light.g, light.b = 70, 160, 210
				light.brightness = 0.5
				light.decay = 400
				light.size = 110
				light.dietime = CurTime() + 0.2
			end
		end
	end
end

-- ------------------------------------------------------------------ working at a terminal

network.blend = network.blend or 0

--- The terminal the local player is working at, by the server's word.
function network.Operating()
	local terminal = network.operating

	if (IsValid(terminal) and terminal != network.leaving and terminal:GetNWEntity("ixOperator") == LocalPlayer()) then
		return terminal
	end
end

-- The view on the glass: square to it, back just far enough that it fills most of the view (its margin
-- keeps the text off the edge, so the glass itself can come nearly to the view's).
local VIEW_FOV = 60

local function ScreenView(terminal)
	local tl, tr, br, bl, out = network.Corners(terminal)
	local center = (tl + tr + br + bl) / 4
	-- Source's fov is the horizontal one at 4:3
	local tanV = math.tan(math.rad(VIEW_FOV / 2)) * 0.75
	local tanH = tanV * ScrW() / ScrH()
	local distance = math.max(tl:Distance(tr) / 0.95 / (2 * tanH), tl:Distance(bl) / 0.9 / (2 * tanV))

	return center + out * distance, (-out):Angle(), VIEW_FOV
end

function PLUGIN:CalcView(client, origin, angles, fov)
	local terminal = network.Operating()

	network.blend = math.Approach(network.blend, terminal and 1 or 0, FrameTime() / 0.45)

	if (terminal) then
		network.lastOperated = terminal
	end

	local shown = terminal or network.lastOperated

	if (network.blend <= 0 or !IsValid(shown) or !network.screenModels[shown:GetModel()]) then
		return
	end

	local view = GAMEMODE:CalcView(client, origin, angles, fov) or {origin = origin, angles = angles, fov = fov}
	local screenOrigin, screenAngles, screenFov = ScreenView(shown)
	local blend = math.ease.InOutSine(network.blend)

	view.origin = LerpVector(blend, view.origin or origin, screenOrigin)
	view.angles = LerpAngle(blend, view.angles or angles, screenAngles)
	view.fov = Lerp(blend, view.fov or fov, screenFov)
	view.znear = Lerp(blend, 3, 1)

	return view
end

function PLUGIN:CalcViewModelView(weapon, viewModel)
	if (network.blend > 0) then
		return Vector(0, 0, -10000), angle_zero
	end
end

function PLUGIN:ShouldDrawLocalPlayer(client)
	if (network.blend > 0.5) then
		return false
	end
end

-- Keys wait in a queue and go out in order, no faster than the server takes them; letters typed while
-- they wait ride together in one message, and so does one key struck again (held, or struck fast), so fast
-- typing, pastes and a held key arrive whole and on time.
network.keys = network.keys or {}

local nextSend = 0

local function SendKey(key, letters, presses)
	local terminal = network.Operating()

	if (!terminal) then
		return
	end

	net.Start("ixNetworkKey")
		net.WriteEntity(terminal)
		net.WriteUInt(key, 4)

		if (key == network.KEY_CHAR) then
			net.WriteString(letters)
		else
			net.WriteUInt(presses or 1, 5)
		end
	net.SendToServer()
end

local function QueueKey(key, letter)
	local keys, last = network.keys, network.keys[#network.keys]

	if (last and last.key == key) then
		if (key == network.KEY_CHAR and #last.letters < network.keyLetters) then
			last.letters = last.letters .. letter
			return
		elseif (key != network.KEY_CHAR and last.presses < network.keyRun) then
			last.presses = last.presses + 1
			return
		end
	end

	if (#keys < 64) then
		keys[#keys + 1] = {key = key, letters = letter, presses = 1}
	end
end

local function SendQueued()
	if (#network.keys == 0 or RealTime() < nextSend) then
		return
	end

	local key = table.remove(network.keys, 1)

	SendKey(key.key, key.letters, key.presses)
	nextSend = RealTime() + 1 / network.keySend
end

local SPECIAL = {
	[KEY_UP] = network.KEY_UP, [KEY_DOWN] = network.KEY_DOWN, [KEY_ENTER] = network.KEY_ENTER,
	[KEY_PAD_ENTER] = network.KEY_ENTER, [KEY_BACKSPACE] = network.KEY_BACK, [KEY_PAGEUP] = network.KEY_PAGEUP,
	[KEY_PAGEDOWN] = network.KEY_PAGEDOWN, [KEY_DELETE] = network.KEY_DELETE,
}

local function StopTyping()
	if (IsValid(network.keyboard)) then
		network.keyboard:Remove()
	end

	network.keyboard = nil
	network.keys = {}
end

-- The keyboard goes to the terminal: an unseen text field takes every key while you're at it.
local function StartTyping()
	StopTyping()

	local entry = vgui.Create("DTextEntry")

	entry:SetSize(1, 1)
	entry:SetPos(-10, -10)
	entry:SetAlpha(0)
	entry:SetAllowNonAsciiCharacters(false)
	entry:SetHistoryEnabled(false)
	entry:MakePopup()
	entry:SetMouseInputEnabled(false)
	entry:SetKeyboardInputEnabled(true)
	entry:RequestFocus()

	-- the letters the field has taken, queued in the order they came, and the field emptied
	local function TakeText(this)
		local text = this:GetValue()

		if (text == "") then
			return
		end

		this:SetText("")

		for i = 1, math.min(#text, network.keyLetters) do
			local byte = text:byte(i)

			if (byte >= 32 and byte <= 126) then
				QueueKey(network.KEY_CHAR, text:sub(i, i))
			end
		end
	end

	-- A key like Enter comes here as it's pressed, but a letter typed in the same frame is only told to
	-- OnTextChanged afterwards: the letters already in the field go first, or Enter would overtake them.
	entry.OnKeyCodeTyped = function(this, code)
		local key = SPECIAL[code]

		if (key) then
			-- Backspace again while it's still held is its key repeating: that erases, and stops at the field
			if (key == network.KEY_BACK) then
				key = this.bBackHeld and network.KEY_ERASE or key
				this.bBackHeld = true
			end

			TakeText(this)
			QueueKey(key)
			return true
		end
	end

	entry.OnTextChanged = TakeText

	entry.Think = function(this)
		if (!network.Operating()) then
			StopTyping()
			return
		elseif (!this:HasFocus()) then
			this:RequestFocus()
		end

		if (this.bBackHeld and !input.IsKeyDown(KEY_BACKSPACE)) then
			this.bBackHeld = nil
		end

		SendQueued()
	end

	network.keyboard = entry
end

local function StepAway(terminal)
	SendKey(network.KEY_LEAVE)
	network.leaving = terminal
	StopTyping()
end

-- Escape steps away instead of opening the pause menu, and does nothing more while the view is still easing
-- back: someone leaving with a double tap meant one step away, not the menu. The engine counts a press this
-- hook turned away as the menu shown, so the next press would open it without asking: telling it the menu
-- is hidden, a frame later, puts that right.
function PLUGIN:OnPauseMenuShow()
	local terminal = network.Operating()

	if (terminal or network.blend > 0) then
		if (terminal) then
			StepAway(terminal)
		end

		timer.Simple(0, gui.HideGameUI)

		return false
	end
end

-- Should the menu open anyway (the engine has other ways to get there unasked), it shuts and you step away:
-- nobody stands at a terminal with the menu over it, their keys going nowhere.
hook.Add("Think", "ixNetworkMenu", function()
	local terminal = network.Operating()

	if (terminal and gui.IsGameUIVisible()) then
		gui.HideGameUI()
		StepAway(terminal)
	end
end)

-- Who's at which terminal follows the server's word; the view and keyboard follow that.
timer.Create("ixNetworkOperator", 0.1, 0, function()
	local client = LocalPlayer()

	if (!IsValid(client)) then
		return
	end

	-- stepped away: until the server agrees, that terminal isn't ours
	if (IsValid(network.leaving) and network.leaving:GetNWEntity("ixOperator") != client) then
		network.leaving = nil
	end

	local operating

	for _, terminal in ipairs(ents.FindByClass("ix_network_terminal")) do
		if (terminal != network.leaving and terminal:GetNWEntity("ixOperator") == client) then
			operating = terminal
			break
		end
	end

	if (operating != network.operating) then
		network.operating = operating

		if (operating) then
			network.lockedAngles = client:EyeAngles()
			StartTyping()
		else
			StopTyping()
		end
	end
end)

-- At the terminal you stand still and look at the glass.
function PLUGIN:CreateMove(cmd)
	if (network.Operating()) then
		cmd:ClearMovement()
		cmd:ClearButtons()

		if (network.lockedAngles) then
			cmd:SetViewAngles(network.lockedAngles)
		end
	end
end

function PLUGIN:PlayerBindPress(client, bind, bPressed)
	if (network.Operating()) then
		return true
	end
end
