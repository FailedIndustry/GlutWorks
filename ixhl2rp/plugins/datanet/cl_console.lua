local PLUGIN = PLUGIN
local datanet = ix.datanet

-- A device's screen, as the server sent it, painted into a texture of its own and drawn over the model's display:
-- phosphor on dark glass, a soft glow, scanlines, a bar rolling down it, a light on whoever stands at it. Stepping
-- up eases the view onto the glass and the keyboard goes to the device. Adapted from Oebelysk's terminal (#73).
local COLS, ROWS = datanet.COLS, datanet.ROWS
local SCREEN_FONT = "DejaVu Sans Mono"
local RT_W, RT_H = 1024, 512

datanet.screens = datanet.screens or {}

--- The devices with a screen that this client knows of.
function datanet.ScreenDevices()
	local list = {}

	for class, spec in pairs(datanet.kinds) do
		if (spec.screen) then
			for _, entity in ipairs(ents.FindByClass(class)) do
				list[#list + 1] = entity
			end
		end
	end

	return list
end

local PALETTE = {
	background = Color(4, 11, 16),
	[datanet.STYLE_NORMAL] = Color(96, 196, 228),
	[datanet.STYLE_BRIGHT] = Color(196, 244, 255),
	[datanet.STYLE_DIM] = Color(44, 102, 128),
	[datanet.STYLE_INVERSE] = Color(4, 11, 16),
	[datanet.STYLE_ALERT] = Color(255, 96, 72),
	[datanet.STYLE_ALERT_INVERSE] = Color(16, 4, 4),
}

local BACKS = {
	[datanet.STYLE_INVERSE] = Color(96, 196, 228),
	[datanet.STYLE_ALERT_INVERSE] = Color(255, 96, 72),
}

-- The text keeps off the tube's edge, as a terminal's does: the grid sits inside a margin of dark glass
-- (6% of the width at each side, 8% of the height at top and bottom), and the scanlines and shading
-- still cover the whole of it.
local MARGIN_X, MARGIN_Y = 64, 40

-- The font is the largest whose line fits a cell's height, and its letters are stretched across to fill
-- a cell's width, so a run of text lands on the grid. How wide a font draws for its size differs by
-- platform, so both are measured, not assumed. It is the monospace face the project's other terminals use (the
-- datapad, the ration terminal).
local cellW, cellH = (RT_W - MARGIN_X * 2) / COLS, (RT_H - MARGIN_Y * 2) / ROWS
local stretch, offsetY = 1, 0

local function CreateFonts()
	local best

	for size = 20, 48, 2 do
		-- a font made again under the same name can keep its old measures: one name per size
		surface.CreateFont("ixDatanetProbe" .. size, {font = SCREEN_FONT, size = size, weight = 500, antialias = true})
		surface.SetFont("ixDatanetProbe" .. size)

		local width, height = surface.GetTextSize(string.rep("M", 10))

		if (height > cellH - 2) then
			break
		end

		best = {size = size, advance = width / 10, height = height}
	end

	best = best or {size = 26, advance = 11, height = 22}

	surface.CreateFont("ixDatanetScreen", {font = SCREEN_FONT, size = best.size, weight = 500, antialias = true})
	surface.CreateFont("ixDatanetScreenGlow", {font = SCREEN_FONT, size = best.size, weight = 500, antialias = true,
		blursize = 6, additive = true})

	stretch = cellW / best.advance
	offsetY = math.floor((cellH - best.height) / 2)
end

CreateFonts()

-- ------------------------------------------------------------------ receiving

net.Receive("ixDatanetScreen", function()
	local terminal = net.ReadEntity()
	local length = net.ReadUInt(16)
	local data = net.ReadData(length)
	local cursorX, cursorY = net.ReadUInt(7), net.ReadUInt(5)
	local text = IsValid(terminal) and util.Decompress(data or "")

	if (!text) then
		return
	end

	local screen = datanet.screens[terminal] or {}

	screen.rows = datanet.DecodeScreen(text)
	screen.cursorX, screen.cursorY = cursorX, cursorY
	screen.bDirty = true
	datanet.screens[terminal] = screen
end)

