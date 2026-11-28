local PLUGIN = PLUGIN

-- Where the suit's own white patches are on each suit texture, in texels of its 1024 sheet:
-- {x0, y0, x1, y1}, the end exclusive. A sheet holds two copies of the shirt, one per torso bodygroup
-- ("citizen_1", then "citizen_2"). The chest patch is whole. The back patch is split down the spine
-- by the UV seam: `back[1]` is the half seen on the left from behind and ends at the seam, `back[2]`
-- starts at it. The female seam slants and its halves sit 6 texels apart, so no digit crosses it: the
-- back reads "47 112", the gap on the spine. Measured from the textures and the meshes' UVs of
-- Enhanced Citizens v4 (Workshop 677125227 and 677129372).
PLUGIN.sheets = {
	["models/bloo_ltcom_zel/citizens/citizen_sheet"] = {
		{chest = {170, 354, 206, 362}, back = {{437, 322, 461, 337}, {5, 324, 28, 338}}},
		{chest = {169, 757, 206, 766}, back = {{438, 726, 461, 740}, {5, 728, 28, 741}}}
	},
	["models/bloo_ltcom_zel/citizens/female/citizen_sheet"] = {
		{chest = {185, 297, 220, 306}, back = {{437, 268, 460, 284}, {44, 263, 63, 278}}},
		{chest = {185, 734, 221, 742}, back = {{437, 704, 460, 719}, {44, 699, 63, 714}}}
	}
}

PLUGIN.ink = Color(26, 24, 22, 240)
-- How far digits may be narrowed to stand taller in a narrow patch (1 = never), and the space added
-- between them, in digit heights: at least `spaceMin`, more up to `spaceMax` where the patch has room,
-- so the number spreads along its patch.
PLUGIN.narrowest, PLUGIN.spaceMin, PLUGIN.spaceMax = 0.7, 0.1, 0.25
-- Painted suits kept at once. A render target can't be freed, so they're reused, least recently
-- drawn first; each is the suit texture's size (1024²) × 4 bytes, 5.3 MB with its mipmaps.
-- The number is painted at the suit's own resolution, never finer: a sharper number than the cloth
-- it's on looks stuck on.
PLUGIN.slotCount = 16

-- Source's TEXTUREFLAGS_ANISOTROPIC; Garry's Mod defines no TEXTUREFLAGS_ globals.
local TEXTURE_ANISOTROPIC = 16

local function RenderTarget(name, width, height)
	return GetRenderTargetEx(name, width, height, RT_SIZE_LITERAL, MATERIAL_RT_DEPTH_NONE, TEXTURE_ANISOTROPIC,
		CREATERENDERTARGETFLAGS_AUTOMIPMAP, IMAGE_FORMAT_RGBA8888)
end

--[[ The digits, drawn large once (white, tinted when used) into a mipmapped atlas, so drawing them
small onto a suit filters their edges smoothly. ]]
local ATLAS = 1024
local GLYPH = 160 -- digit height in the atlas, pixels
local ADVANCE = 0.719 -- every digit's advance, in digit heights (cl_glyphs.lua)
local BEARING = 0.035 -- the clear space either side of a digit's ink within its advance, the least of any
local atlas, atlasMaterial, atlasPainted

-- Where digit `d` sits in the atlas: the top-left of its advance box.
local function GlyphOrigin(d)
	return (d % 5) * 192 + 32, 256 + math.floor(d / 5) * 256 + 48
end

local function PaintAtlas()
	atlas = atlas or RenderTarget("ixNumberPatchAtlas", ATLAS, ATLAS)

	render.PushRenderTarget(atlas)
	render.OverrideAlphaWriteEnable(true, true)
	render.Clear(255, 255, 255, 0)
	cam.Start2D()
		draw.NoTexture()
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
	render.OverrideAlphaWriteEnable(false)
	render.PopRenderTarget()

	atlasMaterial = atlasMaterial or CreateMaterial("ixNumberPatchAtlas", "UnlitGeneric", {
		["$basetexture"] = atlas:GetName(), ["$translucent"] = 1, ["$vertexcolor"] = 1, ["$vertexalpha"] = 1
	})
	atlasPainted = true
end

-- The printable box of a patch: a texel of patch shows round the digits, two on the seam side named
-- by `align` ("right" or "left").
local function Box(rect, align)
	return {
		x0 = rect[1] + (align == "left" and 2 or 1), y0 = rect[2] + 1,
		x1 = rect[3] - (align == "right" and 2 or 1), y1 = rect[4] - 1,
		align = align
	}
