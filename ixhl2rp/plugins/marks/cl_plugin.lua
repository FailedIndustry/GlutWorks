local PLUGIN = PLUGIN

--[[ The marks, painted into the suit numberpatch paints, as one of its layers (after the number).

Every zone is a mark that starts somewhere on the suit and creeps over the cloth from there as it grows:
dust from the soles over the shoes and up the legs, grime from the cuffs up the sleeves and onto the shirt.
Where each starts and how far it can reach are PLUGIN.sources. Once per suit sheet the model's meshes are
welded into one surface and each zone's distance from its start is measured along it, so a mark climbs the
sleeve and never jumps across to the leg beside it; that is drawn into a small map in the texture's UV space
as 1 - distance / reach. (Lying down is measured by how far round the body each point is instead: a fixed
distance along the cloth that stops short on a broad flank goes right round a thin sleeve.)
A texel is covered once its distance, as a share of the reach, is under
amount * (front + edge * (noise - 1/2)): nothing at none, the front at four-fifths of the reach at full on
average and never past it, ragged by the noise in proportion to how far it has crept. Behind the front a
mark thickens as fast as its kind's `sharp`: grime most at the cuffs and thinning up the arm. A kind's
zones are combined, the furthest-reaching wins.
The noise is every character's own (their seed), so no two suits wear the same edges, and it varies a
mark's strength too, even where it covers fully. Its coarse part (the front's tongues, the blotches) is
worked out on the welded surface, from each point's place on the body, so it runs on over the UV seams
where the sleeve's patch of texture meets the jacket's; its grain comes from a window of one big noise
texture, turned and mirrored. All arithmetic is blending on render targets (no shaders), in linear light. ]]

-- How the marks look: `sharp` is how quickly a texel goes from the mark's first trace to fully covered,
-- as the front passes it (1 / sharp of the reach to cover fully), `mul` is what full cover multiplies the
-- cloth by (linear) and `add` what it adds. Dust drains the blue and lifts it a little; where it lies
-- thickest, `past` beyond covering, it cakes, browner. Grime pulls the cloth most of the way to a dark
-- brown-grey (darkening alone barely shows on the navy suit), and thickens slowly behind its front, so a
-- sleeve is darkest at the cuff rather than one even brown.
PLUGIN.look = {
	dust = {sharp = 5, mul = {0.82, 0.80, 0.58}, add = {0.024, 0.020, 0.014},
		cake = {past = 0.6, mul = {0.80, 0.74, 0.60}, add = {0.016, 0.012, 0.007}}},
	grime = {sharp = 1.0, mul = {0.2, 0.2, 0.2}, add = {0.0104, 0.0072, 0.0040}},
	front = 0.8, -- where a mark's front sits at its fullest, as a share of its reach, on average
	edge = 0.3, -- how ragged the front is, as a share of how far it has crept (front + edge / 2 stays under 1)
	mottle = 0.6, -- how much a mark's strength varies, even where it covers fully
	surface = 0.7, -- how much of the noise is the surface's (coarse, seamless) rather than the texture's grain
	stretch = 2.2 -- the grain's contrast
}

local function sat(x) return math.Clamp(x, 0, 1) end

