-- The departures booth's board: transit's amber lamps (plugins/displays, a board of lamps), over the booth's
-- own screen. It shows the time, the trains, and what to do, crawling along its bottom row.
local PLUGIN = PLUGIN

-- the booth's screen, on the top of its front, as far as its frame lets it be seen
local BOARD_GLASS = {Vector(67.3, -32, 88), Vector(67.3, 32, 88), Vector(67.3, 32, 76.5), Vector(67.3, -32, 76.5)}
local CRAWL = "SHOW YOUR PAPERS AT THE BOOTH.   THE TRAIN OUT LEAVES WHEN YOU BOARD IT.   "
local CRAWL_STEP = 0.15 -- seconds the crawl takes to move one letter

-- made the first time a board is drawn, once every plugin (displays among them) has loaded
local board

local function Clock(format)
	return ix.date and ix.date.GetFormatted and ix.date.GetFormatted(format) or os.date(format)
end

local function Compose()
	local display = ix.display
	local grid = display.Grid(32, 4)
	local start = math.floor(RealTime() / CRAWL_STEP) % #CRAWL
	local crawl = (CRAWL .. CRAWL):sub(start + 1, start + 32)

	grid:Text(1, 1, "DEPARTURES", display.BRIGHT)
	grid:Right(1, Clock("%H:%M"), display.BRIGHT, 0)
	grid:Text(1, 2, "OUTBOUND  ANY HOUR  PAPERS FIRST")
	grid:Text(1, 3, "INBOUND   ON ARRIVAL   PLATFORM")
	grid:Text(1, 4, crawl, display.DIM)

	return grid
end

--- Draws a departures booth's board (from its DrawTranslucent).
function PLUGIN:DrawDeparturesBoard(booth)
	if (!ix.display or !ix.display.New) then
		return
	end

	board = board or ix.display.New({name = "DeparturesBoard", kind = "matrix", tint = "amber", cols = 32, rows = 4})
	booth.ixBoardKey = booth.ixBoardKey or ("ixDeparturesBoard" .. booth:EntIndex())

	local tl, br, out = board:Show(booth.ixBoardKey, booth, BOARD_GLASS, Compose, CRAWL_STEP / 3)

	if (tl) then
		board:Light(booth:EntIndex() + 4096, tl, br, out)
	end
end
