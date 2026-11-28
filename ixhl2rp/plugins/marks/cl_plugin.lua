local PLUGIN = PLUGIN

--[[ The marks, painted into the suit numberpatch paints, as one of its layers (after the number).

Every zone is a mark that starts somewhere on the suit and creeps over the cloth from there as it grows:
dust from the soles over the shoes and up the legs, grime from the cuffs up the sleeves and onto the shirt.
Where each starts and how far it can reach are PLUGIN.sources. Once per suit sheet the model's meshes are
welded into one surface and each zone's distance from its start is measured along it, so a mark climbs the
sleeve and never jumps across to the leg beside it; that is drawn into a small map in the texture's UV space
as 1 - distance / reach. A texel is covered once its distance, as a share of the reach, is under
amount * (front + edge * (noise - 1/2)): nothing at none, the front at four-fifths of the reach at full on
average and never past it, ragged by the noise in proportion to how far it has crept. A kind's zones are
combined, the furthest-reaching wins.
The noise is read from a different window of one big noise texture for every character (their seed),
turned and mirrored, so no two suits wear the same edges; a second window of it varies a mark's strength
even where it covers fully. All arithmetic is blending on render targets (no shaders), in linear light. ]]

-- How the marks look: `sharp` is how quickly a texel goes from the mark's first trace to fully covered,
-- `mul` is what full cover multiplies the cloth by (linear) and `add` what it adds. Dust drains the blue
-- and lifts it a little; where it lies thickest, `past` beyond covering, it cakes, browner. Grime pulls the
-- cloth most of the way to a dark brown-grey (darkening alone barely shows on the navy suit).
PLUGIN.look = {
	dust = {sharp = 5, mul = {0.82, 0.80, 0.58}, add = {0.024, 0.020, 0.014},
		cake = {past = 0.6, mul = {0.80, 0.74, 0.60}, add = {0.016, 0.012, 0.007}}},
	grime = {sharp = 5, mul = {0.2, 0.2, 0.2}, add = {0.0104, 0.0072, 0.0040}},
	front = 0.8, -- where a mark's front sits at its fullest, as a share of its reach, on average
	edge = 0.3, -- how ragged the front is, as a share of how far it has crept (front + edge / 2 stays under 1)
	mottle = 0.6, -- how much a mark's strength varies, even where it covers fully
	stretch = 3.5 -- the noise's contrast
}

local function sat(x) return math.Clamp(x, 0, 1) end

