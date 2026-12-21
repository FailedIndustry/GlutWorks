ix.display = ix.display or {}

local display = ix.display

-- The regime's screens, all drawn by one mechanism. Each machine shows what a machine of its era would
-- really have: a cathode-ray tube, a vacuum-fluorescent readout, a board of lamps, a cheap liquid-crystal
-- panel. They don't look alike, but they come out of the same factories: the same grid of characters
-- (sh_grid.lua), the same palettes, the same glass. A display is a kind (how it makes light), a tint (what
-- colours it makes it in), a grid and its glass; everything else is a default of its kind.
--
-- Two ways of making letters:
-- - The tube's: letters a hinted font draws (DejaVu Sans Mono, the face of the city's other terminals and
--   its handheld), stretched so each advance is one cell, with a blurred copy under them for the bloom;
--   scanlines over all of it.
-- - Dots: letters from the 5 by 7 character ROM (cl_dotfont.lua), one texel a dot, painted small into a
--   buffer of the display's own resolution and then blown up through a mask of the display's dots (round
--   lamps, square fluorescent segments, liquid-crystal cells), lit (light added) or inked (light taken
--   away, for a panel that only reflects).
--
-- A device can also show a picture it draws itself (a camera's feed, a handheld's own screen) under the
-- same glass: see pictures, below.

local gradientDown, gradientUp = Material("vgui/gradient-d"), Material("vgui/gradient-u")
local gradientLeft, gradientRight = Material("vgui/gradient-l"), Material("vgui/gradient-r")

-- ------------------------------------------------------------------ kinds and tints