-- ------------------------------------------------------------------ painting

local edge = Material("vgui/gradient-d")

local function CursorShown(screen)
	return screen.cursorX > 0 and (RealTime() * 2) % 2 < 1.3
end

local function Paint(terminal, screen)
	if (!screen.texture) then
		local name = "ixDatanetScreen" .. terminal:EntIndex()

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
		-- colour only: the target shares the frame's depth buffer, which the rest of the frame still needs
		render.Clear(PALETTE.background.r, PALETTE.background.g, PALETTE.background.b, 255)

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

		for _, font in ipairs({"ixDatanetScreenGlow", "ixDatanetScreen"}) do
			surface.SetFont(font)

			for y, spans in ipairs(rows) do
				for _, span in ipairs(spans) do
					if ((font == "ixDatanetScreen" or !BACKS[span.style]) and span.text:find("[^ ]")) then
						surface.SetTextColor(PALETTE[span.style] or PALETTE[datanet.STYLE_NORMAL])
						surface.SetTextPos((MARGIN_X + (span.column - 1) * cellW) / stretch,
							MARGIN_Y + (y - 1) * cellH + offsetY)
						surface.DrawText(span.text)
					end
				end
			end
		end

		cam.PopModelMatrix()

		if (bCursor) then
			surface.SetDrawColor(PALETTE[datanet.STYLE_BRIGHT])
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
function datanet.Corners(terminal)
	local corners = datanet.screenModels[terminal:GetModel()]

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
function datanet.DrawScreen(terminal)
	local screen = datanet.screens[terminal]

	if (!screen or !screen.rows or datanet.Lamp(terminal) == datanet.LAMP_OFF
		or EyePos():DistToSqr(terminal:GetPos()) > (datanet.readRange * 1.5) ^ 2) then
		return
	end

	local tl, tr, br, bl = datanet.Corners(terminal)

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
timer.Create("ixDatanetNear", 0.5, 0, function()
	local client = LocalPlayer()

	if (!IsValid(client)) then
		return
	end

	local eye = client:EyePos()

	for _, terminal in ipairs(datanet.ScreenDevices()) do
		local bNear = eye:DistToSqr(terminal:GetPos()) < datanet.readRange ^ 2

		if (bNear and !terminal.ixNear) then
			net.Start("ixDatanetScreenWant")
				net.WriteEntity(terminal)
			net.SendToServer()
		end

		terminal.ixNear = bNear
	end

	for terminal in pairs(datanet.screens) do
		if (!IsValid(terminal)) then
			datanet.screens[terminal] = nil
		end
	end
end)

-- The glass lights whoever stands at it.
function PLUGIN:Think()
	local eye = EyePos()

	for terminal, screen in pairs(datanet.screens) do
		if (IsValid(terminal) and screen.rows and eye:DistToSqr(terminal:GetPos()) < 700 ^ 2) then
			local tl, _, br, _, out = datanet.Corners(terminal)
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

datanet.blend = datanet.blend or 0

--- The terminal the local player is working at, by the server's word.
function datanet.Operating()
	local terminal = datanet.operating

	if (IsValid(terminal) and terminal != datanet.leaving and terminal:GetNWEntity("ixOperator") == LocalPlayer()) then
		return terminal
	end
end

