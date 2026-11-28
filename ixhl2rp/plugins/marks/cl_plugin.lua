local PLUGIN = PLUGIN

--[[ The marks, painted into the suit numberpatch paints, as one of its layers (after the number).

Where each zone lies is worked out once per suit sheet from the model's own meshes: a weight per vertex
(0 never, 1 first) from its bones, its height and which way it faces, drawn into a small map in the
texture's UV space. A kind's zones are combined, the strongest wins, and the mark spreads from the
heaviest places outward as it grows: a texel is covered once its weight (raised to `curve`) times the
amount and `reach`, plus noise, passes 1, so a small amount shows only where its zone lies most, in patches. The
noise is read from a different window of one big noise texture for every character (their seed), turned
and mirrored, so no two suits wear the same patches; a second window of it varies a mark's strength
even where it covers fully. All arithmetic is blending on render targets (no shaders), in linear light. ]]

-- How the marks look: `reach` scales the zones, `sharp` is how quickly a patch goes from its first trace
-- to fully covered, `mul` is what full cover multiplies the cloth by (linear) and `add` what it adds.
-- Dust drains the blue and lifts it a little; past `past` it cakes, browner. Grime darkens.
PLUGIN.look = {
	dust = {reach = 1.3, sharp = 5, mul = {0.82, 0.80, 0.58}, add = {0.024, 0.020, 0.014},
		cake = {past = 0.6, mul = {0.80, 0.74, 0.60}, add = {0.016, 0.012, 0.007}}},
	grime = {reach = 0.95, sharp = 5, mul = {0.50, 0.46, 0.40}},
	mottle = 0.6, -- how much a mark's strength varies, even where it covers fully
	stretch = 3.5, -- the noise's contrast
	grain = 0.9, -- the noise's share: below 1, so where a zone doesn't lie it never covers
	curve = 0.5 -- weights are raised to this, so the places a zone reaches less still take some of it
}

local function sat(x) return math.Clamp(x, 0, 1) end

