-- Datanet (datanet), layer 1: the three device kinds, their entities and node IDs; a cable run through the
-- device's options (the same PlayerInteractEntity path a held-Use choice takes) and paid for from the spools in
-- meters, with what it refuses; a cable clipped to the floor by tapping Use (KeyPress) and laid through the clip; segments and lamps; pulling a cable back; bullets cutting cables (and the
-- segment-distance maths behind it); radio between relays in range and in sight, and DatanetCanLink forbidding
-- it; packing a device into its item and placing it back as the same node; the console's main menu, NETWORK and
-- THIS NODE driven key by key through the ixDatanetKey receiver as the operator's client sends them; and what the
-- save holds. The cables' sag, the lamps' colours and the screen on the glass are drawn on the client and are
-- seen in play (the datanet tours).
--
-- Every check runs in one tick, where Remove only takes effect at the end and timers never fire: a removed device
-- is taken out at once with the datanet's own EntityRemoved handler (RemoveNow), and segments and radio links are
-- worked out by calling RecomputeTopology and ScanRadio rather than waiting for their timers.

local Lib = GWH.Lib
local Scoped, Fresh, Inventory, HasNotice = Lib.Scoped, Lib.Fresh, Lib.Inventory, Lib.HasNotice

local S = Lib.NewS()

local SPOOL = "cable_spool"

local function Missing()
	return !ix.datanet or !ix.datanet.kinds
end

local function Near(a, b)
	return math.abs(a - b) < 0.05
end

-- Takes a device out of the network now, as the end of the tick will: its session goes, and the datanet's own
-- EntityRemoved handler drops it from the devices and drops its cables. The handler does nothing a second time,
-- when the entity really goes.
local function RemoveNow(entity)
	if (!IsValid(entity)) then
		return
	end

	local removed = hook.GetTable().EntityRemoved and hook.GetTable().EntityRemoved.ixDatanetDevices

	ix.datanet.sessions[entity] = nil

	if (removed) then
		removed(entity)
	end

	SafeRemoveEntity(entity)
end

-- Registered first, so it runs last: once every device a check placed is gone, the radio links and segments are
-- worked out again, so the next check starts from what really stands.
local function Tidy(defer)
	defer(function()
		ix.datanet.ScanRadio()
		ix.datanet.RecomputeTopology()
	end)
end

-- The way from the bot with the most open floor: the first yaw along which a hull as wide as the devices' spread
-- runs `room` units without touching anything, else one a player fits along, else straight on.
local function OpenYaw(bot, room)
	local origin = bot:GetPos() + Vector(0, 0, 8)

	for _, half in ipairs({40, 16}) do
		for _, yaw in ipairs({0, 90, -90, 180, 45, -45, 135, -135}) do
			local trace = util.TraceHull({
				start = origin, endpos = origin + Angle(0, yaw, 0):Forward() * room,
				mins = Vector(-half, -half, 0), maxs = Vector(half, half, 48), filter = bot, mask = MASK_PLAYERSOLID
			})

			if (!trace.Hit and !trace.StartSolid) then
				return yaw
			end
		end
	end

	return 0
end

-- The bot on a spawn point, on its feet, unfrozen, empty-handed, running no cable, facing open floor level.
-- Returns the yaw it faces; everything is put back when the check ends.
local function Ready(defer, bot)
	local home, facing = bot:GetPos(), bot:EyeAngles()

	defer(function()
		bot:SetPos(home)
		bot:SetEyeAngles(facing)
	end)

	defer(function()
		Lib.ResetBotFully(bot)
		Fresh(bot)
		ix.datanet.EndRun(bot)
		bot.ixDatanetKeyWindow = nil
		bot.ixDnetBusy = nil
	end)

	Lib.ResetBotFully(bot)

	if (bot:IsFrozen()) then
		bot:Freeze(false)
	end

	Lib.StandOnSpawn(bot)
	Lib.ClearAround(bot)
	Fresh(bot)
	ix.datanet.EndRun(bot)
	bot.ixDatanetKeyWindow = nil
	bot.ixDnetBusy = nil

	local yaw = OpenYaw(bot, 110)

	bot:SetEyeAngles(Angle(0, yaw, 0))

	return yaw
end

-- A device of `class` `forward` units ahead of the bot along `yaw`, `right` to its right, standing on the floor
-- there (or `up` units above it), its front to the bot. It's taken out (session, links and all) when the check
-- ends. `prepare(entity)` runs before it spawns.
local function Place(defer, bot, yaw, class, forward, right, up, prepare)
	local heading = Angle(0, yaw, 0)
	local spot = bot:GetPos() + heading:Forward() * forward + heading:Right() * right
	local floor = util.TraceLine({start = spot + Vector(0, 0, 40), endpos = spot - Vector(0, 0, 120), mask = MASK_SOLID_BRUSHONLY})
	local ground = (floor.Hit and !floor.StartSolid) and floor.HitPos or spot
	local entity = ents.Create(class)

	if (!IsValid(entity)) then
		error("could not create " .. class)
	end

	entity:SetPos(ground)
	entity:SetAngles(Angle(0, yaw + 180, 0))

	if (prepare) then
		prepare(entity)
	end

	entity:Spawn()
	entity:Activate()
	entity:SetPos(ground + Vector(0, 0, -entity:OBBMins().z + (up or 0)))

	defer(function() RemoveNow(entity) end)

	return entity
