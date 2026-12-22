local PLUGIN = PLUGIN

--[[ Where the suit's own patches are on its texture (Enhanced Citizens v4, Workshop 677125227 and 677129372). Each
texture has two shirts, one per value of the torso bodygroup, and every model of a gender wears the same.

A place on a patch is measured from 0 to 1 across it and down it, and a map says where on the texture that is:
{x, y, x, y, x, y}, the texels of the patch's top left, top right and bottom left. `size` is the patch in texels.
The back's is split at `spine` by a seam in the texture, so it has two maps, of the whole patch as each half of
the shirt would show it: left then right, seen from behind. They were fitted to the model's mesh, and are within
0.8 of a texel of it everywhere on the patch, and 0.1 of each other along the spine. ]]
PLUGIN.sheets = {
	["models/bloo_ltcom_zel/citizens/citizen_sheet"] = {
		name = "Male",
		model = "models/player/zelpa/male_01_extended.mdl", -- one that wears it, for layers to read its mesh from
		{
			chest = {size = {36, 8}, {170, 354, 206, 354, 170, 362}},
			back = {size = {50.6, 15.2}, spine = 0.492,
				{437, 322.7, 486.2, 320, 437, 338.4}, {-20.1, 321.1, 29.3, 323.2, -20.1, 336.5}}
		},
		{
			chest = {size = {37, 9}, {169, 757, 206, 757, 169, 766}},
			back = {size = {49.1, 15.7}, spine = 0.495,
				{436.7, 726.1, 484.9, 723.6, 437.4, 742.4}, {-20.3, 724.7, 28, 726.6, -19.7, 740.7}}
		}
	},
	["models/bloo_ltcom_zel/citizens/female/citizen_sheet"] = {
		name = "Female",
		model = "models/player/zelpa/female_01_extended.mdl",
		{
			chest = {size = {35, 9}, {185, 297, 220, 297, 185, 306}},
			back = {size = {42.3, 14.6}, spine = 0.541,
				{435.9, 270.5, 479.6, 264.2, 438, 285.8}, {20.6, 257.4, 64, 264.8, 18.2, 272.6}}
		},
		{
			chest = {size = {36, 8}, {185, 734, 221, 734, 185, 742}},
			back = {size = {43.4, 14.7}, spine = 0.540,
				{435.9, 706.5, 480.4, 699.9, 437.8, 722}, {19.7, 693.2, 64, 700.8, 17.5, 708.6}}
		}
	}
}

-- The ink multiplies the patch beneath it, as dye soaks into cloth, so the patch's grime and shading run
-- through the digits. Each digit is drawn nine times, up to `softness` texels off its place and a ninth of the ink
-- each time: that smooths its edges, and leaves it as soft as the suit's own painting.
PLUGIN.ink = Color(66, 62, 56)
PLUGIN.softness = 0.5

-- Texels of bare patch kept round the digits: the chest patch is only 8 texels tall.
PLUGIN.border = 1.5

-- How far digits may be narrowed to stand taller (1 = never), and the space between them in digit
-- heights: at least `spaceMin`, up to `spaceMax` where the patch has room.
PLUGIN.narrowest, PLUGIN.spaceMin, PLUGIN.spaceMax = 0.7, 0.1, 0.25

-- Suits are painted while an inch of cloth is drawn at least this many pixels wide (about 13 m away at
-- 2560x1440, further through a scope): the digits read to about 4 m, so no one sees a number come or go.
PLUGIN.legible = 2.44

-- Painted suits kept at most, 5.3 MB each: a render target can't be freed, so they're made as needed and reused.
PLUGIN.slotCount = 16

-- Suits with layers to show and none of those are painted without the number and at a quarter of the size, however far
-- off: a stain is a colour, seen as far as the suit is. As many of these are kept at most, 448 KB each.
PLUGIN.farCount = 32

--[[ What else is painted into a suit after the number, in the order added (marks). A layer is a table:
`layer:Key(entity)` says what it would paint on that entity, as a string (nil for nothing), and gives the
data to paint it from; `layer:Paint(slot, data)` paints it into `slot.texture`, `slot.size`² texels. It runs in
a coroutine: `coroutine.yield()` between two draws leaves the rest to the next frame, so a costly layer never
holds one up. Suits whose keys match share a painted slot. ]]
PLUGIN.layers = PLUGIN.layers or {}

