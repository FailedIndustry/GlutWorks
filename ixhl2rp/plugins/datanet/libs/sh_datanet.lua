-- The datanet's namespace and the constants every part of it shares. Libraries load before the plugin's own
-- file, so the namespace is made here.
ix.datanet = ix.datanet or {}

local datanet = ix.datanet

-- ------------------------------------------------------------------ the console's screen

-- A screen is a grid of characters, and the style of each: sent as text with a style byte (1 + style)
-- wherever the style changes.
datanet.COLS = 64
datanet.ROWS = 16

datanet.STYLE_NORMAL = 0
datanet.STYLE_BRIGHT = 1
datanet.STYLE_DIM = 2
datanet.STYLE_INVERSE = 3
datanet.STYLE_ALERT = 4
datanet.STYLE_ALERT_INVERSE = 5

-- Keys an operator's client sends.
datanet.KEY_UP = 1
datanet.KEY_DOWN = 2
datanet.KEY_ENTER = 3
datanet.KEY_BACK = 4
datanet.KEY_PAGEUP = 5
datanet.KEY_PAGEDOWN = 6
datanet.KEY_CHAR = 7
datanet.KEY_LEAVE = 8
datanet.KEY_DELETE = 9
-- Backspace held down: erases letters but never backs out of a page, so clearing a field by holding it stops
-- at the field.
datanet.KEY_ERASE = 10

-- The server takes `keyRate` key messages a second from a player and drops the rest; the client sends at most
-- `keySend`. Letters typed in between go together in one message of up to `keyLetters`; one key struck again in
-- between goes as one message pressing it up to `keyRun` times.
datanet.keyRate = 30
datanet.keySend = 20
datanet.keyLetters = 32
datanet.keyRun = 31

-- How near a player must be to read a screen, and to work one.
datanet.readRange = 360
datanet.workRange = 96

-- The four corners of each model's display, in model space: top left, top right, bottom right, bottom left as
-- seen from the front (measured from the model's display mesh, material combine_interface_disp, by Oebelysk).
datanet.screenModels = {
	["models/props_combine/combine_interface001.mdl"] = {
		Vector(-2.27, -9.77, 47.87), Vector(-2.27, 5.69, 47.87), Vector(3.40, 5.69, 42.79), Vector(3.40, -9.77, 42.79)
	},
}

-- ------------------------------------------------------------------ links

-- Hammer units in a meter, for cable: the cable spool is counted in meters.
datanet.UNITS_PER_METER = 52.49
-- The longest single cable, in meters, and what a run takes beyond the straight line: it sags, and it is tied
-- off at both ends.
datanet.cableMax = 30
datanet.cableSag = 1.1
datanet.cableTie = 0.5
-- What pulling a cable out gives back of it (the ends are cut off).
datanet.cableKept = 0.8
-- How long a run started at one device waits for its other end, in seconds.
datanet.runTimeout = 600
-- A cable being laid: how many points it may be clipped or wrapped at, how near the hand a clip must be (units),
-- and how far past the spool's end the hand may pull before the cable comes out of the port it started at (m).
datanet.runPointsMax = 48
datanet.clipReach = 96
datanet.runSnap = 1.5

-- What a device's lamp says.
datanet.LAMP_OFF = 0     -- off or broken: dark
datanet.LAMP_ALONE = 1   -- no link: slow red
datanet.LAMP_LINKED = 2  -- linked, nothing answers for it: amber
datanet.LAMP_SERVED = 3  -- a hub of its realm answers for it: steady blue

--- How long a route is, in units: the points it passes through, one after another.
function datanet.RouteLength(route)
	local length = 0

	for i = 2, #route do
		length = length + route[i - 1]:Distance(route[i])
	end

	return length
end

--- Meters of cable a route takes: its length along the points it was laid through, what it sags beyond that, and
--- what is tied off at both ends.
function datanet.RouteMeters(route)
	return math.ceil((datanet.RouteLength(route) / datanet.UNITS_PER_METER * datanet.cableSag + datanet.cableTie) * 10) / 10
end

--- Meters of cable a straight run between two points takes.
function datanet.CableMeters(a, b)
	return datanet.RouteMeters({a, b})
end

--- A cable's route: from one port, through the points it was laid through, to the other port.
function datanet.Route(from, points, to)
	local route = {from}

	for _, point in ipairs(points or {}) do
		route[#route + 1] = point
	end

	route[#route + 1] = to

	return route
end

--- The points a whole route hangs through: each stretch between two of its points sags on its own (CablePoints),
--- in pieces about two feet long, at least two and at most `most` (14) to a stretch.
function datanet.RoutePoints(route, most)
	local points = {route[1]}

	for i = 2, #route do
		local from, to = route[i - 1], route[i]
		local pieces = math.Clamp(math.ceil(from:Distance(to) / 24), 2, most or 14)
		local stretch = datanet.CablePoints(from, to, pieces)

		for j = 2, #stretch do
			points[#points + 1] = stretch[j]
		end
	end

	return points
end

--- How far a cable's middle hangs below the straight line between its ends.
function datanet.CableSag(from, to)
	return from:Distance(to) * 0.05
end

--- The points a cable hangs through, from one end to the other: a parabola sagging by CableSag. The client draws
--- these and the server cuts along them, so a shot at the cable you see is a shot at the cable.
function datanet.CablePoints(from, to, segments)
	local points = {}
	local sag = datanet.CableSag(from, to)

	for i = 0, segments do
		local t = i / segments

		local straight = from + (to - from) * t
		local point = straight - Vector(0, 0, sag * 4 * t * (1 - t))

		if (i > 0 and i < segments) then
			local floor = util.TraceLine({start = straight, endpos = point - Vector(0, 0, 1), mask = MASK_SOLID_BRUSHONLY})
			if (floor.Hit and !floor.StartSolid and floor.HitNormal.z > 0) then
				point.z = math.min(straight.z, floor.HitPos.z + 1)
			end
		end

		points[#points + 1] = point
	end

	return points
end

--- The key of a link between two node IDs, the same whichever way round they're given.
function datanet.LinkKey(a, b)
	if (a > b) then
		a, b = b, a
	end

	return a .. "|" .. b
end

-- ------------------------------------------------------------------ text

--- Text made fit for a screen: printable ASCII only (anything else becomes "?"), no longer than `length`.
function datanet.Clean(text, length)
	text = tostring(text or "")

	local out = {}

	for i = 1, #text do
		local code = text:byte(i)

		-- a multi-byte character becomes one "?": its continuation bytes are skipped
		if (code >= 32 and code <= 126) then
			out[#out + 1] = string.char(code)
		elseif (code == 9 or code == 10) then
			out[#out + 1] = " "
		elseif (code < 128 or code >= 192) then
			out[#out + 1] = "?"
		end

		if (length and #out >= length) then
			break
		end
	end

	return table.concat(out)
end

--- Wraps text to `width` columns, at spaces where it can. Returns the lines.
function datanet.Wrap(text, width)
	local lines = {}

	text = tostring(text or "")

	while (#text > width) do
		local cut = width

		for i = width + 1, math.floor(width * 0.6), -1 do
			if (text:sub(i, i) == " ") then
				cut = i - 1
				break
			end
		end

		lines[#lines + 1] = text:sub(1, cut)
		text = text:sub(cut + 1):gsub("^%s+", "")
	end

	lines[#lines + 1] = text

	return lines
end

--- A length in meters as a screen shows it: "12.4 M".
function datanet.FormatMeters(meters)
	return string.format("%.1f M", meters)
end
