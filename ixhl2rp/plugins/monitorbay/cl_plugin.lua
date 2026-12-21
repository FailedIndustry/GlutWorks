ix.monitorBay = ix.monitorBay or {}

local bay = ix.monitorBay
local display = ix.display

-- ------------------------------------------------------------------ the displays

-- Overwatch's white-phosphor tubes: one big, and small ones on the bay's arms (tall, long and square), and
-- a strip of white fluorescent dots under its roof that crawls the post's log. They're made the first time a
-- bay is drawn, once every plugin (displays among them) has loaded.
--
-- A small tube is seen from in front and from the side, past the bay's arms, which cover its edges from
-- most places a player stands (an eighth of it from in front, more from the side) and at a few paces leave
-- it a hand's width on the screen. So each shows one thing, large, in its middle: what it counts in letters
-- two cells high, and the count in letters up to five.
local big, strip
local small = {}
local feeds = {}
local FEED_W, FEED_H = 320, 240
local STRIP_COLS = 17

local function Make()
	if (big) then
		return
	end

	-- the whole of the big tube's glass, under the bay's frame as well (else the model's own picture shows
	-- round it); its margins keep the grid where the frame leaves it seen
	big = display.New({name = "MonitorBay", kind = "crt", tint = "white", cols = 48, rows = 22,
		width = 1024, height = 908, marginX = 80, marginY = 100})
	strip = display.New({name = "MonitorBayStrip", kind = "vfd", tint = "white", cols = STRIP_COLS, rows = 1})

	-- labelRow and valueRow are the bottom rows of what a tube counts and of its count
	small.tall = display.New({name = "MonitorBayTall", kind = "crt", tint = "white", cols = 12, rows = 17,
		width = 320, height = 656, marginX = 48, marginY = 40, glow = 4, light = 0,
		labelRow = 6, valueRow = 13, valueScale = 5})
	small.long = display.New({name = "MonitorBayLong", kind = "crt", tint = "white", cols = 12, rows = 23,
		width = 320, height = 864, marginX = 48, marginY = 40, glow = 4, light = 0,
		labelRow = 9, valueRow = 17, valueScale = 5})
	small.square = display.New({name = "MonitorBaySquare", kind = "crt", tint = "white", cols = 12, rows = 7,
		width = 384, height = 384, marginX = 58, marginY = 40, glow = 4, light = 0,
		labelRow = 3, valueRow = 6, valueScale = 3})

	-- each feed a picture the big tube shows greyed, in its own white
	for i = 1, 4 do
		feeds[i] = {picture = display.Picture(GetRenderTarget("ixMonitorBayFeed" .. i, FEED_W, FEED_H))}
	end

	bay.Made(small)
end

local function Clock(format)
	return ix.date and ix.date.GetFormatted and ix.date.GetFormatted(format) or os.date(format)
end

--- The Helix area a thing stands in, by its id in capitals, or nil.
local function Place(entity)
	local position = entity:GetPos()

	for id, area in pairs(ix.area and ix.area.stored or {}) do
		if (area.startPosition and area.endPosition) then
			local mins, maxs = Vector(area.startPosition), Vector(area.endPosition)

			OrderVectors(mins, maxs)

			if (position:WithinAABox(mins, maxs)) then
				return string.upper(id)
			end
		end
	end
end

-- A machine's name in the log: where it stands (cut to six) and its number among its kind.
local function Label(entity, prefix, index)
	return string.format("%s %02d", (Place(entity) or prefix):sub(1, 6), index)
end

-- ------------------------------------------------------------------ the city, as the watch post sees it

-- The regime's cameras, by model, and where each one's lens is: the ceiling camera (npc_combine_camera) has an
-- "eyes" attachment that turns with it; the wall camera on its arm is fixed, its lens at the arm's end and
-- tipped down.
local CAMERA_MODELS = {
	["models/combine_camera/combine_camera.mdl"] = "eyes",
	["models/props_combine/combinecamera001.mdl"] = {Vector(22, 1.7, -14), Angle(24, 0, 0)},
}