function PLUGIN:AddLayer(name, layer)
	for _, entry in ipairs(self.layers) do
		if (entry.name == name) then
			entry.layer = layer
			return
		end
	end

	self.layers[#self.layers + 1] = {name = name, layer = layer}
end

local SIZE = 1024 -- the suit textures' width and height, and the painted copies': a sharper number looks stuck on
local WHOLE = {0, 0, SIZE, 0, 0, SIZE} -- the map of a whole texture
local OVERLAP = 0.04 -- how far past the spine each half is drawn, so filtering finds the same patch on both sides
local GROOVE = 0.12 -- how far from the spine the groove along it in the normal map reaches
local TEXTURE_ANISOTROPIC = 16 -- Source's; Garry's Mod defines no TEXTUREFLAGS_ globals
local WHITE, MATTE = Color(255, 255, 255), Color(255, 255, 255, 0)
local TAPS = {{-1, -1}, {0, -1}, {1, -1}, {-1, 0}, {0, 0}, {1, 0}, {-1, 1}, {0, 1}, {1, 1}}

-- The digits' atlas: five across and two down, each in the middle of a cell CELL_W by CELL_H digit heights.
local CELL_W, CELL_H = 1.28, 1.6
-- A digit's width in digit heights, and the clear space either side of its ink within that.
local ADVANCE, BEARING = 0.719, 0.035

local function RenderTarget(name, width, height)
	return GetRenderTargetEx("ixNumberPatch" .. name, width, height or width, RT_SIZE_LITERAL, MATERIAL_RT_DEPTH_NONE,
		TEXTURE_ANISOTROPIC, CREATERENDERTARGETFLAGS_AUTOMIPMAP, IMAGE_FORMAT_RGBA8888)
end

local function Unlit(name, texture)
	return CreateMaterial("ixNumberPatch" .. name, "UnlitGeneric", {["$basetexture"] = texture, ["$translucent"] = 1,
		["$vertexcolor"] = 1, ["$vertexalpha"] = 1, ["$nocull"] = 1})
end

-- Where the place (x, y) is by `map`.
local function At(map, x, y)
	return map[1] + (map[3] - map[1]) * x + (map[5] - map[1]) * y, map[2] + (map[4] - map[2]) * x + (map[6] - map[2]) * y
end

-- Adds a corner to the mesh being drawn: at (x, y) by the map `to`, showing the texture at (u, v) by the map `from`.
local function Corner(to, x, y, from, u, v, color, tap)
	local px, py = At(to, x, y)
	local tu, tv = At(from, u, v)

	mesh.Position(px + (tap and tap[1] * PLUGIN.softness or 0), py + (tap and tap[2] * PLUGIN.softness or 0), 0)
	mesh.TexCoord(0, tu / SIZE, tv / SIZE)
	mesh.Color(color.r, color.g, color.b, color.a)
	mesh.AdvanceVertex()
end

local function Rect(to, x0, y0, x1, y1, from, u0, v0, u1, v1, color, tap)
	Corner(to, x0, y0, from, u0, v0, color, tap)
	Corner(to, x1, y0, from, u1, v0, color, tap)
	Corner(to, x1, y1, from, u1, v1, color, tap)
	Corner(to, x0, y1, from, u0, v1, color, tap)
end

-- Draws what `fn` adds, up to `count` quads, with `material`.
local function Quads(material, count, fn, ...)
	render.SetMaterial(material)
	mesh.Begin(MATERIAL_QUADS, count)
	fn(...)
	mesh.End()
end

-- The part of `patch`, across, that its map `i` draws: all of it, or a half of the back and a little past the spine.
local function Span(patch, i)
	local spine = patch.spine

	return i == 2 and spine - OVERLAP or -1, i == 1 and spine and spine + OVERLAP or 2
end

-- Adds `number` to the middle of `patch`: as tall as PLUGIN.border texels round it allow, narrowed as far as
-- PLUGIN.narrowest, then spread along it.
local function Digits(number, patch, ink)
	local count = #number
	local inked = count * ADVANCE - 2 * BEARING -- the digits' width, ink to ink, in digit heights
	local room, height = patch.size[1] - 2 * PLUGIN.border, patch.size[2] - 2 * PLUGIN.border

	height = math.min(height, room / (inked * PLUGIN.narrowest + (count - 1) * PLUGIN.spaceMin))
	room = room / height

	local narrow = math.min(1, (room - (count - 1) * PLUGIN.spaceMin) / inked)
	local space = math.Clamp((room - narrow * inked) / math.max(count - 1, 1), PLUGIN.spaceMin, PLUGIN.spaceMax)
	local w, h = height / patch.size[1], height / patch.size[2] -- a digit height, across the patch and down it
	local cell, top = CELL_W * narrow * w, 0.5 - CELL_H * h / 2

	for i = 1, count do
		local d = number:byte(i) - 48
		local x0 = 0.5 + (i - (count + 1) / 2) * (ADVANCE * narrow + space) * w - cell / 2
		local u0, v0 = d % 5 / 5, math.floor(d / 5) / 2

		for half, map in ipairs(patch) do
			local left, right = Span(patch, half)
			local a, b = math.max(x0, left), math.min(x0 + cell, right)

			for _, tap in ipairs(a < b and TAPS or {}) do
				Rect(map, a, top, b, top + CELL_H * h, WHOLE, u0 + (a - x0) / cell / 5, v0, u0 + (b - x0) / cell / 5,
					v0 + 0.5, ink, tap)
			end
		end
	end
end

local atlas = {texture = RenderTarget("Digits", SIZE, SIZE / 2), blank = Unlit("Blank", "vgui/white")}

atlas.material = Unlit("Digits", atlas.texture:GetName())

-- Draws the digits, white on clear, large.
local function PaintAtlas()
	render.PushRenderTarget(atlas.texture)
	render.OverrideAlphaWriteEnable(true, true)
	render.Clear(0, 0, 0, 0)
	cam.Start2D()
	render.SetMaterial(atlas.blank)

	for d = 0, 9 do
		local tris = PLUGIN.glyphs[tostring(d)].tris
		local x, y = d % 5 * CELL_W + (CELL_W - ADVANCE) / 2, math.floor(d / 5) * CELL_H + (CELL_H - 1) / 2

		mesh.Begin(MATERIAL_TRIANGLES, #tris / 6)

		for i = 1, #tris, 2 do
			Corner(WHOLE, (x + tris[i] / 1000) / CELL_W / 5, (y + tris[i + 1] / 1000) / CELL_H / 4, WHOLE, 0, 0, WHITE)
		end

		mesh.End()
	end

	cam.End2D()
	render.OverrideAlphaWriteEnable(false)
	render.PopRenderTarget()

	atlas.painted = true
end

-- Adds a whole texture, `size` texels wide.
local function Whole(size)
	Rect(WHOLE, 0, 0, size / SIZE, size / SIZE, WHOLE, 0, 0, 1, 1, WHITE)
end

-- Adds the patches again, matte (no alpha, which is the sheen): the women's are the shiniest cloth on the suit, and
-- ink greys where it catches the light. Then, over the groove along the spine, the cloth from a little further out: it
-- would show through the patch, and one sewn over a seam lies flat.
local function Flatten(sheet)
	for _, shirt in ipairs(sheet) do
		local chest, back = shirt.chest[1], shirt.back
		local left, right, spine = back[1], back[2], back.spine

		Rect(chest, 0, 0, 1, 1, chest, 0, 0, 1, 1, MATTE)
		Rect(left, 0, 0, spine, 1, left, 0, 0, spine, 1, MATTE)
		Rect(right, spine, 0, 1, 1, right, spine, 0, 1, 1, MATTE)
		Rect(left, spine - GROOVE, 0, spine + OVERLAP, 1, left, spine - 2 * GROOVE, 0, spine + OVERLAP - GROOVE, 1, MATTE)
		Rect(right, spine - OVERLAP, 0, spine + GROOVE, 1, right, spine - OVERLAP + GROOVE, 0, spine + 2 * GROOVE, 1, MATTE)
	end
end

-- Adds each patch again, with a little of the cloth round it, from up to half a texel off: each texel is then a mean of
-- its neighbours, which smooths the steps the art's edges have.
local function Soften(sheet)
	for _, shirt in ipairs(sheet) do
		for _, patch in pairs(shirt) do
			local x, y = 3 / patch.size[1], 3 / patch.size[2]

			for half, map in ipairs(patch) do
				local left, right = Span(patch, half)
				local from = {}

				for i, texel in ipairs(map) do from[i] = texel + 0.5 - texel / SIZE end

				left, right = math.max(left, -x), math.min(right, 1 + x)
				Rect(map, left, -y, right, 1 + y, from, left, -y, right, 1 + y, WHITE)
			end
		end
	end
end

local function PaintNormals(sheet)
	render.PushRenderTarget(sheet.normals)
	-- a straight copy, alpha (the phong mask) and all
	render.OverrideAlphaWriteEnable(true, true)
	render.OverrideBlend(true, BLEND_ONE, BLEND_ZERO, BLENDFUNC_ADD, BLEND_ONE, BLEND_ZERO, BLENDFUNC_ADD)
	cam.Start2D()
	Quads(sheet.bump, 1, Whole, SIZE)
	Quads(sheet.bump, 10, Flatten, sheet)
	cam.End2D()
	render.OverrideBlend(false)
	render.OverrideAlphaWriteEnable(false)
	render.PopRenderTarget()

	sheet.painted = true
end

local function Number(sheet, number)
	local ink, share = PLUGIN.ink, 1 / #TAPS

	ink = Color(255 * (ink.r / 255) ^ share, 255 * (ink.g / 255) ^ share, 255 * (ink.b / 255) ^ share)

	for _, shirt in ipairs(sheet) do
		Digits(number, shirt.chest, ink)
		Digits(number, shirt.back, ink)
	end
end

-- Paints `slot` for `entity`: the suit, the number on each patch if it has one, then the layers. A coroutine, as a
-- layer may take several frames; what they paint is read first, as `entity` may change or go before they're done.
local function Paint(slot, entity)
	local sheet, layers = PLUGIN.sheets[slot.sheet], {}

	for i, entry in ipairs(PLUGIN.layers) do layers[i] = {entry.layer, entry.layer:Key(entity)} end

	if (!sheet.painted) then PaintNormals(sheet) end

	render.PushRenderTarget(slot.texture)
	cam.Start2D()
	Quads(sheet.suit, 1, Whole, slot.size)

	if (slot.number) then
		Quads(sheet.suit, 6, Soften, sheet)
		-- what is there * (1 - coverage * (1 - ink))
		render.OverrideBlend(true, BLEND_DST_COLOR, BLEND_ONE_MINUS_SRC_ALPHA, BLENDFUNC_ADD, BLEND_ZERO, BLEND_ONE, BLENDFUNC_ADD)
		Quads(atlas.material, #sheet * #slot.number * 3 * #TAPS, Number, sheet, slot.number)
		render.OverrideBlend(false)
	end

	cam.End2D()
	render.PopRenderTarget()

	for _, entry in ipairs(layers) do
		if (entry[2]) then
			coroutine.yield()
			entry[1]:Paint(slot, entry[3])
		end
	end

	slot.painted = true
end

-- The name, for SetSubMaterial, of a copy of the suit's material (its .vmt, so shading and flags match) that draws
-- `texture`.
local function SuitMaterial(texture, name)
	local sheet, material = PLUGIN.sheets[name], Material(name)
	local text = file.Read("materials/" .. name .. ".vmt", "GAME")
	local values = util.KeyValuesToTable(text)

	if (!sheet.suit) then
		sheet.suit = Unlit(sheet.name, material:GetTexture("$basetexture"):GetName())
		sheet.bump = Unlit(sheet.name .. "Bump", material:GetTexture("$bumpmap"):GetName())
		sheet.normals = RenderTarget(sheet.name .. "Normals", SIZE)
	end

	values["$basetexture"], values["$bumpmap"] = texture:GetName(), sheet.normals:GetName()

	return "!" .. CreateMaterial(texture:GetName() .. sheet.name, text:match("[%w_]+"), values):GetName()
end

-- The painted suits, near and far.
local near, far = {name = "", size = SIZE, slots = {}}, {name = "Far", size = SIZE / 4, slots = {}}
-- How often the suits have been gone through (RenderScene). A slot is in use if someone was to wear it, or still wore
-- it, this time or the last.
local round = 0

-- The slot in `pool` for `number` and `layers` on the suit texture `sheet`: the one that has them, or the longest out of
-- use, or a new one. With all of them in use there is none, and the suit stays as it is.
local function SlotFor(pool, sheet, number, layers)
	local spare

	for _, slot in ipairs(pool.slots) do
		if (slot.sheet == sheet and slot.number == number and slot.layers == layers) then
			slot.used = round

			return slot
		elseif (slot.used < (spare and spare.used or round - 1)) then
			spare = slot
		end
	end

	if (!spare and #pool.slots < pool.count) then
		spare = {texture = RenderTarget(pool.name .. #pool.slots + 1, pool.size), size = pool.size, materials = {}}
		pool.slots[#pool.slots + 1] = spare
	end

	if (spare) then
		spare.sheet, spare.number, spare.layers, spare.used = sheet, number, layers, round
		spare.painted, spare.paint = false, nil
		spare.materials[sheet] = spare.materials[sheet] or SuitMaterial(spare.texture, sheet)
	end

	return spare
end

-- What the layers would paint on `entity`, as one string, or nil for nothing.
local function LayersOf(entity)
	local key

	for _, entry in ipairs(PLUGIN.layers) do
		local layerKey = entry.layer:Key(entity)

		if (layerKey) then
			key = (key and key .. "|" or "") .. entry.name .. "=" .. layerKey
		end
	end

	return key
end

local suits = {}

-- Which of `entity`'s materials is a suit's, and the texture it has; nothing if it wears no suit.
local function SuitOf(entity)
	local model = entity:GetModel() or ""

	if (!suits[model]) then
		local suit = {}

		for i, name in ipairs(entity:GetMaterials()) do
			name = name:lower():gsub("\\", "/")

			if (PLUGIN.sheets[name]) then suit = {i - 1, name} end

			suits[model] = suit
		end
	end

	return unpack(suits[model] or {})
end

-- Puts a painted suit from `pool` on `entity`, or takes it off when it has nothing to show.
-- It keeps the one it wears until the new one is painted. Returns the slot it is to wear.
local function Dress(entity, pool)
	local index, sheet = SuitOf(entity)
	local number = pool == near and (entity.ixPatchNumber or entity:GetNetVar("patchNumber")) or nil
	local layers = pool and index and LayersOf(entity)
	local shows = index and (number or layers) and pool.free > 0
	local worn, slot = entity.ixPatchSlot, nil

	if (shows) then
		pool.free = pool.free - 1
		slot = SlotFor(pool, sheet, number, layers)
	end

	if (worn and (!shows or worn.sheet != sheet or entity.ixPatchIndex != index)) then
		entity:SetSubMaterial(entity.ixPatchIndex)
		entity.ixPatchIndex, entity.ixPatchSlot, worn = nil, nil, nil
	end

	if (slot and slot.painted and worn != slot) then
		entity.ixPatchIndex, entity.ixPatchSlot = index, slot
		entity:SetSubMaterial(index, slot.materials[sheet])
	elseif (worn) then
		worn.used = round
	end

	return slot
end

-- Everything that may wear a number, and how far off it is, squared: players, and bodies (knocked out, dead or asleep).
PLUGIN.wearers = PLUGIN.wearers or {}

function PLUGIN:OnEntityCreated(entity)
	if (!entity:IsPlayer() and entity:GetClass() != "prop_ragdoll") then return end

	self.wearers[entity] = math.huge
	-- a full update makes everything again, without its sub-materials but with its Lua fields
	entity.ixPatchIndex, entity.ixPatchSlot = nil, nil
end

-- A death ragdoll made on this client (when no corpse is kept) takes its player's number; layers take their own.
function PLUGIN:CreateClientsideRagdoll(owner, ragdoll)
	ragdoll.ixPatchNumber = IsValid(owner) and owner:GetNetVar("patchNumber") or nil
	self.wearers[ragdoll] = math.huge
end

local painting -- the slot being painted, if its `paint` isn't done

function PLUGIN:RenderScene(origin, angles, fov)
	local range = ScrW() / (2 * self.legible * math.tan(math.rad(fov / 2)))

	for entity in pairs(self.wearers) do
		self.wearers[entity] = IsValid(entity) and (entity:IsDormant() and math.huge or entity:GetPos():DistToSqr(origin)) or nil
	end

	local first, wearer

	round = round + 1
	-- one fewer to wear than there are, so there's always one to paint the next in
	near.count, near.free = self.slotCount, self.slotCount - 1
	far.count, far.free = self.farCount, self.farCount - 1

	-- the nearest first: they have the slots when there are too few, and are painted first; what the client is no longer
	-- told of has none
	for entity, distance in SortedPairsByValue(self.wearers) do
		local pool = distance < range * range and near.free > 0 and near or distance < math.huge and far
		local slot = Dress(entity, pool)

		if (slot and !slot.painted and (!first or slot == painting)) then first, wearer = slot, entity end
	end

	if (!first) then return end
	-- the digits a frame before the first suit, as a render target's mipmaps are made only once the frame that drew it
	-- is over
	if (!atlas.painted) then return PaintAtlas() end

	-- One step of one suit a frame, the one begun before any other. If no one is to wear that any more it's given up, as
	-- layers may share what they draw with between suits.
	if (painting and painting != first) then painting.paint = nil end

	painting = first
	first.paint = first.paint or coroutine.create(Paint)

	local ok, problem = coroutine.resume(first.paint, first, wearer)

	if (!ok) then
		first.paint = nil
		error(problem, 0)
	end
end

-- A device reset (alt-tab from fullscreen, a resolution change) can wipe render targets.
function PLUGIN:OnScreenSizeChanged()
	atlas.painted = false

	for _, sheet in pairs(self.sheets) do sheet.painted = false end
	for _, pool in ipairs({near, far}) do
		for _, slot in ipairs(pool.slots) do slot.painted, slot.paint = false, nil end
	end
end

for _, entity in ents.Iterator() do PLUGIN:OnEntityCreated(entity) end
