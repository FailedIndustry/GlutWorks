local PLUGIN = PLUGIN

-- Where the white patches are on each suit texture, in texels of its 1024 sheet: {x0, y0, x1, y1},
-- the end exclusive. A sheet holds two copies of the shirt, one per torso bodygroup ("citizen_1",
-- then "citizen_2"). The chest patch is whole. The back patch is split down the spine by the UV
-- seam: `back[1]` is the half seen on the left from behind and ends at the seam, `back[2]` starts
-- at it. The female seam slants and its halves sit 6 texels apart, so no digit crosses it: the back
-- reads "47 112", the gap on the spine. Measured from the textures and the meshes' UVs of Enhanced
-- Citizens v4 (Workshop 677125227 and 677129372).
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

PLUGIN.ink = Color(30, 28, 26, 235)
-- Painted suits kept at once. A render target can't be freed, so they're reused, least recently
-- drawn first; each is size² × 4 bytes and a third more for its mipmaps.
PLUGIN.slotCount = 16

local scale = CreateClientConVar("ix_numberpatch_scale", "1", true, false,
	"Size of a painted suit texture: 1 = 1024 (the suit's own), 2 = 2048.", 1, 4)

-- Roboto's digits stand 0.61 of its line height, centred 0.49 of it from the top.
local FONT_FACE = "Roboto Condensed"
local DIGIT_HEIGHT, DIGIT_CENTRE = 0.61, 0.49

local fonts = {}

local function Font(size)
	if (!fonts[size]) then
		fonts[size] = "ixNumberPatch" .. size
		surface.CreateFont(fonts[size], {font = FONT_FACE, size = size, weight = 700, antialias = true})
	end

	return fonts[size]
end

-- The printable box of a patch, in pixels of a sheet painted `k` times the suit's own size: a texel
-- of cloth shows round the digits, two on the seam side named by `align` ("right" or "left").
local function Box(rect, k, align)
	local margin, seamGap = k, 2 * k

	return {
		x0 = rect[1] * k + (align == "left" and seamGap or margin), y0 = rect[2] * k + margin,
		x1 = rect[3] * k - (align == "right" and seamGap or margin), y1 = rect[4] * k - margin,
		align = align
	}
end

-- The largest font size at which `text` fits `box`.
local function FitSize(text, box)
	local size = math.ceil((box.y1 - box.y0) / DIGIT_HEIGHT) + 1

	while (size > 4) do
		surface.SetFont(Font(size))
		local w, h = surface.GetTextSize(text)

		if (w <= box.x1 - box.x0 and h * DIGIT_HEIGHT <= box.y1 - box.y0) then break end

		size = size - 1
	end

	return size
end

-- Prints `text` in `box` at font `size`, against its seam side or in the middle.
local function DrawDigits(text, box, size)
	surface.SetFont(Font(size))

	local w, h = surface.GetTextSize(text)
	local x = box.align == "right" and box.x1 - w or box.align == "left" and box.x0 or (box.x0 + box.x1 - w) / 2

	surface.SetTextColor(PLUGIN.ink)
	surface.SetTextPos(math.Round(x), math.Round((box.y0 + box.y1) / 2 - h * DIGIT_CENTRE))
	surface.DrawText(text)
end

local function Paint(slot)
	local base = Material(slot.sheet):GetTexture("$basetexture")
	local size, k = slot.size, slot.size / 1024
	local half = math.floor(#slot.number / 2)
	local first, rest = slot.number:sub(1, half), slot.number:sub(half + 1)

	render.PushRenderTarget(slot.texture)
	cam.Start2D()
		render.DrawTextureToScreenRect(base, 0, 0, size, size)

		for _, shirt in ipairs(PLUGIN.sheets[slot.sheet]) do
			local chest = Box(shirt.chest, k)
			local left, right = Box(shirt.back[1], k, "right"), Box(shirt.back[2], k, "left")
			-- both halves of the back at one size, so the number reads as one
			local backSize = math.min(FitSize(first, left), FitSize(rest, right))

			DrawDigits(slot.number, chest, FitSize(slot.number, chest))
			DrawDigits(first, left, backSize)
			DrawDigits(rest, right, backSize)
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

-- The painted suit for `number` on `sheet`, made or reused; nil while every slot is in use.
-- It is painted before the next frame (PreRender), not in the middle of drawing one.
local function SlotFor(sheet, number)
	local size = 1024 * scale:GetInt()
	local key = sheet .. "|" .. number .. "|" .. size
	local now = RealTime()
	local spare, count

	count = 0

	for _, slot in ipairs(PLUGIN.slots) do
		if (slot.key == key) then
			slot.used = now
			return slot
		end

		if (slot.size == size) then
			count = count + 1

			if (slot.used < now - 1 and (!spare or slot.used < spare.used)) then
				spare = slot
			end
		end
	end

	if (count < PLUGIN.slotCount) then
		spare = {size = size, materials = {}}
		spare.name = string.format("ixNumberPatch%d_%d", size, count + 1)
		spare.texture = GetRenderTargetEx(spare.name, size, size, RT_SIZE_LITERAL, MATERIAL_RT_DEPTH_NONE,
			TEXTUREFLAGS_ANISOTROPIC, CREATERENDERTARGETFLAGS_AUTOMIPMAP, IMAGE_FORMAT_RGBA8888)
		PLUGIN.slots[#PLUGIN.slots + 1] = spare
	elseif (!spare) then
		return
	end

	spare.key, spare.sheet, spare.number, spare.used, spare.painted = key, sheet, number, now, false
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
		if (!slot.painted and slot.key) then
			Paint(slot)
		end
	end
end

-- A device reset (alt-tab from fullscreen, a resolution change) can wipe render targets.
function PLUGIN:OnScreenSizeChanged()
	for _, slot in ipairs(self.slots) do
		slot.painted = false
	end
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
