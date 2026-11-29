local PLUGIN = PLUGIN
local datanet = ix.datanet

-- Devices as they're seen: the cables sagging between them, the lamps that say how they're linked, and the options
-- a device offers when you hold Use on it.

-- ------------------------------------------------------------------ cables

-- {[key] = {from, to, meters, points}}: the server sends where each cable's ends are.
datanet.cableShapes = datanet.cableShapes or {}

local SEGMENTS = 14

-- The points a cable hangs through: a parabola between its ends, sagging by about a twentieth of its length.
local function Hang(from, to)
	local points = {}
	local sag = from:Distance(to) * 0.05

	for i = 0, SEGMENTS do
		local t = i / SEGMENTS

		points[#points + 1] = LerpVector(t, from, to) - Vector(0, 0, sag * 4 * t * (1 - t))
	end

	return points
end

net.Receive("ixDatanetCables", function()
	local shapes = {}

	for _ = 1, net.ReadUInt(12) do
		local key = net.ReadString()
		local from, to = net.ReadVector(), net.ReadVector()
		local meters = net.ReadFloat()

		shapes[key] = {from = from, to = to, meters = meters, points = Hang(from, to),
			mins = Vector(math.min(from.x, to.x), math.min(from.y, to.y), math.min(from.z, to.z) - from:Distance(to) * 0.05),
			maxs = Vector(math.max(from.x, to.x), math.max(from.y, to.y), math.max(from.z, to.z))}
	end

	datanet.cableShapes = shapes
end)

--- The node IDs cabled to one, from what the server sent ({[other] = meters}).
function datanet.CablesOf(id)
	local out = {}

	for key, shape in pairs(datanet.cableShapes) do
		local a, b = key:match("^(.-)|(.+)$")

		if (a == id) then
			out[b] = shape.meters
		elseif (b == id) then
			out[a] = shape.meters
		end
	end

	return out
end

local cableMaterial = Material("cable/cable2")
local DRAW_RANGE = 3000

function PLUGIN:PostDrawOpaqueRenderables(bDepth, bSkybox)
	if (bSkybox or table.IsEmpty(datanet.cableShapes)) then
		return
	end

	local eye = EyePos()

	render.SetMaterial(cableMaterial)

	for _, shape in pairs(datanet.cableShapes) do
		local nearest = Vector(math.Clamp(eye.x, shape.mins.x, shape.maxs.x), math.Clamp(eye.y, shape.mins.y, shape.maxs.y),
			math.Clamp(eye.z, shape.mins.z, shape.maxs.z))

		if (nearest:DistToSqr(eye) < DRAW_RANGE * DRAW_RANGE) then
			render.StartBeam(#shape.points)

			for i, point in ipairs(shape.points) do
				render.AddBeam(point, 1.1, i / 3, color_white)
			end

			render.EndBeam()
		end
	end
end

-- ------------------------------------------------------------------ lamps

local glow = Material("sprites/light_glow02_add")

local LAMP_COLORS = {
	[datanet.LAMP_ALONE] = Color(255, 60, 40),
	[datanet.LAMP_LINKED] = Color(255, 170, 50),
	[datanet.LAMP_SERVED] = Color(70, 170, 255),
}

--- Every device this client knows of.
function datanet.KnownDevices()
	local list = {}

	for class in pairs(datanet.kinds) do
		for _, entity in ipairs(ents.FindByClass(class)) do
			list[#list + 1] = entity
		end
	end

	return list
end

local lampCache, lampCacheAt = {}, 0

function PLUGIN:PostDrawTranslucentRenderables(bDepth, bSkybox)
	if (bSkybox) then
		return
	end

	-- which devices there are changes rarely: look again twice a second
	if (RealTime() > lampCacheAt) then
		lampCache, lampCacheAt = datanet.KnownDevices(), RealTime() + 0.5
	end

	local eye = EyePos()
	local now = RealTime()

	render.SetMaterial(glow)

	for _, entity in ipairs(lampCache) do
		if (IsValid(entity) and !entity:IsDormant() and entity:GetPos():DistToSqr(eye) < 1600 * 1600) then
			local lamp = datanet.Lamp(entity)
			local color = LAMP_COLORS[lamp]

			if (color) then
				local strength = 1

				-- alone, it blinks slowly; linked or served, it holds
				if (lamp == datanet.LAMP_ALONE) then
					strength = (now + entity:EntIndex() * 0.31) % 1.6 < 0.8 and 1 or 0.08
				end

				if (strength > 0.05) then
					local position = datanet.LampPos(entity)

					render.DrawSprite(position, 5 * strength, 5 * strength, color)
					render.DrawSprite(position, 1.6, 1.6, Color(255, 255, 255, 200 * strength))
				end
			end
		end
	end
end

-- ------------------------------------------------------------------ what a device offers

local function Spools()
	local character = LocalPlayer():GetCharacter()
	local inventory = character and character:GetInventory()

	return inventory and ix.stack and ix.stack.Count(inventory, "cable_spool") or 0
end

local function FindNode(id)
	for _, entity in ipairs(datanet.KnownDevices()) do
		if (datanet.NodeID(entity) == id) then
			return entity
		end
	end
end

function PLUGIN:PopulateInteractionOptions(entity, client, options)
	local spec = datanet.KindOf(entity)
	local id = datanet.NodeID(entity)

	if (!spec or id == "") then
		return
	end

	local cables = datanet.CablesOf(id)
	local used = table.Count(cables)
	local running = client:GetLocalVar("dnetRun")

	if (running == id) then
		options["Stop running cable"] = function()
			return {dnet = "stoprun"}
		end
	elseif (running and cables[running] == nil) then
		local from = FindNode(running)

		if (used < spec.ports) then
			local label = "Connect cable"

			if (IsValid(from)) then
				label = string.format("Connect cable (%.1f m)", datanet.CableMeters(datanet.PortPos(from),
					datanet.PortPos(entity)))
			end

			options[label] = function()
				return {dnet = "connect"}
			end
		end
	elseif (!running and used < spec.ports and Spools() >= 1) then
		options["Run cable from here"] = function()
			return {dnet = "run"}
		end
	end

	for other in pairs(cables) do
		options["Pull cable to " .. other] = function()
			return {dnet = "pull", other = other}
		end
	end

	if (spec.item) then
		options["Unbolt"] = function()
			return {dnet = "unbolt"}
		end
	end
end

-- What Examine says of a device: its plate, and what its lamp is doing.
local LAMP_WORDS = {
	[datanet.LAMP_OFF] = "Its lamp is dark.",
	[datanet.LAMP_ALONE] = "Its lamp blinks red.",
	[datanet.LAMP_LINKED] = "Its lamp shows amber.",
	[datanet.LAMP_SERVED] = "Its lamp shows a steady blue.",
}

--- Adds a device's plate and lamp to its Examine (called from its OnPopulateEntityInfo).
function datanet.PopulateDeviceInfo(entity, tooltip)
	local spec = datanet.KindOf(entity)
	local name = tooltip:AddRow("name")

	name:SetText(spec and spec.name or "Device")
	name:SizeToContents()

	local plate = tooltip:AddRow("plate")

	plate:SetText(string.format("A plate on it reads %s.", datanet.NodeID(entity)))
	plate:SizeToContents()

	local lamp = tooltip:AddRow("lamp")

	lamp:SetText(LAMP_WORDS[datanet.Lamp(entity)] or "")
	lamp:SizeToContents()

	local count = table.Count(datanet.CablesOf(datanet.NodeID(entity)))

	if (count > 0) then
		local cables = tooltip:AddRow("cables")

		cables:SetText(count == 1 and "One cable runs from it." or (count .. " cables run from it."))
		cables:SizeToContents()
	end
end
