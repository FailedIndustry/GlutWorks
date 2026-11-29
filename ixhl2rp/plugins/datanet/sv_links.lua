local PLUGIN = PLUGIN
local datanet = ix.datanet

-- Links between devices (cables and radio), the segments they make, the lamps that show them, and the options a
-- device offers for them.

util.AddNetworkString("ixDatanetCables")

-- Cables by link key: {a = id, b = id, meters = n}. Saved with the devices.
datanet.cables = datanet.cables or {}
-- Radio links by link key, worked out from where the relays stand: {a = id, b = id, kind = "radio"}.
datanet.radio = datanet.radio or {}
-- What the last computation found: {[id] = segment} and {[segment] = {ids}}.
datanet.segmentOf = datanet.segmentOf or {}
datanet.members = datanet.members or {}

--- Every link standing now, cables and radio, as a list.
function datanet.Links()
	local links = {}

	for _, cable in pairs(datanet.cables) do
		links[#links + 1] = {a = cable.a, b = cable.b, kind = "cable", meters = cable.meters}
	end

	for _, link in pairs(datanet.radio) do
		links[#links + 1] = link
	end

	return links
end

--- The links of one device: {{other = id, kind = "cable"|"radio", meters = n}, ...}, sorted by the other's ID.
function datanet.LinksOf(id)
	local out = {}

	for _, link in ipairs(datanet.Links()) do
		if (link.a == id or link.b == id) then
			out[#out + 1] = {other = link.a == id and link.b or link.a, kind = link.kind, meters = link.meters}
		end
	end

	table.sort(out, function(x, y) return x.other < y.other end)

	return out
end

--- How many of a device's ports its cables take.
function datanet.PortsUsed(id)
	local used = 0

	for _, cable in pairs(datanet.cables) do
		if (cable.a == id or cable.b == id) then
			used = used + 1
		end
	end

	return used
end

--- The devices on a device's segment, itself included, as a sorted list of IDs.
function datanet.SegmentMembers(entity)
	local id = datanet.NodeID(entity)
	local segment = datanet.segmentOf[id]

	return segment and datanet.members[segment] or {id}
end

--- Whether two devices are on one segment now.
function datanet.SameSegment(a, b)
	local segmentA = datanet.segmentOf[datanet.NodeID(a)]

	return segmentA != nil and segmentA == datanet.segmentOf[datanet.NodeID(b)]
end

-- ------------------------------------------------------------------ cables

--- Lays a cable between two devices. Returns whether it did.
function datanet.Connect(a, b, meters)
	local idA, idB = datanet.NodeID(a), datanet.NodeID(b)
	local key = datanet.LinkKey(idA, idB)

	if (idA == "" or idB == "" or idA == idB or datanet.cables[key]
		or hook.Run("DatanetCanLink", a, b, "cable") == false) then
		return false
	end

	datanet.cables[key] = {a = idA, b = idB, meters = meters}

	datanet.SendCables()
	datanet.MarkTopology()
	datanet.QueueSave()

	return true
end

--- Takes the cable between two node IDs away. Returns it, or nil.
function datanet.Disconnect(idA, idB)
	local key = datanet.LinkKey(idA, idB)
	local cable = datanet.cables[key]

	if (!cable) then
		return
	end

	datanet.cables[key] = nil

	datanet.SendCables()
	datanet.MarkTopology()
	datanet.QueueSave()

	return cable
end

--- Takes every cable of a node ID away (it was packed or removed).
function datanet.DropLinks(id)
	local bAny = false

	for key, cable in pairs(datanet.cables) do
		if (cable.a == id or cable.b == id) then
			datanet.cables[key] = nil
			bAny = true
		end
	end

	if (bAny) then
		datanet.SendCables()
		datanet.MarkTopology()
	end
end

--- Tells clients where every cable runs: the ports' positions, so a cable whose far end a client hasn't seen is
--- still drawn.
function datanet.SendCables(receiver)
	local list = {}

	for key, cable in pairs(datanet.cables) do
		local a, b = datanet.GetDevice(cable.a), datanet.GetDevice(cable.b)

		if (a and b) then
			list[#list + 1] = {key = key, from = datanet.PortPos(a), to = datanet.PortPos(b), meters = cable.meters}
		end
	end

	net.Start("ixDatanetCables")
		net.WriteUInt(#list, 12)

		for _, cable in ipairs(list) do
			net.WriteString(cable.key)
			net.WriteVector(cable.from)
			net.WriteVector(cable.to)
			net.WriteFloat(cable.meters)
		end

	if (receiver) then
		net.Send(receiver)
	else
		net.Broadcast()
	end
end

function PLUGIN:PlayerInitialSpawn(client)
	timer.Simple(2, function()
		if (IsValid(client)) then
			datanet.SendCables(client)
		end
	end)
end

-- A cable hangs through the same points the clients draw it through (CablePoints); a bullet that passes near any
-- piece of it cuts it.
local function CablePieces(cable)
	local a, b = datanet.GetDevice(cable.a), datanet.GetDevice(cable.b)

	if (!a or !b) then
		return
	end

	local points = datanet.CablePoints(datanet.PortPos(a), datanet.PortPos(b), 14)
	local pieces = {}

	for i = 1, #points - 1 do
		pieces[i] = {points[i], points[i + 1]}
	end

	return pieces
end

-- The nearest two line segments come to each other (p1-q1 and p2-q2).
local function SegmentDistance(p1, q1, p2, q2)
	local d1, d2, r = q1 - p1, q2 - p2, p1 - p2
	local a, e, f = d1:Dot(d1), d2:Dot(d2), d2:Dot(r)
	local s, t

	if (a <= 1e-6 and e <= 1e-6) then
		return p1:Distance(p2)
	end

	if (a <= 1e-6) then
		s, t = 0, math.Clamp(f / e, 0, 1)
	else
		local c = d1:Dot(r)

		if (e <= 1e-6) then
			t, s = 0, math.Clamp(-c / a, 0, 1)
		else
			local b = d1:Dot(d2)
			local denominator = a * e - b * b

			s = denominator != 0 and math.Clamp((b * f - c * e) / denominator, 0, 1) or 0
			t = (b * s + f) / e

			if (t < 0) then
				t, s = 0, math.Clamp(-c / a, 0, 1)
			elseif (t > 1) then
				t, s = 1, math.Clamp((b - c) / a, 0, 1)
			end
		end
	end

	return (p1 + d1 * s):Distance(p2 + d2 * t)
end

datanet.SegmentDistance = SegmentDistance

--- Cuts whatever cable a shot from `start` to `hit` passes within a few units of. Returns how many it cut.
function datanet.ShootCables(start, hit)
	local cut = 0

	for _, cable in pairs(table.Copy(datanet.cables)) do
		for _, piece in ipairs(CablePieces(cable) or {}) do
			if (SegmentDistance(start, hit, piece[1], piece[2]) < 4) then
				datanet.Disconnect(cable.a, cable.b)

				sound.Play("ambient/energy/spark" .. math.random(1, 6) .. ".wav", (piece[1] + piece[2]) / 2, 70)
				hook.Run("DatanetCableCut", cable, "shot")

				cut = cut + 1
				break
			end
		end
	end

	return cut
end

-- A shot is followed along its aim, not its spread: a shotgun's pellets count as one line through the middle of
-- them. Reading each bullet's real trace would mean changing the bullet's callback, and returning that from this
-- hook would stop every other implementation of it (TFA's among them).
function PLUGIN:EntityFireBullets(entity, data)
	if (table.IsEmpty(datanet.cables)) then
		return
	end

	local start = data.Src
	local trace = util.TraceLine({
		start = start,
		endpos = start + data.Dir * (data.Distance or 56756),
		filter = entity,
		mask = MASK_SHOT,
	})

	datanet.ShootCables(start, trace.HitPos)
end

-- ------------------------------------------------------------------ radio

local function RadioTop(entity)
	return entity:LocalToWorld(Vector(0, 0, entity:OBBMaxs().z - 1))
end

--- Works out which relays reach each other: in range of both, and in sight (the world alone blocks).
function datanet.ScanRadio()
	local relays = {}

	for id, entity in pairs(datanet.devices) do
		local spec = IsValid(entity) and datanet.KindOf(entity)

		if (spec and spec.radio and !datanet.IsBroken(entity)) then
			relays[#relays + 1] = {id = id, entity = entity, range = spec.radio, top = RadioTop(entity)}
		end
	end

	local found = {}

	for i = 1, #relays do
		for j = i + 1, #relays do
			local a, b = relays[i], relays[j]
			local range = math.min(a.range, b.range)

			if (a.top:DistToSqr(b.top) <= range * range) then
				local trace = util.TraceLine({start = a.top, endpos = b.top, mask = MASK_SOLID_BRUSHONLY})

				if (!trace.Hit and hook.Run("DatanetCanLink", a.entity, b.entity, "radio") != false) then
					found[datanet.LinkKey(a.id, b.id)] = {a = a.id, b = b.id, kind = "radio",
						meters = a.top:Distance(b.top) / datanet.UNITS_PER_METER}
				end
			end
		end
	end

	-- only a change in who reaches whom changes the network
	local bChanged = false

	for key in pairs(found) do
		if (!datanet.radio[key]) then
			bChanged = true
			break
		end
	end

	for key in pairs(datanet.radio) do
		if (!found[key]) then
			bChanged = true
			break
		end
	end

	datanet.radio = found

	if (bChanged) then
		datanet.MarkTopology()
	end
end

timer.Create("ixDatanetRadio", 2, 0, function()
	datanet.ScanRadio()
end)

-- ------------------------------------------------------------------ segments and lamps

--- Whether a device is broken (layer 5 breaks them; until then none is).
function datanet.IsBroken(entity)
	return entity.dnet != nil and entity.dnet.broken == true
end

--- What a device's lamp should say now.
function datanet.ComputeLamp(entity)
	if (datanet.IsBroken(entity)) then
		return datanet.LAMP_OFF
	end

	-- a jammer links to nothing: its lamp blinks while it jams
	if (datanet.KindOf(entity).kind == "jammer") then
		return datanet.Setting(entity, "on", false) and datanet.LAMP_ALONE or datanet.LAMP_OFF
	end

	-- a hub of its realm answers for it (a hub answers for itself)
	if (datanet.HubsFor and #datanet.HubsFor(entity) > 0) then
		return datanet.LAMP_SERVED
	end

	local members = datanet.SegmentMembers(entity)

	if (#members <= 1) then
		return datanet.LAMP_ALONE
	end

	return datanet.LAMP_LINKED
end

function datanet.UpdateLamps()
	for _, entity in pairs(datanet.devices) do
		if (IsValid(entity)) then
			local lamp = datanet.ComputeLamp(entity)

			if (entity:GetNW2Int("ixDnetLamp", -1) != lamp) then
				entity:SetNW2Int("ixDnetLamp", lamp)
			end
		end
	end
end

--- Recomputes the segments now, and says whose changed.
function datanet.RecomputeTopology()
	local nodes = {}

	for id, entity in pairs(datanet.devices) do
		if (IsValid(entity) and !datanet.IsBroken(entity)) then
			nodes[id] = true
		end
	end

	local oldSegmentOf, oldMembers = datanet.segmentOf, datanet.members
	local segmentOf, members = datanet.ComputeSegments(nodes, datanet.Links())

	datanet.segmentOf, datanet.members = segmentOf, members

	local changed = datanet.ChangedNodes(oldSegmentOf, oldMembers, segmentOf, members)

	datanet.UpdateLamps()

	if (!table.IsEmpty(changed)) then
		hook.Run("DatanetTopologyChanged", changed)
	end
end

--- Asks for the segments to be recomputed at the end of this tick, once whatever is changing them is done.
function datanet.MarkTopology()
	timer.Create("ixDatanetTopology", 0, 1, datanet.RecomputeTopology)
end

-- ------------------------------------------------------------------ the options a device offers

-- Who is running a cable from where: {[player] = {from = id, at = CurTime()}}. The player's local var
-- `dnetRun` tells their client, which offers the far end.
datanet.runs = datanet.runs or {}

local function EndRun(client)
	datanet.runs[client] = nil

	if (IsValid(client)) then
		client:SetLocalVar("dnetRun", nil)
	end
end

datanet.EndRun = EndRun

local function Spools(client)
	local character = client:GetCharacter()
	local inventory = character and character:GetInventory()

	return inventory and ix.stack.Count(inventory, "cable_spool") or 0, inventory
end

-- The options, as the client sends them: data {dnet = action, ...}.
local actions = {}

function actions.run(client, entity)
	if (datanet.PortsUsed(datanet.NodeID(entity)) >= datanet.KindOf(entity).ports) then
		client:Notify("Every port on it is taken.")
		return
	end

	if (Spools(client) < datanet.CableMeters(datanet.PortPos(entity), datanet.PortPos(entity))) then
		client:Notify("You have no cable.")
		return
	end

	datanet.runs[client] = {from = datanet.NodeID(entity), at = CurTime()}
	client:SetLocalVar("dnetRun", datanet.NodeID(entity))
	entity:EmitSound("physics/plastic/plastic_box_impact_soft" .. math.random(1, 4) .. ".wav", 60)
end

function actions.stoprun(client)
	EndRun(client)
end

function actions.connect(client, entity)
	local run = datanet.runs[client]
	local from = run and datanet.GetDevice(run.from)

	if (!from or from == entity) then
		EndRun(client)
		return
	end

	local id = datanet.NodeID(entity)
	local meters = datanet.CableMeters(datanet.PortPos(from), datanet.PortPos(entity))
	local have, inventory = Spools(client)

	if (meters > datanet.cableMax) then
		client:Notify("That's further than one cable runs.")
		return
	elseif (datanet.PortsUsed(id) >= datanet.KindOf(entity).ports or
		datanet.PortsUsed(run.from) >= datanet.KindOf(from).ports) then
		client:Notify("Every port on it is taken.")
		return
	elseif (datanet.cables[datanet.LinkKey(run.from, id)]) then
		client:Notify("Those two are already cabled together.")
		return
	elseif (have < meters) then
		client:Notify(string.format("That takes %.1f meters of cable, and you have %.1f.", meters, have))
		return
	end

	if (!ix.stack.Take(inventory, "cable_spool", meters)) then
		client:Notify("You haven't the cable for that.")
		return
	end

	if (!datanet.Connect(from, entity, meters)) then
		ix.stack.GiveOrDrop(client, "cable_spool", meters)
		client:Notify("The cable won't take.")
		return
	end

	EndRun(client)

	entity:EmitSound("buttons/lever7.wav", 60, 120)
	hook.Run("DatanetCableLaid", client, from, entity, meters)
end

function actions.pull(client, entity, data)
	local id, other = datanet.NodeID(entity), tostring(data.other or "")
	local cable = datanet.Disconnect(id, other)

	if (!cable) then
		return
	end

	local kept = math.floor(cable.meters * datanet.cableKept * 10) / 10
	local _, inventory = Spools(client)

	if (kept >= 0.1 and inventory) then
		ix.stack.GiveOrDrop(client, "cable_spool", kept)
	end

	entity:EmitSound("physics/plastic/plastic_box_impact_hard" .. math.random(1, 4) .. ".wav", 65)
	hook.Run("DatanetCableCut", cable, "pulled", client)
end

function actions.unbolt(client, entity)
	datanet.Unbolt(entity, client)
end

datanet.actions = actions

function PLUGIN:PlayerInteractEntity(client, entity, option, data)
	if (!istable(data) or !isstring(data.dnet) or !datanet.IsDevice(entity) or !entity.dnet) then
		return
	end

	local action = actions[data.dnet]

	if (!action or !datanet.CanReach(client, entity)) then
		return
	end

	action(client, entity, data)
end

-- A run left waiting too long, or whose start went, is dropped.
timer.Create("ixDatanetRuns", 5, 0, function()
	for client, run in pairs(datanet.runs) do
		if (!IsValid(client) or CurTime() - run.at > datanet.runTimeout or !datanet.GetDevice(run.from)) then
			EndRun(client)
		end
	end
end)

function PLUGIN:PlayerLoadedCharacter(client)
	EndRun(client)
end
