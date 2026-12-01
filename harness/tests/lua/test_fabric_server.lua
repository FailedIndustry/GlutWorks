-- datanet layer 1 on the server, through a stand-in engine: devices, cables, radio, segments, lamps, packing and
-- placing, the console and its pages.
local world = require("world")

PLUGIN = world.NewPlugin("datanet")

Load("ixhl2rp/plugins/datanet/libs/sh_datanet.lua")
Load("ixhl2rp/plugins/datanet/libs/sh_graph.lua")
Load("ixhl2rp/plugins/datanet/libs/sh_grid.lua")
Load("ixhl2rp/plugins/datanet/sh_kinds.lua")
Load("ixhl2rp/plugins/datanet/sv_devices.lua")
Load("ixhl2rp/plugins/datanet/sv_links.lua")
Load("ixhl2rp/plugins/datanet/sv_console.lua")
Load("ixhl2rp/plugins/datanet/sv_pages.lua")

world.LoadEntity("ixhl2rp/plugins/datanet/entities/entities/ix_dnet_device.lua", "ix_dnet_device")
world.LoadEntity("ixhl2rp/plugins/datanet/entities/entities/ix_dnet_terminal.lua", "ix_dnet_terminal")
world.LoadEntity("ixhl2rp/plugins/datanet/entities/entities/ix_dnet_junction.lua", "ix_dnet_junction")
world.LoadEntity("ixhl2rp/plugins/datanet/entities/entities/ix_dnet_relay.lua", "ix_dnet_relay")

world.DefineItem("cable_spool", {stackLimit = 10})
world.DefineItem("dnet_terminal", {})
world.DefineItem("dnet_junction", {})
world.DefineItem("dnet_relay", {})

local datanet = ix.datanet
local plugin = PLUGIN

plugin:LoadData()
world.Tick()

local M = datanet.UNITS_PER_METER

local function Fresh()
	local list = {}

	for i, entity in ipairs(world.entities) do
		list[i] = entity
	end

	for _, entity in ipairs(list) do
		if (not entity:IsPlayer()) then
			entity:Remove()
		end
	end

	world.Tick()
end

local client = world.NewPlayer("Ada Black", Vector(0, 0, 0))

local function Spools(meters)
	for id, item in pairs(client:GetCharacter():GetInventory().items) do
		if (item.uniqueID == "cable_spool") then
			client:GetCharacter():GetInventory().items[id] = nil
		end
	end

	if (meters > 0) then
		ix.stack.Give(client:GetCharacter():GetInventory(), "cable_spool", meters)
	end
end

local function Choose(entity, data)
	hook.Run("PlayerInteractEntity", client, entity, "option", data)
	world.Tick()
end

Test("devices get distinct node IDs with their kind's prefix", function()
	Fresh()

	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))
	local junction = world.Spawn("ix_dnet_junction", Vector(40, 40, 0))
	local relay = world.Spawn("ix_dnet_relay", Vector(40, -40, 0))

	ExpectTrue("terminal prefix", datanet.NodeID(terminal):match("^T%-%w%w%w%w$"))
	ExpectTrue("junction prefix", datanet.NodeID(junction):match("^J%-%w%w%w%w$"))
	ExpectTrue("relay prefix", datanet.NodeID(relay):match("^W%-%w%w%w%w$"))
	Expect("registered", datanet.GetDevice(datanet.NodeID(terminal)), terminal)

	world.Tick()
	Expect("a lone device blinks red", datanet.Lamp(terminal), datanet.LAMP_ALONE)

	local id = datanet.NodeID(terminal)

	terminal:Remove()
	Expect("removed", datanet.GetDevice(id), nil)
end)