end

-- The width of `count` digits, ink to ink, in digit heights.
local function InkWidth(count)
	return count * ADVANCE - 2 * BEARING
end

-- The tallest digits `count` of which fit `box`, narrowed as far as PLUGIN.narrowest, the least space
-- between them.
local function FitHeight(count, box)
	return math.min(box.y1 - box.y0,
		(box.x1 - box.x0) / (InkWidth(count) * PLUGIN.narrowest + (count - 1) * PLUGIN.spaceMin))
end

-- How far `count` digits `height` tall must be narrowed to fit `box` with the least space between
-- them (1 = not at all).
local function Narrowing(count, box, height)
	return math.min(1, ((box.x1 - box.x0) / height - (count - 1) * PLUGIN.spaceMin) / InkWidth(count))
end

-- The space between `count` digits `height` tall at `narrow` of their width that spreads them along
-- `box`, within PLUGIN.spaceMin and spaceMax.
local function Spacing(count, box, height, narrow)
	if (count < 2) then return PLUGIN.spaceMax end

	local spare = ((box.x1 - box.x0) / height - narrow * InkWidth(count)) / (count - 1)

	return math.Clamp(spare, PLUGIN.spaceMin, PLUGIN.spaceMax)
end

-- Prints `text` in `box`, digits `height` texels tall at `narrow` of their width with `space` digit
-- heights between them, against the box's seam side or in the middle.
local function DrawDigits(text, box, height, narrow, space)
	local advance = (ADVANCE * narrow + space) * height
	local width = (InkWidth(#text) * narrow + (#text - 1) * space) * height
	local x = box.align == "right" and box.x1 - width or box.align == "left" and box.x0 or (box.x0 + box.x1 - width) / 2
	local y = (box.y0 + box.y1 - height) / 2
	local k = height / GLYPH -- texels per atlas pixel, upright

	x = x - BEARING * height * narrow -- from the ink's edge to the first advance box

	for ch in text:gmatch("%d") do
		local ox, oy = GlyphOrigin(tonumber(ch))
		local x0, x1 = x - 16 * k * narrow, x + (ADVANCE * GLYPH + 16) * k * narrow
		local y0, y1 = y - 24 * k, y + (GLYPH + 24) * k
		local u0, u1 = (ox - 16) / ATLAS, (ox + ADVANCE * GLYPH + 16) / ATLAS
		local v0, v1 = (oy - 24) / ATLAS, (oy + GLYPH + 24) / ATLAS

		surface.DrawPoly({
			{x = x0, y = y0, u = u0, v = v0}, {x = x1, y = y0, u = u1, v = v0},
			{x = x1, y = y1, u = u1, v = v1}, {x = x0, y = y1, u = u0, v = v1}
		})

		x = x + advance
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

-- Paints `slot`: the suit, then the number on each shirt's patches.
local function Paint(slot)
	if (!atlasPainted) then PaintAtlas() end

	local number = slot.number
	local first, rest = number:sub(1, 2), number:sub(3)

	render.PushRenderTarget(slot.texture)
	cam.Start2D()
		surface.SetMaterial(CopyMaterial(slot.sheet, slot.base))
		surface.SetDrawColor(255, 255, 255)
		surface.DrawTexturedRect(0, 0, slot.size, slot.size)

		surface.SetMaterial(atlasMaterial)
		surface.SetDrawColor(PLUGIN.ink)

		for _, shirt in ipairs(PLUGIN.sheets[slot.sheet]) do
			local chest = Box(shirt.chest)
			local left, right = Box(shirt.back[1], "right"), Box(shirt.back[2], "left")

			local height = FitHeight(#number, chest)
			local narrow = Narrowing(#number, chest, height)

			DrawDigits(number, chest, height, narrow, Spacing(#number, chest, height, narrow))

			-- both halves of the back alike, so the number reads as one: the height the tighter half
			-- allows, narrowed and spaced as that half needs
			height = math.min(FitHeight(#first, left), FitHeight(#rest, right))
			narrow = math.min(Narrowing(#first, left, height), Narrowing(#rest, right, height))

			local space = math.min(Spacing(#first, left, height, narrow), Spacing(#rest, right, height, narrow))

			DrawDigits(first, left, height, narrow, space)
			DrawDigits(rest, right, height, narrow, space)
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
	local number = client:GetNetVar("patchNumber")

	if (!isstring(number) or !number:find("^%d+$")) then return end

	local suit = SuitOf(client)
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