end

-- What a solid line from the bot's eyes to a device's nearest point meets first, for a failure message.
local function Blocker(bot, entity)
	local eyes = bot:GetShootPos()
	local trace = util.TraceLine({start = eyes, endpos = entity:NearestPoint(eyes), filter = bot, mask = MASK_SOLID})
	local hit = trace.Entity

	return string.format("%.0f units from the eyes, line meets %s, bot at %s%s",
		eyes:Distance(entity:NearestPoint(eyes)),
		!trace.Hit and "nothing" or (IsValid(hit) and hit:GetClass() or "the world"), tostring(bot:GetPos()),
		bot:IsFrozen() and ", frozen" or "")
end

-- Chooses an option of a device as the held-Use menu sends it; returns the notices said meanwhile.
local function Choose(bot, entity, option, data)
	return S.Notices(bot, function()
		hook.Run("PlayerInteractEntity", bot, entity, option, data)
	end)
end

-- Presses one key at a terminal through the ixDatanetKey receiver, read as the client writes it: the entity, the
-- key in 4 bits, then the letters (KEY_CHAR) or how many presses in 5 bits. The receiver's rate window is
-- cleared first: these come faster than any hand.
local function Key(terminal, client, key, value)
	client.ixDatanetKeyWindow = nil

	if (key == ix.datanet.KEY_CHAR) then
		S.Net("ixDatanetKey", client, {terminal, key, value})
	else
		S.Net("ixDatanetKey", client, {terminal, key, value or 1})
	end
end

-- The screen a terminal shows now, as one string of plain rows (drawn again first, so a change in the network
-- that would redraw it at the end of the tick is in it).
local function Screen(terminal)
	ix.datanet.Render(ix.datanet.GetSession(terminal))

	return table.concat(ix.datanet.ScreenRows(terminal), "\n")
end

-- The row of the screen holding every one of the given texts, or nil.
local function RowWith(terminal, ...)
	local wanted = {...}

	for _, row in ipairs(ix.datanet.ScreenRows(terminal)) do
		local bAll = true

		for _, text in ipairs(wanted) do
			bAll = bAll and row:find(text, 1, true) != nil
		end

		if (bAll) then
			return row
		end
	end
end

-- Opens a main-menu app by what its line says, with its figure, as a player reads the menu, so another app
-- joining the menu doesn't move these keys. Returns whether it was there.
local function Open(terminal, client, name)
	local figure = Screen(terminal):match("(%d)  " .. name:gsub("%p", "%%%0"))

	if (figure) then
		Key(terminal, client, ix.datanet.KEY_CHAR, figure)
	end

	return figure != nil
end

GWH.Check("datanet: the three kinds are registered, spawn as devices with their own node IDs, and leave when removed", function(fail)
	if (Missing()) then return {skipped = "datanet is not loaded"} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local kinds = {
		{class = "ix_dnet_terminal", prefix = "T", item = "dnet_terminal", screen = true},
		{class = "ix_dnet_junction", prefix = "J", item = "dnet_junction"},
		{class = "ix_dnet_relay", prefix = "W", item = "dnet_relay", radio = true},
	}

	Scoped(function(defer)
		Tidy(defer)

		local yaw = Ready(defer, bot)
		local seen = {}

		for i, want in ipairs(kinds) do
			local spec = datanet.kinds[want.class]

			if (!spec) then
				fail(want.class .. " is not a registered kind")
			else
				if (spec.prefix != want.prefix) then fail(want.class .. "'s prefix is " .. tostring(spec.prefix)) end
				if (spec.item != want.item) then fail(want.class .. " packs into " .. tostring(spec.item)) end
				if (tobool(spec.screen) != tobool(want.screen)) then fail(want.class .. "'s screen is " .. tostring(spec.screen)) end
				if (tobool(spec.radio) != tobool(want.radio)) then fail(want.class .. "'s radio is " .. tostring(spec.radio)) end
				if (!isnumber(spec.ports) or spec.ports < 1) then fail(want.class .. " has no ports") end

				local item = ix.item.list[want.item]

				if (!item) then
					fail("the item " .. want.item .. " is not registered")
				elseif (item.base != "base_dnet_device") then
					fail(want.item .. "'s base is " .. tostring(item.base) .. ", not base_dnet_device")
				end

				local entity = Place(defer, bot, yaw, want.class, 60, (i - 2) * 40)
				local id = datanet.NodeID(entity)

				if (!datanet.IsDevice(entity) or !entity.dnet) then
					fail("a spawned " .. want.class .. " was not adopted as a device")
				elseif (!id:match("^" .. want.prefix .. "%-%w%w%w%w$")) then
					fail("a " .. want.class .. "'s node ID is '" .. id .. "', not " .. want.prefix .. "- and four letters")
				elseif (seen[id]) then
					fail("two devices were given the node ID " .. id)
				elseif (datanet.GetDevice(id) != entity) then
					fail(id .. " is not registered in ix.datanet.devices")
				elseif (entity.dnet.id != id) then
					fail(id .. "'s state carries the ID " .. tostring(entity.dnet.id))
				end

				seen[id] = entity
			end
		end

		-- a device spawned with the state of one already standing (a duplicate) is given an ID of its own
		local first = next(seen)

		if (first) then
			local copy = Place(defer, bot, yaw, "ix_dnet_terminal", 110, 0, 0, function(entity)
				entity.ixDnetState = {id = first, settings = {}, slots = {}}
			end)
			local id = datanet.NodeID(copy)

			if (id == first or id == "") then
				fail("a device spawned with " .. first .. "'s state while it stands took the same ID")
			elseif (datanet.GetDevice(first) != seen[first]) then
				fail("a duplicate took " .. first .. " from the device that had it")
			end
		end

		-- removing one takes it out of the devices; the others stay
		local gone = next(seen)

		if (gone) then
			RemoveNow(seen[gone])

			if (datanet.devices[gone]) then fail("a removed device is still in ix.datanet.devices") end

			for id, entity in pairs(seen) do
				if (id != gone and datanet.GetDevice(id) != entity) then fail("removing " .. gone .. " took " .. id .. " out too") end
			end
		end
	end)
end)

