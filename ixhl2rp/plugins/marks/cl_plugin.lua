local PLUGIN = PLUGIN

--[[ The marks, painted into the suit numberpatch paints, as one of its layers (after the number).

Every zone is a mark that starts somewhere on the suit and creeps over the cloth from there as it grows:
dust from the soles over the shoes and up the legs, grime from the cuffs up the sleeves and onto the shirt.
Where each starts and how far it can reach are PLUGIN.sources. Once per suit sheet the model's meshes are
welded into one surface and each zone's distance from its start is measured along it, so a mark climbs the
sleeve and never jumps across to the leg beside it; that is drawn into a small map in the texture's UV space
as 1 - distance / reach. A texel is covered once its distance, as a share of the reach, is under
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
-- sleeve is darkest at the cuff rather than one even brown. A kind's own `front`, `edge` and `surface`
-- replace the shared ones below.
PLUGIN.look = {
	dust = {sharp = 5, mul = {0.82, 0.80, 0.58}, add = {0.024, 0.020, 0.014},
		cake = {past = 0.6, mul = {0.80, 0.74, 0.60}, add = {0.016, 0.012, 0.007}}},
	grime = {sharp = 1.0, mul = {0.2, 0.2, 0.2}, add = {0.0104, 0.0072, 0.0040}},
	-- Blood soaks in to a sharp edge, about a unit wide, as ragged on a small stain as on a large one. It
	-- dyes the cloth rather than lying on it: the navy keeps absorbing what it did, so most of its own red
	-- stays and its green and blue go, with a little red of the blood's own; a dark maroon on the suit, red
	-- on the shirt, near black where it's wet through. Dried, it's a brown-black stain, its crust darker.
	-- Its front is mostly the grain's (`surface` 0.35): blood wicks along the weave to a crisp, ragged edge,
	-- and the surface noise's coarse tongues alone give a smooth one that reads as painted on.
	-- Xen ichor is a sickly yellow-green, drying to a dull khaki brown: darker alone, it read as the fresh
	-- ichor at a distance, and a plain brown as dried blood. (The navy is about 0.017, 0.032, 0.052.)
	blood = {sharp = 16, front = 0.7, edge = 0.6, surface = 0.35, mul = {0.8, 0.08, 0.08},
		add = {0.015, 0.0005, 0.0005}, cake = {past = 0.2, mul = {0.5, 0.5, 0.5}}},
	oldblood = {sharp = 16, front = 0.7, edge = 0.6, surface = 0.35, mul = {0.7, 0.3, 0.15},
		add = {0.009, 0.0025, 0.001}, cake = {past = 0.2, mul = {0.6, 0.55, 0.5}}},
	xen = {sharp = 16, front = 0.7, edge = 0.6, surface = 0.35, mul = {0.9, 0.8, 0.15},
		add = {0.03, 0.03, 0.002}, cake = {past = 0.2, mul = {0.6, 0.6, 0.6}}},
	oldxen = {sharp = 16, front = 0.7, edge = 0.6, surface = 0.35, mul = {0.65, 0.45, 0.12},
		add = {0.014, 0.008, 0.0005}},
	front = 0.8, -- where a mark's front sits at its fullest, as a share of its reach, on average
	edge = 0.3, -- how ragged the front is, as a share of how far it has crept (front + edge / 2 stays under 1)
	mottle = 0.6, -- how much a mark's strength varies, even where it covers fully
	surface = 0.7, -- how much of the noise is the surface's (coarse, seamless) rather than the texture's grain
	stretch = 2.2 -- the grain's contrast
}

-- The kinds in the order they're painted, each over the last, and the window of the noise each reads: a
-- stain reads its fresh kind's, so the wet blood always lies inside the stain it's drying into.
PLUGIN.order = {{"dust", 1}, {"grime", 2}, {"oldxen", 5}, {"oldblood", 4}, {"xen", 5}, {"blood", 4}}

local function sat(x) return math.Clamp(x, 0, 1) end

--[[ Where each zone's mark starts, and how far it creeps along the cloth at its fullest, in units (or a
function of the sheet's `edges` giving that). `from` says whether a point of the welded mesh is a start:
`point.legs` (on the trousers, a mesh of their own, rather than the jacket), `point.pos` (the feet at z 0,
the neck about 62), `point.front` and `point.back` (how much it faces forward or back, 0 to 1, doubled and
clipped) and `point.facing` (-1 straight back, 1 straight forward), `point.W(bone)` (its weight on that
bone, sides merged), `point.side` (-1 or 1, which side of the body); and the sheet's `edges`: the
trousers' lowest z (`soles`, the shoes being part of them), the calves' highest (`knees`), the jacket's
highest (`collar`) and lowest away from the sleeves (`hem`), each sleeve's lowest (`cuffs[side]`), the arms
hanging, and how far the sleeves run from there to the jacket along the cloth (`sleeve`, the median: 23 on
the men's suit, 16 on the women's).
A wound starts at `at`'s nearest point (`at` gives where it aims for and which points may be it) on each of
the suit's bodygroups' jackets (or trousers): the sheet welds them all into one surface, but where their
cloth differs one's points never lead to the other's.
A mark of droplets (`grain`) doesn't creep: it falls as specks of the grain noise, read DROPLET times as
fine, wherever the zone reaches, more of them as it grows, `grain` of the cloth at its fullest (the mesh's
edges, 2.4 units at the median, are far coarser than a droplet, and the grain as it is a unit or two).
A mark that `flow`s runs downhill: a step up costs `climb` times its rise, and a step down `fall` times
its drop, as if the cloth were stretched that much upright (sideways it costs its length), and it crosses
from the jacket's hem onto the trousers beneath. The model faces -y, so its left is +x and `side` 1. ]]

-- Whether `point` is on a cuff: the bottom of a sleeve.
local function Cuff(point, edges)
	return !point.legs and point.W("Forearm") > 0.5 and point.pos.z < edges.cuffs[point.side] + 2
end

-- Blood soaks into the cloth round a wound, and what's left over runs down: it climbs at two-thirds the
-- speed it spreads across and falls at nearly three times it. A slant down costs about what its step across
-- does, so a stain is widest about the wound and runs down from it rather than spreading wider as it goes
-- (round the sides of the torso in a slab). A chest wound's blood reaches the hem 5.6 units along of its
-- reach of 14 on the men's suit (4.2 on the women's, shorter in the body): soaked through, it runs onto the
-- trousers, past the middle of the thighs.
local FLOW = {climb = 1.5, fall = 0.35}

-- An `at` for a wound: the points `where` allows, scored by their distance from `target(edges)` (with no y,
-- across and up only: whichever is nearest that, however far in front or behind).
local function Aim(where, target)
	return function(point, edges)
		if (!where(point, edges)) then return end

		local x, y, z = target(edges)
		local pos = point.pos

		return (pos.x - x) ^ 2 + (y and (pos.y - y) ^ 2 or 0) + (pos.z - z) ^ 2
	end
end

local function IsArm(point) return point.W("UpperArm") + point.W("Forearm") + point.W("Hand") >= 0.5 end
local function Torso(point) return !point.legs and !IsArm(point) end
-- the torso's front (1) or back (-1), squarely
local function Facing(side) return function(point) return Torso(point) and point.facing * side > 0.7 end end
local function UpperArm(side) return function(point) return !point.legs and point.side == side and point.W("UpperArm") > 0.5 end end
local function Thigh(side) return function(point) return point.legs and point.side == side and point.W("Thigh") > 0.5 end end
local function Shoe(side) return function(point, edges) return point.legs and point.side == side and point.pos.z < edges.soles + 8 end end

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
		return !point.legs and point.pos.z > edges.collar - 1.5 or Cuff(point, edges)
	end},
	-- working with the hands: from the cuffs up the sleeves and, at its worst, over the shoulders and onto
	-- the shirt, as far on every suit for the length of its sleeves
	hands = {reach = function(edges) return 2.25 * edges.sleeve end, from = Cuff},
	-- a wound to the head: from the collar all round, down the shirt
	head = {reach = 20, flow = FLOW, from = function(point, edges) return !point.legs and point.pos.z > edges.collar - 1.5 end},
	-- a wound to the chest or the waist, in front or behind: from its middle (not the shoulder blade or
	-- whatever stands out furthest), down the shirt and the trousers
	chest = {reach = 14, flow = FLOW, at = Aim(Facing(1), function(edges) return 0, nil, edges.collar - 13 end)},
	chestBack = {reach = 14, flow = FLOW, at = Aim(Facing(-1), function(edges) return 0, nil, edges.collar - 12 end)},
	waist = {reach = 12, flow = FLOW, at = Aim(Facing(1), function(edges) return 0, nil, edges.hem + 5 end)},
	waistBack = {reach = 12, flow = FLOW, at = Aim(Facing(-1), function(edges) return 0, nil, edges.hem + 5 end)},
	-- a wound to an arm: the outside of the upper arm, down the sleeve
	armL = {reach = 16, flow = FLOW, at = Aim(UpperArm(1), function(edges) return 40, 0, edges.collar - 12 end)},
	armR = {reach = 16, flow = FLOW, at = Aim(UpperArm(-1), function(edges) return -40, 0, edges.collar - 12 end)},
	-- a wound to a leg: the front of the thigh, down the shin
	legL = {reach = 16, flow = FLOW, at = Aim(Thigh(1), function(edges) return 4, -30, edges.knees + 9 end)},
	legR = {reach = 16, flow = FLOW, at = Aim(Thigh(-1), function(edges) return -4, -30, edges.knees + 9 end)},
	-- a wound to a foot: the top of the shoe
	footL = {reach = 6, at = Aim(Shoe(1), function(edges) return 4, -30, edges.soles + 4 end)},
	footR = {reach = 6, at = Aim(Shoe(-1), function(edges) return -4, -30, edges.soles + 4 end)},
	-- a cut dealt at arm's length: from the right cuff (the hand that holds the blade), at most to the elbow
	cuffR = {reach = function(edges) return 0.5 * edges.sleeve end, from = function(point, edges)
		return point.side == -1 and Cuff(point, edges)
	end},
	-- a hit close by: droplets over what faces it, from the shoulders to the knees
	spatter = {reach = 3, grain = 0.35, from = function(point, edges)
		return point.facing > 0.4 and (!point.legs or point.pos.z > edges.knees)
	end}
}

local MAP, COVER, NOISE, GRID, SURFACE = 256, 512, 1024, 128, 128
local DROPLET = 3 -- how much finer than the grain droplets are

local function enc(l) return sat(l) ^ (1 / 2.2) * 255 end -- the vertex colour for a linear value
local function srgb(l) -- the byte render.Clear stores for a linear value
	l = sat(l)

	return (l <= 0.0031308 and l * 12.92 or 1.055 * l ^ (1 / 2.4) - 0.055) * 255
end

-- Clamped at its edges unless it should `wrap`: filtering at the sheet's edge would otherwise take in the far
-- edge, another part of the body, and its marks.
local function RenderTarget(name, size, wrap)
	local flags = wrap and 0 or 4 + 8 -- the engine's TEXTUREFLAGS_CLAMPS and CLAMPT, which GMod doesn't name

	return GetRenderTargetEx(name, size, size, RT_SIZE_LITERAL, MATERIAL_RT_DEPTH_NONE, flags, 0, IMAGE_FORMAT_RGBA8888)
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

local position = Vector() -- mesh.Position copies it, so one serves every corner

-- A `size`² quad (at x, y), `uv` its texture's corners (WHOLE by default), in the colour r, g, b.
local function Quad(material, size, r, g, b, uv, x, y)
	uv, x, y = uv or WHOLE, x or 0, y or 0
	render.SetMaterial(material)
	mesh.Begin(MATERIAL_QUADS, 1)

	for i, corner in ipairs(CORNERS) do
		position:SetUnpacked(x + corner[1] * size, y + corner[2] * size, 0)
		mesh.Position(position)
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

-- Draws into `target` with a 2D camera on it, until Out(). A pair rather than a function to run, so
-- painting a suit makes no closures (marks repaint a suit at every step).
local function Into(target)
	render.PushRenderTarget(target)
	cam.Start2D()
end

local function Out()
	Blend()
	cam.End2D()
	render.PopRenderTarget()
end

local gainColor, ONE = Vector(), Vector(1, 1, 1)

-- Draws `texture` as a `size`² quad (at x, y) times `gain`, which may pass 1 (the material's $color).
local function Gained(texture, size, gain, x, y)
	local material = Mat(texture)

	gainColor:SetUnpacked(gain, gain, gain)
	material:SetVector("$color", gainColor)
	Quad(material, size, 255, nil, nil, nil, x, y)
	material:SetVector("$color", ONE)
end

--[[ A repaint is spread over frames, BUDGET of fill a frame, counted in COVER² quads (one is 0.06 ms on the
harness's integrated GPU). Drawn in one frame there, suit and marks, a bloodied suit's repaint took 12 ms and
every zone of every kind 27; spread, no frame takes over 1.3 ms (the suit's own copy and digits the largest,
a step 0.3 to 0.9), over 16 and 33 frames. The paint runs as a coroutine that yields between steps once the
frame's budget is spent (never inside a target, so nothing is left pushed), and the painter goes on with it
each frame until it is done, showing the suit's old paint till then. A step that reads or builds something
the first time (the meshes, a zone's map, the noise, a character's surface) takes a frame of its own. ]]
local BUDGET = 8
local spent = 0

-- Spends `cost` of this frame's budget, waiting for the next frame first if it is spent (inside a paint's
-- coroutine; outside one, it only counts).
local function Spend(cost)
	if (spent > 0 and spent + cost > BUDGET and coroutine.running()) then
		coroutine.yield()
		spent = 0
	end

	spent = spent + cost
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
	noise = noise or RenderTarget("ixMarksNoise", NOISE, true) -- windows read past its edge

	-- the grid's values from a fixed sequence, so every client paints the same noise
	local state = 1734

	local function Random()
		state = (state * 1103515245 + 12345) % 2147483648

		return state / 2147483648
	end

	-- a clear for each texel, so a quarter of the rows a frame (about 1.3 ms of the harness's CPU each)
	for band = 0, 3 do
		Spend(BUDGET)
		render.PushRenderTarget(grid)

		for y = band * GRID / 4, (band + 1) * GRID / 4 - 1 do
			for x = 0, GRID - 1 do
				local value = srgb(Random())

				render.SetScissorRect(x, y, x + 1, y + 1, true)
				render.Clear(value, value, value, 255)
			end
		end

		render.SetScissorRect(0, 0, 0, 0, false)
		render.PopRenderTarget()
	end

	local octaves = {{64, 0.5}, {128, 0.5}}
	local stretch = PLUGIN.look.stretch
	local half = 0.5 / GRID

	for _, octave in ipairs(octaves) do
		octave.u, octave.v = Random() * (1 - octave[1] / GRID), Random() * (1 - octave[1] / GRID)
	end

	local part = Scratch("A")

	for tile = 0, 3 do
		local tx, ty = tile % 2, math.floor(tile / 2)

		Spend(5)
		Into(part)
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
		Out()

		Into(noise)
			Gained(part, COVER, stretch, tx * COVER, ty * COVER)
		Out()
	end

	noisePainted = true
end

-- A window on the noise for `seed`'s `salt`th use: half its width, anywhere in it, turned and mirrored
-- any of eight ways, as a quad's texture corners.
-- The window is one kept for each salt and filled anew, since it is read only while painting; it keeps
-- the names of its random draws too.
local windows = {}
local WINDOW_U, WINDOW_V = {0, 0.5, 0.5, 0}, {0, 0, 0.5, 0.5} -- its corners, before it is placed

local function Window(seed, salt)
	local window = windows[salt]

	if (!window) then
		local name = "ixMarks" .. salt .. "_"

		window = {{}, {}, {}, {}, names = {name .. 1, name .. 2, name .. 3, name .. 4}}
		windows[salt] = window
	end

	local names = window.names
	local u0, v0 = util.SharedRandom(names[1], 0, 1, seed) * 0.5, util.SharedRandom(names[2], 0, 1, seed) * 0.5
	local turn = math.floor(util.SharedRandom(names[3], 0, 1, seed) * 4) % 4
	local mirror = util.SharedRandom(names[4], 0, 1, seed) < 0.5

	for i = 1, 4 do
		local corner = (i - 1 + turn) % 4 + 1
		local at = mirror and (i == 2 and 4 or i == 4 and 2) or i -- mirrored: the second and fourth swap

		window[at][1], window[at][2] = u0 + WINDOW_U[corner], v0 + WINDOW_V[corner]
	end

	return window
end

-- `window` read `scale` times as wide (repeating past the noise's edge), turned and mirrored the same: its
-- features `scale` times as fine. One table, filled anew.
local fine = {{}, {}, {}, {}}

local function Fine(window, scale)
	local u0, v0 = math.min(window[1][1], window[2][1], window[3][1]), math.min(window[1][2], window[2][2], window[3][2])

	for i = 1, 4 do
		fine[i][1], fine[i][2] = u0 + (window[i][1] - u0) * scale, v0 + (window[i][2] - v0) * scale
	end

	return fine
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

-- The torso and legs bodygroup masks of `model` (each {mask, torso, legs}, every combination of their
-- first two choices), and its bone names.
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
			masks[#masks + 1] = {torso * (strides.torso or 0) + legs * (strides.legs or 0), torso, legs}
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

-- Each point's distance along the surface from where `from` starts, up to `reach` (nil beyond). With a
-- `flow` (a mark that runs downhill), climbing costs more and falling less, and the jacket's hem leads on
-- to the trousers.
local function Distances(points, from, reach, edges, flow)
	local distance, heap = {}, Heap()

	for id, point in ipairs(points) do
		if (from(point, edges)) then
			distance[id] = 0
			heap.Push(id, 0)
		end
	end

	local function Reach(id, d, other, length)
		local further = d + length

		if (flow) then
			local rise = points[other].pos.z - points[id].pos.z
			local scale = rise > 0 and flow.climb or flow.fall

			further = d + math.sqrt(math.max(length * length - rise * rise, 0) + (scale * rise) ^ 2)
		end

		if (further < reach and further < (distance[other] or math.huge)) then
			distance[other] = further
			heap.Push(other, further)
		end
	end

	while (#heap > 0) do
		local id, d = heap.Pop()

		if (d <= distance[id]) then
			for other, length in pairs(points[id].links) do Reach(id, d, other, length) end

			if (flow) then
				for other, length in pairs(points[id].bridges or {}) do Reach(id, d, other, length) end
			end
		end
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

--[[ Culling. A zone is drawn only over the cells of a CELLS² grid on the sheet that it reaches: past its
reach its value stays under 1 / K (every kind's front + edge / 2 is at most 1, and no coat's `past` is
below 0), which no coat ever shows, so leaving it out changes no texel. A zone's cells are those its
reached triangles' UV boxes touch, MARGIN wider for the map's spread and filtering, kept as rows of bits
and drawn as one static mesh in COVER² space, the sheet's UV its texture coordinates; a kind's coats are
drawn over the union of its zones' cells, one mesh for each set of zones met, kept. Fill is the cost on
the GPU (a 512² quad 0.06 ms on the harness's integrated GPU, a switch of target or a clear 0.002 ms),
and drawn over the whole sheet a bloodied suit's fourteen zones and four coats filled it seventy times:
culled, its marks take 5.5 ms there where they took 8, and every zone of every kind 15 where they took 28. ]]
local CELLS, MARGIN = 32, 4 / MAP -- CELLS at most 32: a row is one number's bits
local RECT = {{1, 2}, {3, 2}, {3, 4}, {1, 2}, {3, 4}, {1, 4}} -- a rectangle's two triangles, as {x, y} indices

-- The cells that triangles of `reached` corners touch: CELLS rows of bits.
local function Touched(reached)
	local rows = {}

	for y = 1, CELLS do rows[y] = 0 end

	for first = 1, #reached - 2, 3 do
		local u0, v0, u1, v1 = math.huge, math.huge, -math.huge, -math.huge

		for j = first, first + 2 do
			local u, v = reached[j].u, reached[j].v % 1

			u0, v0, u1, v1 = math.min(u0, u), math.min(v0, v), math.max(u1, u), math.max(v1, v)
		end

		local x0, x1 = math.max(0, math.floor((u0 - MARGIN) * CELLS)), math.min(CELLS - 1, math.floor((u1 + MARGIN) * CELLS))

		for y = math.max(0, math.floor((v0 - MARGIN) * CELLS)), math.min(CELLS - 1, math.floor((v1 + MARGIN) * CELLS)) do
			for x = x0, x1 do rows[y + 1] = bit.bor(rows[y + 1], bit.lshift(1, x)) end
		end
	end

	return rows
end

-- The share of the sheet `rows`' cells cover.
local function Share(rows)
	local count = 0

	for _, row in ipairs(rows) do
		for x = 0, CELLS - 1 do
			if (bit.band(row, bit.lshift(1, x)) != 0) then count = count + 1 end
		end
	end

	return count / CELLS ^ 2
end

-- `rows`' cells as a static mesh of rectangles (each row's runs, carried down while the rows below repeat
-- them), in COVER² space with the sheet's UV as texture coordinates; nil when there are none.
local function CellMesh(rows)
	local rects, open = {}, {}

	for y = 0, CELLS - 1 do
		local row, x, still = rows[y + 1], 0, {}

		while (x < CELLS) do
			if (bit.band(row, bit.lshift(1, x)) != 0) then
				local x0 = x

				while (x < CELLS and bit.band(row, bit.lshift(1, x)) != 0) do x = x + 1 end

				local key = x0 * 64 + x
				local rect = open[key]

				if (rect) then
					rect[4] = y + 1
				else
					rect = {x0, y, x, y + 1}
					rects[#rects + 1] = rect
				end

				still[key] = rect
			else
				x = x + 1
			end
		end

		open = still
	end

	if (#rects == 0) then return end

	local built, point = Mesh(), Vector()

	mesh.Begin(built, MATERIAL_TRIANGLES, #rects * 2)

	for _, rect in ipairs(rects) do
		for _, corner in ipairs(RECT) do
			local u, v = rect[corner[1]] / CELLS, rect[corner[2]] / CELLS

			point:SetUnpacked(u * COVER, v * COVER, 0)
			mesh.Position(point)
			mesh.TexCoord(0, u, v)
			mesh.Color(255, 255, 255, 255)
			mesh.AdvanceVertex()
		end
	end

	mesh.End()

	return built
end

local whole

-- The whole sheet as cells.
local function Whole()
	if (!whole) then
		local rows = {}

		for y = 1, CELLS do rows[y] = bit.tobit(2 ^ CELLS - 1) end

		whole = CellMesh(rows)
	end

	return whole
end

local UNIONS = 64

-- The union of the cells of the zones in `set` (a sum of the sheet's zone bits), as {mesh, share} like a
-- zone's cells, kept for the next paint of the same set (at most UNIONS a sheet, all given up when full).
local function Union(sheet, set)
	local union = sheet.unions[set]

	if (union == nil) then
		if (sheet.unionCount >= UNIONS) then
			for _, kept in pairs(sheet.unions) do
				if (kept) then kept.mesh:Destroy() end
			end

			sheet.unions, sheet.unionCount = {}, 0
		end

		local rows = {}

		for y = 1, CELLS do rows[y] = 0 end

		for zone, cells in pairs(sheet.cells) do
			if (bit.band(set, sheet.bits[zone]) != 0) then
				for y = 1, CELLS do rows[y] = bit.bor(rows[y], cells.rows[y]) end
			end
		end

		local built = CellMesh(rows)

		union = built and {mesh = built, share = Share(rows)} or false
		sheet.unions[set], sheet.unionCount = union, sheet.unionCount + 1
	end

	return union or nil
end

local tint, transform, IDENTITY = Vector(), Matrix(), Matrix()

-- A linear value as $color takes it: at or under 1 as gamma, as vertex colours are (so the byte one would
-- have), and above 1 as it is, a gain.
local function Tint(l) return l > 1 and l or math.Round(enc(l)) / 255 end

-- Draws `cells` with `material` times r, g, b (linear), its texture read through `uv` (a parallelogram's
-- corners, as Quad's: the sheet's (0, 0) at uv[1], (1, 0) at uv[2], (0, 1) at uv[4]) when given.
local function Cells(cells, material, r, g, b, uv)
	tint:SetUnpacked(Tint(r), Tint(g or r), Tint(b or r))
	material:SetVector("$color", tint)

	if (uv) then
		local u, v = uv[1][1], uv[1][2]

		transform:SetUnpacked(uv[2][1] - u, uv[4][1] - u, 0, u, uv[2][2] - v, uv[4][2] - v, 0, v, 0, 0, 1, 0, 0, 0, 0, 1)
		material:SetMatrix("$basetexturetransform", transform)
	end

	render.SetMaterial(material)
	cells:Draw()
	material:SetVector("$color", ONE)

	if (uv) then material:SetMatrix("$basetexturetransform", IDENTITY) end
end

local scaled = {}

-- Draws COVER² cells into a `size`² target, until cam.PopModelMatrix().
local function Scaled(size)
	if (!scaled[size]) then
		scaled[size] = Matrix()
		scaled[size]:Scale(Vector(size / COVER, size / COVER, 1))
	end

	cam.PushModelMatrix(scaled[size])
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
			points[id] = {pos = pos, legs = legs, links = {}, variants = {}, side = pos.x < 0 and -1 or 1,
				facing = -vertex.normal.y, front = sat(-vertex.normal.y * 2), back = sat(vertex.normal.y * 2),
				W = function(name) return bones[name] or 0 end}
		end

		return id
	end

	for _, entry in ipairs(masks) do
		for _, part in ipairs(util.GetModelMeshes(data.model, 0, entry[1]) or {}) do
			if (SheetName(part.material) == sheet) then
				local triangles, lowest = part.triangles, math.huge

				for _, vertex in ipairs(triangles) do lowest = math.min(lowest, vertex.pos.z) end

				-- the trousers and shoes reach below z 20; the jacket doesn't
				local legs = lowest < 20
				-- which bodygroup's jacket or trousers this is
				local variant = legs and "legs" .. entry[3] or "torso" .. entry[2]

				for i = 1, #triangles - 2, 3 do
					local key = ""

					for j = 0, 2 do
						local vertex = triangles[i + j]

						key = key .. string.format("%.4f %.4f %.1f %.1f %.1f|", vertex.u, vertex.v, vertex.pos.x,
							vertex.pos.y, vertex.pos.z)
					end

					if (seen[key]) then
						-- the same cloth in another bodygroup: its points are that one's too
						for j = 0, 2 do points[Point(triangles[i + j], legs)].variants[variant] = true end
					else
						seen[key] = true

						local ids = {}

						for j = 1, 3 do
							local vertex = triangles[i + j - 1]

							ids[j] = Point(vertex, legs)
							points[ids[j]].variants[variant] = true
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

	local Arm = IsArm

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

	-- the jacket's hem, and where it hangs over the trousers: each of its points bridged to the nearest of
	-- theirs within 4 units, for blood running down
	edges.hem = math.huge

	for _, point in ipairs(points) do
		if (Torso(point)) then edges.hem = math.min(edges.hem, point.pos.z) end
	end

	for id, point in ipairs(points) do
		if (Torso(point) and point.pos.z < edges.hem + 2) then
			local nearest, length = nil, 4

			for other, leg in ipairs(points) do
				if (leg.legs) then
					local d = point.pos:Distance(leg.pos)

					if (d < length) then nearest, length = other, d end
				end
			end

			if (nearest) then
				point.bridges = point.bridges or {}
				points[nearest].bridges = points[nearest].bridges or {}
				point.bridges[nearest], points[nearest].bridges[id] = length, length
			end
		end
	end

	local meshes, starts, cells, bits, zones = {}, {}, {}, {}, table.GetKeys(PLUGIN.sources)

	table.sort(zones)

	for i, zone in ipairs(zones) do bits[zone] = 2 ^ (i - 1) end

	for zone, source in pairs(PLUGIN.sources) do
		local reach = isfunction(source.reach) and source.reach(edges) or source.reach
		local from = source.from

		if (source.at) then
			local best, anchors = {}, {}

			for _, point in ipairs(points) do
				local score = source.at(point, edges)

				if (score) then
					for variant in pairs(point.variants) do
						if (!best[variant] or score < best[variant][2]) then best[variant] = {point, score} end
					end
				end
			end

			for _, pick in pairs(best) do anchors[pick[1]] = true end

			from = function(point) return anchors[point] end
		end

		local distance, reached = Distances(points, from, reach, edges, source.flow), {}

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

		local rows = Touched(reached)
		local built = CellMesh(rows)

		if (built) then cells[zone] = {rows = rows, mesh = built, share = Share(rows)} end
	end

	-- kept for each character's surface noise: every point's place, every triangle corner's point and UV
	local surface = {positions = {}, ids = {}, us = {}, vs = {}}

	for id, point in ipairs(points) do surface.positions[id] = point.pos end

	for i, corner in ipairs(corners) do
		surface.ids[i], surface.us[i], surface.vs[i] = corner.id, corner.u, corner.v % 1
	end

	return {meshes = meshes, maps = {}, painted = false, edges = edges, points = #points, starts = starts,
		surface = surface, cells = cells, bits = bits, unions = {}, unionCount = 0}
end

-- `sheet`'s welded surface as read: its point count, edges, and each zone's starting points (for checks).
function PLUGIN:ReadSheet(sheet)
	if (sheets[sheet] == nil) then sheets[sheet] = ReadSheet(sheet) or false end

	return sheets[sheet] or nil
end

local SPREAD = {{1.5, 0}, {-1.5, 0}, {0, 1.5}, {0, -1.5}, {1, 1}, {-1, 1}, {1, -1}, {-1, -1}, {0, 0}}

local function Sheet(name)
	if (sheets[name] == nil) then
		Spend(BUDGET)
		sheets[name] = ReadSheet(name) or false
	end

	local sheet = sheets[name]

	if (sheet and !sheet.painted) then
		for zone, chunks in pairs(sheet.meshes) do
			-- each zone's first draw (making its target, its meshes' first upload) takes a frame
			Spend(BUDGET)

			sheet.maps[zone] = sheet.maps[zone] or RenderTarget("ixMarksMap" .. util.CRC(name) .. zone, MAP)

			Into(sheet.maps[zone])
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
			Out()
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

-- The surface's meshes while it is being painted, freed if its paint is given up between frames.
local building

local function PaintSurface(sheet, seed, texture)
	local surface, at, values, order = sheet.surface, Lattice(seed), {}, {}

	-- the noise and its sort (about 1.1 ms on the harness's CPU), building the meshes (1.4 ms) and drawing
	-- them (0.7 ms) each take a frame
	Spend(BUDGET)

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

	Spend(BUDGET)

	local ids, us, vs = surface.ids, surface.us, surface.vs
	local chunks = Build(#ids, SURFACE, function(i) return us[i], vs[i], values[ids[i]] end)

	building = chunks
	Spend(BUDGET)

	local middle = srgb(0.5)

	Into(texture)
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
	Out()

	for _, chunk in ipairs(chunks) do chunk:Destroy() end

	building = nil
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

-- Adds `weight` times the noise over `cells`: `share` of it (by default the look's) the surface noise, the
-- rest the grain in `window`.
local function Noise(cells, surface, window, weight, share)
	share = share or PLUGIN.look.surface

	Cells(cells, Mat(surface), weight * share)
	Cells(cells, Mat(noise), weight * (1 - share), nil, nil, window)
end

-- Into scratch "Base", for one kind's zones ({zone = step}): the furthest any of them reaches, as
-- (1 - distance / reach) + amount * (front - edge / 2 + edge * noise), all / K. Covered past 1: so
-- the front sits at amount * (front + edge * (noise - 1/2)) of the reach, nothing shows at no amount,
-- and nothing past the reach ever does. Each zone is drawn over its own cells; returns the union of
-- those drawn, for the coats (nil when none were).
local function Base(sheet, zones, surface, window, kind)
	local base, zone, set = Scratch("Base"), Scratch("Zone"), 0

	Into(base)
		render.Clear(0, 0, 0, 255)
	Out()

	for name, step in pairs(zones) do
		local map, cells = sheet.maps[name], sheet.cells[name]

		if (map and cells and isnumber(step)) then
			Spend(4 * cells.share)

			local look, amount, area = PLUGIN.look, step / PLUGIN.STEPS, cells.mesh
			local front, edge = kind.front or look.front, kind.edge or look.edge
			local floor = srgb(amount * (front - edge / 2) / K)

			set = set + sheet.bits[name]

			Into(zone)
				local grain = PLUGIN.sources[name].grain

				if (grain) then
					-- droplets: (1 - distance / reach) + grain - (1 - amount * grain), so inside the zone a
					-- texel is covered where the grain passes 1 - amount * grain
					render.Clear(0, 0, 0, 255)
					Blend("add")
					Cells(area, Mat(map), 1 / K)
					Cells(area, Mat(noise), 1 / K, nil, nil, Fine(window, DROPLET))
					Blend("sub")
					Cells(area, white, (1 - amount * grain) / K)
				else
					render.Clear(floor, floor, floor, 255)
					Blend("add")
					Cells(area, Mat(map), 1 / K)
					Noise(area, surface, window, amount * edge / K, kind.surface)
				end
			Out()

			Into(base)
				Blend("max")
				Cells(area, Mat(zone), 1)
			Out()
		end
	end

	return set > 0 and Union(sheet, set) or nil
end

-- Into scratch "Mottle": a mark's strength, (1 - mottle) + mottle * noise.
local function Mottle(surface, window)
	local mottle = PLUGIN.look.mottle

	Spend(2)

	local floor = srgb(1 - mottle)

	Into(Scratch("Mottle"))
		render.Clear(floor, floor, floor, 255)
		Blend("add")
		Noise(Whole(), surface, window, mottle)
	Out()
end

-- Paints one coat over `slot`, drawn over `cells` (a union): where Base passes 1 + `past` (`past` of the reach
-- behind the front), coverage rising `sharp` times as fast, mottled, and the cloth there times `mul` plus
-- `add`.
local function Coat(slot, cells, past, sharp, mul, add)
	local cover, final, area = Scratch("Cover"), Scratch("Final"), cells.mesh

	-- the copy, three passes over the cells, and one or two into the slot
	Spend(0.35 + 3 * cells.share + (add and 2 or 1) * (slot.size / COVER) ^ 2 * cells.share)

	render.CopyTexture(Scratch("Base"), cover)

	Into(cover)
		Blend("sub")
		Cells(area, white, (1 + past) / K)
		Blend("mul")
		Cells(area, Mat(Scratch("Mottle")), 1)
	Out()

	Into(final)
		render.Clear(0, 0, 0, 255)
		-- K for the scale Base works at, and the mottle's mean kept
		Cells(area, Mat(cover), K * sharp / (1 - PLUGIN.look.mottle / 2))
	Out()

	Into(slot.texture)
		Scaled(slot.size)
		Blend("darken")
		Cells(area, Mat(final), 1 - mul[1], 1 - mul[2], 1 - mul[3])

		if (add) then
			Blend("add")
			Cells(area, Mat(final), add[1], add[2], add[3])
		end

		cam.PopModelMatrix()
	Out()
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

-- The paint of `marks` into `slot`, run as the job's coroutine.
local function Run(slot, marks)
	local sheet = Sheet(slot.sheet)

	if (!sheet) then return end

	if (!noisePainted) then PaintNoise() end

	local look, seed = PLUGIN.look, marks.seed or 0
	local surface = Surface(sheet, slot.sheet, seed)

	Mottle(surface, Window(seed, 3))

	for _, entry in ipairs(PLUGIN.order) do
		local zones, kind = marks[entry[1]], look[entry[1]]

		local cells = istable(zones) and Base(sheet, zones, surface, Window(seed, entry[2]), kind)

		if (cells) then
			Coat(slot, cells, 0, kind.sharp, kind.mul, kind.add)

			if (kind.cake) then Coat(slot, cells, kind.cake.past, kind.sharp, kind.cake.mul, kind.cake.add) end
		end
	end
end

local job

function PLUGIN.layer:Paint(slot, marks, resume)
	if (!resume or !job) then
		-- a paint given up partway (its suit no longer wanted) leaves nothing behind
		if (building) then
			for _, chunk in ipairs(building) do chunk:Destroy() end

			building = nil
		end

		job = coroutine.create(Run)
	end

	spent = 0

	local ok, err = coroutine.resume(job, slot, marks)

	if (!ok) then
		ErrorNoHalt(debug.traceback(job, err) .. "\n")
		job = nil

		return
	end

	if (coroutine.status(job) == "dead") then
		job = nil

		return
	end

	return true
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