Test("a cable run through the options joins two devices and takes the spools", function()
	Fresh()

	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))
	local junction = world.Spawn("ix_dnet_junction", Vector(40, 6 * M, 0))

	Spools(20)
	Choose(terminal, {dnet = "run"})
	Expect("the run is told to the client", client:GetLocalVar("dnetRun"), datanet.NodeID(terminal))

	local meters = datanet.CableMeters(datanet.PortPos(terminal), datanet.PortPos(junction))

	-- the junction is beyond reach from where the player stands: walk up to it
	client:SetPos(Vector(40, 6 * M - 40, 0))
	Choose(junction, {dnet = "connect"})

	local key = datanet.LinkKey(datanet.NodeID(terminal), datanet.NodeID(junction))

	ExpectTrue("cable laid", datanet.cables[key])
	Expect("meters", datanet.cables[key].meters, meters)
	Expect("spools taken", ix.stack.Count(client:GetCharacter():GetInventory(), "cable_spool"),
		math.floor((20 - meters) * 10 + 0.5) / 10)
	Expect("run ended", client:GetLocalVar("dnetRun"), nil)
	ExpectTrue("one segment", datanet.SameSegment(terminal, junction))
	Expect("terminal amber", datanet.Lamp(terminal), datanet.LAMP_LINKED)
	Expect("junction amber", datanet.Lamp(junction), datanet.LAMP_LINKED)
	Expect("clients told", #world.TakeSent("ixDatanetCables") > 0, true)
	client:SetPos(Vector(0, 0, 0))
end)

Test("too little cable, a cable too long and full ports are refused", function()
	Fresh()

	local a = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))
	local b = world.Spawn("ix_dnet_junction", Vector(40, 3 * M, 0))

	Spools(0.2)
	Choose(a, {dnet = "run"})
	Expect("no run on almost nothing", client:GetLocalVar("dnetRun"), nil)

	-- three meters carried, a little more than that walked: the hand holds it taut, the port won't take it short
	Spools(3)
	Choose(a, {dnet = "run"})
	client:SetPos(Vector(40, 3 * M - 30, 0))
	Choose(b, {dnet = "connect"})
	ExpectTrue("refused for length of spool", client:LastNotice():find("meters of cable"))
	ExpectTrue("still laying", datanet.runs[client])

	-- carried much further than the spool goes: the cable comes out of the port it started at
	client:SetPos(Vector(40, 12 * M, 0))
	datanet.StepRun(client, datanet.RunHand(client))
	ExpectTrue("pulled out", client:LastNotice():find("pulls out of"))
	Expect("the run is over", datanet.runs[client], nil)
	Expect("nothing laid", table.Count(datanet.cables), 0)
	client:SetPos(Vector(0, 0, 0))

	-- a terminal takes two cables, no more
	client:SetPos(Vector(0, 0, 0))
	datanet.EndRun(client)

	local c = world.Spawn("ix_dnet_junction", Vector(40, 30, 0))
	local d = world.Spawn("ix_dnet_junction", Vector(40, -30, 0))

	ExpectTrue("first", datanet.Connect(a, b, 1))
	ExpectTrue("second", datanet.Connect(a, c, 1))
	Choose(d, {dnet = "run"})
	Choose(a, {dnet = "connect"})
	ExpectTrue("ports full", client:LastNotice():find("port"))
	datanet.EndRun(client)
	client:SetPos(Vector(0, 0, 0))
end)

Test("pulling a cable gives most of it back and splits the segment", function()
	Fresh()

	local a = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))
	local b = world.Spawn("ix_dnet_junction", Vector(40, 30, 0))

	Spools(0)
	datanet.Connect(a, b, 10)
	world.Tick()
	ExpectTrue("joined", datanet.SameSegment(a, b))

	Choose(a, {dnet = "pull", other = datanet.NodeID(b)})
	Expect("cable gone", datanet.cables[datanet.LinkKey(datanet.NodeID(a), datanet.NodeID(b))], nil)
	Expect("eight meters back", ix.stack.Count(client:GetCharacter():GetInventory(), "cable_spool"), 8)
	ExpectTrue("apart", not datanet.SameSegment(a, b))
	Expect("lamp back to red", datanet.Lamp(a), datanet.LAMP_ALONE)
end)