--[[ Where each zone's mark starts, and how far it creeps along the cloth at its fullest, in units (or a
function of the sheet's `edges` giving that). `from` says whether a point of the welded mesh is a start:
`point.legs` (on the trousers, a mesh of their own, rather than the jacket), `point.pos` (the feet at z 0,
the neck about 62), `point.front` and `point.back` (how much it faces forward or back, 0 to 1, doubled and
clipped) and `point.facing` (-1 straight back, 1 straight forward), `point.W(bone)` (its weight on that
bone, sides merged), `point.side` (-1 or 1, which side of the body); and the sheet's `edges`: the
trousers' lowest z (`soles`, the shoes being part of them), the calves' highest (`knees`), the jacket's
highest (`collar`), each sleeve's lowest (`cuffs[side]`), the arms hanging, and how far the sleeves run
from there to the jacket along the cloth (`sleeve`, the median: 23 on the men's suit, 16 on the women's).
A source with `away` in place of `from` gives each point's distance itself, in `reach`'s terms, from
`point.round`: how far round it is from what faces squarely back (0) to what faces squarely forward (1), half
way at the side of a sleeve and of the trunk alike. `front` and `edge` stand in for PLUGIN.look's. ]]

-- Whether `point` is on a cuff: the bottom of a sleeve.
local function Cuff(point, edges)
	return !point.legs and point.W("Forearm") > 0.5 and point.pos.z < edges.cuffs[point.side] + 2
end

PLUGIN.sources = {
	-- kicked up from the ground: from the soles, over the shoes and up the shins, at worst to the knees
	feet = {reach = 28, from = function(point, edges) return point.legs and point.pos.z < edges.soles + 1.5 end},
	-- kneeling: from the front of the knees
	knees = {reach = 6, from = function(point, edges)
		return point.legs and point.facing > 0.5 and math.abs(point.pos.z - edges.knees) < 2.5
	end},
	-- sitting on the ground: from the seat
	seat = {reach = 10, from = function(point) return point.legs and point.W("Pelvis") > 0.3 and point.back > 0.6 end},
	-- lying on the back or the front: all that's turned to the ground at once, then raggedly on past the sides
	back = {reach = 0.3, front = 0.65, edge = 0.6, away = function(point) return point.round - 0.45 end},
	front = {reach = 0.3, front = 0.65, edge = 0.6, away = function(point) return 0.55 - point.round end},
	-- wearing the suit at all: the collar and the cuffs
	collar = {reach = 6, from = function(point, edges)
		return !point.legs and point.pos.z > edges.collar - 1.5 or Cuff(point, edges)
	end},
	-- working with the hands: from the cuffs up the sleeves and, at its worst, over the shoulders and onto
	-- the shirt, as far on every suit for the length of its sleeves
	hands = {reach = function(edges) return 2.25 * edges.sleeve end, from = Cuff}
}

local MAP, COVER, NOISE, GRID, SURFACE = 256, 512, 1024, 128, 128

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

--[[ The grain: fbm value noise (a random grid read at its two finest scales, a texel or two of the
cover), contrast-stretched to spread it over 0..1 about evenly, NOISE² texels. It is built through the
COVER² scratch a quarter at a time. ]]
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

	local octaves = {{64, 0.5}, {128, 0.5}}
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

-- Each point's distance along the surface from where `from` starts, up to `reach` (nil beyond).
local function Distances(points, from, reach, edges)
	local distance, heap = {}, Heap()

	for id, point in ipairs(points) do
		if (from(point, edges)) then
			distance[id] = 0
			heap.Push(id, 0)
		end
	end

	while (#heap > 0) do
		local id, d = heap.Pop()

		if (d <= distance[id]) then
			for other, length in pairs(points[id].links) do
				local further = d + length

				if (further < reach and further < (distance[other] or math.huge)) then
					distance[other] = further
					heap.Push(other, further)
				end
			end
		end
	end

	return distance
end

-- Each point's distance as `away` gives it, from 0 up to `reach` (nil beyond).
local function Away(points, away, reach)
	local distance = {}

	for id, point in ipairs(points) do
		local d = math.max(away(point), 0)

		if (d < reach) then distance[id] = d end
	end

	return distance
end

-- Grey triangles in a `size`² map's UV space: `count` corners, `Corner(i)` giving the ith's u, v and
-- linear value, in meshes each under the vertex limit of one. Filled in place, with no table, Vector or
-- Color made per corner: built from tables, a character's surface (a suit's 8,000 corners) took 6.5 ms
-- and left 4 MB of garbage, whose collection then stalled a frame for about 55 ms; filled, 3 ms and 27 KB.
local function Build(count, size, Corner)
	local meshes, point = {}, Vector()

	for first = 1, count, 30000 do
		local last = math.min(count, first + 29999)
		local built = Mesh()

		mesh.Begin(built, MATERIAL_TRIANGLES, (last - first + 1) / 3)

		for i = first, last do
			local u, v, l = Corner(i)
			local c = enc(l)

			point:SetUnpacked(u * size, v * size, 0)
			mesh.Position(point)
			mesh.Color(c, c, c, 255)
			mesh.AdvanceVertex()
		end

		mesh.End()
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

	-- the sleeves' length: from the cuffs to the jacket's points next to the sleeve's (where the arm's
	-- weight gives way to the body's)
	local fromCuffs, seam = Distances(points, Cuff, math.huge, edges), {}

	local function Arm(point) return point.W("UpperArm") + point.W("Forearm") + point.W("Hand") >= 0.5 end

	for id, point in ipairs(points) do
		if (!point.legs and !Arm(point) and fromCuffs[id]) then
			for other in pairs(point.links) do
				if (Arm(points[other])) then
					seam[#seam + 1] = fromCuffs[id]
					break
				end
			end
		end
	end

	table.sort(seam)
	edges.sleeve = seam[math.floor(#seam / 2) + 1] or 20

	-- how far round each point is: its share of the way along the cloth from what faces squarely back to what
	-- faces squarely forward (its own facing where the cloth joins neither)
	local fromBack = Distances(points, function(point) return point.facing < -0.9 end, math.huge)
	local fromFront = Distances(points, function(point) return point.facing > 0.9 end, math.huge)

	for id, point in ipairs(points) do
		local back, front = fromBack[id], fromFront[id]

		point.round = back and front and back / (back + front) or (1 + point.facing) / 2
	end

	local meshes, starts = {}, {}

	for zone, source in pairs(PLUGIN.sources) do
		local reach = isfunction(source.reach) and source.reach(edges) or source.reach
		local distance = source.away and Away(points, source.away, reach) or Distances(points, source.from, reach, edges)
		local reached = {}

		starts[zone] = 0

		for id in pairs(distance) do
			if (distance[id] == 0) then starts[zone] = starts[zone] + 1 end
		end

		for first = 1, #corners, 3 do
			if (distance[corners[first].id] or distance[corners[first + 1].id] or distance[corners[first + 2].id]) then
				for j = first, first + 2 do reached[#reached + 1] = corners[j] end
			end
		end

		meshes[zone] = Build(#reached, MAP, function(i)
			local corner = reached[i]

			return corner.u, corner.v % 1, 1 - (distance[corner.id] or reach) / reach
		end)
	end

	-- kept for each character's surface noise: every point's place, every triangle corner's point and UV
	local surface = {positions = {}, ids = {}, us = {}, vs = {}}

	for id, point in ipairs(points) do surface.positions[id] = point.pos end

	for i, corner in ipairs(corners) do
		surface.ids[i], surface.us[i], surface.vs[i] = corner.id, corner.u, corner.v % 1
	end

	return {meshes = meshes, maps = {}, painted = false, edges = edges, points = #points, starts = starts,
		surface = surface}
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

--[[ The surface noise: fbm value noise of each welded point's place on the body (the model's reference
pose), from a lattice of `seed`'s own, drawn as vertex colours into a SURFACE² map in the sheet's UV
space, spread past each island's edge like the zone maps. Its values are spread over 0..1 evenly by rank.
Its scales are the coarse ones, a front's tongues and blotches (the mesh's edges are 2.4 long at the
median); the grain stays in the texture. A character's map is kept in a pool, the longest unused given
up first, so a suit painted again (near and far, a mark's next step) doesn't build it again. The pool
holds one for each suit the painter can show at once (its near and far slots, 48 maps of 64 KB), so
however many marked people are about, only someone newly in view builds one. ]]
local SCALES = {{12, 0.45}, {6, 0.33}, {3, 0.22}}
local surfaces = {}

-- `seed`'s lattice: a value for every whole point of space, repeating every 256.
local function Lattice(seed)
	local state, order, value = seed * 7919 + 1, {}, {}

	local function Random()
		state = (state * 1103515245 + 12345) % 2147483648

		return state / 2147483648
	end

	for i = 0, 255 do order[i], value[i] = i, Random() end

	for i = 255, 1, -1 do
		local j = math.floor(Random() * (i + 1))

		order[i], order[j] = order[j], order[i]
	end

	return function(x, y, z) return value[order[(order[(order[x % 256] + y) % 256] + z) % 256]] end
end

local function Smooth(t) return t * t * (3 - 2 * t) end

local function Value(at, x, y, z)
	local x0, y0, z0 = math.floor(x), math.floor(y), math.floor(z)
	local fx, fy, fz = Smooth(x - x0), Smooth(y - y0), Smooth(z - z0)

	local x1, y1, z1 = x0 + 1, y0 + 1, z0 + 1

	-- written out rather than through a helper closure, which made garbage on every call
	return Lerp(fz,
		Lerp(fy, Lerp(fx, at(x0, y0, z0), at(x1, y0, z0)), Lerp(fx, at(x0, y1, z0), at(x1, y1, z0))),
		Lerp(fy, Lerp(fx, at(x0, y0, z1), at(x1, y0, z1)), Lerp(fx, at(x0, y1, z1), at(x1, y1, z1))))
end

local function PaintSurface(sheet, seed, texture)
	local surface, at, values, order = sheet.surface, Lattice(seed), {}, {}

	for id, pos in ipairs(surface.positions) do
		local sum = 0

		-- each scale reads its own stretch of the lattice
		for i, scale in ipairs(SCALES) do
			sum = sum + scale[2] * Value(at, pos.x / scale[1] + i * 64, pos.y / scale[1], pos.z / scale[1])
		end

		values[id], order[id] = sum, id
	end

	table.sort(order, function(a, b) return values[a] < values[b] end)

	for rank, id in ipairs(order) do values[id] = (rank - 0.5) / #order end

	local ids, us, vs = surface.ids, surface.us, surface.vs
	local chunks = Build(#ids, SURFACE, function(i) return us[i], vs[i], values[ids[i]] end)

	Into(texture, function()
		local middle = srgb(0.5)

		render.Clear(middle, middle, middle, 255)
		render.SetMaterial(white)

		-- the island itself drawn last, over its spread
		for _, offset in ipairs(SPREAD) do
			local matrix = Matrix()

			matrix:Translate(Vector(offset[1], offset[2], 0))
			cam.PushModelMatrix(matrix)

			for _, chunk in ipairs(chunks) do chunk:Draw() end

			cam.PopModelMatrix()
		end
	end)

	for _, chunk in ipairs(chunks) do chunk:Destroy() end
end

-- `seed`'s surface noise on `sheet` (named `name`), from the pool or painted into it.
local function Surface(sheet, name, seed)
	local key, now, oldest = name .. "|" .. seed, RealTime(), nil

	for _, entry in ipairs(surfaces) do
		if (entry.key == key) then
			entry.used = now

			return entry.texture
		end

		if (!oldest or entry.used < oldest.used) then oldest = entry end
	end

	local painter = ix.plugin.list.numberpatch

	if (#surfaces < painter.slotCount + painter.farCount) then
		oldest = {texture = RenderTarget("ixMarksSurface" .. #surfaces + 1, SURFACE), used = now}
		surfaces[#surfaces + 1] = oldest
	end

	-- keyed only once painted, so a paint that fails is tried again rather than kept blank
	oldest.key = nil
	PaintSurface(sheet, seed, oldest.texture)
	oldest.key, oldest.used = key, now

	return oldest.texture
end

-- The scale marks are worked at in the 8-bit scratch targets: their sums / K stay under 1.
local K = 2

-- Adds `weight` times the noise: `surface`'s share of the surface noise, the rest the grain in `window`.
local function Noise(surface, window, weight)
	local share = PLUGIN.look.surface

	Quad(Mat(surface), COVER, enc(weight * share))
	Quad(Mat(noise), COVER, enc(weight * (1 - share)), nil, nil, window)
end

-- Into scratch "Base", for one kind's zones ({zone = step}): the furthest any of them reaches, as
-- (1 - distance / reach) + amount * (front - edge / 2 + edge * noise), all / K. Covered past 1: so
-- the front sits at amount * (front + edge * (noise - 1/2)) of the reach, nothing shows at no amount,
-- and nothing past the reach ever does.
local function Base(sheet, zones, surface, window)
	local base, zone = Scratch("Base"), Scratch("Zone")

	Into(base, function() render.Clear(0, 0, 0, 255) end)

	for name, step in pairs(zones) do
		local map = sheet.maps[name]

		if (map and isnumber(step)) then
			Into(zone, function()
				local source, amount = PLUGIN.sources[name], step / PLUGIN.STEPS
				local front, edge = source.front or PLUGIN.look.front, source.edge or PLUGIN.look.edge
				local floor = srgb(amount * (front - edge / 2) / K)

				render.Clear(floor, floor, floor, 255)
				Blend("add")
				Quad(Mat(map), COVER, enc(1 / K))
				Noise(surface, window, amount * edge / K)
			end)

			Into(base, function()
				Blend("max")
				Quad(Mat(zone), COVER, 255)
			end)
		end
	end
end

-- Into scratch "Mottle": a mark's strength, (1 - mottle) + mottle * noise.
local function Mottle(surface, window)
	local mottle = PLUGIN.look.mottle

	Into(Scratch("Mottle"), function()
		local floor = srgb(1 - mottle)

		render.Clear(floor, floor, floor, 255)
		Blend("add")
		Noise(surface, window, mottle)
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
	local surface = Surface(sheet, slot.sheet, seed)

	Mottle(surface, Window(seed, 3))

	if (istable(marks.dust)) then
		local dust = look.dust

		Base(sheet, marks.dust, surface, Window(seed, 1))
		Coat(slot, 0, dust.sharp, dust.mul, dust.add)
		Coat(slot, dust.cake.past, dust.sharp, dust.cake.mul, dust.cake.add)
	end

	if (istable(marks.grime)) then
		local grime = look.grime

		Base(sheet, marks.grime, surface, Window(seed, 2))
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

	for _, entry in ipairs(surfaces) do entry.key = nil end

	for _, sheet in pairs(sheets) do
		if (sheet) then sheet.painted = false end
	end
end

-- A client-side death ragdoll (when no corpse is made) wears its player's marks.
function PLUGIN:CreateClientsideRagdoll(owner, ragdoll)
	if (IsValid(owner)) then ragdoll.ixMarks = owner:GetNetVar("marks") end
end