--[[ Where each zone's mark starts, and how far it creeps along the cloth at its fullest, in units. `from`
says whether a point of the welded mesh is a start: `point.legs` (on the trousers, a mesh of their own,
rather than the jacket), `point.pos` (the feet at z 0, the neck about 62), `point.front` and `point.back`
(how much it faces forward or back, 0 to 1, doubled and clipped) and `point.facing` (-1 straight back, 1
straight forward), `point.W(bone)` (its weight on that bone, sides merged), `point.side` (-1 or 1, which
side of the body); and the sheet's `edges`: the trousers' lowest z (`soles`,
the shoes being part of them), the calves' highest (`knees`), the jacket's highest (`collar`), and each
sleeve's lowest (`cuffs[side]`), the arms hanging. ]]
PLUGIN.sources = {
	-- kicked up from the ground: from the soles, over the shoes and up the shins, at worst to the knees
	feet = {reach = 28, from = function(point, edges) return point.legs and point.pos.z < edges.soles + 1.5 end},
	-- kneeling: from the front of the knees
	knees = {reach = 6, from = function(point, edges)
		return point.legs and point.facing > 0.5 and math.abs(point.pos.z - edges.knees) < 2.5
	end},
	-- sitting on the ground: from the seat
	seat = {reach = 10, from = function(point) return point.legs and point.W("Pelvis") > 0.3 and point.back > 0.6 end},
	-- lying on the back or the front: from what faces the ground squarely, a little way round (a limb is
	-- thin: much further and it wraps round to the other side)
	back = {reach = 6, from = function(point) return point.facing < -0.7 end},
	front = {reach = 6, from = function(point) return point.facing > 0.7 end},
	-- wearing the suit at all: the collar and the cuffs
	collar = {reach = 6, from = function(point, edges)
		return !point.legs and (point.pos.z > edges.collar - 1.5 or point.W("Forearm") > 0.5
			and point.pos.z < edges.cuffs[point.side] + 2)
	end},
	-- working with the hands: from the cuffs up the sleeves and, at its worst, onto the shirt
	hands = {reach = 30, from = function(point, edges)
		return !point.legs and point.W("Forearm") > 0.5 and point.pos.z < edges.cuffs[point.side] + 2
	end}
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

--[[ Each sheet's zone maps, from its meshes: every bodygroup's, each triangle once, welded where they
share a point (the UV seams) into one surface per mesh, the trousers apart from the jacket. Each zone's
distance from its start is measured along the surface's edges (a little longer than the shortest path
across a triangle, which the reaches allow for) and drawn as vertex colours on a mesh into a MAP² map,
spread a texel or two past each UV island's edge so filtering at a seam finds the island's own value. ]]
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

-- A binary heap of {id, distance}, nearest on top.
local function Heap()
	local heap = {}

	function heap.Push(id, distance)
		local i = #heap + 1

		heap[i] = {id, distance}

		while (i > 1) do
			local parent = math.floor(i / 2)

			if (heap[parent][2] <= heap[i][2]) then break end

			heap[parent], heap[i] = heap[i], heap[parent]
			i = parent
		end
	end

	function heap.Pop()
		local top, last = heap[1], table.remove(heap)
		local count = #heap

		if (count > 0) then
			heap[1] = last

			local i = 1

			while (true) do
				local left, right, nearest = 2 * i, 2 * i + 1, i

				if (left <= count and heap[left][2] < heap[nearest][2]) then nearest = left end
				if (right <= count and heap[right][2] < heap[nearest][2]) then nearest = right end
				if (nearest == i) then break end

				heap[nearest], heap[i] = heap[i], heap[nearest]
				i = nearest
			end
		end

		return top[1], top[2]
	end

	return heap
end

-- Each point's distance along the surface from where `source` starts, up to its reach (nil beyond).
local function Distances(points, source, edges)
	local distance, heap = {}, Heap()

	for id, point in ipairs(points) do
		if (source.from(point, edges)) then
			distance[id] = 0
			heap.Push(id, 0)
		end
	end

	while (#heap > 0) do
		local id, d = heap.Pop()

		if (d <= distance[id]) then
			for other, length in pairs(points[id].links) do
				local further = d + length

				if (further < source.reach and further < (distance[other] or math.huge)) then
					distance[other] = further
					heap.Push(other, further)
				end
			end
		end
	end

	return distance
end

-- Meshes of whole triangles from `list`, each under the vertex limit of one.
local function Build(list)
	local meshes = {}

	for first = 1, #list, 30000 do
		local chunk = {}

		for i = first, math.min(#list, first + 29999) do chunk[#chunk + 1] = list[i] end

		local built = Mesh()

		built:BuildFromTriangles(chunk)
		meshes[#meshes + 1] = built
	end

	return meshes
end

-- Reads `sheet`'s meshes into the welded surface, then one triangle list per zone, each corner's colour
-- 1 - distance / reach (triangles the zone never reaches left out).
local function ReadSheet(sheet)
	local painter = ix.plugin.list.numberpatch
	local data = painter and painter.sheets[sheet]

	if (!data) then return end

	local masks, names = Masks(data.model)
	local points, index, corners, seen = {}, {}, {}, {}

	local function Point(vertex, legs)
		local pos = vertex.pos
		local key = string.format("%s%.2f %.2f %.2f", legs and "L" or "T", pos.x, pos.y, pos.z)
		local id = index[key]

		if (!id) then
			local bones = {}

			for _, weight in ipairs(vertex.weights or {}) do
				local name = (names[weight.bone] or ""):gsub("ValveBiped%.Bip01_", ""):gsub("^[LR]_", "")

				bones[name] = (bones[name] or 0) + weight.weight
			end

			id = #points + 1
			index[key] = id
			points[id] = {pos = pos, legs = legs, links = {}, side = pos.x < 0 and -1 or 1,
				facing = -vertex.normal.y, front = sat(-vertex.normal.y * 2), back = sat(vertex.normal.y * 2),
				W = function(name) return bones[name] or 0 end}
		end

		return id
	end

	for _, mask in ipairs(masks) do
		for _, part in ipairs(util.GetModelMeshes(data.model, 0, mask) or {}) do
			if (SheetName(part.material) == sheet) then
				local triangles, lowest = part.triangles, math.huge

				for _, vertex in ipairs(triangles) do lowest = math.min(lowest, vertex.pos.z) end

				-- the trousers and shoes reach below z 20; the jacket doesn't
				local legs = lowest < 20

				for i = 1, #triangles - 2, 3 do
					local key = ""

					for j = 0, 2 do
						local vertex = triangles[i + j]

						key = key .. string.format("%.4f %.4f %.1f %.1f %.1f|", vertex.u, vertex.v, vertex.pos.x,
							vertex.pos.y, vertex.pos.z)
					end

					if (!seen[key]) then
						seen[key] = true

						local ids = {}

						for j = 1, 3 do
							local vertex = triangles[i + j - 1]

							ids[j] = Point(vertex, legs)
							corners[#corners + 1] = {id = ids[j], u = vertex.u, v = vertex.v}
						end

						for j = 1, 3 do
							local a, b = ids[j], ids[j % 3 + 1]
							local length = points[a].pos:Distance(points[b].pos)

							points[a].links[b], points[b].links[a] = length, length
						end
					end
				end
			end
		end
	end

	local edges = {soles = math.huge, knees = -math.huge, collar = -math.huge, cuffs = {[-1] = math.huge, [1] = math.huge}}

	for _, point in ipairs(points) do
		local z = point.pos.z

		if (point.legs) then
			edges.soles = math.min(edges.soles, z)

			if (point.W("Calf") > 0.5) then edges.knees = math.max(edges.knees, z) end
		else
			edges.collar = math.max(edges.collar, z)

			if (point.W("Forearm") > 0.5) then edges.cuffs[point.side] = math.min(edges.cuffs[point.side], z) end
		end
	end

	local meshes, starts = {}, {}

	for zone, source in pairs(PLUGIN.sources) do
		local distance, list = Distances(points, source, edges), {}

		starts[zone] = 0

		for id in pairs(distance) do
			if (distance[id] == 0) then starts[zone] = starts[zone] + 1 end
		end

		for first = 1, #corners, 3 do
			local reached = false

			for j = first, first + 2 do reached = reached or distance[corners[j].id] != nil end

			if (reached) then
				for j = first, first + 2 do
					local corner = corners[j]
					local c = enc(1 - (distance[corner.id] or source.reach) / source.reach)

					list[#list + 1] = {pos = Vector(corner.u * MAP, (corner.v % 1) * MAP, 0), u = 0, v = 0,
						color = Color(c, c, c, 255)}
				end
			end
		end

		meshes[zone] = Build(list)
	end

	return {meshes = meshes, maps = {}, painted = false, edges = edges, points = #points, starts = starts}
end

-- `sheet`'s welded surface as read: its point count, edges, and each zone's starting points (for checks).
function PLUGIN:ReadSheet(sheet)
	if (sheets[sheet] == nil) then sheets[sheet] = ReadSheet(sheet) or false end

	return sheets[sheet] or nil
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

-- The scale marks are worked at in the 8-bit scratch targets: their sums / K stay under 1.
local K = 2

-- Into scratch "Base", for one kind's zones ({zone = step}): the furthest any of them reaches, as
-- (1 - distance / reach) + amount * (front - edge / 2 + edge * noise), all / K. Covered past 1: so
-- the front sits at amount * (front + edge * (noise - 1/2)) of the reach, nothing shows at no amount,
-- and nothing past the reach ever does.
local function Base(sheet, zones, window)
	local base, zone = Scratch("Base"), Scratch("Zone")

	Into(base, function() render.Clear(0, 0, 0, 255) end)

	for name, step in pairs(zones) do
		local map = sheet.maps[name]

		if (map and isnumber(step)) then
			Into(zone, function()
				local look, amount = PLUGIN.look, step / PLUGIN.STEPS
				local floor = srgb(amount * (look.front - look.edge / 2) / K)

				render.Clear(floor, floor, floor, 255)
				Blend("add")
				Quad(Mat(map), COVER, enc(1 / K))
				Quad(Mat(noise), COVER, enc(amount * look.edge / K), nil, nil, window)
			end)

			Into(base, function()
				Blend("max")
				Quad(Mat(zone), COVER, 255)
			end)
		end
	end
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

-- Paints one coat over `slot`: where Base passes 1 + `past` (`past` of the reach behind the front),
-- coverage rising `sharp` times as fast, mottled, and the cloth there times `mul` plus `add`.
local function Coat(slot, past, sharp, mul, add)
	local cover, final = Scratch("Cover"), Scratch("Final")

	render.CopyTexture(Scratch("Base"), cover)

	Into(cover, function()
		Blend("sub")
		Quad(white, COVER, enc((1 + past) / K))
		Blend("mul")
		Quad(Mat(Scratch("Mottle")), COVER, 255)
	end)

	Into(final, function()
		render.Clear(0, 0, 0, 255)
		-- K for the scale Base works at, and the mottle's mean kept
		Gained(cover, COVER, K * sharp / (1 - PLUGIN.look.mottle / 2))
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

		Base(sheet, marks.dust, Window(seed, 1))
		Coat(slot, 0, dust.sharp, dust.mul, dust.add)
		Coat(slot, dust.cake.past, dust.sharp, dust.cake.mul, dust.cake.add)
	end

	if (istable(marks.grime)) then
		local grime = look.grime

		Base(sheet, marks.grime, Window(seed, 2))
		Coat(slot, 0, grime.sharp, grime.mul, grime.add)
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