Test("a shot across a cable cuts it; one wide of it doesn't", function()
	Fresh()

	local a = world.Spawn("ix_dnet_junction", Vector(0, 0, 0))
	local b = world.Spawn("ix_dnet_junction", Vector(0, 400, 0))

	datanet.Connect(a, b, 9)

	local from, to = datanet.PortPos(a), datanet.PortPos(b)
	local middle = (from + to) / 2 - Vector(0, 0, from:Distance(to) * 0.05)

	Expect("wide", datanet.ShootCables(middle + Vector(-200, 0, 100), middle + Vector(200, 0, 100)), 0)
	Expect("across", datanet.ShootCables(middle + Vector(-200, 0, 0), middle + Vector(200, 0, 0)), 1)
	Expect("gone", table.Count(datanet.cables), 0)
end)

Test("segment distance", function()
	Expect("crossing", datanet.SegmentDistance(Vector(-1, 0, 0), Vector(1, 0, 0), Vector(0, -1, 5), Vector(0, 1, 5)), 5)
	Expect("parallel", datanet.SegmentDistance(Vector(0, 0, 0), Vector(10, 0, 0), Vector(0, 3, 0), Vector(10, 3, 0)), 3)
	Expect("end to end", datanet.SegmentDistance(Vector(0, 0, 0), Vector(1, 0, 0), Vector(4, 0, 0), Vector(5, 0, 0)), 3)
end)

Test("relays link in range and in sight, and a hook can forbid it", function()
	Fresh()

	local a = world.Spawn("ix_dnet_relay", Vector(0, 0, 0))
	local b = world.Spawn("ix_dnet_relay", Vector(2000, 0, 0))
	local c = world.Spawn("ix_dnet_relay", Vector(5000, 0, 0))

	datanet.ScanRadio()
	world.Tick()

	ExpectTrue("a and b", datanet.radio[datanet.LinkKey(datanet.NodeID(a), datanet.NodeID(b))])
	ExpectTrue("c out of range", not datanet.SameSegment(b, c))
	ExpectTrue("a and b one segment", datanet.SameSegment(a, b))

	-- a wall between them
	world.traceHit = function(start, endpos, data)
		if (data.mask == MASK_SOLID_BRUSHONLY) then
			return {Hit = true}
		end
	end

	datanet.ScanRadio()
	world.Tick()
	world.traceHit = nil
	ExpectTrue("walled off", not datanet.SameSegment(a, b))

	hook.Add("DatanetCanLink", "test", function() return false end)
	datanet.ScanRadio()
	world.Tick()
	hook.Remove("DatanetCanLink", "test")
	ExpectTrue("forbidden", not datanet.SameSegment(a, b))

	datanet.ScanRadio()
	world.Tick()
	ExpectTrue("back", datanet.SameSegment(a, b))
end)

Test("unbolting packs the device with its state; placing it puts the same node back", function()
	Fresh()

	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))
	local junction = world.Spawn("ix_dnet_junction", Vector(40, 30, 0))
	local id = datanet.NodeID(terminal)

	datanet.SetSetting(terminal, "note", "kept")
	datanet.Connect(terminal, junction, 3)
	world.Tick()

	Choose(terminal, {dnet = "unbolt"})

	ExpectTrue("gone from the world", not terminal:IsValid())
	Expect("cables came off", table.Count(datanet.cables), 0)

	local item = client:GetCharacter():GetInventory():GetItemsByUniqueID("dnet_terminal")[1]

	ExpectTrue("in hand", item)
	Expect("plate kept", item:GetData("dnet").id, id)

	-- aim at the floor a little ahead
	client:SetEyeAngles(Angle(45, 0, 0))
	world.traceHit = function(start, endpos)
		return {HitPos = Vector(60, 0, 0), HitNormal = Vector(0, 0, 1), Entity = nil}
	end

	local placed, why = datanet.PlaceFromItem(client, item)

	world.traceHit = nil
	ExpectTrue("placed: " .. tostring(why), placed)
	Expect("same node", datanet.NodeID(placed), id)
	Expect("same settings", datanet.Setting(placed, "note"), "kept")

	world.traceHit = function() return {HitPos = Vector(60, 0, 0), HitNormal = Vector(1, 0, 0)} end
	local _, wall = datanet.PlaceFromItem(client, item)
	world.traceHit = nil
	ExpectTrue("a floor device won't go on a wall", wall and wall:find("flat"))
