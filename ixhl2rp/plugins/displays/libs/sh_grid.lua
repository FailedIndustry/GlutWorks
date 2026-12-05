ix.display = ix.display or {}

local display = ix.display

-- What a screen shows: a grid of characters, each with a style. The server composes a grid and sends it
-- encoded (rows joined by newlines, a style byte 1 + style wherever the style changes, a scale byte 16 +
-- scale wherever the scale does); the client decodes it into rows of runs and paints them (cl_display.lua).
-- A device that knows its content on the client composes a grid there and takes its runs directly.
--
-- A run's scale draws its letters that many cells wide and high: a scaled run written from column x has its
-- letter i drawn from column x + (i - 1) * scale, and the row it's written on is its bottom row. A scaled
-- run is the only thing on its rows (GRID:Big writes one).
display.NORMAL = 0
display.BRIGHT = 1
display.DIM = 2
display.INVERSE = 3
display.ALERT = 4
display.ALERT_INVERSE = 5

local GRID = {}
GRID.__index = GRID

--- A blank grid of `cols` by `rows` characters.
function display.Grid(cols, rows)
	local grid = setmetatable({cols = cols, rows = rows, chars = {}, styles = {}, scales = {}}, GRID)

	for y = 1, rows do
		grid.chars[y], grid.styles[y], grid.scales[y] = {}, {}, {}

		for x = 1, cols do
			grid.chars[y][x], grid.styles[y][x], grid.scales[y][x] = " ", display.NORMAL, 1
		end
	end

	return grid
end

display.MAX_SCALE = 8 -- the scale bytes run 17 to 24

--- Writes text from column x of row y (both from 1), clipped at the edge; `scale` (1 to MAX_SCALE, default 1)
--- as above.
function GRID:Text(x, y, text, style, scale)
	local row, styles, scales = self.chars[y], self.styles[y], self.scales[y]

	if (!row) then
		return
	end

	text = tostring(text)
	style = style or display.NORMAL
	scale = math.Clamp(math.floor(scale or 1), 1, display.MAX_SCALE)

	for i = 1, #text do
		local column = x + i - 1

		if (column >= 1 and column <= self.cols) then
			row[column] = text:sub(i, i)
			styles[column] = style
			scales[column] = scale
		end
	end
end

--- Writes text as large as it fits (up to `scale` cells a letter), centred across the grid, its bottom on
--- row y. Returns the scale it took.
function GRID:Big(y, text, style, scale)
	text = tostring(text)
	scale = math.max(1, math.min(scale or 4, display.MAX_SCALE, math.floor(self.cols / math.max(#text, 1)), y))

	self:Text(math.floor((self.cols - #text * scale) / 2) + 1, y, text, style, scale)

	return scale
end

function GRID:Right(y, text, style, margin)
	self:Text(self.cols - (margin or 1) - #tostring(text) + 1, y, text, style)
end

function GRID:Center(y, text, style)
	self:Text(math.floor((self.cols - #tostring(text)) / 2) + 1, y, text, style)
end

--- Gives a whole row a style (a bar), keeping its text.
function GRID:Bar(y, style)
	for x = 1, self.cols do
		self.styles[y][x] = style
	end
end

function GRID:Cursor(x, y)
	self.cursorX, self.cursorY = x, y
end

--- The grid as it's sent: rows joined by newlines, with a style byte (1 + style) wherever the style
-- changes and a scale byte (16 + scale) wherever the scale does, then the cursor.
function GRID:Encode()
	local rows = {}

	for y = 1, self.rows do
		local out, current, currentScale = {}, -1, 1

		for x = 1, self.cols do
			local style, scale = self.styles[y][x], self.scales[y][x]

			if (scale != currentScale) then
				out[#out + 1] = string.char(16 + scale)
				currentScale = scale
			end

			if (style != current) then
				out[#out + 1] = string.char(1 + style)
				current = style
			end

			out[#out + 1] = self.chars[y][x]
		end

		rows[y] = table.concat(out)
	end

	return table.concat(rows, "\n"), self.cursorX or 0, self.cursorY or 0
end

--- The grid as rows of runs {column, text, style[, scale]}, as a client paints them (Decode gives the same
-- from the encoded text). A style here may be any key of the display's palette, not only the six that encode.
function GRID:Runs()
	local rows = {}

	for y = 1, self.rows do
		local spans, run, style, scale, start = {}, {}, nil, 1, 1

		for x = 1, self.cols + 1 do
			local current, currentScale = self.styles[y][x], self.scales[y][x]

			if (x > self.cols or current != style or currentScale != scale) then
				if (#run > 0) then
					spans[#spans + 1] = {column = start, text = table.concat(run), style = style,
						scale = scale > 1 and scale or nil}
				end

				run, style, scale, start = {}, current, currentScale or 1, x
			end

			if (x <= self.cols) then
				run[#run + 1] = self.chars[y][x]
			end
		end

		rows[y] = spans
	end

	return rows
end

--- Rows of runs {column, text, style} from encoded text (GRID:Encode's first value).
function display.Decode(text)
	local rows = {}

	for line in (text .. "\n"):gmatch("(.-)\n") do
		local spans, style, scale, run = {}, display.NORMAL, 1, {}
		local column, start = 1, 1

		for i = 1, #line do
			local byte = line:byte(i)

			if ((byte >= 1 and byte <= 6) or (byte >= 17 and byte <= 16 + display.MAX_SCALE)) then
				if (#run > 0) then
					spans[#spans + 1] = {column = start, text = table.concat(run), style = style,
						scale = scale > 1 and scale or nil}
					run = {}
				end

				if (byte <= 6) then
					style = byte - 1
				else
					scale = byte - 16
				end

				start = column
			else
				run[#run + 1] = string.char(byte)
				column = column + 1
			end
		end

		if (#run > 0) then
			spans[#spans + 1] = {column = start, text = table.concat(run), style = style,
				scale = scale > 1 and scale or nil}
		end

		rows[#rows + 1] = spans
	end

	return rows
end
