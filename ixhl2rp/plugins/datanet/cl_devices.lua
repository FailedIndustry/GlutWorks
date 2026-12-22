local PLUGIN = PLUGIN
local datanet = ix.datanet

-- Devices as they're seen: the cables sagging between them, the lamps that say how they're linked, and the options
-- a device offers when you hold Use on it.

-- ------------------------------------------------------------------ cables

-- {[key] = {meters, route, points, mins, maxs}}: the server sends each cable's route, port to port, through the
-- points it was laid through; each stretch of it sags on its own.
datanet.cableShapes = datanet.cableShapes or {}
-- {[player] = {port, points, hung}}: cables being laid. The last stretch, to the layer's hand, is drawn each frame.
datanet.liveRuns = datanet.liveRuns or {}

local function Bounds(points)
	local mins, maxs = Vector(points[1]), Vector(points[1])

	for _, point in ipairs(points) do
		mins.x, mins.y, mins.z = math.min(mins.x, point.x), math.min(mins.y, point.y), math.min(mins.z, point.z)
		maxs.x, maxs.y, maxs.z = math.max(maxs.x, point.x), math.max(maxs.y, point.y), math.max(maxs.z, point.z)
	end

	return mins, maxs
end

net.Receive("ixDatanetCables", function()
	local shapes = {}

	for _ = 1, net.ReadUInt(12) do
		local key = net.ReadString()
		local meters = net.ReadFloat()
		local route = {}

		for i = 1, net.ReadUInt(8) do
			route[i] = net.ReadVector()
		end

		if (#route >= 2) then
			local points = datanet.RoutePoints(route)
			local mins, maxs = Bounds(points)

			shapes[key] = {meters = meters, route = route, points = points, mins = mins, maxs = maxs}
		end
	end

	datanet.cableShapes = shapes
end)

net.Receive("ixDatanetRuns", function()
	local runs = {}

	for _ = 1, net.ReadUInt(8) do
		local client = net.ReadEntity()
		local port = net.ReadVector()
		local points = {}

		for i = 1, net.ReadUInt(8) do
			points[i] = net.ReadVector()
		end

		if (IsValid(client)) then
			runs[client] = {port = port, points = points, hung = datanet.RoutePoints(datanet.Route(port, points, nil))}
		end
	end

	datanet.liveRuns = runs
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

--- Where a player holds the cable they're laying: their right hand, or in your own first-person view a little
--- below and to the right of what you look at, where your hand would be.
function datanet.HandPos(client)
	if (client == LocalPlayer() and !client:ShouldDrawLocalPlayer()) then
		local angles = client:EyeAngles()

		return client:EyePos() + angles:Forward() * 16 + angles:Right() * 7 - angles:Up() * 10
	end

	local bone = client:LookupBone("ValveBiped.Bip01_R_Hand")
	local position = bone and client:GetBonePosition(bone)

	if (position and position != client:GetPos()) then
		return position
	end

	return client:GetPos() + Vector(0, 0, client:Crouching() and 26 or 40)
end

--- The cable the local player is laying, as the route it would make if it went into `to` now; nil when they're
--- laying none.
function datanet.LocalRunRoute(to)
	local run = datanet.liveRuns[LocalPlayer()]

	return run and datanet.Route(run.port, run.points, to)
end

local cableMaterial = Material("cable/cable2")
local DRAW_RANGE = 3000

local function Beam(points, from)
	render.StartBeam(#points - from + 1)

	for i = from, #points do
		render.AddBeam(points[i], 1.1, i / 3, color_white)
	end

	render.EndBeam()
end

function PLUGIN:PostDrawOpaqueRenderables(bDepth, bSkybox)
	if (bSkybox or (table.IsEmpty(datanet.cableShapes) and table.IsEmpty(datanet.liveRuns))) then
		return
	end

	local eye = EyePos()

	render.SetMaterial(cableMaterial)

	for _, shape in pairs(datanet.cableShapes) do
		local nearest = Vector(math.Clamp(eye.x, shape.mins.x, shape.maxs.x), math.Clamp(eye.y, shape.mins.y, shape.maxs.y),
			math.Clamp(eye.z, shape.mins.z, shape.maxs.z))

		if (nearest:DistToSqr(eye) < DRAW_RANGE * DRAW_RANGE) then
			Beam(shape.points, 1)
		end
	end

	-- cables being laid: what lies already, then the stretch to the hand, sagging as it's carried
	for client, run in pairs(datanet.liveRuns) do
		if (IsValid(client) and client:Alive() and (!client:IsDormant() or client == LocalPlayer())) then
			local last = run.points[#run.points] or run.port
			local hand = datanet.HandPos(client)
			local stretch = datanet.CablePoints(last, hand, math.Clamp(math.ceil(last:Distance(hand) / 24), 2, 10))

			if (#run.hung >= 2) then
				Beam(run.hung, 1)
			end

			Beam(stretch, 1)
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
		options["Reel the cable back in"] = function()
			return {dnet = "stoprun"}
		end
	elseif (running and cables[running] == nil) then
		if (used < spec.ports) then
			local label = "Connect cable"
			local route = datanet.LocalRunRoute(datanet.PortPos(entity))

			if (route) then
				label = string.format("Connect cable (%.1f m)", datanet.RouteMeters(route))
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

	hook.Run("DatanetDeviceInfo", entity, tooltip)
end
