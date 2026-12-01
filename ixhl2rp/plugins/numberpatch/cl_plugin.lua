local PLUGIN = PLUGIN

--[[ Where the numbers go on each suit texture. A sheet holds two copies of the shirt, one per torso
bodygroup value (0 "citizen_1", then 1 "citizen_2"); every model of a gender shares these meshes, and
`model` is one that wears the sheet. Measured from the textures and meshes of Enhanced Citizens v4
(Workshop 677125227 and 677129372).

`chest` is the suit's own chest patch, {x0, y0, x1, y1} in texels (end exclusive).

The back patch is split down the spine by the UV seam into `back[1]` (seen on the left from behind)
and `back[2]`, whose art doesn't quite meet on the body (the female's halves lean some 4 degrees each
way, their edges stepped where the artist drew them tilted on the texel grid). So the back is drawn
again through the mesh's own triangles: one upright patch over both old halves, filled with each
half's own art (its inside, clear of its stepped edges) carried corner to corner, the number printed
across it, and the groove the normal map paints along the seam flattened under it. `rect` is a half's
art's bounding box in texels; `art` its corners, {u, v} in texels: outer top, seam top, outer bottom. ]]
PLUGIN.sheets = {
	["models/bloo_ltcom_zel/citizens/citizen_sheet"] = {
		model = "models/player/zelpa/male_01_extended.mdl",
		inset = 1, -- texels of the back art's edge left out: the male's are clean
		{chest = {170, 354, 206, 362}, back = {
			{rect = {437, 322, 461, 337}, art = {{436.8, 323.3}, {461.2, 321.5}, {438.9, 337.2}}},
			{rect = {5, 324, 28, 338}, art = {{29.3, 323.2}, {4.2, 322.4}, {27.1, 338.1}}}
		}},
		{chest = {169, 757, 206, 766}, back = {
			{rect = {438, 726, 461, 740}, art = {{439.0, 725.9}, {461.2, 726.0}, {437.3, 740.2}}},
			{rect = {5, 728, 28, 741}, art = {{28.0, 726.6}, {4.2, 726.7}, {28.0, 741.5}}}
		}}
	},
	["models/bloo_ltcom_zel/citizens/female/citizen_sheet"] = {
		model = "models/player/zelpa/female_01_extended.mdl",
		inset = 2.5, -- the female's are stepped, a texel or two deep
		{chest = {185, 297, 220, 306}, back = {
			{rect = {437, 268, 460, 284}, art = {{436.1, 271.9}, {458.7, 267.4}, {439.8, 285.2}}},
			{rect = {44, 263, 63, 278}, art = {{63.9, 265.8}, {44.9, 261.6}, {61.2, 280.0}}}
		}},
		{chest = {185, 734, 221, 742}, back = {
			{rect = {437, 704, 460, 719}, art = {{436.0, 707.7}, {459.0, 703.4}, {439.8, 721.2}}},
			{rect = {44, 699, 63, 714}, art = {{63.9, 701.9}, {44.5, 697.5}, {60.5, 716.0}}}
		}}
	}
}

-- The ink: multiplied into the patch beneath it, as dye soaks into cloth, so the patch's grime and
-- shading run through the digits.
PLUGIN.ink = Color(66, 62, 56)
-- How far digits may be narrowed to stand taller (1 = never), and the space between them in digit
-- heights: at least `spaceMin`, up to `spaceMax` where the patch has room.
PLUGIN.narrowest, PLUGIN.spaceMin, PLUGIN.spaceMax = 0.7, 0.1, 0.25
-- The digits are softened by about this many texels, as soft as the suit's own painting.
PLUGIN.softness = 0.5
-- Texels of bare patch kept round the digits: the chest patch is only 8 texels tall.
PLUGIN.border = {back = 3, chest = 1.5}
-- Painted suits kept at once. A render target can't be freed, so they're reused, least recently
-- used first; each is the suit texture's size (1024²) × 4 bytes, 5.3 MB with its mipmaps.
-- The number is painted at the suit's own resolution, never finer: a sharper number than the cloth
-- it's on looks stuck on.
PLUGIN.slotCount = 16
-- Suits are painted only within this many units of the view (about 13 m) at Garry's Mod's default
-- 75 degree field of view, and as much further as the view is zoomed (binoculars, a scope): the
-- digits read to about 4 m, so no one sees the number go, and the slots go to those near enough to read.
PLUGIN.paintRange = 512
-- A suit with layers to show (marks) is painted again past paintRange, small (FAR² texels, about the
-- detail the suit has there) and without the number, which wouldn't read, as far as this on the same
-- zoom, in a pool of its own: farCount × 448 KB with mipmaps (measured; 14 MB for 32, where the 16 near
-- slots take 64 to 85 MB).
PLUGIN.farRange = 2048
PLUGIN.farCount = 32

--[[ What else is painted into a suit after the number, in the order added (marks). A layer is a table:
`layer:Key(entity)` says what it would paint on that entity, as a string (nil for nothing), and gives the
data to paint it from; `layer:Paint(slot, data, resume)` paints it into `slot.texture`, `slot.size`²
texels. A layer may spread its work over frames: returning true, it is called again the next frame with
`resume` true, and nothing else is painted meanwhile, so its scratch work keeps; the suit is shown once
every layer is done, wearing its old paint till then. A paint whose suit stops being wanted is given up,
so a layer called without `resume` drops whatever a paint it began left behind. Suits whose keys match
share a painted slot. ]]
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

-- The far pool's size, texels.
local FAR = 256

-- Source's TEXTUREFLAGS_ANISOTROPIC; Garry's Mod defines no TEXTUREFLAGS_ globals.
local TEXTURE_ANISOTROPIC = 16
-- How far past the spine (inches) each half's texels beyond its UV island's edge are filled, so
-- filtering at the seam finds the same patch on both sides.
local SEAM_OVERLAP = 0.2
-- How far either side of the spine (inches) the normal map's groove along the seam reaches.
local GROOVE = 0.6

local function RenderTarget(name, width, height)
	return GetRenderTargetEx(name, width, height, RT_SIZE_LITERAL, MATERIAL_RT_DEPTH_NONE, TEXTURE_ANISOTROPIC,
		CREATERENDERTARGETFLAGS_AUTOMIPMAP, IMAGE_FORMAT_RGBA8888)
end

local function SheetName(name)
	return name:lower():gsub("\\", "/")
end

--[[ The digits, drawn large once into a mipmapped atlas (white on clear, premultiplied), so drawing
them small onto a suit filters their edges smoothly, at any angle. ]]
local ATLAS = 1024
local GLYPH = 160 -- digit height in the atlas, pixels
local ADVANCE = 0.719 -- every digit's advance, in digit heights (cl_glyphs.lua)
local BEARING = 0.035 -- the clear space either side of a digit's ink within its advance, the least of any
local atlas, atlasMaterial, atlasPainted

-- Where digit `d` sits in the atlas: the top-left of its advance box.
local function GlyphOrigin(d)
	return (d % 5) * 192 + 32, 256 + math.floor(d / 5) * 256 + 48
end

local glyphTri = {{}, {}, {}}

local function PaintAtlas()
	atlas = atlas or RenderTarget("ixNumberPatchAtlas", ATLAS, ATLAS)

	render.PushRenderTarget(atlas)
	render.OverrideAlphaWriteEnable(true, true)
	render.Clear(0, 0, 0, 0)
	cam.Start2D()
		draw.NoTexture()
		surface.SetDrawColor(255, 255, 255, 255)

		for d = 0, 9 do
			local ox, oy = GlyphOrigin(d)
			local tris = PLUGIN.glyphs[tostring(d)].tris
			local scale = GLYPH / 1000

			for i = 1, #tris, 6 do
				for k = 1, 3 do
					glyphTri[k].x, glyphTri[k].y = ox + tris[i + k * 2 - 2] * scale, oy + tris[i + k * 2 - 1] * scale
				end

				surface.DrawPoly(glyphTri)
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

-- The width of `count` digits, ink to ink, in digit heights.
local function InkWidth(count)
	return count * ADVANCE - 2 * BEARING
end

-- Lays `number` out centred in the box (x0, y0)-(x1, y1), in any units: as tall as the box allows,
-- narrowed as far as PLUGIN.narrowest, then spread along it. Calls fn(x0, y0, x1, y1, u0, v0, u1, v1)
-- with each digit's quad and its place in the atlas.
local function Layout(number, x0, y0, x1, y1, fn)
	local count = #number
	local w, h = x1 - x0, y1 - y0
	local height = math.min(h, w / (InkWidth(count) * PLUGIN.narrowest + (count - 1) * PLUGIN.spaceMin))
	local narrow = math.min(1, (w / height - (count - 1) * PLUGIN.spaceMin) / InkWidth(count))
	local space = count < 2 and 0 or math.Clamp((w / height - narrow * InkWidth(count)) / (count - 1),
		PLUGIN.spaceMin, PLUGIN.spaceMax)
	local step = (ADVANCE * narrow + space) * height
	local x = (x0 + x1 - (InkWidth(count) * narrow + (count - 1) * space) * height) / 2 - BEARING * height * narrow
	local y = (y0 + y1 - height) / 2
	local k = height / GLYPH -- units per atlas pixel, upright

	for ch in number:gmatch("%d") do
		local ox, oy = GlyphOrigin(tonumber(ch))

		fn(x - 16 * k * narrow, y - 24 * k, x + (ADVANCE * GLYPH + 16) * k * narrow, y + (GLYPH + 24) * k,
			(ox - 16) / ATLAS, (oy - 24) / ATLAS, (ox + ADVANCE * GLYPH + 16) / ATLAS, (oy + GLYPH + 24) / ATLAS)

		x = x + step
	end
end

--[[ The back, through the mesh. Body coordinates are inches in the model's bind pose, seen from
behind: s grows to the viewer's right from the spine (s = -x), t downward (t = -z). Within a triangle
the map from body to texels is exactly affine, so drawing triangle by triangle reproduces the
model's own UV mapping, seam and all. ]]

-- The bodygroup mask that shows shirt `n` (torso value n - 1), for util.GetModelMeshes.
local function TorsoMask(model, n)
	local entity = ClientsideModel(model, RENDERGROUP_OTHER)

	if (!IsValid(entity)) then return n - 1 end

	local groups = entity:GetBodyGroups()
	local base, mask = 1, n - 1

	entity:Remove()
	table.SortByMember(groups, "id", true)

	for _, group in ipairs(groups) do
		if (group.name == "torso") then
			mask = (n - 1) * base
			break
		end

		base = base * group.num
	end

	return mask
end

-- The triangle's affine map from body inches to texels, or nil if it has no area seen from behind.
local function Affine(tri)
	local a, b, c = tri[1], tri[2], tri[3]
	local ds1, dt1, ds2, dt2 = b.s - a.s, b.t - a.t, c.s - a.s, c.t - a.t
	local det = ds1 * dt2 - ds2 * dt1

	if (math.abs(det) < 1e-4) then return end

	local du1, du2, dv1, dv2 = b.u - a.u, c.u - a.u, b.v - a.v, c.v - a.v

	tri.us, tri.ut = (du1 * dt2 - du2 * dt1) / det, (ds1 * du2 - ds2 * du1) / det
	tri.vs, tri.vt = (dv1 * dt2 - dv2 * dt1) / det, (ds1 * dv2 - ds2 * dv1) / det
	tri.side = (a.s + b.s + c.s) < 0 and -1 or 1 -- which side of the spine its UV island is
	tri.s0, tri.s1 = math.min(a.s, b.s, c.s), math.max(a.s, b.s, c.s)
	tri.t0, tri.t1 = math.min(a.t, b.t, c.t), math.max(a.t, b.t, c.t)

	return tri
end

local function TriTexel(tri, s, t)
	local a = tri[1]

	return a.u + tri.us * (s - a.s) + tri.ut * (t - a.t), a.v + tri.vs * (s - a.s) + tri.vt * (t - a.t)
end

-- Texels' distance outside the rectangle `r`.
local function Outside(r, u, v)
	return math.max(r[1] - u, u - r[3], 0) + math.max(r[2] - v, v - r[4], 0)
end

local backMeshes = {}

-- The triangles of shirt `n`'s back on `sheet` round its patch, facing backward: {s, t, u, v} corners
-- and their affine maps. Reading a model's meshes takes some tens of milliseconds, so it is done
-- once (InitPostEntity, or when first needed).
local function BackMesh(sheet, n)
	local key = sheet .. "|" .. n

	if (backMeshes[key]) then return backMeshes[key] end

	local data = PLUGIN.sheets[sheet]
	local back = data[n].back
	local size = Material(sheet):GetTexture("$basetexture"):Width()
	local tris = {}

	for _, mesh in ipairs(util.GetModelMeshes(data.model, 0, TorsoMask(data.model, n)) or {}) do
		if (SheetName(mesh.material) == sheet) then
			local list = mesh.triangles

			for i = 1, #list - 2, 3 do
				local tri, near = {}, false

				for k = 0, 2 do
					local vertex = list[i + k]
					local u, v = vertex.u * size, (vertex.v % 1) * size

					if (vertex.pos.y <= 0 or vertex.normal.y < 0.3) then tri = nil break end

					tri[k + 1] = {s = -vertex.pos.x, t = -vertex.pos.z, u = u, v = v}
					near = near or Outside(back[1].rect, u, v) < 40 or Outside(back[2].rect, u, v) < 40
				end

				if (tri and near) then
					tris[#tris + 1] = Affine(tri)
				end
			end
		end
	end

	backMeshes[key] = tris

	return tris
end

-- Barycentric weights of (x, y) in the triangle with corners p1, p2, p3 (any two coordinates).
local function Barycentric(x, y, x1, y1, x2, y2, x3, y3)
	local det = (x2 - x1) * (y3 - y1) - (x3 - x1) * (y2 - y1)

	if (det == 0) then return end

	local l2 = ((x - x1) * (y3 - y1) - (x3 - x1) * (y - y1)) / det
	local l3 = ((x2 - x1) * (y - y1) - (x - x1) * (y2 - y1)) / det

	return 1 - l2 - l3, l2, l3
end

-- The triangle on `side` of the spine holding texel (u, v), else the nearest, and body inches there.
local function TexelToBody(tris, side, u, v)
	local best, bestDistance, s, t

	for _, tri in ipairs(tris) do
		if (tri.side == side) then
			local a, b, c = tri[1], tri[2], tri[3]
			local l1, l2, l3 = Barycentric(u, v, a.u, a.v, b.u, b.v, c.u, c.v)

			if (l1) then
				local distance = math.max(-l1, -l2, -l3, 0)

				if (!best or distance < bestDistance) then
					best, bestDistance = tri, distance
					s, t = l1 * a.s + l2 * b.s + l3 * c.s, l1 * a.t + l2 * b.t + l3 * c.t
				end
			end
		end
	end

	return s, t, best
end

-- Whether `p` is inside edge `edge` (1 to 4: s0, s1, t0, t1) of the rectangle (s0, t0)-(s1, t1).
local function Inside(edge, p, s0, t0, s1, t1)
	if (edge == 1) then return p.s >= s0 elseif (edge == 2) then return p.s <= s1 end
	if (edge == 3) then return p.t >= t0 end

	return p.t <= t1
end

-- How far along p-q edge `edge` of the rectangle crosses it.
local function Cut(edge, p, q, s0, t0, s1, t1)
	if (edge == 1) then return (s0 - p.s) / (q.s - p.s) elseif (edge == 2) then return (s1 - p.s) / (q.s - p.s) end
	if (edge == 3) then return (t0 - p.t) / (q.t - p.t) end

	return (t1 - p.t) / (q.t - p.t)
end

-- `poly` ({s, t} corners) kept to the rectangle (s0, t0)-(s1, t1).
local function Clip(poly, s0, t0, s1, t1)
	for edge = 1, 4 do
		local out = {}

		for i = 1, #poly do
			local p, q = poly[i], poly[i % #poly + 1]
			local pIn, qIn = Inside(edge, p, s0, t0, s1, t1), Inside(edge, q, s0, t0, s1, t1)

			if (pIn) then out[#out + 1] = p end

			if (pIn != qIn) then
				local f = Cut(edge, p, q, s0, t0, s1, t1)

				out[#out + 1] = {s = p.s + (q.s - p.s) * f, t = p.t + (q.t - p.t) * f}
			end
		end

		poly = out

		if (#poly < 3) then return poly end
	end

	return poly
end

-- Where suit texels land in the render target being drawn: (texel - origin) * zoom. The back is
-- drawn finer into a scratch target and shrunk onto the suit (see PaintBack).
local originX, originY, zoom = 0, 0, 1

--[[ What a paint draws through the mesh is worked out once (the back's art per sheet, the digits per
sheet and number) as flat polygons: x, y (suit texels), u, v for each corner in turn. Drawing one
fills vertex tables kept for reuse, so a paint leaves only surface.DrawPoly's own garbage (64 bytes a
call, about 40 KB a paint): worked out and built anew on every paint they left 0.9 MB, and marks
repaint a suit at every step. ]]

-- `poly` (body inches) through triangle `tri` as a flat polygon, with texture coordinates
-- uv(s, t, tri), clockwise on the suit (surface.DrawPoly draws nothing anticlockwise, and a mirrored
-- UV island turns a piece over); nil if it has under three corners.
local function Flat(tri, poly, uv)
	if (#poly < 3) then return end

	local flat, area, count = {}, 0, #poly

	for i, p in ipairs(poly) do
		local x, y = TriTexel(tri, p.s, p.t)
		local u, v = uv(p.s, p.t, tri)

		flat[i * 4 - 3], flat[i * 4 - 2], flat[i * 4 - 1], flat[i * 4] = x, y, u, v
	end

	for i = 1, count do
		local j = i % count + 1

		area = area + flat[i * 4 - 3] * flat[j * 4 - 2] - flat[j * 4 - 3] * flat[i * 4 - 2]
	end

	if (area < 0) then
		local turned = {}

		for i = 1, count do
			for k = 0, 3 do turned[i * 4 - 3 + k] = flat[(count - i + 1) * 4 - 3 + k] end
		end

		flat = turned
	end

	return flat
end

-- `pieces` ({tri, poly}) as flat polygons with texture coordinates uv(s, t, tri), added to `flats`.
local function Bake(pieces, uv, flats)
	flats = flats or {}

	for _, piece in ipairs(pieces) do
		flats[#flats + 1] = Flat(piece.tri, piece.poly, uv)
	end

	return flats
end

local reused = {} -- reused[n]: n vertex tables

-- Draws the flat polygon `flat` onto the render target, moved (dx, dy) texels; nothing if it has no area.
local function DrawFlat(flat, dx, dy)
	local count = #flat / 4
	local vertices = reused[count]

	if (!vertices) then
		vertices = {}

		for i = 1, count do vertices[i] = {} end

		reused[count] = vertices
	end

	local area = 0

	for i = 1, count do
		local vertex, k = vertices[i], i * 4 - 3

		vertex.x, vertex.y = (flat[k] + dx - originX) * zoom, (flat[k + 1] + dy - originY) * zoom
		vertex.u, vertex.v = flat[k + 2], flat[k + 3]
	end

	for i = 1, count do
		local p, q = vertices[i], vertices[i % count + 1]

		area = area + p.x * q.y - q.x * p.y
	end

	if (math.abs(area) < 1e-3) then return end

	surface.DrawPoly(vertices)
end

local function DrawFlats(flats, dx, dy)
	for _, flat in ipairs(flats) do DrawFlat(flat, dx or 0, dy or 0) end
end

local quad = {{}, {}, {}, {}}

-- Draws the screen rectangle (x0, y0)-(x1, y1) with texture coordinates (u0, v0)-(u1, v1).
local function DrawQuad(x0, y0, x1, y1, u0, v0, u1, v1)
	local a, b, c, d = quad[1], quad[2], quad[3], quad[4]

	a.x, a.y, a.u, a.v = x0, y0, u0, v0
	b.x, b.y, b.u, b.v = x1, y0, u1, v0
	c.x, c.y, c.u, c.v = x1, y1, u1, v1
	d.x, d.y, d.u, d.v = x0, y1, u0, v1
	surface.DrawPoly(quad)
end

-- Whether triangle `tri` has an edge on the spine, and how far up and down it that edge reaches.
local function OnSpine(tri)
	local lo, hi, on = math.huge, -math.huge, 0

	for k = 1, 3 do
		if (math.abs(tri[k].s) < 0.15) then
			on, lo, hi = on + 1, math.min(lo, tri[k].t), math.max(hi, tri[k].t)
		end
	end

	return on >= 2, lo, hi
end

-- The strip past the spine that triangle `tri` (on the spine) carries its side on into.
local function PastSpine(tri, lo, hi)
	local a, b = tri.side < 0 and 0 or -SEAM_OVERLAP, tri.side < 0 and SEAM_OVERLAP or 0

	return {{s = a, t = lo}, {s = b, t = lo}, {s = b, t = hi}, {s = a, t = hi}}
end

-- The body rectangle (s0, t0)-(s1, t1) cut along the mesh `tris`: {tri, poly} pieces to draw.
-- Triangles on the spine also carry their side on past it, into the texels beyond their island's
-- edge; those pieces come first, so the triangles themselves are drawn over them.
local function Pieces(tris, s0, t0, s1, t1)
	local past, own = {}, {}

	for _, tri in ipairs(tris) do
		if (tri.s1 >= s0 - SEAM_OVERLAP and tri.s0 <= s1 + SEAM_OVERLAP and tri.t1 >= t0 and tri.t0 <= t1) then
			local on, lo, hi = OnSpine(tri)

			if (on) then
				local poly = Clip(PastSpine(tri, lo, hi), s0, t0, s1, t1)

				if (#poly >= 3) then past[#past + 1] = {tri = tri, poly = poly} end
			end

			local poly = Clip({tri[1], tri[2], tri[3]}, s0, t0, s1, t1)

			if (#poly >= 3) then own[#own + 1] = {tri = tri, poly = poly} end
		end
	end

	for _, piece in ipairs(own) do past[#past + 1] = piece end

	return past
end

-- Texels the new back patch reaches past the old art's corners, over the steps of its edges.
local ART_COVER = 1.5

-- A half's art corners, {u, v}: outer top, seam top, outer bottom, seam bottom; moved in by `inset`.
local function ArtCorners(half, inset)
	local a, b, c = half.art[1], half.art[2], half.art[3]
	local corners = {a, b, c, {b[1] + c[1] - a[1], b[2] + c[2] - a[2]}}
	local mu, mv = (b[1] + c[1]) / 2, (b[2] + c[2]) / 2

	if (inset and inset > 0) then
		for i, corner in ipairs(corners) do
			local du, dv = mu - corner[1], mv - corner[2]
			local length = math.sqrt(du * du + dv * dv)

			corners[i] = {corner[1] + du * inset / length, corner[2] + dv * inset / length}
		end
	end

	return corners
end

-- The back's shape, the same whatever the number: the upright patch on the body that covers both
-- halves' old art, and inches per texel.
local function BackShape(sheet, n)
	local back = PLUGIN.sheets[sheet][n].back

	if (back.shape) then return back.shape end

	local tris = BackMesh(sheet, n)
	local s0, t0, s1, t1 = math.huge, math.huge, -math.huge, -math.huge
	local texel = 0

	for i, half in ipairs(back) do
		local side = i == 1 and -1 or 1

		for _, corner in ipairs(ArtCorners(half)) do
			local s, t, tri = TexelToBody(tris, side, corner[1], corner[2])

			s = i == 1 and math.min(s, 0) or math.max(s, 0)
			s0, s1, t0, t1 = math.min(s0, s), math.max(s1, s), math.min(t0, t), math.max(t1, t)
			texel = math.max(texel, 1 / tri.vt)
		end
	end

	-- and the steps of the old art's edges, which stand out past the lines its corners were taken from
	local cover = ART_COVER * texel

	back.shape = {s0 = s0 - cover, t0 = t0 - cover, s1 = s1 + cover, t1 = t1 + cover, texel = texel}

	return back.shape
end

-- Half `i`'s side of the patch, in body inches: from its outer edge to the spine, and on past it
-- into the texels beyond its island's edge.
local function HalfSpan(shape, i)
	if (i == 1) then return shape.s0, SEAM_OVERLAP end

	return -SEAM_OVERLAP, shape.s1
end

-- Half `i`'s side of the patch filled with that half's art, as flat polygons. The art's inside,
-- `inset` texels clear of its edges (the female's are stepped), fills the patch's inside one to one,
-- carried corner to corner; the patch's last texels repeat the inside's edge outward, so its edges
-- are straight.
local function BackArt(back, shape, tris, i, size, inset)
	local corners = ArtCorners(back[i], inset)
	local outerTop, seamTop, outerBottom = corners[1], corners[2], corners[3]
	local s0, s1 = HalfSpan(shape, i)
	local outerS = i == 1 and s0 or s1
	local band = (ART_COVER + inset) * shape.texel
	local inS = outerS + (i == 1 and band or -band)
	local inT0, inT1 = shape.t0 + band, shape.t1 - band
	local sLow, sHigh = math.min(inS, 0), math.max(inS, 0)

	local function Source(s, t)
		s, t = math.Clamp(s, sLow, sHigh), math.Clamp(t, inT0, inT1)

		local x, y = s / inS, (t - inT0) / (inT1 - inT0) -- x 0 at the spine, 1 at the inside's outer edge
		local u = seamTop[1] + x * (outerTop[1] - seamTop[1]) + y * (outerBottom[1] - outerTop[1])
		local v = seamTop[2] + x * (outerTop[2] - seamTop[2]) + y * (outerBottom[2] - outerTop[2])

		return u / size, v / size
	end

	-- cut along the inside's edges, so the clamp is affine within each piece
	local sCuts = {s0, inS, s1}
	local tCuts = {shape.t0, inT0, inT1, shape.t1}
	local flats = {}

	for a = 1, 2 do
		for b = 1, 3 do
			Bake(Pieces(tris, sCuts[a], tCuts[b], sCuts[a + 1], tCuts[b + 1]), Source, flats)
		end
	end

	return flats
end

-- The suit's texels half `i`'s side of the patch covers, padded by two: {x0, y0, x1, y1}.
local function HalfRegion(shape, tris, i)
	local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
	local s0, s1 = HalfSpan(shape, i)

	for _, piece in ipairs(Pieces(tris, s0, shape.t0, s1, shape.t1)) do
		for _, p in ipairs(piece.poly) do
			local x, y = TriTexel(piece.tri, p.s, p.t)

			x0, y0, x1, y1 = math.min(x0, x), math.min(y0, y), math.max(x1, x), math.max(y1, y)
		end
	end

	return {math.floor(x0) - 2, math.floor(y0) - 2, math.ceil(x1) + 2, math.ceil(y1) + 2}
end

-- The mesh's triangles on half `i`'s side of the spine.
local function SideOf(tris, i)
	local side, out = i == 1 and -1 or 1, {}

	for _, tri in ipairs(tris) do
		if (tri.side == side) then out[#out + 1] = tri end
	end

	return out
end

-- Softening: each digit is drawn at these offsets (fractions of PLUGIN.softness, texels), the ink
-- shared between them so the middle is as dark as one pass would make it.
local TAPS = {{-1, -1}, {0, -1}, {1, -1}, {-1, 0}, {0, 0}, {1, 0}, {-1, 1}, {0, 1}, {1, 1}}

local function SetInk(passes)
	local ink = PLUGIN.ink

	surface.SetDrawColor(255 * (ink.r / 255) ^ (1 / passes), 255 * (ink.g / 255) ^ (1 / passes),
		255 * (ink.b / 255) ^ (1 / passes), 255)
end

-- Each digit of `number` on the chest's `rect`: its quad and its place in the atlas, eight values.
local function ChestDigits(number, rect)
	local border, quads = PLUGIN.border.chest, {}

	Layout(number, rect[1] + border, rect[2] + border, rect[3] - border, rect[4] - border, function(...)
		quads[#quads + 1] = {...}
	end)

	return quads
end

-- Each digit of `number` across the joined back patch, through the mesh, on past the spine on both
-- sides: a list of flat polygons for each.
local function BackDigits(number, shape, tris)
	local margin, digits = PLUGIN.border.back * shape.texel, {}

	Layout(number, shape.s0 + margin, shape.t0 + margin, shape.s1 - margin, shape.t1 - margin,
		function(s0, t0, s1, t1, u0, v0, u1, v1)
			digits[#digits + 1] = Bake(Pieces(tris, s0, t0, s1, t1), function(s, t)
				return u0 + (u1 - u0) * (s - s0) / (s1 - s0), v0 + (v1 - v0) * (t - t0) / (t1 - t0)
			end)
		end)

	return digits
end

-- The number laid out on each shirt of `slot`'s sheet: {sheet, number, chest = {quads}, back =
-- {digits}} by shirt, shared by every slot wearing the same number on the same sheet (a suit whose
-- marks change moves to another slot).
local function Inked(slot, number)
	local inked = slot.inked

	if (inked and inked.sheet == slot.sheet and inked.number == number) then return inked end

	for _, other in ipairs(PLUGIN.slots) do
		inked = other.inked

		if (inked and inked.sheet == slot.sheet and inked.number == number) then
			slot.inked = inked

			return inked
		end
	end

	inked = {sheet = slot.sheet, number = number, chest = {}, back = {}}

	for n, shirt in ipairs(PLUGIN.sheets[slot.sheet]) do
		inked.chest[n] = ChestDigits(number, shirt.chest)
		inked.back[n] = BackDigits(number, BackShape(slot.sheet, n), BackMesh(slot.sheet, n))
	end

	slot.inked = inked

	return inked
end

-- Draws each digit TAPS times, the chest's as quads and the back's through the mesh, digit by digit.
local function DrawDigits(inked, n)
	SetInk(#TAPS)

	local softness = PLUGIN.softness

	for _, q in ipairs(inked.chest[n]) do
		for _, tap in ipairs(TAPS) do
			local dx, dy = tap[1] * softness, tap[2] * softness

			DrawQuad(q[1] + dx, q[2] + dy, q[3] + dx, q[4] + dy, q[5], q[6], q[7], q[8])
		end
	end

	SetInk(#TAPS)

	for _, digit in ipairs(inked.back[n]) do
		for _, tap in ipairs(TAPS) do
			DrawFlats(digit, tap[1] * softness, tap[2] * softness)
		end
	end
end

--[[ The normal map, one copy per sheet whatever the number: flat under the back patch, so the groove
the suit paints along the spine's seam doesn't run through it, as a patch sewn over a seam lies flat. ]]
local normals = {}

local function NormalMap(sheet)
	local entry = normals[sheet]

	if (entry and entry.painted) then return entry.texture end

	local source = Material(sheet):GetTexture("$bumpmap")

	if (!source or source:IsError()) then return end

	if (!entry) then
		local name = "ixNumberPatchNormal" .. table.Count(normals)

		entry = {texture = RenderTarget(name, source:Width(), source:Height())}
		entry.copy = CreateMaterial(name .. "Copy", "UnlitGeneric", {["$basetexture"] = source:GetName()})
		normals[sheet] = entry
	end

	local size = source:Width()

	render.PushRenderTarget(entry.texture)
	cam.Start2D()
		-- a straight copy, alpha (the phong mask) and all
		render.OverrideAlphaWriteEnable(true, true)
		render.OverrideBlend(true, BLEND_ONE, BLEND_ZERO, BLENDFUNC_ADD, BLEND_ONE, BLEND_ZERO, BLENDFUNC_ADD)
		surface.SetMaterial(entry.copy)
		surface.SetDrawColor(255, 255, 255, 255)
		surface.DrawTexturedRect(0, 0, size, size)
		render.OverrideBlend(false)

		-- under each back patch, the groove along the seam is replaced by the cloth a little further
		-- from it on the same side, so the weave and its lean carry on and only the groove goes
		render.OverrideBlend(true, BLEND_ONE, BLEND_ZERO, BLENDFUNC_ADD, BLEND_ONE, BLEND_ZERO, BLENDFUNC_ADD)

		for n in ipairs(PLUGIN.sheets[sheet]) do
			local shape, tris = BackShape(sheet, n), BackMesh(sheet, n)

			for _, tri in ipairs(tris) do
				local far = tri.side * GROOVE -- inches on toward this side's own cloth
				local s0, s1 = tri.side < 0 and -GROOVE or -SEAM_OVERLAP, tri.side < 0 and SEAM_OVERLAP or GROOVE

				DrawFlats(Bake(Pieces({tri}, s0, shape.t0, s1, shape.t1), function(s, t, piece)
					local u, v = TriTexel(piece, s + far, t)

					return u / size, v / size
				end))
			end
		end

		render.OverrideBlend(false)

		render.OverrideAlphaWriteEnable(false)
	cam.End2D()
	render.PopRenderTarget()

	entry.painted = true

	return entry.texture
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

-- Ink multiplies what is under it: dst * (1 - coverage * (1 - ink)), with the atlas premultiplied.
local function InkBlend(on)
	if (on) then
		render.OverrideBlend(true, BLEND_DST_COLOR, BLEND_ONE_MINUS_SRC_ALPHA, BLENDFUNC_ADD,
			BLEND_ZERO, BLEND_ONE, BLENDFUNC_ADD)
	else
		render.OverrideBlend(false)
	end
end

local SCRATCH, FINER = 512, 4
local SHRINK = {{-1, -1}, {1, -1}, {-1, 1}, {1, 1}}
local scratch, scratchMaterial

-- Draws shirt `n`'s new back patch onto the suit in `slot` (the current render target). Each half's
-- region is drawn FINER times finer into a scratch target, the suit's own texels as blocks and the
-- art over them, then shrunk back through the scratch's mipmaps: the patch's edges, upright on the
-- body but tilted on the female's texel grid, come out soft instead of stepped, and every texel not
-- drawn over shrinks back to exactly what it was.
local function PaintBack(slot, n)
	local back = PLUGIN.sheets[slot.sheet][n].back
	local shape, tris, size = BackShape(slot.sheet, n), BackMesh(slot.sheet, n), slot.size

	-- no mipmaps: they aren't remade between drawing it and shrinking it in one frame, so it is
	-- shrunk by hand (below)
	scratch = scratch or GetRenderTargetEx("ixNumberPatchScratchFlat", SCRATCH, SCRATCH, RT_SIZE_LITERAL,
		MATERIAL_RT_DEPTH_NONE, 0, 0, IMAGE_FORMAT_RGBA8888)
	scratchMaterial = scratchMaterial or CreateMaterial("ixNumberPatchScratchFlat", "UnlitGeneric", {
		["$basetexture"] = scratch:GetName(), ["$vertexcolor"] = 1, ["$vertexalpha"] = 1, ["$translucent"] = 1
	})
	back.regions, back.sides, back.art = back.regions or {}, back.sides or {}, back.art or {}

	for i = 1, 2 do
		local side = back.sides[i] or SideOf(tris, i)

		back.sides[i] = side
		back.regions[i] = back.regions[i] or HalfRegion(shape, side, i)
		back.art[i] = back.art[i] or BackArt(back, shape, side, i, size, PLUGIN.sheets[slot.sheet].inset)

		local x0, y0, x1, y1 = unpack(back.regions[i])
		local finer = math.min(FINER, math.floor(SCRATCH / math.max(x1 - x0, y1 - y0)))
		local w, h = (x1 - x0) * finer, (y1 - y0) * finer

		render.PushRenderTarget(scratch)
		-- opaque throughout, since it is shrunk back by blending
		render.OverrideAlphaWriteEnable(true, true)
		render.Clear(0, 0, 0, 255)
		cam.Start2D()
			originX, originY, zoom = x0, y0, finer

			render.PushFilterMag(TEXFILTER.POINT)
			render.PushFilterMin(TEXFILTER.POINT)
			surface.SetMaterial(CopyMaterial(slot.sheet, slot.base))
			surface.SetDrawColor(255, 255, 255, 255)
			DrawQuad(0, 0, w, h, x0 / size, y0 / size, x1 / size, y1 / size)
			render.PopFilterMin()
			render.PopFilterMag()

			DrawFlats(back.art[i])

			originX, originY, zoom = 0, 0, 1
		cam.End2D()
		render.OverrideAlphaWriteEnable(false)
		render.PopRenderTarget()

		-- shrunk back: each suit texel the mean of its finer-by-finer block, as four filtered samples
		-- on the block's inner pixel corners (each the mean of four pixels), kept as a running mean
		surface.SetMaterial(scratchMaterial)

		local quarter = finer / 4 / SCRATCH

		for k, tap in ipairs(SHRINK) do
			local du, dv = tap[1] * quarter, tap[2] * quarter

			surface.SetDrawColor(255, 255, 255, 255 / k)
			DrawQuad(x0, y0, x1, y1, du, dv, w / SCRATCH + du, h / SCRATCH + dv)
		end
	end
end

--[[ A sheet's blank suit: its base with each back's patch drawn anew. It is the same under every number and
whatever the layers paint over it, so it is drawn once and each numbered suit copies it, rather than drawing
the patches again every time a suit is painted (each half of each back two scratch passes four times finer,
most of a suit's paint). Only at the base's size: far suits carry no number. ]]
local blanks = {}

local function Blank(slot)
	local blank = blanks[slot.sheet]

	if (!blank) then
		local name = "ixNumberPatchBlank" .. table.Count(blanks)

		-- copied, never drawn: drawn through a material it came out brighter (up to 55 levels in 60% of
		-- the texels), read as stored but written gamma encoded as if read decoded like the base
		blank = {texture = GetRenderTargetEx(name, slot.size, slot.size, RT_SIZE_LITERAL, MATERIAL_RT_DEPTH_NONE,
			0, 0, IMAGE_FORMAT_RGBA8888)}
		blanks[slot.sheet] = blank
	end

	return blank
end

local function PaintBlank(slot, blank)
	render.PushRenderTarget(blank.texture)
	cam.Start2D()
		surface.SetMaterial(CopyMaterial(slot.sheet, slot.base))
		surface.SetDrawColor(255, 255, 255, 255)
		surface.DrawTexturedRect(0, 0, slot.size, slot.size)

		for n in ipairs(PLUGIN.sheets[slot.sheet]) do
			PaintBack(slot, n)
		end
	cam.End2D()
	render.PopRenderTarget()

	blank.painted = true
end

-- The suit and its number into `slot`, true once done. What every suit shares (the digits' atlas, the
-- sheet's normal map and its blank) is drawn the first time it's wanted, each in a frame of its own, the
-- suit in the frame after.
local function PaintSuit(slot)
	local sheet, size = PLUGIN.sheets[slot.sheet], slot.size
	local number = slot.number != "" and slot.number
	local blank = number and Blank(slot)

	if (number) then
		local normal = normals[slot.sheet]

		if (!atlasPainted) then
			PaintAtlas()

			return false
		end

		-- (a sheet without a normal map has none to paint)
		if (!(normal and normal.painted) and NormalMap(slot.sheet)) then return false end

		if (!blank.painted) then
			PaintBlank(slot, blank)

			return false
		end
	end

	local bumpmap = number and NormalMap(slot.sheet) or slot.bumpmaps[slot.sheet]

	if (bumpmap) then slot.material:SetTexture("$bumpmap", bumpmap) end

	if (blank) then render.CopyTexture(blank.texture, slot.texture) end

	render.PushRenderTarget(slot.texture)
	cam.Start2D()
		if (!blank) then
			surface.SetMaterial(CopyMaterial(slot.sheet, slot.base))
			surface.SetDrawColor(255, 255, 255, 255)
			surface.DrawTexturedRect(0, 0, size, size)
		end

		if (number) then
			local inked = Inked(slot, number)

			surface.SetMaterial(atlasMaterial)
			InkBlend(true)

			for n in ipairs(sheet) do
				DrawDigits(inked, n)
			end

			InkBlend(false)
		end
	cam.End2D()
	render.PopRenderTarget()

	return true
end

-- Paints `slot`: the suit; with a number, its sheet's blank and the number on each shirt's chest and back;
-- then each layer it has data for, in as many frames as they take (`slot.layer` is the one in progress,
-- nil before the suit is painted).
local function Paint(slot)
	if (!slot.layer) then
		if (!PaintSuit(slot)) then return end

		slot.layer, slot.resume = 1, false

		-- the layers start next frame, so their first step has a frame to itself
		for i in ipairs(PLUGIN.layers) do
			if (slot.layerData[i] != nil) then return end
		end
	end

	while (slot.layer <= #PLUGIN.layers) do
		local data = slot.layerData[slot.layer]

		if (data != nil and PLUGIN.layers[slot.layer].layer:Paint(slot, data, slot.resume)) then
			slot.resume = true
			return
		end

		slot.layer, slot.resume = slot.layer + 1, false
	end

	slot.layer, slot.painted = nil, true
end

-- A copy of the suit's material (its .vmt, so shading, normal map and flags match) drawing `texture`.
local function SheetMaterial(name, sheet, texture)
	local text = file.Read("materials/" .. sheet .. ".vmt", "GAME") or ""
	local values = util.KeyValuesToTable(text) or {}

	values["$basetexture"] = texture:GetName()

	return CreateMaterial(name, text:match("^%s*\"?([%w_]+)") or "VertexLitGeneric", values)
end

PLUGIN.slots = PLUGIN.slots or {}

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

-- The painted suit for `number` ("" for none) and `layers` on `sheet` for `entity`, `distance`² away,
-- from the far pool if `far`; made or reused, nil while every slot of its pool is in use. It is painted
-- before a frame (PreRender), the nearest first, not in the middle of one.
local function SlotFor(sheet, number, layers, far, entity, distance)
	local key = sheet .. "|" .. number .. "|" .. (layers or "")
	local now = RealTime()
	local spare, count = nil, 0

	for _, slot in ipairs(PLUGIN.slots) do
		if (slot.far == far) then
			if (slot.key == key) then
				slot.used, slot.distance, slot.wanted = now, distance, FrameNumber()
				return slot
			end

			count = count + 1

			if (slot.used < now - 1 and (!spare or slot.used < spare.used)) then
				spare = slot
			end
		end
	end

	local base = Material(sheet):GetTexture("$basetexture")

	if (count < (far and PLUGIN.farCount or PLUGIN.slotCount)) then
		local name = "ixNumberPatch" .. (far and "Far" or "") .. count + 1
		local size = far and FAR or base:Width()

		spare = {name = name, size = size, far = far, materials = {}, bumpmaps = {},
			texture = RenderTarget(name, size, size)}
		PLUGIN.slots[#PLUGIN.slots + 1] = spare
	elseif (!spare) then
		return
	end

	spare.key, spare.sheet, spare.number, spare.base = key, sheet, number, base
	spare.used, spare.distance, spare.painted, spare.layer = now, distance, false, nil
	spare.wanted = FrameNumber()

	if (!spare.materials[sheet]) then
		spare.materials[sheet] = SheetMaterial(spare.name .. "_" .. table.Count(spare.materials), sheet, spare.texture)

		local bumpmap = spare.materials[sheet]:GetTexture("$bumpmap")

		spare.bumpmaps[sheet] = bumpmap and !bumpmap:IsError() and bumpmap or nil
	end

	spare.material = spare.materials[sheet]
	spare.layerData = {}

	for i, entry in ipairs(PLUGIN.layers) do
		local layerKey, data = entry.layer:Key(entity)

		if (layerKey) then spare.layerData[i] = data end
	end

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
			name = SheetName(name)

			if (PLUGIN.sheets[name]) then
				suits[model] = {index = i - 1, sheet = name}
				break
			end
		end
	end

	return suits[model]
end

-- The number `entity` wears, if any: its net var (sv_plugin.lua), or the one a client-side ragdoll
-- was given when it was made.
local function NumberOf(entity)
	local number = entity.ixPatchNumber or entity:GetNetVar("patchNumber")

	return isstring(number) and number:find("^%d+$") and number or nil
end

-- The main view this frame: where it looks from, and how far it is zoomed against a 75 degree view.
-- RenderScene's fov is already widened from 4:3 to the screen's shape (91 degrees for 75 at 16:9), so
-- the 75 is widened the same way.
local view = {origin = Vector(), zoom = 1}

function PLUGIN:RenderScene(origin, angles, fov)
	local widened = math.tan(math.rad(37.5)) * (ScrW() / ScrH()) / (4 / 3)

	view.origin, view.zoom = origin, widened / math.tan(math.rad(math.Clamp(fov or 75, 1, 179) / 2))
end

-- The suit `entity` wears, the painted slot it should wear now, and whether it wants one: with its number
-- near enough to read, or with layers to show near enough to tell.
local function PatchOf(entity)
	local suit = SuitOf(entity)

	if (!suit) then return false end

	local distance = entity:GetPos():DistToSqr(view.origin)
	local near, far = PLUGIN.paintRange * view.zoom, PLUGIN.farRange * view.zoom

	if (distance > far * far) then return suit end

	local layers = LayersOf(entity)

	if (distance <= near * near) then
		local number = NumberOf(entity)

		if (number or layers) then
			return suit, SlotFor(suit.sheet, number or "", layers, false, entity, distance), true
		end
	elseif (layers) then
		return suit, SlotFor(suit.sheet, "", layers, true, entity, distance), true
	end

	return suit
end

-- The painted slot to draw on `entity`: `slot` once it is painted, and until then the one it wore before
-- if it still wants one, so a suit never flashes plain while its new paint waits its turn.
local function Shown(entity, slot, wanted)
	if (slot and slot.painted) then
		entity.ixPatchShown, entity.ixPatchShownKey = slot, slot.key
		return slot
	end

	local old = entity.ixPatchShown

	if (wanted and old and old.painted and old.key == entity.ixPatchShownKey) then
		old.used = RealTime()
		return old
	end

	entity.ixPatchShown = nil
end

-- Reads the meshes while the player is still loading in, not when the first suit is seen.
function PLUGIN:InitPostEntity()
	for sheet, data in pairs(self.sheets) do
		for n in ipairs(data) do BackMesh(sheet, n) end
	end
end

-- One suit a frame, the nearest first, so several at once spread over frames rather than all landing on one;
-- a paint a layer has left in progress goes on first, since its scratch work is half done. Only suits still
-- wanted (by a player drawn last frame, a body this one) are painted: marks that change faster than a paint
-- leave slots no suit wears any more, and painting each in turn held back the one wanted (8 changes in half
-- a second painted all 8). A paint in progress whose suit stopped wanting it is given up; its layer starts
-- afresh, leaving nothing behind, should that suit be wanted again.
function PLUGIN:PreRender()
	local nearest, recent = nil, FrameNumber() - 1

	for _, slot in ipairs(self.slots) do
		if (!slot.painted and slot.key) then
			if ((slot.wanted or 0) < recent) then
				slot.layer = nil
			elseif (slot.layer) then
				nearest = slot
				break
			elseif (!nearest or slot.distance < nearest.distance) then
				nearest = slot
			end
		end
	end

	if (nearest) then Paint(nearest) end
end

-- A device reset (alt-tab from fullscreen, a resolution change) can wipe render targets.
function PLUGIN:OnScreenSizeChanged()
	atlasPainted = false

	for _, entry in pairs(normals) do entry.painted = false end
	for _, blank in pairs(blanks) do blank.painted = false end
	for _, slot in ipairs(self.slots) do slot.painted, slot.inked, slot.layer = false, nil, nil end
end

function PLUGIN:PrePlayerDraw(client)
	local suit, slot, wanted = PatchOf(client)

	slot = Shown(client, slot, wanted)

	if (slot) then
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

-- A client-side death ragdoll (when no corpse is made) takes its player's number; layers take their own.
function PLUGIN:CreateClientsideRagdoll(owner, ragdoll)
	if (IsValid(owner)) then
		ragdoll.ixPatchNumber = NumberOf(owner)
		self.bodies[ragdoll] = true
	end
end

function PLUGIN:Think()
	for body in pairs(self.bodies) do
		if (!IsValid(body)) then
			self.bodies[body] = nil
		else
			local suit, slot, wanted = PatchOf(body)

			slot = Shown(body, slot, wanted)

			local material = slot and "!" .. slot.material:GetName()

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