end)

local function Press(device, key, presses)
	client.ixDatanetKeyWindow = nil

	if (key == datanet.KEY_CHAR) then
		world.Receive("ixDatanetKey", client, device, key, presses)
	else
		world.Receive("ixDatanetKey", client, device, key, presses or 1)
	end
end

local function ScreenHas(device, text)
	for _, row in ipairs(datanet.ScreenRows(device)) do
		if (row:find(text, 1, true)) then
			return true
		end
	end

	return false
end

Test("the console lists the segment and a node's links", function()
	Fresh()

	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))
	local junction = world.Spawn("ix_dnet_junction", Vector(40, 30, 0))

	datanet.Connect(terminal, junction, 4.2)
	world.Tick()

	datanet.Operate(terminal, client)
	ExpectTrue("main menu", ScreenHas(terminal, "MAIN MENU"))
	ExpectTrue("network app", ScreenHas(terminal, "NETWORK"))
	ExpectTrue("segment on row two", ScreenHas(terminal, "SEGMENT 2 NODES"))

	Press(terminal, datanet.KEY_CHAR, "1")
	ExpectTrue("network page", ScreenHas(terminal, "2 NODES"))
	ExpectTrue("lists the junction", ScreenHas(terminal, datanet.NodeID(junction)))
	ExpectTrue("by cable", ScreenHas(terminal, "CABLE"))

	-- the terminal is listed first (nearest), so go down to the junction and open it
	Press(terminal, datanet.KEY_DOWN)
	Press(terminal, datanet.KEY_ENTER)
	ExpectTrue("its links", ScreenHas(terminal, "PORTS 1 OF 6 IN USE"))
	ExpectTrue("the cable back", ScreenHas(terminal, datanet.NodeID(terminal)))
	ExpectTrue("its meters", ScreenHas(terminal, "4.2 M"))

	Press(terminal, datanet.KEY_BACK)
	Press(terminal, datanet.KEY_BACK)
	ExpectTrue("back at the menu", ScreenHas(terminal, "MAIN MENU"))

	Press(terminal, datanet.KEY_CHAR, "2")
	ExpectTrue("this node", ScreenHas(terminal, "PORTS 1 OF 2 IN USE"))

	-- someone else's keys do nothing
	local other = world.NewPlayer("Tomas Kerr", Vector(10, 0, 0))

	other.ixDatanetKeyWindow = nil
	world.Receive("ixDatanetKey", other, terminal, datanet.KEY_BACK, 1)
	ExpectTrue("still on this node", ScreenHas(terminal, "PORTS 1 OF 2 IN USE"))

	Press(terminal, datanet.KEY_LEAVE)
	Expect("stepped away", datanet.GetSession(terminal).operator, nil)
end)

Test("a cut cable redraws a console that showed it", function()
	Fresh()

	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))
	local junction = world.Spawn("ix_dnet_junction", Vector(40, 30, 0))

	datanet.Connect(terminal, junction, 2)
	world.Tick()
	datanet.Operate(terminal, client)
	ExpectTrue("linked", ScreenHas(terminal, "SEGMENT 2 NODES"))

	datanet.Disconnect(datanet.NodeID(terminal), datanet.NodeID(junction))
	world.Tick()
	ExpectTrue("no link now", ScreenHas(terminal, "NO LINK"))
	datanet.StepAway(datanet.GetSession(terminal))
end)

