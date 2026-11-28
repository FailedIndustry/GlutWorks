local PLUGIN = PLUGIN

--[[ Where the numbers go on each suit texture. A sheet holds two copies of the shirt, one per torso
bodygroup ("citizen_1", then "citizen_2"); every model of a gender shares these meshes. Measured from
the textures and meshes of Enhanced Citizens v4 (Workshop 677125227 and 677129372).

`chest` is the suit's own chest patch, {x0, y0, x1, y1} in texels (end exclusive); the digits are
fitted into it.

The suit's back patch is split down the spine by the UV seam, and its artist drew the halves a few
texels apart, so on the body it shows a step. The back is therefore painted over with one patch that
crosses the spine, drawn through each half: `rect` is that half's old patch, which the new one
covers, and `map` {a, b, c, d, e, f} takes body inches to its texels (u = a s + b t + c,
v = d s + e t + f; s grows to the viewer's right from the spine, seen from behind, t downward). Each
map is pinned to its half's seam vertices, so both halves put a height at the same place along the
spine, and fitted to the torso mesh round the old patch (tools/fitmaps.py). The first half draws
only s <= 0, the second s >= 0. ]]
PLUGIN.sheets = {
	["models/bloo_ltcom_zel/citizens/citizen_sheet"] = {
		{chest = {170, 354, 206, 362}, back = {
			{rect = {437, 322, 461, 337}, map = {10.8375, -0.0000, 461.21, -0.3279, 11.3965, 1009.77}, to = 0},
			{rect = {5, 324, 28, 338}, map = {10.8307, 0.0186, 5.33, 0.2653, 11.1314, 994.76}, from = 0}
		}},
		{chest = {169, 757, 206, 766}, back = {
			{rect = {438, 726, 461, 740}, map = {10.8544, 0.0000, 461.21, -0.3026, 11.2535, 1405.83}, to = 0},
			{rect = {5, 728, 28, 741}, map = {10.8244, 0.0332, 6.16, 0.2447, 11.0875, 1396.53}, from = 0}
		}}
	},
	["models/bloo_ltcom_zel/citizens/female/citizen_sheet"] = {
		{chest = {185, 297, 220, 306}, back = {
			{rect = {437, 268, 460, 284}, map = {12.5300, 1.8956, 567.32, -1.8378, 12.5148, 984.75}, to = 0},
			{rect = {44, 263, 63, 278}, map = {12.4538, -2.1889, -80.57, 2.1520, 12.4637, 976.15}, from = 0}
		}},
		{chest = {185, 734, 221, 742}, back = {
			{rect = {437, 704, 460, 719}, map = {12.5274, 1.8956, 567.32, -1.8554, 12.5231, 1418.94}, to = 0},
			{rect = {44, 699, 63, 714}, map = {12.4499, -2.1889, -80.57, 2.1651, 12.4709, 1410.30}, from = 0}
		}}
	}
}

PLUGIN.ink = Color(26, 24, 22, 240)
PLUGIN.patchColor = Color(142, 140, 118) -- with the patch's grain, the suit's own patches' colour
-- On the chest: how far digits may be narrowed to stand taller (1 = never), and the space between
-- them in digit heights, at least `spaceMin`, up to `spaceMax` where the patch has room.
PLUGIN.narrowest, PLUGIN.spaceMin, PLUGIN.spaceMax = 0.7, 0.1, 0.25
-- On the back, which is drawn to fit its number: the digits' width and the space between them.
PLUGIN.backNarrow, PLUGIN.backSpace = 0.85, 0.15
-- Painted suits kept at once. A render target can't be freed, so they're reused, least recently
-- used first; each is the suit texture's size (1024²) × 4 bytes, 5.3 MB with its mipmaps.
-- The number is painted at the suit's own resolution, never finer: a sharper number than the cloth
-- it's on looks stuck on.
PLUGIN.slotCount = 16

-- Source's TEXTUREFLAGS_ANISOTROPIC; Garry's Mod defines no TEXTUREFLAGS_ globals.
local TEXTURE_ANISOTROPIC = 16
-- The back's halves draw this far past the spine (inches), into texels beyond their island's edge,
-- so filtering at the seam finds patch on both sides.
local SEAM_OVERLAP = 0.2

local function RenderTarget(name, width, height)
	return GetRenderTargetEx(name, width, height, RT_SIZE_LITERAL, MATERIAL_RT_DEPTH_NONE, TEXTURE_ANISOTROPIC,
		CREATERENDERTARGETFLAGS_AUTOMIPMAP, IMAGE_FORMAT_RGBA8888)
end

--[[ The atlas: the patch's cloth and the ten digits, drawn large once (white, tinted when used) and
mipmapped, so drawing them small onto a suit filters their edges smoothly. ]]
local ATLAS = 1024
local GLYPH = 160 -- digit height in the atlas, pixels
local ADVANCE = 0.719 -- every digit's advance, in digit heights (cl_glyphs.lua)
local BEARING = 0.035 -- the clear space either side of a digit's ink within its advance, the least of any
-- the patch's cloth (3:1), with 16 clear pixels round it so its edge filters soft
local TILE = {x = 16, y = 16, w = 540, h = 180, margin = 16}
local atlas, atlasMaterial, atlasPainted

-- Where digit `d` sits in the atlas: the top-left of its advance box.
local function GlyphOrigin(d)
	return (d % 5) * 192 + 32, 256 + math.floor(d / 5) * 256 + 48
end

-- A small deterministic generator (Park-Miller, exact in doubles), so the cloth's grain is the same on
-- every client.
local function Grain(seed)
	local state = seed

	return function(low, high)
		state = state * 16807 % 2147483647
		return low + (high - low) * state / 2147483647
	end
end

local function PaintAtlas()
	atlas = atlas or RenderTarget("ixNumberPatchAtlas", ATLAS, ATLAS)

	render.PushRenderTarget(atlas)
	render.OverrideAlphaWriteEnable(true, true)
	-- coverage adds up in alpha, so a mark on the cloth leaves it opaque
	render.OverrideBlend(true, BLEND_SRC_ALPHA, BLEND_ONE_MINUS_SRC_ALPHA, BLENDFUNC_ADD,
		BLEND_ONE, BLEND_ONE_MINUS_SRC_ALPHA, BLENDFUNC_ADD)
	render.Clear(255, 255, 255, 0)
	cam.Start2D()
		draw.NoTexture()

		-- the patch: cloth, a turned edge, a dashed stitch, grain
		local x, y, w, h = TILE.x, TILE.y, TILE.w, TILE.h
		local random = Grain(7)

		surface.SetDrawColor(255, 255, 255, 255)
		surface.DrawRect(x, y, w, h)
		surface.SetDrawColor(222, 222, 222, 255)
		surface.DrawOutlinedRect(x, y, w, h, 8)
		surface.SetDrawColor(200, 200, 200, 255)

		for dash = x + 18, x + w - 30, 20 do
			surface.DrawRect(dash, y + 16, 12, 3)
			surface.DrawRect(dash, y + h - 19, 12, 3)
		end

		for dash = y + 18, y + h - 30, 20 do
			surface.DrawRect(x + 16, dash, 3, 12)
			surface.DrawRect(x + w - 19, dash, 3, 12)
		end

		for _ = 1, 700 do
			local grey = random(200, 248)
			local size = random(2, 6)

			surface.SetDrawColor(grey, grey, grey, random(40, 160))
			surface.DrawRect(x + random(8, w - 14), y + random(8, h - 14), size, size)
		end

		-- the digits, from their triangles
		surface.SetDrawColor(255, 255, 255, 255)

		for d = 0, 9 do
			local ox, oy = GlyphOrigin(d)
			local tris = PLUGIN.glyphs[tostring(d)].tris
			local scale = GLYPH / 1000

			for i = 1, #tris, 6 do
				surface.DrawPoly({
					{x = ox + tris[i] * scale, y = oy + tris[i + 1] * scale},
					{x = ox + tris[i + 2] * scale, y = oy + tris[i + 3] * scale},
					{x = ox + tris[i + 4] * scale, y = oy + tris[i + 5] * scale}
				})
			end
		end
	cam.End2D()
	render.OverrideBlend(false)
	render.OverrideAlphaWriteEnable(false)
	render.PopRenderTarget()

	atlasMaterial = atlasMaterial or CreateMaterial("ixNumberPatchAtlas", "UnlitGeneric", {
		["$basetexture"] = atlas:GetName(), ["$translucent"] = 1, ["$vertexcolor"] = 1, ["$vertexalpha"] = 1
	})
	atlasPainted = true
end

-- The width of `count` digits, ink to ink, in digit heights.
local function InkWidth(count)
	return count * ADVANCE - 2 * BEARING
end

--[[ The chest: digits fitted into the suit's own patch, in texels. ]]

-- The printable box of a patch: a texel of patch shows round the digits.
local function Box(rect)
	return {x0 = rect[1] + 1, y0 = rect[2] + 1, x1 = rect[3] - 1, y1 = rect[4] - 1}
end

local function DrawChest(number, rect)
	local box = Box(rect)
	local count = #number
	local w, h = box.x1 - box.x0, box.y1 - box.y0
	-- as tall as the box allows, narrowed as far as PLUGIN.narrowest; then spread along it
	local height = math.min(h, w / (InkWidth(count) * PLUGIN.narrowest + (count - 1) * PLUGIN.spaceMin))
	local narrow = math.min(1, (w / height - (count - 1) * PLUGIN.spaceMin) / InkWidth(count))
	local space = count < 2 and 0 or math.Clamp((w / height - narrow * InkWidth(count)) / (count - 1),
		PLUGIN.spaceMin, PLUGIN.spaceMax)
	local step = (ADVANCE * narrow + space) * height
	local x = (box.x0 + box.x1 - (InkWidth(count) * narrow + (count - 1) * space) * height) / 2
		- BEARING * height * narrow
	local y = (box.y0 + box.y1 - height) / 2
	local k = height / GLYPH -- texels per atlas pixel, upright

	for ch in number:gmatch("%d") do
		local ox, oy = GlyphOrigin(tonumber(ch))
		local x0, x1 = x - 16 * k * narrow, x + (ADVANCE * GLYPH + 16) * k * narrow
		local y0, y1 = y - 24 * k, y + (GLYPH + 24) * k
		local u0, u1 = (ox - 16) / ATLAS, (ox + ADVANCE * GLYPH + 16) / ATLAS
		local v0, v1 = (oy - 24) / ATLAS, (oy + GLYPH + 24) / ATLAS

		surface.DrawPoly({
			{x = x0, y = y0, u = u0, v = v0}, {x = x1, y = y0, u = u1, v = v0},
			{x = x1, y = y1, u = u1, v = v1}, {x = x0, y = y1, u = u0, v = v1}
		})

		x = x + step
	end
end

--[[ The back: one patch across the spine, in body inches, drawn through each half's map. ]]

-- Body inches of texel (u, v) through `map`.
local function ToBody(map, u, v)
	local a, b, c, d, e, f = unpack(map)
	local det = a * e - b * d

	u, v = u - c, v - f

	return (e * u - b * v) / det, (a * v - d * u) / det
end

-- Draws the atlas rectangle (ax0, ay0)-(ax1, ay1) over the body rectangle (s0, t0)-(s1, t1),
-- through `map` onto the suit, keeping only from <= s <= to.
local function DrawPiece(map, s0, t0, s1, t1, ax0, ay0, ax1, ay1, from, to)
	if (from and s0 < from) then
		ax0 = ax0 + (ax1 - ax0) * (from - s0) / (s1 - s0)
		s0 = from
	end

	if (to and s1 > to) then
		ax1 = ax1 - (ax1 - ax0) * (s1 - to) / (s1 - s0)
		s1 = to
	end

	if (s1 <= s0) then return end

	local a, b, c, d, e, f = unpack(map)
	local function Corner(s, t, ax, ay)
		return {x = a * s + b * t + c, y = d * s + e * t + f, u = ax / ATLAS, v = ay / ATLAS}
	end

	surface.DrawPoly({
		Corner(s0, t0, ax0, ay0), Corner(s1, t0, ax1, ay0), Corner(s1, t1, ax1, ay1), Corner(s0, t1, ax0, ay1)
	})
end

local function DrawBack(number, pieces)
	-- the body rectangle the old halves cover, each kept to its side of the spine
	local s0, t0, s1, t1 = math.huge, math.huge, -math.huge, -math.huge
	local texel = 0 -- inches per texel, the largest of the halves

	for _, piece in ipairs(pieces) do
		local r = piece.rect

		for _, corner in ipairs({{r[1], r[2]}, {r[3], r[2]}, {r[3], r[4]}, {r[1], r[4]}}) do
			local s, t = ToBody(piece.map, corner[1], corner[2])

			s = math.Clamp(s, piece.from or -math.huge, piece.to or math.huge)
			s0, s1, t0, t1 = math.min(s0, s), math.max(s1, s), math.min(t0, t), math.max(t1, t)
		end

		texel = math.max(texel, 1 / piece.map[1])
	end

	-- a texel of patch past the old one all round; the digits a little over a texel inside
	s0, t0, s1, t1 = s0 - texel, t0 - texel, s1 + texel, t1 + texel

	local margin = 1.3 * texel
	local height = t1 - t0 - 2 * margin
	local narrow, count, first = PLUGIN.backNarrow, #number, math.floor(#number / 2)
	local step = (ADVANCE * narrow + PLUGIN.backSpace) * height
	local ink = (ADVANCE - 2 * BEARING) * narrow * height
	-- the spine lies in the middle of the space after the first group, so no digit crosses the seam
	local left = (step - ink) / 2 - first * step
	local width = (count - 1) * step + ink
	local centre = left + width / 2
	-- the patch centred on its number, wide enough to cover the old halves
	local half = math.max(centre - s0, s1 - centre, width / 2 + 2 * margin)
	local top = (t0 + t1) / 2 - height / 2
	local k = height / GLYPH -- inches per atlas pixel of a digit, upright

	for _, piece in ipairs(pieces) do
		local from, to = piece.from and piece.from - SEAM_OVERLAP, piece.to and piece.to + SEAM_OVERLAP
		local ms, mt = 2 * half * TILE.margin / TILE.w, (t1 - t0) * TILE.margin / TILE.h

		surface.SetDrawColor(PLUGIN.patchColor)
		DrawPiece(piece.map, centre - half - ms, t0 - mt, centre + half + ms, t1 + mt,
			TILE.x - TILE.margin, TILE.y - TILE.margin, TILE.x + TILE.w + TILE.margin, TILE.y + TILE.h + TILE.margin,
			from, to)

		surface.SetDrawColor(PLUGIN.ink)

		local i = 0

		for ch in number:gmatch("%d") do
			local ox, oy = GlyphOrigin(tonumber(ch))
			local s = left + i * step - BEARING * narrow * height -- the advance box's left edge

			DrawPiece(piece.map, s - 16 * k * narrow, top - 24 * k, s + (ADVANCE * GLYPH + 16) * k * narrow,
				top + (GLYPH + 24) * k, ox - 16, oy - 24, ox + ADVANCE * GLYPH + 16, oy + GLYPH + 24, from, to)

			i = i + 1
		end
	end
end

-- Materials that copy each suit texture into a render target, made with that texture: surface
-- insets a quad's UVs by half a texel of the texture its material was made with, so one made
-- with another texture and switched would draw the suit scaled. (render.DrawTextureToScreenRect
-- would size its quad by the window, not the render target.)
local copies = {}

local function CopyMaterial(sheet, base)
	copies[sheet] = copies[sheet] or CreateMaterial("ixNumberPatchCopy" .. table.Count(copies), "UnlitGeneric", {
		["$basetexture"] = base:GetName(), ["$vertexcolor"] = 1, ["$ignorez"] = 1
	})

	return copies[sheet]
end

-- Paints `slot`: the suit, then the number on each shirt's chest and back.
local function Paint(slot)
	if (!atlasPainted) then PaintAtlas() end

	render.PushRenderTarget(slot.texture)
	cam.Start2D()
		surface.SetMaterial(CopyMaterial(slot.sheet, slot.base))
		surface.SetDrawColor(255, 255, 255)
		surface.DrawTexturedRect(0, 0, slot.size, slot.size)

		surface.SetMaterial(atlasMaterial)

		for _, shirt in ipairs(PLUGIN.sheets[slot.sheet]) do
			surface.SetDrawColor(PLUGIN.ink)
			DrawChest(slot.number, shirt.chest)
			DrawBack(slot.number, shirt.back)
		end
	cam.End2D()
	render.PopRenderTarget()

	slot.painted = true
end

-- A copy of the suit's material (its .vmt, so shading, normal map and flags match) drawing `texture`.
local function SheetMaterial(name, sheet, texture)
	local text = file.Read("materials/" .. sheet .. ".vmt", "GAME") or ""
	local values = util.KeyValuesToTable(text) or {}

	values["$basetexture"] = texture:GetName()

	return CreateMaterial(name, text:match("^%s*\"?([%w_]+)") or "VertexLitGeneric", values)
end

PLUGIN.slots = PLUGIN.slots or {}

-- The painted suit for `number` on `sheet`, made or reused; nil while every slot is in use, and the
-- suit is drawn as it is. It is painted before the next frame (PreRender), not in the middle of one.
local function SlotFor(sheet, number)
	local key = sheet .. "|" .. number
	local now = RealTime()
	local spare

	for _, slot in ipairs(PLUGIN.slots) do
		if (slot.key == key) then
			slot.used = now
			return slot
		end

		if (slot.used < now - 1 and (!spare or slot.used < spare.used)) then
			spare = slot
		end
	end

	local base = Material(sheet):GetTexture("$basetexture")

	if (#PLUGIN.slots < PLUGIN.slotCount) then
		local name = "ixNumberPatch" .. #PLUGIN.slots + 1
		local size = base:Width()

		spare = {name = name, size = size, materials = {}, texture = RenderTarget(name, size, size)}
		PLUGIN.slots[#PLUGIN.slots + 1] = spare
	elseif (!spare) then
		return
	end

	spare.key, spare.sheet, spare.number, spare.base = key, sheet, number, base
	spare.used, spare.painted = now, false
	spare.materials[sheet] = spare.materials[sheet] or SheetMaterial(spare.name .. "_" .. table.Count(spare.materials),
		sheet, spare.texture)
	spare.material = spare.materials[sheet]

	return spare
end

local suits = {}

-- The suit material's index on `entity`'s model and the sheet it uses, or false.
local function SuitOf(entity)
	local model = entity:GetModel()

	if (!model) then return false end

	if (suits[model] == nil) then
		local materials = entity:GetMaterials()

		if (#materials == 0) then return false end

		suits[model] = false

		for i, name in ipairs(materials) do
			name = name:lower():gsub("\\", "/")

			if (PLUGIN.sheets[name]) then
				suits[model] = {index = i - 1, sheet = name}
				break
			end
		end
	end

	return suits[model]
end

-- The number `entity` wears, if any: a player's, a body's copied from its player on the server, or
-- one a client-side ragdoll was given when it was made.
local function NumberOf(entity)
	local number = entity.ixPatchNumber or entity:GetNetVar("patchNumber")

	return isstring(number) and number:find("^%d+$") and number or nil
end

function PLUGIN:PreRender()
	for _, slot in ipairs(self.slots) do
		if (!slot.painted and slot.key) then Paint(slot) end
	end
end

-- A device reset (alt-tab from fullscreen, a resolution change) can wipe render targets.
function PLUGIN:OnScreenSizeChanged()
	atlasPainted = false

	for _, slot in ipairs(self.slots) do slot.painted = false end
end

function PLUGIN:PrePlayerDraw(client)
	local number = NumberOf(client)
	local suit = number and SuitOf(client)
	local slot = suit and SlotFor(suit.sheet, number)

	if (slot and slot.painted) then
		render.MaterialOverrideByIndex(suit.index, slot.material)
		client.ixPatchIndex = suit.index
	end
end

function PLUGIN:PostPlayerDraw(client)
	if (client.ixPatchIndex) then
		render.MaterialOverrideByIndex(client.ixPatchIndex, nil)
		client.ixPatchIndex = nil
	end
end

--[[ Bodies: knocked-out players and corpses are ragdolls. Their drawing is Helix's (its pac plugin
sets their RenderOverride), so each wears its painted suit as a client-side sub-material instead,
kept in use, and swapped if its slot changes, every frame while the body exists. ]]
PLUGIN.bodies = PLUGIN.bodies or {}

function PLUGIN:OnEntityCreated(entity)
	if (entity:GetClass() == "prop_ragdoll") then
		self.bodies[entity] = true
	end
end

-- A client-side death ragdoll (when no corpse is made) takes its player's number.
function PLUGIN:CreateClientsideRagdoll(owner, ragdoll)
	local number = IsValid(owner) and NumberOf(owner)

	if (number) then
		ragdoll.ixPatchNumber = number
		self.bodies[ragdoll] = true
	end
end

function PLUGIN:Think()
	for body in pairs(self.bodies) do
		if (!IsValid(body)) then
			self.bodies[body] = nil
		else
			local number = NumberOf(body)
			local suit = number and SuitOf(body)
			local slot = suit and SlotFor(suit.sheet, number)
			local material = slot and slot.painted and "!" .. slot.material:GetName()

			if (material and body.ixPatchMaterial != material) then
				body:SetSubMaterial(suit.index, material)
				body.ixPatchMaterial = material
			elseif (!slot and body.ixPatchMaterial) then
				body:SetSubMaterial()
				body.ixPatchMaterial = nil
			end
		end
	end
end

for _, entity in ipairs(ents.FindByClass("prop_ragdoll")) do
	PLUGIN.bodies[entity] = true
end
