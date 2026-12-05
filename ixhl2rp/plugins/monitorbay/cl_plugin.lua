ix.monitorBay = ix.monitorBay or {}

local bay = ix.monitorBay
local display = ix.display

-- ------------------------------------------------------------------ the displays

-- Overwatch's white-phosphor tubes: one big, and small ones on the bay's arms, tall and square. They're made
-- the first time a bay is drawn, once every plugin (displays among them) has loaded.
local big, tall, square
local feeds = {}
local FEED_W, FEED_H = 320, 240

local function Make()
	if (big) then
		return
	end

	big = display.New({name = "MonitorBay", kind = "crt", tint = "white", cols = 48, rows = 22,
		width = 1024, height = 784, marginX = 36, marginY = 30})
	tall = display.New({name = "MonitorBayTall", kind = "crt", tint = "white", cols = 9, rows = 14,
		width = 320, height = 768, marginX = 18, marginY = 24, glow = 4, light = 0})
	square = display.New({name = "MonitorBaySquare", kind = "crt", tint = "white", cols = 10, rows = 8,
		width = 384, height = 384, marginX = 18, marginY = 22, glow = 4, light = 0})

	-- each feed a picture the big tube shows greyed, in its own white
	for i = 1, 4 do
		feeds[i] = {picture = display.Picture(GetRenderTarget("ixMonitorBayFeed" .. i, FEED_W, FEED_H))}
	end

	bay.Made(tall, square)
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

-- A machine's name on a tube nine letters wide: where it stands (cut to six) and its number among its kind.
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
	events = {}, writes = 0}
local known = {}
local FIELD_MODES = {"OFF", "CARDS", "UNITS"}

local function Event(text)
	table.insert(city.events, 1, Clock("%H:%M") .. " " .. text)
	city.events[25] = nil
	city.writes = city.writes + 1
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
end

-- The watch post keeps its log whether anyone is at the bay or not.
timer.Create("ixMonitorBayLook", 1, 0, Look)

-- ------------------------------------------------------------------ the camera feeds

local cameras, camerasAt = {}, 0
local seenAt, watched, bFeedsChanged = 0, nil, false
local feedTurn = 0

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