Test("the save holds devices and cables, and a load puts them back", function()
	Fresh()

	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))
	local junction = world.Spawn("ix_dnet_junction", Vector(40, 30, 0))
	local idT, idJ = datanet.NodeID(terminal), datanet.NodeID(junction)

	datanet.Connect(terminal, junction, 2.5)
	plugin:SaveDevices()

	local data = plugin:GetData()

	Expect("two devices saved", #data.devices, 2)
	Expect("one cable saved", #data.cables, 1)

	-- a restart: the entities go without their cables being dropped, then the save is loaded
	ix.shuttingDown = true
	Fresh()
	ix.shuttingDown = nil
	datanet.cables = {}

	plugin:LoadData()
	world.Tick()

	ExpectTrue("terminal back", datanet.GetDevice(idT))
	ExpectTrue("junction back", datanet.GetDevice(idJ))
	ExpectTrue("cabled again", datanet.SameSegment(datanet.GetDevice(idT), datanet.GetDevice(idJ)))
end)

Test("a device won't be placed inside someone, and an unbolted device can go straight back up", function()
	Fresh()

	client:GetCharacter():GetInventory().items = {}

	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))
	local id = datanet.NodeID(terminal)

	datanet.Pack(terminal, client)

	-- the same tick: its node is free to come back
	local item = client:GetCharacter():GetInventory():GetItemsByUniqueID("dnet_terminal")[1]

	world.traceHit = function() return {HitPos = Vector(60, 0, 0), HitNormal = Vector(0, 0, 1)} end

	local placed = datanet.PlaceFromItem(client, item)

	Expect("same node at once", datanet.NodeID(placed), id)
	placed:Remove()
	world.Tick()

	-- at the player's own feet
	world.traceHit = function() return {HitPos = Vector(0, 0, 0), HitNormal = Vector(0, 0, 1)} end

	local inside, why = datanet.PlaceFromItem(client, item)

	world.traceHit = nil
	Expect("refused", inside, nil)
	ExpectTrue("says why", why and why:find("in the way"))
	Expect("nothing left standing", #ents.FindByClass("ix_dnet_terminal"), 0)
end)

Test("a shot along the drawn curve of a long cable cuts it", function()
	Fresh()

	local a = world.Spawn("ix_dnet_junction", Vector(0, 0, 0))
	local b = world.Spawn("ix_dnet_junction", Vector(0, 12 * M, 0))

	datanet.Connect(a, b, 14)

	-- a quarter of the way along, where the curve and a two-piece line differ most
	local points = datanet.CablePoints(datanet.PortPos(a), datanet.PortPos(b), 4)
	local quarter = points[2]

	Expect("cut", datanet.ShootCables(quarter + Vector(-100, 0, 0), quarter + Vector(100, 0, 0)), 1)
end)

-- ------------------------------------------------------------------ laying a cable by hand

-- The world as boxes ({mins, maxs}): a trace stops where it first enters one, with that face's normal.
local function Solids(boxes)
	world.traceHit = function(start, endpos)
		local best, normal

		for _, box in ipairs(boxes) do
			local enter, exit, face = 0, 1, nil
			local inside = true

			for _, axis in ipairs({"x", "y", "z"}) do
				local s, d = start[axis], endpos[axis] - start[axis]
				local low, high = box[1][axis], box[2][axis]

				if (s <= low or s >= high) then
					inside = false
				end

				if (math.abs(d) < 1e-9) then
					if (s <= low or s >= high) then
						enter = 2
					end
				else
					local t1, t2 = (low - s) / d, (high - s) / d
					local n = Vector()

					n[axis] = d > 0 and -1 or 1

					if (t1 > t2) then
						t1, t2 = t2, t1
					end

					if (t1 > enter) then
						enter, face = t1, n
					end

					exit = math.min(exit, t2)
				end
			end

			if (inside) then
				return {Hit = true, StartSolid = true, HitPos = start, Fraction = 0}
			end

			if (enter <= exit and enter < 1 and face and (not best or enter < best)) then
				best, normal = enter, face
			end
		end

		if (best) then
			return {Hit = true, HitPos = start + (endpos - start) * best, HitNormal = normal, Fraction = best}
		end

		return {Hit = false}
	end
end

-- A floor at z 0 and a wall along x 100 from far south up to y 150: the way from x 40 to x 160 is round its end.
local FLOOR = {Vector(-5000, -5000, -100), Vector(5000, 5000, 0)}
local WALL = {Vector(95, -2000, 0), Vector(105, 150, 300)}