-- The view on the glass: square to it, back just far enough that it fills most of the view (its margin
-- keeps the text off the edge, so the glass itself can come nearly to the view's).
local VIEW_FOV = 60

local function ScreenView(terminal)
	local tl, tr, br, bl, out = datanet.Corners(terminal)
	local center = (tl + tr + br + bl) / 4
	-- Source's fov is the horizontal one at 4:3
	local tanV = math.tan(math.rad(VIEW_FOV / 2)) * 0.75
	local tanH = tanV * ScrW() / ScrH()
	local distance = math.max(tl:Distance(tr) / 0.95 / (2 * tanH), tl:Distance(bl) / 0.9 / (2 * tanV))

	return center + out * distance, (-out):Angle(), VIEW_FOV
end

-- Third person (Helix's thirdperson plugin) takes the view and the movement whenever CanOverrideView says it may:
-- while the view is on a terminal's glass, it may not.
do
	local playerMeta = FindMetaTable("Player")
	local canOverride = playerMeta.CanOverrideView

	if (canOverride and !playerMeta.ixDatanetCanOverride) then
		playerMeta.ixDatanetCanOverride = canOverride

		function playerMeta:CanOverrideView(...)
			if ((datanet.blend or 0) > 0 and self == LocalPlayer()) then
				return false
			end

			return playerMeta.ixDatanetCanOverride(self, ...)
		end
	end
end

function PLUGIN:CalcView(client, origin, angles, fov)
	local terminal = datanet.Operating()

	datanet.blend = math.Approach(datanet.blend, terminal and 1 or 0, FrameTime() / 0.45)

	if (terminal) then
		datanet.lastOperated = terminal
	end

	local shown = terminal or datanet.lastOperated

	if (datanet.blend <= 0 or !IsValid(shown) or !datanet.screenModels[shown:GetModel()]) then
		return
	end

	local view = GAMEMODE:CalcView(client, origin, angles, fov) or {origin = origin, angles = angles, fov = fov}
	local screenOrigin, screenAngles, screenFov = ScreenView(shown)
	local blend = math.ease.InOutSine(datanet.blend)

	view.origin = LerpVector(blend, view.origin or origin, screenOrigin)
	view.angles = LerpAngle(blend, view.angles or angles, screenAngles)
	view.fov = Lerp(blend, view.fov or fov, screenFov)
	view.znear = Lerp(blend, 3, 1)

	return view
end

function PLUGIN:CalcViewModelView(weapon, viewModel)
	if (datanet.blend > 0) then
		return Vector(0, 0, -10000), angle_zero
	end
end

function PLUGIN:ShouldDrawLocalPlayer(client)
	if (datanet.blend > 0.5) then
		return false
	end
end

-- Keys wait in a queue and go out in order, no faster than the server takes them; letters typed while
-- they wait ride together in one message, and so does one key struck again (held, or struck fast), so fast
-- typing, pastes and a held key arrive whole and on time.
datanet.keys = datanet.keys or {}

local nextSend = 0

local function SendKey(key, letters, presses)
	local terminal = datanet.Operating()

	if (!terminal) then
		return
	end

	net.Start("ixDatanetKey")
		net.WriteEntity(terminal)
		net.WriteUInt(key, 4)

		if (key == datanet.KEY_CHAR) then
			net.WriteString(letters)
		else
			net.WriteUInt(presses or 1, 5)
		end
	net.SendToServer()
end

local function QueueKey(key, letter)
	local keys, last = datanet.keys, datanet.keys[#datanet.keys]

	if (last and last.key == key) then
		if (key == datanet.KEY_CHAR and #last.letters < datanet.keyLetters) then
			last.letters = last.letters .. letter
			return
		elseif (key != datanet.KEY_CHAR and last.presses < datanet.keyRun) then
			last.presses = last.presses + 1
			return
		end
	end

	if (#keys < 64) then
		keys[#keys + 1] = {key = key, letters = letter, presses = 1}
	end
end

local function SendQueued()
	if (#datanet.keys == 0 or RealTime() < nextSend) then
		return
	end

	local key = table.remove(datanet.keys, 1)

	SendKey(key.key, key.letters, key.presses)
	nextSend = RealTime() + 1 / datanet.keySend
end

local SPECIAL = {
	[KEY_UP] = datanet.KEY_UP, [KEY_DOWN] = datanet.KEY_DOWN, [KEY_ENTER] = datanet.KEY_ENTER,
	[KEY_PAD_ENTER] = datanet.KEY_ENTER, [KEY_BACKSPACE] = datanet.KEY_BACK, [KEY_PAGEUP] = datanet.KEY_PAGEUP,
	[KEY_PAGEDOWN] = datanet.KEY_PAGEDOWN, [KEY_DELETE] = datanet.KEY_DELETE,
}

local function StopTyping()
	if (IsValid(datanet.keyboard)) then
		datanet.keyboard:Remove()
	end

	datanet.keyboard = nil
	datanet.keys = {}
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

		for i = 1, math.min(#text, datanet.keyLetters) do
			local byte = text:byte(i)

			if (byte >= 32 and byte <= 126) then
				QueueKey(datanet.KEY_CHAR, text:sub(i, i))
			end
		end
	end

	-- A key like Enter comes here as it's pressed, but a letter typed in the same frame is only told to
	-- OnTextChanged afterwards: the letters already in the field go first, or Enter would overtake them.
	entry.OnKeyCodeTyped = function(this, code)
		local key = SPECIAL[code]

		if (key) then
			-- Backspace again while it's still held is its key repeating: that erases, and stops at the field
			if (key == datanet.KEY_BACK) then
				key = this.bBackHeld and datanet.KEY_ERASE or key
				this.bBackHeld = true
			end

			TakeText(this)
			QueueKey(key)
			return true
		end
	end

	entry.OnTextChanged = TakeText

	entry.Think = function(this)
		if (!datanet.Operating()) then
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

	datanet.keyboard = entry
end

local function StepAway(terminal)
	SendKey(datanet.KEY_LEAVE)
	datanet.leaving = terminal
	StopTyping()
end

-- Escape steps away instead of opening the pause menu, and does nothing more while the view is still easing
-- back: someone leaving with a double tap meant one step away, not the menu. The engine counts a press this
-- hook turned away as the menu shown, so the next press would open it without asking: telling it the menu
-- is hidden, a frame later, puts that right.
function PLUGIN:OnPauseMenuShow()
	local terminal = datanet.Operating()

	if (terminal or datanet.blend > 0) then
		if (terminal) then
			StepAway(terminal)
		end

		timer.Simple(0, gui.HideGameUI)

		return false
	end
end

-- Should the menu open anyway (the engine has other ways to get there unasked), it shuts and you step away:
-- nobody stands at a terminal with the menu over it, their keys going nowhere.
hook.Add("Think", "ixDatanetMenu", function()
	local terminal = datanet.Operating()

	if (terminal and gui.IsGameUIVisible()) then
		gui.HideGameUI()
		StepAway(terminal)
	end
end)

-- Who's at which terminal follows the server's word; the view and keyboard follow that.
timer.Create("ixDatanetOperator", 0.1, 0, function()
	local client = LocalPlayer()

	if (!IsValid(client)) then
		return
	end

	-- stepped away: until the server agrees, that terminal isn't ours
	if (IsValid(datanet.leaving) and datanet.leaving:GetNWEntity("ixOperator") != client) then
		datanet.leaving = nil
	end

	local operating

	for _, terminal in ipairs(datanet.ScreenDevices()) do
		if (terminal != datanet.leaving and terminal:GetNWEntity("ixOperator") == client) then
			operating = terminal
			break
		end
	end

	if (operating != datanet.operating) then
		datanet.operating = operating

		if (operating) then
			datanet.lockedAngles = client:EyeAngles()
			StartTyping()
		else
			StopTyping()
		end
	end
end)

-- At the terminal you stand still and look at the glass.
function PLUGIN:CreateMove(cmd)
	if (datanet.Operating()) then
		cmd:ClearMovement()
		cmd:ClearButtons()

		if (datanet.lockedAngles) then
			cmd:SetViewAngles(datanet.lockedAngles)
		end
	end
end

function PLUGIN:PlayerBindPress(client, bind, bPressed)
	if (datanet.Operating()) then
		return true
	end
end