-- One camera's picture a frame, in turn, while a bay's glass is being looked at: each of four feeds is a
-- quarter of the frame rate, as a watch post's feeds would be.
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

	if (#cameras == 0) then
		return
	end

	feedTurn = feedTurn % math.min(#cameras, 4) + 1

	local camera, feed = cameras[feedTurn], feeds[feedTurn]

	if (!IsValid(camera)) then
		camerasAt = 0
		return
	end

	local origin, angles = Eye(camera)

	display.capturing = true
	render.PushRenderTarget(feed.picture.texture)
		render.RenderView({
			origin = origin, angles = angles, x = 0, y = 0, w = FEED_W, h = FEED_H, fov = 80,
			aspectratio = FEED_W / FEED_H, drawviewmodel = false, drawhud = false, drawviewer = true,
			dopostprocess = false, drawmonitors = false,
		})
	render.PopRenderTarget()
	display.capturing = false

	big:Ready(feed.picture)

	feed.camera = camera
	bFeedsChanged = true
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

-- ------------------------------------------------------------------ the small tubes

-- A small tube's screen: a heading and lines under it.
local function Small(made, heading, lines, style)
	local grid = display.Grid(made.cols, made.rows)

	grid:Text(1, 1, heading)
	grid:Bar(1, display.INVERSE)

	for i, line in ipairs(lines) do
		grid:Text(1, i + 1, line, style)
	end

	return grid
end

local function List(entries, height)
	local lines = {}

	for i = 1, math.min(#entries, height) do
		lines[#lines + 1] = entries[i]
	end

	return lines
end

-- each machine on two lines: its label, then its state indented
local function Machines(machines, width)
	local lines = {}

	for _, machine in ipairs(machines) do
		lines[#lines + 1] = machine.label
		lines[#lines + 1] = " " .. machine.state:sub(1, width - 1)
	end

	return lines
end

local SMALL = {
	clock = function(made)
		return Small(made, "TIME", {"", Clock("%H:%M:%S"), Clock("%d.%m.%Y")}, display.BRIGHT)
	end,
	units = function(made)
		local lines = {string.format("%d ON DUTY", city.units), ""}

		for _, name in ipairs(city.unitNames) do
			lines[#lines + 1] = name:upper():sub(1, made.cols)
		end

		return Small(made, "UNITS", List(lines, made.rows - 1))
	end,
	citizens = function(made)
		return Small(made, "CITIZENS", {string.format("%d IN CITY", city.citizens), "",
			city.citizens > 0 and "MONITORED" or "NONE SEEN"})
	end,
	events = function(made)
		local lines = {}

		for _, event in ipairs(city.events) do
			lines[#lines + 1] = event:sub(1, 5)
			lines[#lines + 1] = " " .. event:sub(7, 6 + made.cols - 1)
		end

		return Small(made, "EVENTS", List(#lines > 0 and lines or {"NONE YET"}, made.rows - 1))
	end,
	fields = function(made)
		local lines = Machines(city.fields, made.cols)

		return Small(made, "FIELDS", List(#lines > 0 and lines or {"NONE"}, made.rows - 1))
	end,
	locks = function(made)
		local shut = 0

		for _, lock in ipairs(city.locks) do
			shut = shut + (lock.state == "SHUT" and 1 or 0)
		end

		local lines = {string.format("%d/%d SHUT", shut, #city.locks), ""}

		table.Add(lines, Machines(city.locks, made.cols))

		return Small(made, "LOCKS", List(lines, made.rows - 1))
	end,
	rations = function(made)
		local lines = Machines(city.rations, made.cols)

		return Small(made, "RATIONS", List(#lines > 0 and lines or {"NONE"}, made.rows - 1))
	end,
	signal = function(made)
		local lines = {}

		for i = 1, 4 do
			lines[#lines + 1] = string.format("CAM %02d %s", i, IsValid(cameras[i]) and "\127\127\127\127" or "----")
		end

		return Small(made, "SIGNAL", lines)
	end,
	cameras = function(made)
		return Small(made, "CAMERAS", {string.format("%d IN CITY", city.cameras)})
	end,
	sector = function(made, entity)
		return Small(made, "SECTOR", {CameraName(entity), "", string.format("%d PRESENT", city.units + city.citizens)})
	end,
	standby = function(made)
		local grid = display.Grid(made.cols, made.rows)

		grid:Center(math.floor(made.rows / 2), "STANDBY", display.DIM)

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
	{made = "tall", show = "events", corners = {Vector(10.28, -76.86, 11.76), Vector(2.40, -63.20, 11.76),
		Vector(2.40, -63.20, -29.93), Vector(10.28, -76.86, -29.93)}},
	{made = "tall", show = "fields", corners = {Vector(26.23, -95.38, 16.71), Vector(15.08, -84.23, 16.71),
		Vector(15.08, -84.23, -15.72), Vector(26.23, -95.38, -15.72)}},
	{made = "square", show = "sector", corners = {Vector(-5.18, 45.06, 44.12), Vector(0.08, 64.67, 44.12),
		Vector(0.08, 64.67, 23.76), Vector(-5.18, 45.06, 23.76)}},
	{made = "tall", show = "locks", corners = {Vector(-5.45, 44.06, 17.71), Vector(0.52, 66.34, 17.71),
		Vector(0.52, 66.34, -48.77), Vector(-5.45, 44.06, -48.77)}},
	{made = "tall", show = "rations", corners = {Vector(4.14, 72.61, 33.28), Vector(12.03, 86.27, 33.28),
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
function bay.Made(tallMade, squareMade)
	for i, screen in ipairs(SMALL_SCREENS) do
		local made = screen.made == "square" and squareMade or tallMade

		screen.suffix = "_" .. i
		screen.display = made
		screen.compose = function(shown)
			return SMALL[screen.show](made, shown)
		end
	end
end

-- the big tube's glass as far as the bay's frame lets it be seen (its mesh runs on behind the frame)
local BIG_GLASS = {Vector(-4.13, -28.8, 29.2), Vector(-4.13, 35.9, 29.2), Vector(-4.13, 35.9, -20.3),
	Vector(-4.13, -28.8, -20.3)}

-- ------------------------------------------------------------------ drawing a bay

--- Draws a bay's tubes over its glass (from its DrawTranslucent).
function bay.Draw(entity)
	Make()

	local index = entity:EntIndex()

	entity.ixScreenKey = entity.ixScreenKey or ("ixMonitorBay" .. index)

	local tl, br, out = big:Show(entity.ixScreenKey, entity, BIG_GLASS, ComposeBig, 0.5, DrawFeeds, bFeedsChanged)

	bFeedsChanged = false

	-- the feeds run while someone can see the glass: not from behind it, and not from one of the cameras
	-- (that would keep them going with no one looking)
	if (tl and !display.capturing and (EyePos() - tl):Dot(out) > 0) then
		seenAt, watched = RealTime(), entity
	end

	for _, screen in ipairs(SMALL_SCREENS) do
		screen.display:Show(entity.ixScreenKey .. screen.suffix, entity, screen.corners, screen.compose, 1)
	end

	if (tl) then
		big:Light(index + 4096, tl, br, out)
	end
end