local function Walk(path)
	for _, spot in ipairs(path) do
		client:SetPos(spot)
		datanet.StepRun(client, datanet.RunHand(client))
	end
end

-- The hand's way from beside the terminal (x 40) round the wall's end (y 150) to beside the junction (x 160).
local function RoundTheWall()
	local path = {}

	for y = 0, 200, 25 do path[#path + 1] = Vector(20, y, 0) end
	for x = 45, 200, 25 do path[#path + 1] = Vector(x, 200, 0) end
	for y = 175, 30, -25 do path[#path + 1] = Vector(200, y, 0) end

	return path
end

Test("a cable carried round a wall bends at its end, and is as long as the way it went", function()
	Fresh()
	Solids({FLOOR, WALL})

	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))
	local junction = world.Spawn("ix_dnet_junction", Vector(160, 0, 0), 180)

	Spools(20)
	client:SetPos(Vector(20, 0, 0))
	Choose(terminal, {dnet = "run"})
	world.TakeSent("ixDatanetRuns")
	Walk(RoundTheWall())

	local run = datanet.runs[client]

	ExpectTrue("still laying", run)
	ExpectTrue("bent somewhere", #run.points >= 1)

	for _, point in ipairs(run.points) do
		ExpectTrue("bent at the wall's end, not short of it (" .. tostring(point) .. ")", point.y > 140)
	end

	ExpectTrue("clients hear the bend", #world.TakeSent("ixDatanetRuns") > 0)

	client:SetPos(Vector(200, 20, 0))
	Choose(junction, {dnet = "connect"})

	local cable = datanet.cables[datanet.LinkKey(datanet.NodeID(terminal), datanet.NodeID(junction))]
	local straight = datanet.CableMeters(datanet.PortPos(terminal), datanet.PortPos(junction))

	ExpectTrue("laid", cable)

	-- no stretch of it goes through the wall
	local route = datanet.Route(datanet.PortPos(terminal), cable.points, datanet.PortPos(junction))

	Solids({WALL})

	for i = 2, #route do
		ExpectTrue("stretch " .. (i - 1) .. " clear of the wall", not util.TraceLine({start = route[i - 1], endpos = route[i]}).Hit)
	end

	world.traceHit = nil
	ExpectTrue("kept its bends", #cable.points >= 1)
	ExpectTrue("longer than straight through the wall", cable.meters > straight + 2)
	Expect("as long as its route", cable.meters,
		datanet.RouteMeters(datanet.Route(datanet.PortPos(terminal), cable.points, datanet.PortPos(junction))))
	Expect("paid for", ix.stack.Count(client:GetCharacter():GetInventory(), "cable_spool"),
		math.floor((20 - cable.meters) * 10 + 0.5) / 10)
	client:SetPos(Vector(0, 0, 0))
end)

Test("carried back the way it came, the cable comes off the bend", function()
	Fresh()
	Solids({FLOOR, WALL})

	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))

	Spools(20)
	client:SetPos(Vector(20, 0, 0))
	Choose(terminal, {dnet = "run"})
	Walk(RoundTheWall())
	ExpectTrue("bent", #datanet.runs[client].points >= 1)

	local back = RoundTheWall()
	local reversed = {}

	for i = #back, 1, -1 do reversed[#reversed + 1] = back[i] end

	Walk(reversed)
	world.traceHit = nil
	Expect("straight again", #datanet.runs[client].points, 0)
	datanet.EndRun(client)
	client:SetPos(Vector(0, 0, 0))
end)

Test("a clip holds the cable where it was put, and tapping it again takes it off", function()
	Fresh()
	Solids({FLOOR})

	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))
	local junction = world.Spawn("ix_dnet_junction", Vector(40, 300, 0))

	Spools(20)
	client:SetPos(Vector(0, 0, 0))
	Choose(terminal, {dnet = "run"})
	client:SetPos(Vector(0, 140, 0))
	datanet.StepRun(client, datanet.RunHand(client))

	-- up on a wall beside the hand
	world.TakeSent("ixDatanetRuns")
	Expect("clipped", (datanet.Clip(client, Vector(-30, 150, 60), Vector(1, 0, 0))), "clipped")
	ExpectTrue("clients hear the clip", #world.TakeSent("ixDatanetRuns") > 0)

	local _, why = datanet.Clip(client, Vector(-30, 900, 60), Vector(1, 0, 0))

	ExpectTrue("out of reach", why and why:find("reach"))

	-- walked on in the open: a clip is never straightened off
	Walk({Vector(0, 200, 0), Vector(0, 260, 0)})
	Expect("one clip", #datanet.runs[client].points, 1)
	Expect("held", datanet.runs[client].points[1], Vector(-28.5, 150, 60))

	-- a second, then off again
	Expect("second", (datanet.Clip(client, Vector(-30, 250, 30), Vector(1, 0, 0))), "clipped")
	Expect("off again", (datanet.Clip(client, Vector(-30, 252, 30), Vector(1, 0, 0))), "unclipped")
	Expect("back to one", #datanet.runs[client].points, 1)

	Choose(junction, {dnet = "connect"})

	local cable = datanet.cables[datanet.LinkKey(datanet.NodeID(terminal), datanet.NodeID(junction))]

	world.traceHit = nil
	ExpectTrue("laid", cable)
	Expect("through its clip", cable.points[1], Vector(-28.5, 150, 60))
	client:SetPos(Vector(0, 0, 0))
end)

Test("at the spool's end the cable holds the hand back, and further on pulls out of its port", function()
	Fresh()

	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))

	Spools(3)
	client:SetPos(Vector(20, 0, 0))
	Choose(terminal, {dnet = "run"})

	client.pushed = nil
	client:SetPos(Vector(20, 1 * M, 0))
	datanet.StepRun(client, datanet.RunHand(client))
	Expect("slack", client.pushed, nil)

	client:SetPos(Vector(20, 3.2 * M, 0))
	datanet.StepRun(client, datanet.RunHand(client))
	ExpectTrue("held back", client.pushed and client.pushed.y < 0)
	ExpectTrue("said once", client:LastNotice():find("paid out"))
	ExpectTrue("still laying", datanet.runs[client])

	client:SetPos(Vector(20, 6 * M, 0))
	datanet.StepRun(client, datanet.RunHand(client))
	Expect("out of its port", datanet.runs[client], nil)
	Expect("the client is told", client:GetLocalVar("dnetRun"), nil)
	Expect("the spools keep what they had", ix.stack.Count(client:GetCharacter():GetInventory(), "cable_spool"), 3)
	client:SetPos(Vector(0, 0, 0))
end)

Test("a shot cuts a cable where it was laid, not where a straight one would be", function()
	Fresh()

	local a = world.Spawn("ix_dnet_junction", Vector(0, 0, 0))
	local b = world.Spawn("ix_dnet_junction", Vector(400, 0, 0))

	-- laid up over a high clip in the middle
	datanet.Connect(a, b, 12, {Vector(200, 0, 200)})

	ExpectTrue("not where a straight cable would sag", datanet.ShootCables(Vector(200, -100, 5), Vector(200, 100, 5)) == 0)
	Expect("at the clip", datanet.ShootCables(Vector(200, -100, 199), Vector(200, 100, 199)), 1)
end)

Test("the save keeps the way a cable was laid", function()
	Fresh()

	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))
	local junction = world.Spawn("ix_dnet_junction", Vector(40, 300, 0))
	local idT, idJ = datanet.NodeID(terminal), datanet.NodeID(junction)

	datanet.Connect(terminal, junction, 9, {Vector(-20, 150, 60), Vector(-20, 250, 1)})
	plugin:SaveDevices()

	ix.shuttingDown = true
	Fresh()
	ix.shuttingDown = nil
	datanet.cables = {}

	plugin:LoadData()
	world.Tick()

	local cable = datanet.cables[datanet.LinkKey(idT, idJ)]

	ExpectTrue("back", cable)
	Expect("both points", #cable.points, 2)
	Expect("where they were", cable.points[2], Vector(-20, 250, 1))
end)