GWH.Check("datanet: a cable is run through the options, paid for from the spools, and refused without cable or a free port", function(fail)
	if (Missing()) then return {skipped = "datanet is not loaded"} end
	if (!ix.stack) then return {skipped = "stacking is not loaded"} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		Tidy(defer)

		local yaw = Ready(defer, bot)
		local inventory = Inventory(bot)
		local terminal = Place(defer, bot, yaw, "ix_dnet_terminal", 50, -38)
		local junction = Place(defer, bot, yaw, "ix_dnet_junction", 50, 38)
		local lone = Place(defer, bot, yaw, "ix_dnet_junction", 130, 0)
		local idT, idJ = datanet.NodeID(terminal), datanet.NodeID(junction)
		local key = datanet.LinkKey(idT, idJ)

		for _, device in ipairs({terminal, junction}) do
			if (!datanet.CanReach(bot, device)) then
				return fail("the bot cannot reach a " .. device:GetClass() .. " placed in front of it: " .. Blocker(bot, device))
			end
		end

		local meters = datanet.CableMeters(datanet.PortPos(terminal), datanet.PortPos(junction))

		if (meters <= 1) then return fail("the two devices stand too close for the check: a run takes " .. meters .. " m") end

		-- no cable at all: no run
		local notices = Choose(bot, terminal, "Run cable from here", {dnet = "run"})

		if (datanet.runs[bot]) then fail("a run started with no cable carried") end
		if (!HasNotice(notices, "no cable")) then fail("a run with no cable said: " .. table.concat(notices, " | ")) end

		-- one meter starts a run, but doesn't pay for this one
		ix.stack.Give(inventory, SPOOL, 1)
		Choose(bot, terminal, "Run cable from here", {dnet = "run"})

		if (!datanet.runs[bot] or datanet.runs[bot].from != idT) then return fail("Run cable from here started no run from " .. idT) end
		if (bot:GetLocalVar("dnetRun") != idT) then fail("the run's start is not told to the client (dnetRun is " .. tostring(bot:GetLocalVar("dnetRun")) .. ")") end

		notices = Choose(bot, junction, "Connect cable", {dnet = "connect"})

		if (datanet.cables[key]) then fail("a cable was laid with less cable carried than it takes") end
		if (!HasNotice(notices, string.format("takes %.1f meters", meters))) then
			fail("too little cable said: " .. table.concat(notices, " | "))
		end
		if (!Near(ix.stack.Count(inventory, SPOOL), 1)) then fail("a refused run took cable: " .. ix.stack.Count(inventory, SPOOL) .. " m left of 1") end
		if (!datanet.runs[bot]) then fail("a run refused for want of cable was dropped, not left to finish") end

		-- enough: laid, paid for, and the run over
		ix.stack.Give(inventory, SPOOL, 19)
		Choose(bot, junction, "Connect cable (" .. meters .. " m)", {dnet = "connect"})

		local cable = datanet.cables[key]

		if (!cable) then return fail("Connect cable laid no cable between " .. idT .. " and " .. idJ) end
		if (!Near(cable.meters, meters)) then fail("the cable is " .. tostring(cable.meters) .. " m, the run took " .. meters) end
		if (!Near(ix.stack.Count(inventory, SPOOL), 20 - meters)) then
			fail(string.format("the spools hold %.1f m after a %.1f m run from 20", ix.stack.Count(inventory, SPOOL), meters))
		end
		if (datanet.runs[bot] or bot:GetLocalVar("dnetRun")) then fail("the run is still open after the cable was laid") end

		-- one segment, both lamps linked; a device on its own stays alone
		datanet.RecomputeTopology()

		if (!datanet.SameSegment(terminal, junction)) then fail("the cabled two are not on one segment") end
		if (#datanet.SegmentMembers(terminal) != 2) then fail("the segment has " .. #datanet.SegmentMembers(terminal) .. " members, not 2") end
		if (datanet.SameSegment(terminal, lone)) then fail("a device with no cable is on the cabled segment") end
		if (datanet.Lamp(terminal) != datanet.LAMP_LINKED) then fail("the terminal's lamp is " .. datanet.Lamp(terminal) .. ", not linked") end
		if (datanet.Lamp(junction) != datanet.LAMP_LINKED) then fail("the junction's lamp is " .. datanet.Lamp(junction) .. ", not linked") end
		if (datanet.Lamp(lone) != datanet.LAMP_ALONE) then fail("a lone device's lamp is " .. datanet.Lamp(lone) .. ", not alone") end

		-- the same two again: refused, nothing taken
		local left = ix.stack.Count(inventory, SPOOL)

		Choose(bot, terminal, "Run cable from here", {dnet = "run"})
		notices = Choose(bot, junction, "Connect cable", {dnet = "connect"})

		if (!HasNotice(notices, "already cabled")) then fail("cabling the same two again said: " .. table.concat(notices, " | ")) end
		if (!Near(ix.stack.Count(inventory, SPOOL), left)) then fail("cabling the same two again took cable") end

		datanet.EndRun(bot)

		-- the terminal's second port taken: no run from it, and no cable into it
		local other = Place(defer, bot, yaw, "ix_dnet_junction", 130, 50)

		datanet.Connect(terminal, other, 2)

		notices = Choose(bot, terminal, "Run cable from here", {dnet = "run"})

		if (datanet.runs[bot]) then fail("a run started from a terminal with both ports taken") end
		if (!HasNotice(notices, "port")) then fail("a run from a full device said: " .. table.concat(notices, " | ")) end

		-- a run from the lone device (started as its option would) can't end in the full terminal
		datanet.runs[bot] = {from = datanet.NodeID(lone), at = CurTime()}
		notices = Choose(bot, terminal, "Connect cable", {dnet = "connect"})

		if (datanet.cables[datanet.LinkKey(datanet.NodeID(lone), idT)]) then fail("a cable was laid into a device with every port taken") end
		if (!HasNotice(notices, "port")) then fail("a cable into a full device said: " .. table.concat(notices, " | ")) end
		if (!Near(ix.stack.Count(inventory, SPOOL), left)) then fail("a refused cable into a full device took cable") end
	end)
end)