display.kinds = {
	-- A cathode-ray tube (the terminal's, the reference): bloom, scanlines, the glass darker at its
	-- top and bottom, a faint flicker, a bar rolling down it, its light on whoever stands at it.
	crt = {
		letters = "font", font = "DejaVu Sans Mono", weight = 500, glow = 6,
		width = 1024, height = 512, marginX = 64, marginY = 40,
		inset = 2, cursorHeight = 4, cursorLift = 7,
		scanlines = 4, scanlineAlpha = 70,
		shade = 40, shadeAlpha = 120, sides = 0, sidesAlpha = 0,
		level = 235, flicker = 6, flickerSlow = 6, dip = 30, dipChance = 0.01,
		roll = 0.12, rollPeriod = 1.3, rollHeight = 0.08, rollAlpha = 10,
		light = 0.5, lightSize = 110, lightReach = 700,
		persistence = 0, pictureGlow = 0.22, pictureBlur = 1.5,
	},
	-- A vacuum-fluorescent readout (a lock's, a post's, a dispenser's): segments of blue-green phosphor lit
	-- by a filament, crisp and bright behind smoked filter glass, the control grid's mesh over every dot
	-- and the filament wires faint across it. No scan, no roll; light enough to see a face by.
	vfd = {
		letters = "dots", pitch = 4, dot = "square", fill = 0.82, marginX = 3, marginY = 2,
		glow = 0.35, ghost = 0.05, mesh = 0.22, wires = 3, wireAlpha = 40,
		level = 255, flicker = 0, flickerSlow = 0, dip = 0, dipChance = 0,
		light = 0.25, lightSize = 70, lightReach = 400,
		persistence = 0,
	},
	-- A board of lamps (the departures): round dots in rows, each lamp a little brighter or dimmer than
	-- its neighbour, the dark ones still seen; no glass to speak of.
	matrix = {
		letters = "dots", pitch = 6, dot = "round", fill = 0.66, marginX = 2, marginY = 2,
		glow = 0.5, ghost = 0.09, spread = 0.18, mesh = 0, wires = 0,
		level = 255, flicker = 0, flickerSlow = 0, dip = 0, dipChance = 0,
		light = 0.6, lightSize = 160, lightReach = 900,
		persistence = 0,
	},
	-- A cheap liquid-crystal panel (a handheld's): it makes no light, it only darkens; its cells cast a
	-- shadow on the mirror behind them and are slow to let go (persistence: the seconds what they showed
	-- takes to fade to a third), and the grid between them shows.
	lcd = {
		letters = "dots", pitch = 4, dot = "cell", fill = 0.88, marginX = 3, marginY = 2,
		ink = 0.78, shadow = 0.22, shadowOffset = 2, backlight = 0.15,
		glow = 0, ghost = 0.04, mesh = 0, wires = 0,
		level = 255, flicker = 0, flickerSlow = 0, dip = 0, dipChance = 0,
		light = 0, persistence = 0.12,
	},
	-- A backlit colour liquid-crystal panel (a handheld's, of the better sort): it makes no light but filters
	-- a lamp behind it, so its black is the lamp showing through, never quite black, and brighter toward the
	-- edge the lamp sits at; its colours are a filter's, in any style a tint names. No scan, no bloom, no
	-- rolling bar. Letters as the tube's: a font on the grid. What the real colour handhelds had (Epson's
	-- pocket television of 1984, the first colour handheld consoles of 1989 and 1990).
	panel = {
		letters = "font", font = "DejaVu Sans Mono", weight = 500, glow = 0,
		width = 1024, height = 512, marginX = 16, marginY = 12,
		inset = 1, cursorHeight = 3, cursorLift = 6,
		scanlines = 0, scanlineAlpha = 0, shade = 0, shadeAlpha = 0, sides = 0, sidesAlpha = 0,
		level = 255, flicker = 0, flickerSlow = 0, dip = 0, dipChance = 0, roll = 0,
		lamp = Color(236, 240, 255), bleed = 3, edge = 3,
		light = 0, persistence = 0, pictureGlow = 0,
	},
}

-- What colours a display makes, by the arm of the regime that built it. Each names the six styles a grid
-- encodes (normal, bright, dim, alert; the inverse styles are the background on a normal or alert back)
-- and what its light and rolling bar are. A tint may name more styles than the six.
display.tints = {
	-- Civil authority: the records and its terminals.
	cyan = {
		background = Color(4, 11, 16), normal = Color(96, 196, 228), bright = Color(196, 244, 255),
		dim = Color(44, 102, 128), alert = Color(255, 96, 72), alertInk = Color(16, 4, 4),
		roll = Color(120, 210, 255), light = Color(70, 160, 210),
	},
	-- Overwatch: its watch posts' monitors, a colder, whiter phosphor.
	white = {
		background = Color(10, 13, 16), normal = Color(178, 196, 204), bright = Color(236, 246, 250),
		dim = Color(82, 94, 102), alert = Color(255, 72, 60), alertInk = Color(16, 4, 4),
		roll = Color(210, 225, 235), light = Color(120, 140, 160),
	},
	-- Civil supply and transit: rations, work, the trains. Amber, as its handhelds already are.
	amber = {
		background = Color(12, 6, 2), normal = Color(255, 150, 40), bright = Color(255, 210, 120),
		dim = Color(120, 62, 18), alert = Color(255, 64, 40), alertInk = Color(16, 4, 2),
		roll = Color(255, 170, 90), light = Color(200, 110, 40),
	},
	-- A fluorescent readout's own blue-green, whoever fitted it.
	fluorescent = {
		background = Color(2, 9, 9), normal = Color(90, 255, 214), bright = Color(200, 255, 240),
		dim = Color(28, 96, 82), alert = Color(255, 90, 70), alertInk = Color(10, 4, 4),
		roll = Color(90, 255, 214), light = Color(60, 200, 170),
	},
	-- Light-emitting diodes behind a red filter: a counter's few figures, on a network's own boxes.
	red = {
		background = Color(10, 2, 2), normal = Color(255, 46, 30), bright = Color(255, 120, 96),
		dim = Color(110, 18, 12), alert = Color(255, 46, 30), alertInk = Color(10, 2, 2),
		roll = Color(255, 60, 40), light = Color(200, 30, 20),
	},
	-- A liquid-crystal panel: grey-green glass, dark cells.
	reflective = {
		background = Color(122, 134, 108), normal = Color(255, 255, 255), bright = Color(255, 255, 255),
		dim = Color(150, 150, 150), alert = Color(255, 255, 255), alertInk = Color(0, 0, 0),
		roll = Color(0, 0, 0), light = Color(0, 0, 0),
	},
}

--- The palette a tint gives the six styles, and the backs of the inverse ones.
local function Palette(tint)
	local palette = {
		background = tint.background,
		[display.NORMAL] = tint.normal,
		[display.BRIGHT] = tint.bright,
		[display.DIM] = tint.dim,
		[display.INVERSE] = tint.background,
		[display.ALERT] = tint.alert,
		[display.ALERT_INVERSE] = tint.alertInk,
	}

	for key, color in pairs(tint) do
		if (palette[key] == nil) then
			palette[key] = color
		end
	end

	return palette, {[display.INVERSE] = tint.normal, [display.ALERT_INVERSE] = tint.alert}
end

-- ------------------------------------------------------------------ a display

local DISPLAY = {}
DISPLAY.__index = DISPLAY

display.made = display.made or {}

--- A display: `spec` names it (`name`, unique, used for its fonts and textures), its `kind` and `tint` (a
--- name or a table), its grid (`cols`, `rows`) and anything of its kind to change.
function display.New(spec)
	local kind = display.kinds[spec.kind or "crt"]
	local made = setmetatable({}, DISPLAY)

	for key, value in pairs(kind) do
		made[key] = value
	end

	for key, value in pairs(spec) do
		made[key] = value
	end

	local tint = istable(made.tint) and made.tint or display.tints[made.tint or "cyan"]

	made.palette, made.backs = Palette(tint)
	made.tintColors = tint
	made.surfaces = {}
	made.tone = Color(255, 255, 255)
	made.rollColor = Color(tint.roll.r, tint.roll.g, tint.roll.b, made.rollAlpha or 0)

	if (made.letters == "font") then
		made:MakeFonts()
	else
		made:MakeDots()
	end

	display.made[made.name] = made

	return made
end

-- The tube's font is the largest whose line fits a cell's height, and its letters are stretched across to
-- fill a cell's width, so a run of text lands on the grid. How wide a font draws for its size differs by
-- platform, so both are measured, not assumed.
function DISPLAY:MakeFonts()
	local prefix = "ixDisplay" .. self.name
	local best

	self.cellW = (self.width - self.marginX * 2) / self.cols
	self.cellH = (self.height - self.marginY * 2) / self.rows

	for size = 20, 48, 2 do
		-- a font made again under the same name can keep its old measures: one name per size
		surface.CreateFont(prefix .. "Probe" .. size, {font = self.font, size = size, weight = self.weight, antialias = true})
		surface.SetFont(prefix .. "Probe" .. size)

		local width, height = surface.GetTextSize(string.rep("M", 10))

		if (height > self.cellH - 2) then
			break
		end

		best = {size = size, advance = width / 10, height = height}
	end

	best = best or {size = 26, advance = 11, height = 22}

	self.fontName, self.glowName = prefix, prefix .. "Glow"
	surface.CreateFont(self.fontName, {font = self.font, size = best.size, weight = self.weight, antialias = true})
	surface.CreateFont(self.glowName, {font = self.font, size = best.size, weight = self.weight, antialias = true,
		blursize = self.glow, additive = true})

	self.stretch = self.cellW / best.advance
	self.offsetY = math.floor((self.cellH - best.height) / 2)
end

-- A display of dots: its own resolution (six dots a character across, eight down, and its margins), the
-- texture it is painted at that resolution, and the mask of its dots at the size it is shown.
function DISPLAY:MakeDots()
	self.dotsW = self.cols * 6 - 1 + self.marginX * 2
	self.dotsH = self.rows * 8 - 1 + self.marginY * 2
	self.width, self.height = self.dotsW * self.pitch, self.dotsH * self.pitch
	self.cellW, self.cellH = 6 * self.pitch, 8 * self.pitch
end

-- ------------------------------------------------------------------ textures shared by every display

local function TextureMaterial(name, texture, extra)
	local values = {["$basetexture"] = texture:GetName(), ["$vertexcolor"] = 1}

	for key, value in pairs(extra or {}) do
		values[key] = value
	end

	return CreateMaterial(name, "UnlitGeneric", values)
end

-- The character ROM as a texture: 16 characters a row, each in a 6 by 8 cell, white dots on black.
local ATLAS_W, ATLAS_H = 128, 64
local atlas, atlasMaterial, atlasCells
local atlasBuilt

local function AtlasCell(character)
	local cell = atlasCells and atlasCells[character]

	if (!cell) then
		cell = atlasCells and atlasCells[string.upper(character)] or (atlasCells and atlasCells["?"])
	end

	return cell
end

local function BuildAtlas()
	if (!atlas) then
		atlas = GetRenderTarget("ixDisplayGlyphs", ATLAS_W, ATLAS_H)
		atlasMaterial = TextureMaterial("ixDisplayGlyphsMat", atlas)
	end

	atlasCells = {}

	local index = 0

	render.PushRenderTarget(atlas)
	cam.Start2D()
		render.Clear(0, 0, 0, 255, true, true)
		surface.SetDrawColor(255, 255, 255)

		for character, rows in SortedPairs(display.glyphs or {}) do
			local x, y = (index % 16) * 6, math.floor(index / 16) * 8

			atlasCells[character] = {x = x, y = y}

			for gy, row in ipairs(rows) do
				for gx = 1, 5 do
					if (row:sub(gx, gx) == "#") then
						surface.DrawRect(x + gx - 1, y + gy - 1, 1, 1)
					end
				end
			end

			index = index + 1
		end
	cam.End2D()
	render.PopRenderTarget()

	atlasBuilt = true
end

-- A render target's contents can be lost to a change of video mode: the ROM, the masks and every screen
-- are drawn again then.
hook.Add("OnScreenSizeChanged", "ixDisplayLost", function()
	atlasBuilt = nil

	for _, made in pairs(display.made) do
		for _, surfaceData in pairs(made.surfaces) do
			surfaceData.painted = nil

			if (surfaceData.mask) then
				surfaceData.mask.drawn = nil
			end
		end
	end
end)

-- One scratch texture, as large as any display, for a step that needs a picture of its own first.
local scratch, scratchMaterial

local function Scratch()
	if (!scratch) then
		scratch = GetRenderTarget("ixDisplayScratch", 2048, 1024)
		scratchMaterial = TextureMaterial("ixDisplayScratchMat", scratch)
	end

	return scratch, scratchMaterial
end

-- ------------------------------------------------------------------ painting

--- A screen of this display: its own texture (named by `key`, unique) and the material it is drawn with.
--- Made once per key.
function DISPLAY:Surface(key)
	local surfaceData = self.surfaces[key]

	if (surfaceData) then
		return surfaceData
	end

	surfaceData = {key = key}

	if (self.ownDepth) then
		-- a screen a device draws a 3D picture into (a hologram) needs a depth buffer of its own: in one that
		-- borrows the frame's, such a picture is lost once the screen is 512 tall or more (measured)
		surfaceData.texture = GetRenderTargetEx(key, self.width, self.height, RT_SIZE_NO_CHANGE,
			MATERIAL_RT_DEPTH_SEPARATE, 0, 0, IMAGE_FORMAT_RGBA8888)
	else
		surfaceData.texture = GetRenderTarget(key, self.width, self.height)
	end

	surfaceData.material = TextureMaterial(key .. "Mat", surfaceData.texture)

	if (self.letters == "dots") then
		surfaceData.buffer = GetRenderTarget(key .. "Dots", self.dotsW, self.dotsH)
		surfaceData.bufferMaterial = TextureMaterial(key .. "DotsMat", surfaceData.buffer)
		surfaceData.mask = self:Mask(key)
	end

	self.surfaces[key] = surfaceData

	return surfaceData
end

--- Whether the cursor shows now (it blinks).
function display.CursorShown(cursorX)
	return (cursorX or 0) > 0 and (RealTime() * 2) % 2 < 1.3
end

-- The tube's way: the backs of inverted runs, then the glow, then the letters, the cursor, whatever the
-- device draws itself, the scanlines, and the glass darker at its top and bottom.
local letterMatrix, letterScale = Matrix(), Vector(1, 1, 1)

local function PaintTube(self, surfaceData, rows, cursorX, cursorY, extra)
	local palette, backs = self.palette, self.backs
	local background = palette.background
	local width, height = self.width, self.height
	local marginX, marginY, cellW, cellH = self.marginX, self.marginY, self.cellW, self.cellH

	render.PushRenderTarget(surfaceData.texture)
	cam.Start2D()
		render.Clear(background.r, background.g, background.b, 255, true, true)

		-- the backs of inverted runs, then the glow, then the letters (a scaled run `scale` cells a letter, its
		-- row its bottom one)
		for y, spans in ipairs(rows) do
			for _, span in ipairs(spans) do
				local back = backs[span.style]

				if (back) then
					local scale = span.scale or 1

					surface.SetDrawColor(back)
					surface.DrawRect(marginX + (span.column - 1) * cellW, marginY + (y - scale) * cellH + self.inset,
						#span.text * cellW * scale, cellH * scale - self.inset * 2)
				end
			end
		end

		-- the letters drawn stretched across, so each advance is one cell
		local matrix, scaled = letterMatrix, letterScale

		for _, font in ipairs(self.glow > 0 and {self.glowName, self.fontName} or {self.fontName}) do
			surface.SetFont(font)

			for y, spans in ipairs(rows) do
				for _, span in ipairs(spans) do
					if ((font == self.fontName or !backs[span.style]) and span.text:find("[^ ]")) then
						local scale = span.scale or 1

						scaled.x, scaled.y = self.stretch * scale, scale
						matrix:SetScale(scaled)
						cam.PushModelMatrix(matrix)
						surface.SetTextColor(span.color or palette[span.style] or palette[display.NORMAL])
						surface.SetTextPos((marginX + (span.column - 1) * cellW) / scaled.x,
							(marginY + (y - scale) * cellH + self.offsetY * scale) / scale)
						surface.DrawText(span.text)
						cam.PopModelMatrix()
					end
				end
			end
		end

		if (display.CursorShown(cursorX)) then
			surface.SetDrawColor(palette[display.BRIGHT])
			surface.DrawRect(marginX + (cursorX - 1) * cellW + 1, marginY + cursorY * cellH - self.cursorLift,
				cellW - 2, self.cursorHeight)
		end

		if (extra) then
			extra(self, surfaceData)
		end

		-- scanlines, and the glass darker at its top and bottom (and, on a rounder tube, its sides)
		if (self.scanlines > 0) then
			surface.SetDrawColor(0, 0, 0, self.scanlineAlpha)

			for y = 0, height, self.scanlines do
				surface.DrawRect(0, y, width, 1)
			end
		end

		if (self.shadeAlpha > 0) then
			surface.SetMaterial(gradientDown)
			surface.SetDrawColor(0, 0, 0, self.shadeAlpha)
			surface.DrawTexturedRect(0, 0, width, self.shade)
			surface.DrawTexturedRectRotated(width / 2, height - self.shade / 2, width, self.shade, 180)
		end

		if (self.sides > 0) then
			surface.SetDrawColor(0, 0, 0, self.sidesAlpha)
			surface.SetMaterial(gradientRight)
			surface.DrawTexturedRect(0, 0, self.sides, height)
			surface.SetMaterial(gradientLeft)
			surface.DrawTexturedRect(width - self.sides, 0, self.sides, height)
		end

		-- a panel lit from behind: its lamp through every cell, the dark ones too (bleed), and more of it toward
		-- the top edge, where the lamp sits (edge). Both are alphas of 255, and small ones: the blend is in linear
		-- light, so 3 lifts black to about 30 (measured).
		if (self.lamp) then
			local lamp = self.lamp

			surface.SetDrawColor(lamp.r, lamp.g, lamp.b, self.bleed)
			surface.DrawRect(0, 0, width, height)
			surface.SetMaterial(gradientUp)
			surface.SetDrawColor(lamp.r, lamp.g, lamp.b, self.edge)
			surface.DrawTexturedRect(0, 0, width, height)
		end
	cam.End2D()
	render.PopRenderTarget()
end

--- The dots of a display, white where a dot is, as large as it is shown: made once per screen (each lamp
--- of a board its own brightness, fixed for that board).
function DISPLAY:Mask(key)
	local texture = GetRenderTarget(key .. "Mask", self.width, self.height)
	local material = TextureMaterial(key .. "MaskMat", texture)

	return {texture = texture, material = material}
end

local function DrawMask(self, mask, seed)
	local pitch, size = self.pitch, math.max(1, math.Round(self.pitch * self.fill))
	local offset = math.floor((pitch - size) / 2)

	render.PushRenderTarget(mask.texture)
	cam.Start2D()
		render.Clear(0, 0, 0, 255, true, true)

		local random = math.max(1, seed or 1)

		for y = 0, self.dotsH - 1 do
			for x = 0, self.dotsW - 1 do
				local level = 255

				if (self.spread and self.spread > 0) then
					-- a fixed scatter of lamp brightness (its own generator: the same board stays the same, and
					-- math.random's sequence is left alone)
					random = (random * 16807) % 2147483647
					level = 255 * (1 - self.spread * (random % 1000) / 1000)
				end

				surface.SetDrawColor(level, level, level)

				if (self.dot == "round") then
					draw.RoundedBox(size / 2, x * pitch + offset, y * pitch + offset, size, size, Color(level, level, level))
				else
					surface.DrawRect(x * pitch + offset, y * pitch + offset, size, size)
				end
			end
		end
	cam.End2D()
	render.PopRenderTarget()

	mask.drawn = true
end

-- Puts the letters, at the display's own resolution, into its buffer: a lit back for an inverted run and
-- its letters taken out of it; a span's `scale` draws it that many dots a dot.
local function PaintBuffer(self, surfaceData, rows, cursorX, cursorY, extra)
	local palette, backs = self.palette, self.backs

	render.PushRenderTarget(surfaceData.buffer)
	cam.Start2D()
		if (self.persistence > 0 and surfaceData.painted) then
			-- slow cells: what they showed fades over `persistence` seconds instead of going at once (a frame's
			-- worth at most: a screen not painted for a while showed its last picture all that time)
			local now = RealTime()
			local keep = math.exp(-math.min(now - (surfaceData.paintedAt or now), 0.05) / self.persistence)

			surface.SetDrawColor(0, 0, 0, 255 * (1 - keep))
			surface.DrawRect(0, 0, self.dotsW, self.dotsH)
		else
			render.Clear(0, 0, 0, 255, true, true)
		end

		render.PushFilterMag(TEXFILTER.POINT)
		render.PushFilterMin(TEXFILTER.POINT)

		for y, spans in ipairs(rows) do
			for _, span in ipairs(spans) do
				local scale = span.scale or 1
				local left = self.marginX + (span.column - 1) * 6
				local top = self.marginY + (y - 1) * 8 - (scale - 1) * 8
				local back = backs[span.style]
				local color = span.color or palette[span.style] or palette[display.NORMAL]

				if (back) then
					surface.SetDrawColor(back)
					surface.DrawRect(left - 1, top - 1, #span.text * 6 * scale + 1, 8 * scale + 1)
				end

				surface.SetMaterial(atlasMaterial)

				-- lit letters are added; an inverted run's letters take the light out of its back
				if (back) then
					render.OverrideBlend(true, BLEND_ZERO, BLEND_ONE_MINUS_SRC_COLOR, BLENDFUNC_ADD)
					surface.SetDrawColor(255, 255, 255)
				else
					render.OverrideBlend(true, BLEND_ONE, BLEND_ONE, BLENDFUNC_ADD)
					surface.SetDrawColor(color)
				end

				for i = 1, #span.text do
					local character = span.text:sub(i, i)

					if (character != " ") then
						local cell = AtlasCell(character)

						if (cell) then
							surface.DrawTexturedRectUV(left + (i - 1) * 6 * scale, top, 5 * scale, 7 * scale,
								cell.x / ATLAS_W, cell.y / ATLAS_H, (cell.x + 5) / ATLAS_W, (cell.y + 7) / ATLAS_H)
						end
					end
				end

				render.OverrideBlend(false)
			end
		end

		render.PopFilterMin()
		render.PopFilterMag()

		if (display.CursorShown(cursorX)) then
			surface.SetDrawColor(palette[display.BRIGHT])
			surface.DrawRect(self.marginX + (cursorX - 1) * 6, self.marginY + cursorY * 8 - 1, 5, 1)
		end

		if (extra) then
			extra(self, surfaceData)
		end
	cam.End2D()
	render.PopRenderTarget()
end

-- Blows the buffer up through the dots: lit (added) for a display that makes light, inked (taken away) for
-- one that only reflects it.
local function PaintDots(self, surfaceData)
	local width, height = self.width, self.height
	local background = self.palette.background
	local mask = surfaceData.mask

	if (!mask.drawn) then
		DrawMask(self, mask, #surfaceData.key)
	end

	if (self.ink) then
		-- the cells as they'd be inked, in a picture of their own first (the buffer times the dots)
		local scratchTexture, scratchMat = Scratch()

		render.PushRenderTarget(scratchTexture)
		cam.Start2D()
			render.Clear(0, 0, 0, 255, true, true)
			render.PushFilterMag(TEXFILTER.POINT)
			render.PushFilterMin(TEXFILTER.POINT)
			surface.SetDrawColor(255, 255, 255)
			surface.SetMaterial(surfaceData.bufferMaterial)
			surface.DrawTexturedRect(0, 0, width, height)
			render.PopFilterMin()
			render.PopFilterMag()
			render.OverrideBlend(true, BLEND_DST_COLOR, BLEND_ZERO, BLENDFUNC_ADD)
			surface.SetMaterial(mask.material)
			surface.DrawTexturedRect(0, 0, width, height)
			render.OverrideBlend(false)
		cam.End2D()
		render.PopRenderTarget()

		local u, v = width / scratchTexture:Width(), height / scratchTexture:Height()

		render.PushRenderTarget(surfaceData.texture)
		cam.Start2D()
			render.Clear(background.r, background.g, background.b, 255, true, true)

			-- a backlight brighter at the edge its lamp is behind, fading across the whole panel
			if (self.backlight > 0) then
				surface.SetMaterial(gradientUp)
				surface.SetDrawColor(255, 255, 230, 255 * self.backlight)
				render.OverrideBlend(true, BLEND_SRC_ALPHA, BLEND_ONE, BLENDFUNC_ADD)
				surface.DrawTexturedRect(0, 0, width, height)
				render.OverrideBlend(false)
			end

			-- every cell faintly, as an unpowered panel shows them
			render.OverrideBlend(true, BLEND_ZERO, BLEND_ONE_MINUS_SRC_COLOR, BLENDFUNC_ADD)
			surface.SetMaterial(mask.material)
			surface.SetDrawColor(255 * self.ghost, 255 * self.ghost, 255 * self.ghost)
			surface.DrawTexturedRect(0, 0, width, height)

			-- the shadow the cells cast on the mirror behind, then the cells
			surface.SetMaterial(scratchMat)
			surface.SetDrawColor(255 * self.shadow, 255 * self.shadow, 255 * self.shadow)
			surface.DrawTexturedRectUV(self.shadowOffset, self.shadowOffset, width, height, 0, 0, u, v)
			surface.SetDrawColor(255 * self.ink, 255 * self.ink, 255 * self.ink)
			surface.DrawTexturedRectUV(0, 0, width, height, 0, 0, u, v)
			render.OverrideBlend(false)
		cam.End2D()
		render.PopRenderTarget()

		return
	end

	render.PushRenderTarget(surfaceData.texture)
	cam.Start2D()
		render.Clear(0, 0, 0, 255, true, true)

		-- the lit dots: the buffer, each dot a block, times the mask
		render.PushFilterMag(TEXFILTER.POINT)
		render.PushFilterMin(TEXFILTER.POINT)
		surface.SetDrawColor(255, 255, 255)
		surface.SetMaterial(surfaceData.bufferMaterial)
		surface.DrawTexturedRect(0, 0, width, height)
		render.PopFilterMin()
		render.PopFilterMag()

		render.OverrideBlend(true, BLEND_DST_COLOR, BLEND_ZERO, BLENDFUNC_ADD)
		surface.SetMaterial(mask.material)
		surface.DrawTexturedRect(0, 0, width, height)

		-- the grid's mesh across everything, and the filament wires
		if (self.mesh > 0) then
			local keep = 255 * (1 - self.mesh)

			surface.SetDrawColor(keep, keep, keep)

			for x = 0, width, self.pitch * 2 do
				surface.DrawRect(x, 0, 1, height)
			end

			for y = 0, height, self.pitch * 2 do
				surface.DrawRect(0, y, width, 1)
			end
		end

		render.OverrideBlend(true, BLEND_ONE, BLEND_ONE, BLENDFUNC_ADD)

		-- the glow: the buffer smoothly blown up, a little to each side, added under the dots
		if (self.glow > 0) then
			local level = 255 * self.glow / 4

			surface.SetDrawColor(level, level, level)
			surface.SetMaterial(surfaceData.bufferMaterial)

			for _, shift in ipairs({{-1, 0}, {1, 0}, {0, -1}, {0, 1}}) do
				surface.DrawTexturedRect(shift[1] * self.pitch, shift[2] * self.pitch, width, height)
			end
		end

		-- the dark dots, still seen, in the tint's dimmest colour; and the glass
		local dim = self.palette[display.DIM]

		surface.SetMaterial(mask.material)
		surface.SetDrawColor(dim.r * self.ghost * 2, dim.g * self.ghost * 2, dim.b * self.ghost * 2)
		surface.DrawTexturedRect(0, 0, width, height)
		surface.SetDrawColor(background)
		surface.DrawRect(0, 0, width, height)
		render.OverrideBlend(false)

		if (self.wires > 0) then
			surface.SetDrawColor(0, 0, 0, self.wireAlpha)

			for i = 1, self.wires do
				surface.DrawRect(0, math.floor(height * i / (self.wires + 1)), width, 1)
			end
		end
	cam.End2D()
	render.PopRenderTarget()
end

--- Paints rows of runs {column, text, style[, color][, scale]} onto a screen of this display, with the
--- cursor at (cursorX, cursorY) when cursorX > 0. `extra(display, surface)`, if given, draws what the device
--- shows besides its letters (a feed, a bar), before the glass goes over it: in the tube's pixels, or in a
--- dot display's own dots.
function DISPLAY:Paint(surfaceData, rows, cursorX, cursorY, extra)
	if (self.letters == "font") then
		PaintTube(self, surfaceData, rows, cursorX, cursorY, extra)
	else
		if (!atlasBuilt) then
			BuildAtlas()
		end

		PaintBuffer(self, surfaceData, rows, cursorX, cursorY, extra)
		PaintDots(self, surfaceData)
	end

	-- slow cells go on being painted until they have let go of what they showed before
	if (self.persistence > 0 and (surfaceData.bChanged or !surfaceData.painted)) then
		surfaceData.settleUntil = RealTime() + self.persistence * 5
	end

	surfaceData.bChanged = nil
	surfaceData.painted = true
	surfaceData.paintedAt = RealTime()
	surfaceData.cursorShown = display.CursorShown(cursorX)
end

--- Tells a screen its content changed (it is stale until painted, and slow cells settle after).
function DISPLAY:Changed(surfaceData)
	surfaceData.bChanged = true
end

--- Whether a screen should be painted again: its content changed, it was never painted (or was lost), its
--- cursor blinked, or its cells are still settling.
function DISPLAY:Stale(surfaceData, cursorX)
	return surfaceData.bChanged or !surfaceData.painted or display.CursorShown(cursorX) != surfaceData.cursorShown
		or (surfaceData.settleUntil != nil and RealTime() < surfaceData.settleUntil)
end

-- ------------------------------------------------------------------ pictures

-- A picture is what a device draws itself rather than writes on the grid: a camera's feed, a handheld's own
-- screen. A screen of one colour shows only a picture's light: greyed by a colour-modify pass, then drawn in
-- its own colour. A colour screen (`colour` in its spec) shows a picture as it is. A tube blooms a picture as
-- it does its letters: a blurred copy, small, its light added over it (`pictureGlow` of it).
display.pictures = display.pictures or {}

local GREYING = {
	["$pp_colour_addr"] = 0, ["$pp_colour_addg"] = 0, ["$pp_colour_addb"] = 0,
	["$pp_colour_brightness"] = -0.03, ["$pp_colour_contrast"] = 1.4, ["$pp_colour_colour"] = 0,
	["$pp_colour_mulr"] = 0, ["$pp_colour_mulg"] = 0, ["$pp_colour_mulb"] = 0,
	-- a screen pass reads no depth: without this it draws nothing
	["$ignorez"] = 1,
}

-- The greying pass's values for one picture: the shader takes its source by SetTexture only if it was named
-- when the material was made (otherwise it reads "error").
local function Greying(name)
	local values = table.Copy(GREYING)

	values["$fbtexture"] = name

	return values
end

--- A picture from a render target a device draws into: made once per target. Once the device has drawn
--- it, a screen readies it (`DISPLAY:Ready`) and shows it while it paints (`DISPLAY:DrawPicture`).
function display.Picture(texture)
	local name = texture:GetName()
	local picture = display.pictures[name]

	if (picture) then
		return picture
	end

	local width, height = texture:Width(), texture:Height()
	local grey = GetRenderTarget(name .. "Grey", width, height)
	local glow = GetRenderTarget(name .. "Glow", math.ceil(width / 4), math.ceil(height / 4))

	picture = {
		texture = texture,
		material = TextureMaterial(name .. "Picture", texture, {["$ignorez"] = 1}),
		grey = grey,
		greyMaterial = TextureMaterial(name .. "PictureGrey", grey, {["$ignorez"] = 1}),
		greying = CreateMaterial(name .. "PictureGreying", "g_colourmodify", Greying(name)),
		glow = glow,
		glowMaterial = TextureMaterial(name .. "PictureGlow", glow, {["$ignorez"] = 1}),
	}

	-- a material made in Lua takes a render target by the texture, not by its name
	picture.material:SetTexture("$basetexture", texture)
	picture.greyMaterial:SetTexture("$basetexture", grey)
	picture.greying:SetTexture("$fbtexture", texture)
	picture.glowMaterial:SetTexture("$basetexture", glow)
	display.pictures[name] = picture

	return picture
end

-- the glow's taps: the picture where it is, and a step off it on each diagonal
local GLOW_TAPS = {{0, 0}, {-1, -1}, {1, -1}, {-1, 1}, {1, 1}}

--- Readies a picture for this screen once its device has drawn it, and before this screen paints (not
--- while it paints: it draws into render targets of its own): greyed for a screen of one colour, its
--- glow blurred for a tube. A picture is readied for one screen at a time.
function DISPLAY:Ready(picture)
	local source = picture.material

	if (!self.colour) then
		render.PushRenderTarget(picture.grey)
			render.SetMaterial(picture.greying)
			render.DrawScreenQuad()
		render.PopRenderTarget()
		source = picture.greyMaterial
	end

	if ((self.pictureGlow or 0) > 0) then
		local glow = picture.glow
		local width, height, step = glow:Width(), glow:Height(), self.pictureBlur

		-- blurred by hand, five taps into a quarter of the size, so a screen can be painted anywhere in a
		-- frame (render.BlurRenderTarget, called mid-frame, leaves the frame unable to draw what follows)
		render.PushRenderTarget(glow)
		cam.Start2D()
			render.Clear(0, 0, 0, 255)
			surface.SetMaterial(source)
			surface.SetDrawColor(51, 51, 51)
			render.OverrideBlend(true, BLEND_ONE, BLEND_ONE, BLENDFUNC_ADD)

			for _, tap in ipairs(GLOW_TAPS) do
				surface.DrawTexturedRect(tap[1] * step, tap[2] * step, width, height)
			end

			render.OverrideBlend(false)
		cam.End2D()
		render.PopRenderTarget()
	end
end

--- Draws a readied picture into this screen as it paints (from `extra`), filling x, y, w, h with the part of
--- it from (u0, v0) to (u1, v1), all of it if not given: on a colour screen as it is, on a screen of one
--- colour in `style`'s colour (bright, if not given).
function DISPLAY:DrawPicture(picture, x, y, w, h, style, u0, v0, u1, v1)
	local color = self.colour and color_white or self.palette[style or display.BRIGHT]

	u0, v0, u1, v1 = u0 or 0, v0 or 0, u1 or 1, v1 or 1
	surface.SetDrawColor(color)
	surface.SetMaterial(self.colour and picture.material or picture.greyMaterial)
	surface.DrawTexturedRectUV(x, y, w, h, u0, v0, u1, v1)

	if ((self.pictureGlow or 0) > 0) then
		local glow = self.pictureGlow

		surface.SetDrawColor(color.r * glow, color.g * glow, color.b * glow)
		surface.SetMaterial(picture.glowMaterial)
		render.OverrideBlend(true, BLEND_ONE, BLEND_ONE, BLENDFUNC_ADD)
		surface.DrawTexturedRectUV(x, y, w, h, u0, v0, u1, v1)
		render.OverrideBlend(false)
	end
end

-- ------------------------------------------------------------------ in the world

--- Corners {top left, top right, bottom right, bottom left} in an entity's model space, as seen from the
--- front, to the world, just off its glass; and the way the glass faces.
function display.Corners(entity, corners, lift)
	local tl, tr, br, bl = entity:LocalToWorld(corners[1]), entity:LocalToWorld(corners[2]),
		entity:LocalToWorld(corners[3]), entity:LocalToWorld(corners[4])
	local out = (bl - tl):Cross(tr - tl):GetNormalized()
	local off = out * (lift or 0.2)

	return tl + off, tr + off, br + off, bl + off, out
end

--- Draws a screen onto its glass in the world: the picture, as bright as the tube is just now, and the bar
--- rolling down it. `seed` keeps one screen's roll apart from the next.
function DISPLAY:Draw(surfaceData, tl, tr, br, bl, seed)
	local now = RealTime()
	local level, tone = self.level, self.tone

	if (self.flicker > 0 or self.flickerSlow > 0 or self.dip > 0) then
		level = self.level + math.sin(now * 37) * self.flicker + math.sin(now * 3.1) * self.flickerSlow
			+ (math.random() < self.dipChance and -self.dip or 0)
	end

	level = math.min(level, 255)
	tone.r, tone.g, tone.b = level, level, level

	render.SetMaterial(surfaceData.material)
	render.DrawQuad(tl, tr, br, bl, tone)

	if (self.roll and self.roll > 0) then
		local t = (now * self.roll + (seed or 0) * 0.37) % self.rollPeriod
		local top, bottom = math.min(t, 1), math.min(t + self.rollHeight, 1)

		if (top < 1) then
			render.SetMaterial(gradientUp)
			render.DrawQuad(LerpVector(top, tl, bl), LerpVector(top, tr, br), LerpVector(bottom, tr, br),
				LerpVector(bottom, tl, bl), self.rollColor)
		end
	end
end

-- True while a device renders a view of the world into a picture (a camera's feed): screens seen in it are
-- drawn as they were last painted, and nothing is painted mid-view.
display.capturing = false

--- A machine's screen on its glass, each frame (from its entity's DrawTranslucent): `compose(entity)` gives
--- the grid it shows, asked at most every `every` seconds; the screen is painted again only when that grid
--- changed (or `bRepaint`), with `extra(self)` drawn over it; then it's drawn on the glass, `corners` in the
--- entity's model space (see display.Corners). Returns the glass's corners in the world and the way it
--- faces, or nothing before it is first painted.
function DISPLAY:Show(key, entity, corners, compose, every, extra, bRepaint)
	local glass = self:Surface(key)

	if (!display.capturing) then
		local now = RealTime()

		if ((glass.composeAt or 0) <= now) then
			glass.composeAt = now + (every or 0.5)

			local grid = compose(entity)
			local text = grid:Encode()

			if (text != glass.text) then
				glass.text = text
				glass.rows = grid:Runs()
				self:Changed(glass)
			end
		end

		if (glass.rows and (bRepaint or self:Stale(glass, 0))) then
			self:Paint(glass, glass.rows, 0, 0, extra)
		end
	end

	if (!glass.painted) then
		return
	end

	local tl, tr, br, bl, out = display.Corners(entity, corners, 0.12)

	self:Draw(glass, tl, tr, br, bl, entity:EntIndex())

	return tl, br, out
end

-- The six faces of the light round a model, in the engine's order (+x, -x, +y, -y, +z, -z).
local CUBE = {Vector(1, 0, 0), Vector(-1, 0, 0), Vector(0, 1, 0), Vector(0, -1, 0), Vector(0, 0, 1), Vector(0, 0, -1)}
local glowLights = {{type = MATERIAL_LIGHT_POINT, color = Vector(), pos = Vector()}}

--- Draws a machine's model (from its entity's Draw, in place of DrawModel) lit by the world and by its own
--- glass, and lights nothing else with it: the world's light round the model is taken once a second (it
--- stands still), and the glass's added as a point light at `pos` (a hand in front of its middle), for this
--- model only. A light in the world (Light, below) costs the world's surfaces in its reach being lit again
--- each frame; this costs a model drawn with its lighting set by hand.
function DISPLAY:DrawLit(entity, pos)
	if (!self.light or self.light <= 0) then
		entity:DrawModel()
		return
	end

	local lit, now = entity.ixDisplayLit, RealTime()

	if (!lit or lit.at < now) then
		local center = entity:WorldSpaceCenter()

		lit = lit or {}
		lit.at = now + 1

		for i, face in ipairs(CUBE) do
			lit[i] = render.ComputeLighting(center, face)
		end

		entity.ixDisplayLit = lit
	end

	local glow, color = glowLights[1], self.tintColors.light
	local strength = self.light * 4 / 255

	glow.color.x, glow.color.y, glow.color.z = color.r * strength, color.g * strength, color.b * strength
	glow.pos = pos
	glow.fiftyPercentDistance = self.lightSize * 0.5
	glow.zeroPercentDistance = self.lightSize

	render.SuppressEngineLighting(true)

	for i = 1, 6 do
		local face = lit[i]

		render.SetModelLighting(i - 1, face.x, face.y, face.z)
	end

	render.SetLocalModelLights(glowLights)
	entity:DrawModel()
	render.SetLocalModelLights()
	render.SuppressEngineLighting(false)
end

--- The glass's light on whoever stands at it, for a moment (call it each frame it should shine).
function DISPLAY:Light(index, tl, br, out)
	if (display.capturing or !self.light or self.light <= 0) then
		return
	end

	local light = DynamicLight(index)

	if (light) then
		local color = self.tintColors.light

		light.pos = (tl + br) / 2 + out * 10
		light.r, light.g, light.b = color.r, color.g, color.b
		light.brightness = self.light
		light.decay = 400
		light.size = self.lightSize
		light.dietime = CurTime() + 0.2
	end
end
