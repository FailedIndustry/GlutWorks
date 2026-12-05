ix.display = ix.display or {}

local display = ix.display

-- What a screen shows: a grid of characters, each with a style. The server composes a grid and sends it
-- encoded (rows joined by newlines, a style byte 1 + style wherever the style changes); the client decodes
-- it into rows of runs and paints them (cl_display.lua). A device that knows its content on the client
-- composes a grid there and takes its runs directly.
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
	local grid = setmetatable({cols = cols, rows = rows, chars = {}, styles = {}}, GRID)

	for y = 1, rows do
		grid.chars[y], grid.styles[y] = {}, {}

		for x = 1, cols do
			grid.chars[y][x], grid.styles[y][x] = " ", display.NORMAL
		end
	end

	return grid
end

--- Writes text from column x of row y (both from 1), clipped at the edge.
function GRID:Text(x, y, text, style)
	local row, styles = self.chars[y], self.styles[y]

	if (!row) then
		return
	end

	text = tostring(text)
	style = style or display.NORMAL

	for i = 1, #text do
		local column = x + i - 1

		if (column >= 1 and column <= self.cols) then
			row[column] = text:sub(i, i)
			styles[column] = style
		end
	end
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
-- changes, then the cursor.
function GRID:Encode()
	local rows = {}

	for y = 1, self.rows do
		local out, current = {}, -1

		for x = 1, self.cols do
			local style = self.styles[y][x]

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

--- The grid as rows of runs {column, text, style}, as a client paints them (Decode gives the same from the
-- encoded text). A style here may be any key of the display's palette, not only the six that encode.
function GRID:Runs()
	local rows = {}

	for y = 1, self.rows do
		local spans, run, style, start = {}, {}, nil, 1

		for x = 1, self.cols + 1 do
			local current = self.styles[y][x]

			if (x > self.cols or current != style) then
				if (#run > 0) then
					spans[#spans + 1] = {column = start, text = table.concat(run), style = style}
				end

				run, style, start = {}, current, x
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
		local spans, style, run = {}, display.NORMAL, {}
		local column, start = 1, 1

		for i = 1, #line do
			local byte = line:byte(i)

			if (byte >= 1 and byte <= 6) then
				if (#run > 0) then
					spans[#spans + 1] = {column = start, text = table.concat(run), style = style}
					run = {}
				end

				style, start = byte - 1, column
			else
				run[#run + 1] = string.char(byte)
				column = column + 1
			end
		end

		if (#run > 0) then
			spans[#spans + 1] = {column = start, text = table.concat(run), style = style}
		end

		rows[#rows + 1] = spans
	end

	return rows
end