GWH.Check("datanet: a cable being laid is clipped by tapping Use on the floor, follows the hand, and is laid through its clip", function(fail)
	if (Missing()) then return {skipped = "datanet is not loaded"} end
	if (!ix.stack) then return {skipped = "stacking is not loaded"} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		Tidy(defer)

		local yaw = Ready(defer, bot)
		local inventory = Inventory(bot)
		local terminal = Place(defer, bot, yaw, "ix_dnet_terminal", 50, -38)
		local junction = Place(defer, bot, yaw, "ix_dnet_junction", 50, 38)
		local idT, idJ = datanet.NodeID(terminal), datanet.NodeID(junction)

		ix.stack.Give(inventory, SPOOL, 20)

		local notices = Choose(bot, terminal, "Run cable from here", {dnet = "run"})

		if (!datanet.runs[bot]) then return fail("Run cable from here started no run") end
		if (!HasNotice(notices, "Tap E")) then fail("starting a run did not say how to clip it: " .. table.concat(notices, " | ")) end

		-- the Use key pressed looking at the floor at the bot's feet, a little ahead
		bot:SetEyeAngles(Angle(70, yaw, 0))

		local start = bot:GetShootPos()
		local floor = util.TraceLine({start = start, endpos = start + bot:GetAimVector() * datanet.clipReach, filter = bot, mask = MASK_SOLID})

		if (!floor.Hit or !floor.HitWorld) then return fail("the bot does not see the floor within reach to clip to") end

		hook.Run("KeyPress", bot, IN_USE)

		local run = datanet.runs[bot]

		if (#run.points != 1 or !run.clipped[1]) then return fail("tapping Use on the floor left " .. #run.points .. " points on the run, not one clip") end
		if (run.points[1]:Distance(floor.HitPos) > 4) then fail("the clip is " .. run.points[1]:Distance(floor.HitPos) .. " units from where the bot looked") end

		-- the hand moves on; the clip stays
		bot:SetEyeAngles(Angle(0, yaw, 0))
		datanet.StepRun(bot, datanet.RunHand(bot))

		if (#run.points != 1) then fail("following the hand changed the clips: " .. #run.points .. " points") end

		Choose(bot, junction, "Connect cable", {dnet = "connect"})

		local cable = datanet.cables[datanet.LinkKey(idT, idJ)]

		if (!cable) then return fail("Connect cable laid no cable after a clip") end
		if (#cable.points < 1 or cable.points[1]:Distance(floor.HitPos) > 4) then fail("the laid cable does not pass through its clip") end

		local route = datanet.Route(datanet.PortPos(terminal), cable.points, datanet.PortPos(junction))

		if (!Near(cable.meters, datanet.RouteMeters(route))) then
			fail(string.format("the cable is %.1f m, its route through the clip %.1f m", cable.meters, datanet.RouteMeters(route)))
		end
	end)
end)

GWH.Check("datanet: pulling a cable gives back most of it and splits the segment", function(fail)
	if (Missing()) then return {skipped = "datanet is not loaded"} end
	if (!ix.stack) then return {skipped = "stacking is not loaded"} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		Tidy(defer)

		local yaw = Ready(defer, bot)
		local inventory = Inventory(bot)
		local terminal = Place(defer, bot, yaw, "ix_dnet_terminal", 50, -38)
		local junction = Place(defer, bot, yaw, "ix_dnet_junction", 50, 38)
		local idT, idJ = datanet.NodeID(terminal), datanet.NodeID(junction)

		if (!datanet.CanReach(bot, junction)) then
			return fail("the bot cannot reach the junction placed in front of it: " .. Blocker(bot, junction))
		end

		-- a longer run than the two stand apart, so what comes back is plain to see
		local meters = 7.4

		if (!datanet.Connect(terminal, junction, meters)) then return fail("Connect laid no cable") end

		datanet.RecomputeTopology()

		if (!datanet.SameSegment(terminal, junction)) then return fail("the cabled two are not on one segment") end

		local kept = math.floor(meters * datanet.cableKept * 10) / 10
		Choose(bot, junction, "Pull cable to " .. idT, {dnet = "pull", other = idT})

		if (datanet.cables[datanet.LinkKey(idT, idJ)]) then return fail("Pull cable left the cable in place") end
		if (!Near(ix.stack.Count(inventory, SPOOL), kept)) then
			fail(string.format("pulling a %.1f m cable gave back %.1f m, not %.1f", meters, ix.stack.Count(inventory, SPOOL), kept))
		end

		datanet.RecomputeTopology()

		if (datanet.SameSegment(terminal, junction)) then fail("the two are still one segment after the cable was pulled") end
		if (datanet.Lamp(terminal) != datanet.LAMP_ALONE or datanet.Lamp(junction) != datanet.LAMP_ALONE) then
			fail("the lamps after the pull are " .. datanet.Lamp(terminal) .. " and " .. datanet.Lamp(junction) .. ", not alone")
		end

		-- a cable that isn't there gives nothing back
		Choose(bot, junction, "Pull cable to " .. idT, {dnet = "pull", other = idT})

		if (!Near(ix.stack.Count(inventory, SPOOL), kept)) then fail("pulling a cable that is gone gave cable") end
	end)
end)

GWH.Check("datanet: a shot across a cable cuts it, one well off it doesn't, and the distance maths is right", function(fail)
	if (Missing()) then return {skipped = "datanet is not loaded"} end

	local datanet = ix.datanet
	local distance = datanet.SegmentDistance

	if (!distance) then return fail("ix.datanet.SegmentDistance is missing") end

	local cases = {
		{"parallel, 5 apart", Vector(0, 0, 0), Vector(10, 0, 0), Vector(0, 5, 0), Vector(10, 5, 0), 5},
		{"crossing, 3 above", Vector(0, 0, 0), Vector(10, 0, 0), Vector(5, -5, 3), Vector(5, 5, 3), 3},
		{"crossing, touching", Vector(0, 0, 0), Vector(10, 0, 0), Vector(5, -5, 0), Vector(5, 5, 0), 0},
		{"past the ends", Vector(0, 0, 0), Vector(1, 0, 0), Vector(4, 4, 0), Vector(4, 8, 0), 5},
		{"two points", Vector(1, 1, 1), Vector(1, 1, 1), Vector(4, 5, 1), Vector(4, 5, 1), 5},
		{"a point and a line", Vector(5, 3, 0), Vector(5, 3, 0), Vector(0, 0, 0), Vector(10, 0, 0), 3},
	}

	for _, case in ipairs(cases) do
		local got = distance(case[2], case[3], case[4], case[5])

		if (math.abs(got - case[6]) > 0.001) then
			fail(string.format("SegmentDistance, %s: %.3f, expected %.3f", case[1], got, case[6]))
		end
	end

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		Tidy(defer)

		local cuts = {}

		hook.Add("DatanetCableCut", "gwhDatanetCut", function(cable, how) cuts[#cuts + 1] = how end)
		defer(function() hook.Remove("DatanetCableCut", "gwhDatanetCut") end)

		local yaw = Ready(defer, bot)

		-- held off the floor, so the cable's sag hangs in the air
		local a = Place(defer, bot, yaw, "ix_dnet_junction", 80, -50, 40)
		local b = Place(defer, bot, yaw, "ix_dnet_junction", 80, 50, 40)

		local function Lay()
			if (!datanet.Connect(a, b, 3)) then error("Connect laid no cable") end

			local from, to = datanet.PortPos(a), datanet.PortPos(b)

			return datanet.LinkKey(datanet.NodeID(a), datanet.NodeID(b)),
				(from + to) / 2 - Vector(0, 0, from:Distance(to) * 0.05), (to - from):Cross(Vector(0, 0, 1)):GetNormalized()
		end

		local key, middle, side = Lay()
		local up = Vector(0, 0, 40)

		-- well to one side of it: nothing cut
		local cut = datanet.ShootCables(middle + side * 80 + up, middle + side * 80 - up)

		if (cut != 0 or !datanet.cables[key]) then fail("a shot 80 units off the cable cut it") end

		-- straight down through its middle, where it hangs lowest: cut, and the meters gone with it
		cut = datanet.ShootCables(middle + up, middle - up)

		if (cut != 1) then fail("a shot through the cable's middle cut " .. cut .. " cables, not 1") end
		if (datanet.cables[key]) then fail("a shot through the cable's middle left it standing") end
		if (cuts[#cuts] != "shot") then fail("DatanetCableCut did not say the cable was shot (" .. tostring(cuts[#cuts]) .. ")") end

		-- a bullet, through the plugin's own EntityFireBullets: from above the middle, straight down
		local plugin = ix.plugin.list.datanet

		key, middle = Lay()
		plugin:EntityFireBullets(bot, {Src = middle + up, Dir = Vector(0, 0, -1), Distance = 60})

		if (datanet.cables[key]) then fail("a bullet fired down through the cable's middle did not cut it") end

		datanet.RecomputeTopology()

		if (datanet.SameSegment(a, b)) then fail("a cut cable still joins its two devices") end
	end)
end)

GWH.Check("datanet: relays link by radio in range and in sight, not beyond, and DatanetCanLink can forbid it", function(fail)
	if (Missing()) then return {skipped = "datanet is not loaded"} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local spec = datanet.kinds.ix_dnet_relay
	if (!spec or !spec.radio) then return fail("ix_dnet_relay is not a radio kind") end

	Scoped(function(defer)
		Tidy(defer)

		local yaw = Ready(defer, bot)
		local a = Place(defer, bot, yaw, "ix_dnet_relay", 60, -40)
		local b = Place(defer, bot, yaw, "ix_dnet_relay", 60, 40)
		local key = datanet.LinkKey(datanet.NodeID(a), datanet.NodeID(b))

		datanet.ScanRadio()

		local link = datanet.radio[key]

		if (!link) then return fail("two relays 80 units apart in plain sight did not link by radio") end
		if (link.kind != "radio") then fail("the radio link's kind is " .. tostring(link.kind)) end

		datanet.RecomputeTopology()

		if (!datanet.SameSegment(a, b)) then fail("two relays linked by radio are not on one segment") end
		if (datanet.Lamp(a) != datanet.LAMP_LINKED) then fail("a relay linked by radio has lamp " .. datanet.Lamp(a)) end

		local found = false

		for _, other in ipairs(datanet.LinksOf(datanet.NodeID(a))) do
			found = found or (other.other == datanet.NodeID(b) and other.kind == "radio")
		end

		if (!found) then fail("LinksOf does not list the radio link") end

		-- beyond their range: no link
		local range = spec.radio

		defer(function() spec.radio = range end)
		spec.radio = 40
		datanet.ScanRadio()
		spec.radio = range

		if (datanet.radio[key]) then fail("two relays beyond their range (40 units, 80 apart) stayed linked") end

		datanet.ScanRadio()

		if (!datanet.radio[key]) then return fail("the relays did not link again in range") end

		-- a plugin that forbids it
		hook.Add("DatanetCanLink", "gwhDatanetJam", function(first, second, kind)
			if (kind == "radio" and (first == a or second == a)) then
				return false
			end
		end)
		defer(function() hook.Remove("DatanetCanLink", "gwhDatanetJam") end)

		datanet.ScanRadio()

		if (datanet.radio[key]) then fail("DatanetCanLink returning false did not forbid the radio link") end

		hook.Remove("DatanetCanLink", "gwhDatanetJam")
		datanet.ScanRadio()

		if (!datanet.radio[key]) then fail("the relays did not link again once nothing forbade it") end

		-- the world in between: one relay under the floor
		local eyes = bot:GetShootPos()
		local floor = util.TraceLine({start = eyes, endpos = eyes - Vector(0, 0, 200), filter = bot, mask = MASK_SOLID_BRUSHONLY})

		if (floor.HitWorld and eyes.z - floor.HitPos.z < 90) then
			local buried = ents.Create("ix_dnet_relay")

			buried:SetPos(floor.HitPos - Vector(0, 0, 80))
			buried:Spawn()
			defer(function() RemoveNow(buried) end)
			datanet.ScanRadio()

			if (datanet.radio[datanet.LinkKey(datanet.NodeID(a), datanet.NodeID(buried))]) then
				fail("a relay under the floor linked by radio through it")
			end
		end
	end)
end)

GWH.Check("datanet: a device packs into its item as the same node, cables off, and is placed back as that node", function(fail)
	if (Missing()) then return {skipped = "datanet is not loaded"} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		Tidy(defer)

		local yaw = Ready(defer, bot)
		local inventory = Inventory(bot)
		local terminal = Place(defer, bot, yaw, "ix_dnet_terminal", 50, -50)
		local junction = Place(defer, bot, yaw, "ix_dnet_junction", 50, 50)
		local id, idJ = datanet.NodeID(terminal), datanet.NodeID(junction)

		datanet.Connect(terminal, junction, 3)

		if (!datanet.Pack(terminal, bot)) then return fail("Pack refused a terminal") end

		local items = inventory:GetItemsByUniqueID("dnet_terminal")
		local item = items[1]

		defer(function()
			for _, packed in ipairs(inventory:GetItemsByUniqueID("dnet_terminal")) do packed:Remove() end
		end)

		if (#items != 1) then
			return fail("packing a terminal put " .. #items .. " dnet_terminal items in the bot's " .. inventory.w .. "x" .. inventory.h .. " inventory, not 1")
		end

		local state = item:GetData("dnet")

		if (!istable(state) or state.id != id) then fail("the packed item's data.dnet.id is " .. tostring(istable(state) and state.id) .. ", not " .. id) end
		if (!item:GetDescription():find(id, 1, true)) then fail("the packed item's description does not name its plate " .. id) end
		if (!terminal:IsMarkedForDeletion()) then fail("the packed terminal is still standing") end
		if (datanet.cables[datanet.LinkKey(id, idJ)]) then fail("the packed terminal's cable is still laid") end

		-- the tick ends, and the packed entity goes
		RemoveNow(terminal)

		if (datanet.devices[id]) then return fail("a packed device is still registered once its entity went") end

		-- the floor ahead, between where the two stood: a junction box goes on a wall, not there
		bot:SetEyeAngles(Angle(50, yaw, 0))

		if (inventory:Add("dnet_junction")) then
			local box = inventory:GetItemsByUniqueID("dnet_junction")[1]

			defer(function() for _, v in ipairs(inventory:GetItemsByUniqueID("dnet_junction")) do v:Remove() end end)

			local wall, refusal = datanet.PlaceFromItem(bot, box)

			if (IsValid(wall)) then
				defer(function() RemoveNow(wall) end)
				fail("a junction box was placed on the floor")
			elseif (refusal != "That goes on a wall.") then
				fail("a junction box on the floor was refused with: " .. tostring(refusal))
			end
		end

		-- the terminal is placed there
		local placed, why = datanet.PlaceFromItem(bot, item)

		if (!IsValid(placed)) then return fail("PlaceFromItem placed nothing: " .. tostring(why)) end

		defer(function() RemoveNow(placed) end)

		if (placed:GetClass() != "ix_dnet_terminal") then fail("placing a terminal made a " .. placed:GetClass()) end
		if (datanet.NodeID(placed) != id) then fail("the placed terminal is " .. datanet.NodeID(placed) .. ", not " .. id) end
		if (datanet.GetDevice(id) != placed) then fail(id .. " is not registered to the placed terminal") end
		if (placed:GetPos():Distance(bot:GetPos()) > 120) then fail("the terminal was placed " .. math.Round(placed:GetPos():Distance(bot:GetPos())) .. " units away") end

		datanet.RecomputeTopology()

		if (datanet.Lamp(placed) != datanet.LAMP_ALONE) then fail("the placed terminal's lamp is " .. datanet.Lamp(placed) .. ": its cable should have come off") end
	end)
end)

GWH.Check("datanet: the console's main menu, NETWORK and THIS NODE, worked key by key as the operator", function(fail)
	if (Missing()) then return {skipped = "datanet is not loaded"} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	-- someone else, made before the bot takes its spawn point so neither stands in the other
	local bOther, other = pcall(Lib.OtherBot)

	Scoped(function(defer)
		Tidy(defer)

		local yaw = Ready(defer, bot)
		local terminal = Place(defer, bot, yaw, "ix_dnet_terminal", 50, -30)
		local junction = Place(defer, bot, yaw, "ix_dnet_junction", 90, 50)
		local id, idJ = datanet.NodeID(terminal), datanet.NodeID(junction)
		local meters = datanet.CableMeters(datanet.PortPos(terminal), datanet.PortPos(junction))

		datanet.Connect(terminal, junction, meters)
		datanet.RecomputeTopology()

		datanet.Operate(terminal, bot)

		local session = datanet.sessions[terminal]

		if (!session or session.operator != bot) then return fail("Operate did not put the bot at the terminal") end

		local screen = Screen(terminal)

		if (!screen:find("MAIN MENU", 1, true)) then fail("a new session does not start at the main menu:\n" .. screen) end
		if (!screen:find("NETWORK", 1, true) or !screen:find("THIS NODE", 1, true)) then
			fail("the main menu does not list NETWORK and THIS NODE:\n" .. screen)
		end
		if (!screen:find(id, 1, true)) then fail("the bar does not name the node " .. id .. ":\n" .. screen) end
		if (!screen:find("SEGMENT 2 NODES", 1, true)) then fail("the second row does not say SEGMENT 2 NODES:\n" .. screen) end

		-- someone not at it presses keys: nothing happens
		if (bOther and IsValid(other)) then
			other.ixDatanetKeyWindow = nil
			S.Net("ixDatanetKey", other, {terminal, datanet.KEY_CHAR, "1"})
			other.ixDatanetKeyWindow = nil
			S.Net("ixDatanetKey", other, {terminal, datanet.KEY_LEAVE, 1})

			if (#session.stack != 1) then fail("keys from someone not at the terminal opened a page") end
			if (session.operator != bot) then fail("keys from someone not at the terminal stepped its operator away") end
		end

		-- NETWORK: both devices, this one first, the other reached by cable
		if (!Open(terminal, bot, "NETWORK")) then return fail("no NETWORK line to choose on the main menu:\n" .. screen) end

		screen = Screen(terminal)

		if (datanet.Page(session).page != "network") then return fail("choosing NETWORK opened " .. tostring(datanet.Page(session).page) .. ":\n" .. screen) end
		if (!screen:find("2 NODES", 1, true)) then fail("NETWORK does not count 2 NODES:\n" .. screen) end
		if (!RowWith(terminal, id, "TERMINAL", "THIS NODE")) then fail("NETWORK has no row for the terminal itself:\n" .. screen) end
		if (!RowWith(terminal, idJ, "JUNCTION", "CABLE")) then fail("NETWORK has no row for the junction reached by cable:\n" .. screen) end

		-- Enter on the junction: its links
		Key(terminal, bot, datanet.KEY_DOWN)
		Key(terminal, bot, datanet.KEY_ENTER)
		screen = Screen(terminal)

		if (datanet.Page(session).page != "node" or datanet.Page(session).state.id != idJ) then
			return fail("Enter on the junction's row did not open its links:\n" .. screen)
		end
		if (!RowWith(terminal, "CABLE", id, datanet.FormatMeters(meters))) then
			fail("the junction's links do not list the cable to " .. id .. " and its " .. datanet.FormatMeters(meters) .. ":\n" .. screen)
		end

		-- back twice to the main menu, then THIS NODE: the terminal's cable and its meters
		Key(terminal, bot, datanet.KEY_BACK)
		Key(terminal, bot, datanet.KEY_BACK)

		if (#session.stack != 1) then fail("two Backspaces left " .. #session.stack .. " pages open") end

		if (!Open(terminal, bot, "THIS NODE")) then return fail("no THIS NODE line on the main menu:\n" .. Screen(terminal)) end

		screen = Screen(terminal)

		if (!RowWith(terminal, "CABLE", idJ, "JUNCTION", datanet.FormatMeters(meters))) then
			fail("THIS NODE does not list the cable to " .. idJ .. " with its " .. datanet.FormatMeters(meters) .. ":\n" .. screen)
		end
		if (!screen:find("PORTS 1 OF 2 IN USE", 1, true)) then fail("THIS NODE does not say PORTS 1 OF 2 IN USE:\n" .. screen) end

		-- Escape: stepped away, and keys from the one who left do nothing
		Key(terminal, bot, datanet.KEY_LEAVE)

		if (session.operator != nil) then return fail("KEY_LEAVE did not step the operator away") end
		if (IsValid(terminal:GetNWEntity("ixOperator"))) then fail("the terminal still names an operator after KEY_LEAVE") end

		local depth = #session.stack

		Key(terminal, bot, datanet.KEY_BACK)

		if (#session.stack != depth) then fail("a key from someone who stepped away changed the page") end
	end)
end)

GWH.Check("datanet: the save holds the devices with their state and the cables between them", function(fail)
	if (Missing()) then return {skipped = "datanet is not loaded"} end

	local datanet = ix.datanet
	local plugin = ix.plugin.list.datanet
	if (!plugin) then return fail("datanet is not in ix.plugin.list") end
	if (!plugin.bLoaded) then return fail("datanet never loaded its save, so it will never write one") end

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		Tidy(defer)

		local before = table.Copy(plugin:GetData())

		defer(function() plugin:SetData(before) end)

		local yaw = Ready(defer, bot)
		local terminal = Place(defer, bot, yaw, "ix_dnet_terminal", 50, -40)
		local relay = Place(defer, bot, yaw, "ix_dnet_relay", 50, 40)
		local id, idR = datanet.NodeID(terminal), datanet.NodeID(relay)

		datanet.SetSetting(terminal, "gwhNote", "kept")
		datanet.Connect(terminal, relay, 2.5)

		plugin:SaveDevices()

		local data = plugin:GetData()

		if (data.version != 1) then fail("the save's version is " .. tostring(data.version)) end

		local records = {}

		for _, record in ipairs(data.devices or {}) do
			if (record.id) then records[record.id] = record end
		end

		for _, entity in ipairs({terminal, relay}) do
			local nodeID = datanet.NodeID(entity)
			local record = records[nodeID]

			if (!record) then
				fail("the save has no record of " .. nodeID)
			else
				if (record.class != entity:GetClass()) then fail(nodeID .. " is saved as a " .. tostring(record.class)) end
				if (!isvector(record.pos) or record.pos:Distance(entity:GetPos()) > 1) then fail(nodeID .. " is saved at " .. tostring(record.pos) .. ", not where it stands") end
				if (!isangle(record.ang)) then fail(nodeID .. " is saved with no angles") end
				if (!istable(record.state) or record.state.id != nodeID) then fail(nodeID .. "'s saved state does not carry its ID") end
			end
		end

		if (records[id] and istable(records[id].state) and (records[id].state.settings or {}).gwhNote != "kept") then
			fail("the terminal's saved state lost its settings")
		end

		local cable

		for _, saved in ipairs(data.cables or {}) do
			if ((saved.a == id and saved.b == idR) or (saved.a == idR and saved.b == id)) then cable = saved end
		end

		if (!cable) then
			fail("the save has no cable between " .. id .. " and " .. idR)
		elseif (!Near(cable.meters or 0, 2.5)) then
			fail("the saved cable is " .. tostring(cable.meters) .. " m, not 2.5")
		end

		local ids = {}

		for _, given in ipairs(data.ids or {}) do ids[given] = true end

		if (!ids[id] or !ids[idR]) then fail("the save's given IDs leave out the devices standing") end

		-- a packed device is in its item, not in the save
		datanet.Pack(relay, bot)
		defer(function() for _, packed in ipairs(Inventory(bot):GetItemsByUniqueID("dnet_relay")) do packed:Remove() end end)
		RemoveNow(relay)
		plugin:SaveDevices()

		for _, record in ipairs(plugin:GetData().devices or {}) do
			if (record.id == idR) then fail("a packed relay is still in the save as standing") end
		end

		for _, saved in ipairs(plugin:GetData().cables or {}) do
			if (saved.a == idR or saved.b == idR) then fail("a packed relay's cable is still in the save") end
		end
	end)
end)