--[[ Where each zone lies, from a vertex: W(bone) is its weight on that bone (sides merged), z its height
(the feet 0, the neck about 62), front and back how much it faces forward (-y) or back, and `lower`
whether it is on the trousers and shoes (a mesh reaching below z 20) rather than the jacket: they are
separate meshes on one sheet, and a leg's rule on the jacket paints a stripe along its hem. ]]
PLUGIN.where = {
	-- trouser bottoms and shoes, and the shins they splash
	hems = function(W, z, front, back, lower)
		return lower and math.max(sat((14 - z) / 14), 0.25 * W("Calf")) or 0
	end,
	-- the seat, and the thighs, where hands are wiped
	seat = function(W, z, front, back, lower)
		return lower and math.max(0.8 * 4 * W("Pelvis") * W("Thigh") * (0.4 + 0.6 * back), 0.25 * W("Thigh") * front) or 0
	end,
	knees = function(W, z, front, back, lower)
		return lower and math.max(0.95 * 4 * W("Thigh") * W("Calf") * (0.5 + 0.5 * front), 0.3 * W("Calf") * front) or 0
	end,
	-- everywhere a little; the jacket's front hem, rubbed by hands; the elbows and forearms, on tables
	body = function(W, z, front, back, lower)
		local weight = 0.02

		if (!lower) then weight = math.max(weight, 0.3 * sat((39 - z) / 3) * front) end

		weight = math.max(weight, 0.45 * 4 * W("UpperArm") * W("Forearm") * (0.2 + 0.8 * back))

		return math.max(weight, 0.1 * W("Forearm"))
	end,
	-- what touches the ground lying down
	back = function(W, z, front, back) return back * back end,
	front = function(W, z, front, back) return front * front end,
	-- the collar, the cuffs and the armpits, and the chest under the hands
	collar = function(W, z, front, back)
		local weight = 0.05

		weight = math.max(weight, W("Neck1"), 0.9 * W("Spine4") * sat((z - 58.5) / 3))
		weight = math.max(weight, W("Forearm") * sat((42.5 - z) / 4), 0.5 * 4 * W("Clavicle") * W("UpperArm"))

		return math.max(weight, 0.3 * W("Spine2") * front)
	end
}

local MAP, COVER, NOISE, GRID = 256, 512, 1024, 128

local function enc(l) return sat(l) ^ (1 / 2.2) * 255 end -- the vertex colour for a linear value
local function srgb(l) -- the byte render.Clear stores for a linear value
	l = sat(l)

	return (l <= 0.0031308 and l * 12.92 or 1.055 * l ^ (1 / 2.4) - 0.055) * 255
end

local function RenderTarget(name, size)
	return GetRenderTargetEx(name, size, size, RT_SIZE_LITERAL, MATERIAL_RT_DEPTH_NONE, 0, 0, IMAGE_FORMAT_RGBA8888)
end

local materials = {}

local function Mat(texture)
	local name = "ixMarks_" .. texture:GetName()

	materials[name] = materials[name] or CreateMaterial(name, "UnlitGeneric", {
		["$basetexture"] = texture:GetName(), ["$vertexcolor"] = 1, ["$nocull"] = 1, ["$ignorez"] = 1
	})

	return materials[name]
end

local white = CreateMaterial("ixMarksWhite", "UnlitGeneric", {
	["$basetexture"] = "vgui/white", ["$vertexcolor"] = 1, ["$nocull"] = 1, ["$ignorez"] = 1
})

local CORNERS = {{0, 0}, {1, 0}, {1, 1}, {0, 1}}
local WHOLE = {{0, 0}, {1, 0}, {1, 1}, {0, 1}}

-- A `size`² quad (at x, y), `uv` its texture's corners (WHOLE by default), in the colour r, g, b.
local function Quad(material, size, r, g, b, uv, x, y)
	uv, x, y = uv or WHOLE, x or 0, y or 0
	render.SetMaterial(material)
	mesh.Begin(MATERIAL_QUADS, 1)

	for i, corner in ipairs(CORNERS) do
		mesh.Position(Vector(x + corner[1] * size, y + corner[2] * size, 0))
		mesh.TexCoord(0, uv[i][1], uv[i][2])
		mesh.Color(r, g or r, b or r, 255)
		mesh.AdvanceVertex()
	end

	mesh.End()
end

local BLENDS = {
	max = {BLEND_ONE, BLEND_ONE, BLENDFUNC_MAX},
	add = {BLEND_ONE, BLEND_ONE, BLENDFUNC_ADD},
	sub = {BLEND_ONE, BLEND_ONE, BLENDFUNC_REVERSE_SUBTRACT}, -- dst - src
	darken = {BLEND_DST_COLOR, BLEND_ONE, BLENDFUNC_REVERSE_SUBTRACT}, -- dst * (1 - src)
	mul = {BLEND_DST_COLOR, BLEND_ZERO, BLENDFUNC_ADD} -- dst * src
}

local function Blend(mode)
	if (mode) then
		render.OverrideBlend(true, unpack(BLENDS[mode]))
	else
		render.OverrideBlend(false)
	end
end

-- Runs `fn` with `target` pushed and a 2D camera on it.
local function Into(target, fn)
	render.PushRenderTarget(target)
	cam.Start2D()
		fn()
		Blend()
	cam.End2D()
	render.PopRenderTarget()
end

-- Draws `texture` as a `size`² quad (at x, y) times `gain`, which may pass 1 (the material's $color).
local function Gained(texture, size, gain, x, y)
	local material = Mat(texture)

	material:SetVector("$color", Vector(gain, gain, gain))
	Quad(material, size, 255, nil, nil, nil, x, y)
	material:SetVector("$color", Vector(1, 1, 1))
end

--[[ The noise: fbm value noise (a random grid read at five scales), contrast-stretched to spread it over
0..1 about evenly, NOISE² texels. It is built through the COVER² scratch a quarter at a time. ]]
local scratch = {}
local noise, grid
local noisePainted = false

local function Scratch(name)
	scratch[name] = scratch[name] or RenderTarget("ixMarks" .. name, COVER)

	return scratch[name]
end

local function PaintNoise()
	grid = grid or RenderTarget("ixMarksGrid", GRID)
	noise = noise or RenderTarget("ixMarksNoise", NOISE)

	-- the grid's values from a fixed sequence, so every client paints the same noise
	local state = 1734

	local function Random()
		state = (state * 1103515245 + 12345) % 2147483648

		return state / 2147483648
	end

	render.PushRenderTarget(grid)

	for y = 0, GRID - 1 do
		for x = 0, GRID - 1 do
			local value = srgb(Random())

			render.SetScissorRect(x, y, x + 1, y + 1, true)
			render.Clear(value, value, value, 255)
		end
	end

	render.SetScissorRect(0, 0, 0, 0, false)
	render.PopRenderTarget()

	local octaves = {{8, 0.30}, {16, 0.24}, {32, 0.18}, {64, 0.13}, {128, 0.15}}
	local stretch = PLUGIN.look.stretch
	local half = 0.5 / GRID

	for _, octave in ipairs(octaves) do
		octave.u, octave.v = Random() * (1 - octave[1] / GRID), Random() * (1 - octave[1] / GRID)
	end

	local part = Scratch("A")

	for tile = 0, 3 do
		local tx, ty = tile % 2, math.floor(tile / 2)

		Into(part, function()
			render.Clear(0, 0, 0, 255)
			Blend("add")

			-- each octave reads its span of the grid between texel centres (no wrapping at its edges), and
			-- each tile reads its quarter of that, so the tiles join
			for _, octave in ipairs(octaves) do
				local span = octave[1] / GRID - 2 * half
				local u0, v0 = octave.u + half + tx * span / 2, octave.v + half + ty * span / 2
				local u1, v1 = u0 + span / 2, v0 + span / 2

				Quad(Mat(grid), COVER, enc(octave[2]), nil, nil, {{u0, v0}, {u1, v0}, {u1, v1}, {u0, v1}})
			end

			Blend("sub")
			Quad(white, COVER, enc(0.5 - 0.5 / stretch))
		end)

		Into(noise, function()
			Gained(part, COVER, stretch, tx * COVER, ty * COVER)
		end)
	end

	noisePainted = true
end

-- A window on the noise for `seed`'s `salt`th use: half its width, anywhere in it, turned and mirrored
-- any of eight ways, as a quad's texture corners.
local function Window(seed, salt)
	local function R(n) return util.SharedRandom("ixMarks" .. salt .. "_" .. n, 0, 1, seed) end

	local u0, v0 = R(1) * 0.5, R(2) * 0.5
	local corners = {{u0, v0}, {u0 + 0.5, v0}, {u0 + 0.5, v0 + 0.5}, {u0, v0 + 0.5}}
	local turn = math.floor(R(3) * 4) % 4
	local window = {}

	for i = 1, 4 do window[i] = corners[(i - 1 + turn) % 4 + 1] end

	if (R(4) < 0.5) then window[2], window[4] = window[4], window[2] end

	return window
end

--[[ Each sheet's zone maps, from its meshes: every bodygroup's, each triangle once, each zone's weights
as vertex colours on a mesh drawn into a MAP² map, spread a texel or two past each UV island's edge so
filtering at a seam finds the island's own weight. ]]
local sheets = {}

local function SheetName(name)
	return name:lower():gsub("\\", "/")
end

-- The torso and legs bodygroup masks of `model`, and its bone names.
local function Masks(model)
	local entity = ClientsideModel(model, RENDERGROUP_OTHER)

	if (!IsValid(entity)) then return {}, {} end

	-- bones are named only once they're set up
	entity:SetupBones()

	local groups, names = entity:GetBodyGroups(), {}

	for i = 0, entity:GetBoneCount() - 1 do names[i] = entity:GetBoneName(i) end

	entity:Remove()
	table.SortByMember(groups, "id", true)

	local strides, base = {}, 1

	for _, group in ipairs(groups) do
		strides[group.name] = base
		base = base * group.num
	end

	local masks = {}

	for torso = 0, 1 do
		for legs = 0, 1 do
			masks[#masks + 1] = torso * (strides.torso or 0) + legs * (strides.legs or 0)
		end
	end

	return masks, names
end

local function Weights(vertex, names, lower)
	local bones = {}

	for _, weight in ipairs(vertex.weights or {}) do
		local name = (names[weight.bone] or ""):gsub("ValveBiped%.Bip01_", ""):gsub("^[LR]_", "")

		bones[name] = (bones[name] or 0) + weight.weight
	end

	local function W(name) return bones[name] or 0 end

	local front, back = sat(-vertex.normal.y * 2), sat(vertex.normal.y * 2)
	local weights = {}

	for zone, fn in pairs(PLUGIN.where) do
		weights[zone] = sat(fn(W, vertex.pos.z, front, back, lower))
	end

	return weights
end

-- Reads `sheet`'s meshes into one triangle list per zone (vertex colour its weight).
local function ReadSheet(sheet)
	local painter = ix.plugin.list.numberpatch
	local data = painter and painter.sheets[sheet]

	if (!data) then return end

	local masks, names = Masks(data.model)
	local lists, seen = {}, {}

	for zone in pairs(PLUGIN.where) do lists[zone] = {} end

	for _, mask in ipairs(masks) do
		for _, part in ipairs(util.GetModelMeshes(data.model, 0, mask) or {}) do
			if (SheetName(part.material) == sheet) then
				local triangles, lowest = part.triangles, math.huge

				for _, vertex in ipairs(triangles) do lowest = math.min(lowest, vertex.pos.z) end

				for i = 1, #triangles - 2, 3 do
					local key = ""

					for j = 0, 2 do
						local vertex = triangles[i + j]

						key = key .. string.format("%.4f %.4f %.1f %.1f %.1f|", vertex.u, vertex.v, vertex.pos.x,
							vertex.pos.y, vertex.pos.z)
					end

					if (!seen[key]) then
						seen[key] = true

						for j = 0, 2 do
							local vertex = triangles[i + j]
							local position = Vector(vertex.u * MAP, (vertex.v % 1) * MAP, 0)

							for zone, weight in pairs(Weights(vertex, names, lowest < 20)) do
								local c = enc(weight ^ PLUGIN.look.curve)
								local list = lists[zone]

								list[#list + 1] = {pos = position, u = 0, v = 0, color = Color(c, c, c, 255)}
							end
						end
					end
				end
			end
		end
	end

	-- in meshes of whole triangles, under the vertex limit of one
	local meshes = {}

	for zone, list in pairs(lists) do
		meshes[zone] = {}

		for first = 1, #list, 30000 do
			local chunk = {}

			for i = first, math.min(#list, first + 29999) do chunk[#chunk + 1] = list[i] end

			local built = Mesh()

			built:BuildFromTriangles(chunk)
			meshes[zone][#meshes[zone] + 1] = built
		end
	end

	return {meshes = meshes, maps = {}, painted = false}
end

local SPREAD = {{1.5, 0}, {-1.5, 0}, {0, 1.5}, {0, -1.5}, {1, 1}, {-1, 1}, {1, -1}, {-1, -1}, {0, 0}}

local function Sheet(name)
	if (sheets[name] == nil) then sheets[name] = ReadSheet(name) or false end

	local sheet = sheets[name]

	if (sheet and !sheet.painted) then
		for zone, chunks in pairs(sheet.meshes) do
			sheet.maps[zone] = sheet.maps[zone] or RenderTarget("ixMarksMap" .. util.CRC(name) .. zone, MAP)

			Into(sheet.maps[zone], function()
				render.Clear(0, 0, 0, 255)
				Blend("max")
				render.SetMaterial(white)

				for _, offset in ipairs(SPREAD) do
					local matrix = Matrix()

					matrix:Translate(Vector(offset[1], offset[2], 0))
					cam.PushModelMatrix(matrix)

					for _, chunk in ipairs(chunks) do chunk:Draw() end

					cam.PopModelMatrix()
				end
			end)
		end

		sheet.painted = true
	end

	return sheet or nil
end

-- Into scratch "Base": (amount times weight, the strongest zone of `zones`, times `reach`, plus noise
-- times `grain`) / 2.
local function Base(sheet, zones, reach, window)
	Into(Scratch("Base"), function()
		render.Clear(0, 0, 0, 255)
		Blend("max")

		for zone, step in pairs(zones) do
			local map = sheet.maps[zone]

			if (map and isnumber(step)) then
				Quad(Mat(map), COVER, enc(step / PLUGIN.STEPS * reach / 2))
			end
		end

		Blend("add")
		Quad(Mat(noise), COVER, enc(PLUGIN.look.grain / 2), nil, nil, window)
	end)
end

-- Into scratch "Mottle": a mark's strength, (1 - mottle) + mottle * noise.
local function Mottle(window)
	local mottle = PLUGIN.look.mottle

	Into(Scratch("Mottle"), function()
		local floor = srgb(1 - mottle)

		render.Clear(floor, floor, floor, 255)
		Blend("add")
		Quad(Mat(noise), COVER, enc(mottle), nil, nil, window)
	end)
end

-- Paints one coat over `slot`: where Base passes 1 + `past`, coverage rising `sharp` times as fast,
-- mottled, and the cloth there times `mul` plus `add`.
local function Coat(slot, past, sharp, mul, add)
	local cover, final = Scratch("Cover"), Scratch("Final")

	render.CopyTexture(Scratch("Base"), cover)

	Into(cover, function()
		Blend("sub")
		Quad(white, COVER, enc(0.5 + past / 2))
		Blend("mul")
		Quad(Mat(Scratch("Mottle")), COVER, 255)
	end)

	Into(final, function()
		render.Clear(0, 0, 0, 255)
		-- twice for the halving in Base, and the mottle's mean kept
		Gained(cover, COVER, 2 * sharp / (1 - PLUGIN.look.mottle / 2))
	end)

	Into(slot.texture, function()
		Blend("darken")
		Quad(Mat(final), slot.size, enc(1 - mul[1]), enc(1 - mul[2]), enc(1 - mul[3]))

		if (add) then
			Blend("add")
			Quad(Mat(final), slot.size, enc(add[1]), enc(add[2]), enc(add[3]))
		end
	end)
end

PLUGIN.layer = PLUGIN.layer or {}

-- What `entity`'s marks would paint, as a string, and the marks; nil when there are none.
function PLUGIN.layer:Key(entity)
	local marks = entity.ixMarks or entity:GetNetVar("marks")

	if (!istable(marks)) then return end

	if (entity.ixMarksFrom != marks) then
		local parts = {}

		for kind, zones in SortedPairs(marks) do
			if (istable(zones)) then
				for zone, step in SortedPairs(zones) do
					parts[#parts + 1] = kind .. "." .. zone .. step
				end
			end
		end

		entity.ixMarksFrom = marks
		entity.ixMarksKey = #parts > 0 and (marks.seed or 0) .. ":" .. table.concat(parts, ",") or false
	end

	return entity.ixMarksKey or nil, marks
end

function PLUGIN.layer:Paint(slot, marks)
	local sheet = Sheet(slot.sheet)

	if (!sheet) then return end
	if (!noisePainted) then PaintNoise() end

	local look, seed = PLUGIN.look, marks.seed or 0

	Mottle(Window(seed, 3))

	if (istable(marks.dust)) then
		local dust = look.dust

		Base(sheet, marks.dust, dust.reach, Window(seed, 1))
		Coat(slot, 0, dust.sharp, dust.mul, dust.add)
		Coat(slot, dust.cake.past, dust.sharp, dust.cake.mul, dust.cake.add)
	end

	if (istable(marks.grime)) then
		local grime = look.grime

		Base(sheet, marks.grime, grime.reach, Window(seed, 2))
		Coat(slot, 0, grime.sharp, grime.mul)
	end
end

function PLUGIN:InitializedPlugins()
	local painter = ix.plugin.list.numberpatch

	if (painter) then painter:AddLayer("marks", self.layer) end
end

-- Reads the meshes while the player is still loading in, not when the first marks are seen.
function PLUGIN:InitPostEntity()
	local painter = ix.plugin.list.numberpatch

	for name in pairs(painter and painter.sheets or {}) do
		if (sheets[name] == nil) then sheets[name] = ReadSheet(name) or false end
	end
end

-- A device reset (alt-tab from fullscreen, a resolution change) can wipe render targets.
function PLUGIN:OnScreenSizeChanged()
	noisePainted = false

	for _, sheet in pairs(sheets) do
		if (sheet) then sheet.painted = false end
	end
end

-- A client-side death ragdoll (when no corpse is made) wears its player's marks.
function PLUGIN:CreateClientsideRagdoll(owner, ragdoll)
	if (IsValid(owner)) then ragdoll.ixMarks = owner:GetNetVar("marks") end
end