-- What the city's machines are doing, looked at once a second, and a log of each change.
local city = {locks = {}, fields = {}, rations = {}, cameras = 0, units = 0, citizens = 0, unitNames = {},
	events = {}, writes = 0, issued = 0, crawl = "NO CHANGES LOGGED   ", crawlAt = 0, crawled = -1}
local known = {}
local FIELD_MODES = {"OFF", "CARDS", "UNITS"}

local function Event(text)
	table.insert(city.events, 1, Clock("%H:%M") .. " " .. text)
	city.events[25] = nil
	city.writes = city.writes + 1
end

-- What the strip under the roof crawls: the newest changes first, then each machine as it stands and who's
-- on duty. A new change starts it again from the front.
local function Crawl()
	local parts = {}

	for i = 1, math.min(#city.events, 6) do
		parts[#parts + 1] = city.events[i]
	end

	if (#parts == 0) then
		parts[1] = "NO CHANGES LOGGED"
	end

	for _, list in ipairs({city.locks, city.fields, city.rations}) do
		for _, machine in ipairs(list) do
			parts[#parts + 1] = machine.label .. " " .. machine.state
		end
	end

	if (#city.unitNames > 0) then
		parts[#parts + 1] = "ON DUTY " .. string.upper(table.concat(city.unitNames, ", "))
	end

	local text = table.concat(parts, "   ") .. "   +++   "

	if (city.writes != city.crawled) then
		city.crawled, city.crawlAt = city.writes, RealTime()
	end

	city.crawl = text
end

local function Look()
	local seen = {}

	city.locks, city.fields, city.rations = {}, {}, {}

	for i, lock in ipairs(ents.FindByClass("ix_combinelock")) do
		local label = Label(lock, "LOCK", i)
		local state = lock:GetDisplayError() and "REFUSED" or (lock:GetLocked() and "SHUT" or "OPEN")

		city.locks[#city.locks + 1] = {label = label, state = state}
		seen[lock] = state

		if (known[lock] and known[lock] != state) then
			Event(label .. " " .. state)
		end
	end

	for i, field in ipairs(ents.FindByClass("ix_forcefield")) do
		local label, state = Label(field, "FIELD", i), FIELD_MODES[field:GetMode()] or "?"

		city.fields[#city.fields + 1] = {label = label, state = state}
		seen[field] = state

		if (known[field] and known[field] != state) then
			Event(label .. " " .. state)
		end
	end

	for i, dispenser in ipairs(ents.FindByClass("ix_rationdispenser")) do
		local displays = dispenser.Displays or {}
		local shown = dispenser:GetEnabled() and displays[dispenser:GetDisplay()] or displays[6]
		local label, state = Label(dispenser, "RATION", i), shown and shown[1] or "?"

		city.rations[#city.rations + 1] = {label = label, state = state}
		seen[dispenser] = state

		if (known[dispenser] and known[dispenser] != state and state == "DISPENSING") then
			city.issued = city.issued + 1
			Event(label .. " RATION")
		end
	end

	city.cameras = 0

	for model in pairs(CAMERA_MODELS) do
		city.cameras = city.cameras + #ents.FindByModel(model)
	end

	city.units, city.citizens, city.unitNames = 0, 0, {}

	for _, client in ipairs(player.GetAll()) do
		if (client:GetCharacter()) then
			if (client:IsCombine()) then
				city.units = city.units + 1
				city.unitNames[#city.unitNames + 1] = client:Name()
			else
				city.citizens = city.citizens + 1
			end
		end
	end

	known = seen
	Crawl()
end

-- The watch post keeps its log whether anyone is at the bay or not.
timer.Create("ixMonitorBayLook", 1, 0, Look)

-- ------------------------------------------------------------------ the camera feeds

local cameras, camerasAt = {}, 0
local seenAt, watched, bFeedsChanged = 0, nil, false

-- Each feed is a fresh picture ten times a second, as a watch post's would be: the four take turns, one every
-- fortieth of a second, whatever the frame rate.
local FEED_RATE = 10
local feedSlot = 0

local function CameraName(camera)
	return Place(camera) or "SECTOR"
end

local function Eye(camera)
	local lens = CAMERA_MODELS[camera:GetModel()]

	if (istable(lens)) then
		return camera:LocalToWorld(lens[1]), camera:LocalToWorldAngles(lens[2])
	end

	local attachment = camera:LookupAttachment(lens or "eyes")
	local point = attachment and attachment > 0 and camera:GetAttachment(attachment)

	-- a ceiling camera hangs from its mount: its eye is the right way round only once its roll is taken out
	if (point) then
		return point.Pos + point.Ang:Forward() * 4, Angle(point.Ang.p, point.Ang.y, 0)
	end

	return camera:GetPos() + camera:GetForward() * 8, camera:GetAngles()
end

local view = {x = 0, y = 0, w = FEED_W, h = FEED_H, fov = 80, aspectratio = FEED_W / FEED_H, drawviewmodel = false,
	drawhud = false, drawviewer = true, dopostprocess = false, drawmonitors = false}

local function Film(i)
	local camera, feed = cameras[i], feeds[i]

	if (!IsValid(camera)) then
		camerasAt = 0
		return
	end

	view.origin, view.angles = Eye(camera)

	display.capturing = true
	render.PushRenderTarget(feed.picture.texture)
		render.RenderView(view)
	render.PopRenderTarget()
	display.capturing = false

	big:Ready(feed.picture)

	feed.camera = camera
	bFeedsChanged = true
end

-- The feeds run only while a bay's glass is being looked at.
hook.Add("PreRender", "ixMonitorBayFeeds", function()
	if (!IsValid(watched) or RealTime() - seenAt > 0.3) then
		return
	end

	local now = RealTime()

	if (now > camerasAt) then
		local origin = watched:GetPos()

		camerasAt = now + 2
		cameras = {}

		for model in pairs(CAMERA_MODELS) do
			table.Add(cameras, ents.FindByModel(model))
		end

		table.sort(cameras, function(a, b)
			return a:GetPos():DistToSqr(origin) < b:GetPos():DistToSqr(origin)
		end)
	end

	local count = math.min(#cameras, 4)

	if (count == 0) then
		return
	end

	-- the turns due since the last frame: at most one round, so a look back after a while brings each up to date
	local slot = math.floor(now * FEED_RATE * 4)

	feedSlot = math.max(feedSlot, slot - 4)

	for turn = feedSlot + 1, slot do
		local i = turn % 4 + 1

		if (i <= count) then
			Film(i)
		end
	end

	feedSlot = slot
end)

-- ------------------------------------------------------------------ the big tube

-- where feed i sits on the big tube: 22 columns by 9 rows under its caption
local function FeedCell(i)
	return (i % 2 == 1) and 2 or 26, i <= 2 and 3 or 13
end

local function ComposeBig()
	local grid = display.Grid(48, 22)

	grid:Text(2, 1, "OVERWATCH   SECTOR WATCH")
	grid:Right(1, Clock("%H:%M:%S"))
	grid:Bar(1, display.INVERSE)

	for i = 1, 4 do
		local column, row = FeedCell(i)
		local camera = cameras[i]

		if (IsValid(camera)) then
			grid:Text(column, row - 1, string.format("CAM %02d %s", i, CameraName(camera)):sub(1, 18), display.BRIGHT)
			grid:Text(column + 19, row - 1, "REC", RealTime() % 2 < 1 and display.ALERT or display.DIM)
		else
			grid:Text(column, row - 1, string.format("CAM %02d", i), display.DIM)
			grid:Text(column + 6, row + 4, "NO SIGNAL", display.DIM)
		end
	end

	grid:Text(2, 22, string.format("%d CAMERAS   %d UNITS ON DUTY   %d LOGGED", #cameras, city.units, city.writes),
		display.DIM)

	return grid
end

local function DrawFeeds(made)
	for i = 1, 4 do
		local feed = feeds[i]

		if (IsValid(cameras[i]) and feed.camera == cameras[i]) then
			local column, row = FeedCell(i)
			local x, y = made.marginX + (column - 1) * made.cellW, made.marginY + (row - 1) * made.cellH
			local w, h = 22 * made.cellW, 9 * made.cellH

			made:DrawPicture(feed.picture, x, y, w, h, display.BRIGHT)
			surface.SetDrawColor(made.palette[display.DIM])
			surface.DrawOutlinedRect(x - 3, y - 3, w + 6, h + 6, 2)
		end
	end
end

-- ------------------------------------------------------------------ the strip under the roof

local CRAWL_STEP = 0.18

local function ComposeStrip()
	local grid = display.Grid(STRIP_COLS, 1)
	local text = city.crawl
	local offset = math.floor((RealTime() - city.crawlAt) / CRAWL_STEP) % #text

	grid:Text(1, 1, (text .. text .. text):sub(offset + 1, offset + STRIP_COLS), display.BRIGHT)

	return grid
end

-- ------------------------------------------------------------------ the small tubes

-- A small tube's screen: what it counts, then the count, each centred and as large as it fits.
local function Value(made, label, value, style)
	local grid = display.Grid(made.cols, made.rows)

	grid:Big(made.labelRow, label, display.NORMAL, 2)
	grid:Big(made.valueRow, value, style or display.BRIGHT, made.valueScale)

	return grid
end

-- how many of these machines are in a state, of how many, or a dash with none
local function Of(machines, state)
	if (#machines == 0) then
		return "--"
	end

	local count = 0

	for _, machine in ipairs(machines) do
		count = count + ((machine.state == state or (state == "UP" and machine.state != "OFF")) and 1 or 0)
	end

	return count .. "/" .. #machines
end

local SMALL = {
	clock = function(made)
		local grid = display.Grid(made.cols, made.rows)

		grid:Big(4, "TIME", display.NORMAL, 2)
		grid:Big(9, Clock("%H"), display.BRIGHT, 4)
		grid:Big(14, Clock("%M"), display.BRIGHT, 4)

		return grid
	end,
	units = function(made)
		return Value(made, "UNITS", city.units)
	end,
	citizens = function(made)
		return Value(made, "CIVS", city.citizens)
	end,
	events = function(made)
		return Value(made, "LOG", city.writes)
	end,
	fields = function(made)
		return Value(made, "FIELDS", Of(city.fields, "UP"))
	end,
	locks = function(made)
		local refused = false

		for _, lock in ipairs(city.locks) do
			refused = refused or lock.state == "REFUSED"
		end

		return Value(made, "LOCKS", Of(city.locks, "SHUT"), refused and display.ALERT or nil)
	end,
	rations = function(made)
		return Value(made, "RATION", city.issued)
	end,
	signal = function(made)
		local live = 0

		for i = 1, 4 do
			live = live + (IsValid(cameras[i]) and 1 or 0)
		end

		return Value(made, "FEEDS", live .. "/4")
	end,
	cameras = function(made)
		return Value(made, "CAMS", city.cameras)
	end,
	sector = function(made, entity)
		return Value(made, "AREA", Place(entity) or "--")
	end,
	standby = function(made)
		local grid = display.Grid(made.cols, made.rows)

		grid:Center(math.floor(made.rows / 2) + 1, "STANDBY", display.DIM)

		return grid
	end,
}

-- The bay's small tubes (model space, from its mesh), which display each is and what it shows.
local SMALL_SCREENS = {
	{made = "tall", show = "clock", corners = {Vector(-0.42, -56.04, 50.80), Vector(-4.50, -40.81, 50.80),
		Vector(-4.50, -40.81, 23.76), Vector(-0.42, -56.04, 23.76)}},
	{made = "tall", show = "units", corners = {Vector(-0.42, -56.04, 17.71), Vector(-4.50, -40.81, 17.71),
		Vector(-4.50, -40.81, -9.24), Vector(-0.42, -56.04, -9.24)}},
	{made = "tall", show = "citizens", corners = {Vector(-0.42, -56.04, -13.29), Vector(-4.50, -40.81, -13.29),
		Vector(-4.50, -40.81, -45.72), Vector(-0.42, -56.04, -45.72)}},
	{made = "square", show = "signal", corners = {Vector(11.68, -78.41, 36.52), Vector(1.53, -60.83, 36.52),
		Vector(1.53, -60.83, 16.16), Vector(11.68, -78.41, 16.16)}},
	{made = "long", show = "events", corners = {Vector(10.28, -76.86, 11.76), Vector(2.40, -63.20, 11.76),
		Vector(2.40, -63.20, -29.93), Vector(10.28, -76.86, -29.93)}},
	{made = "tall", show = "fields", corners = {Vector(26.23, -95.38, 16.71), Vector(15.08, -84.23, 16.71),
		Vector(15.08, -84.23, -15.72), Vector(26.23, -95.38, -15.72)}},
	{made = "square", show = "sector", corners = {Vector(-5.18, 45.06, 44.12), Vector(0.08, 64.67, 44.12),
		Vector(0.08, 64.67, 23.76), Vector(-5.18, 45.06, 23.76)}},
	{made = "long", show = "locks", corners = {Vector(-5.45, 44.06, 17.71), Vector(0.52, 66.34, 17.71),
		Vector(0.52, 66.34, -48.77), Vector(-5.45, 44.06, -48.77)}},
	{made = "long", show = "rations", corners = {Vector(4.14, 72.61, 33.28), Vector(12.03, 86.27, 33.28),
		Vector(12.03, 86.27, -8.40), Vector(4.14, 72.61, -8.40)}},
	{made = "square", show = "cameras", corners = {Vector(3.27, 70.24, -12.81), Vector(13.42, 87.82, -12.81),
		Vector(13.42, 87.82, -33.17), Vector(3.27, 70.24, -33.17)}},
	{made = "tall", show = "standby", corners = {Vector(15.19, 93.79, 29.65), Vector(24.71, 106.36, 29.65),
		Vector(24.71, 106.36, -2.78), Vector(15.19, 93.79, -2.78)}},
	{made = "tall", show = "standby", corners = {Vector(16.76, 95.51, -9.24), Vector(26.27, 108.08, -9.24),
		Vector(26.27, 108.08, -32.87), Vector(16.76, 95.51, -32.87)}},
	{made = "tall", show = "standby", corners = {Vector(26.16, 114.68, 12.15), Vector(35.68, 127.25, 12.15),
		Vector(35.68, 127.25, -20.28), Vector(26.16, 114.68, -20.28)}},
}

-- each small tube's display and what composes its screen, once the displays are made
function bay.Made(made)
	for i, screen in ipairs(SMALL_SCREENS) do
		local shape = made[screen.made]

		screen.suffix = "_" .. i
		screen.display = shape
		screen.compose = function(shown)
			return SMALL[screen.show](shape, shown)
		end
	end
end

-- the big tube's glass, all of it (model space, from its mesh), the strip's under the roof, and where the big
-- tube's light comes from: a hand in front of its middle
local BIG_GLASS = {Vector(-4.13, -30.64, 34.71), Vector(-4.13, 37.70, 34.71), Vector(-4.13, 37.70, -25.84),
	Vector(-4.13, -30.64, -25.84)}
local STRIP_GLASS = {Vector(21.07, -18.90, 39.33), Vector(21.07, 26.81, 39.33), Vector(18.44, 26.81, 35.42),
	Vector(18.44, -18.90, 35.42)}
local GLOW = Vector(5.87, 3.53, 4.44)

-- ------------------------------------------------------------------ drawing a bay

--- Draws a bay's model (from its Draw): lit by the world, and by its big tube, which lights nothing else.
function bay.DrawModel(entity)
	Make()
	big:DrawLit(entity, entity:LocalToWorld(GLOW))
end

--- Draws a bay's tubes over its glass (from its DrawTranslucent).
function bay.Draw(entity)
	Make()

	entity.ixScreenKey = entity.ixScreenKey or ("ixMonitorBay" .. entity:EntIndex())

	local tl, _, out = big:Show(entity.ixScreenKey, entity, BIG_GLASS, ComposeBig, 0.5, DrawFeeds, bFeedsChanged)

	bFeedsChanged = false

	-- the feeds run while someone can see the glass: not from behind it, and not from one of the cameras
	-- (that would keep them going with no one looking)
	if (tl and !display.capturing and (EyePos() - tl):Dot(out) > 0) then
		seenAt, watched = RealTime(), entity
	end

	strip:Show(entity.ixScreenKey .. "_strip", entity, STRIP_GLASS, ComposeStrip, CRAWL_STEP / 3)

	for _, screen in ipairs(SMALL_SCREENS) do
		screen.display:Show(entity.ixScreenKey .. screen.suffix, entity, screen.corners, screen.compose, 1)
	end
end
