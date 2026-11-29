-- A console's screen: a grid of characters with a style for each, composed on the server, sent as text with
-- style bytes, and painted on the client. Adapted from Oebelysk's terminal screen (#73).
ix.datanet = ix.datanet or {}

local datanet = ix.datanet

local SCREEN = {}
SCREEN.__index = SCREEN

datanet.screenMeta = SCREEN

function datanet.NewScreen()
	local cols, rows = datanet.COLS, datanet.ROWS
	local screen = setmetatable({chars = {}, styles = {}}, SCREEN)

	for y = 1, rows do
		screen.chars[y], screen.styles[y] = {}, {}

		for x = 1, cols do
			screen.chars[y][x], screen.styles[y][x] = " ", datanet.STYLE_NORMAL
		end
	end

	return screen
end

--- Writes text from column x of row y (both from 1), clipped at the edges.
function SCREEN:Text(x, y, text, style)
	local row, styles = self.chars[y], self.styles[y]

	if (!row) then
		return
	end

	text = tostring(text)
	style = style or datanet.STYLE_NORMAL

	for i = 1, #text do
		local column = x + i - 1

		if (column >= 1 and column <= datanet.COLS) then
			row[column] = text:sub(i, i)
			styles[column] = style
		end
	end
end

--- Writes text so it ends `margin` columns (default 1) from the right edge.
function SCREEN:Right(y, text, style, margin)
	self:Text(datanet.COLS - (margin or 1) - #tostring(text) + 1, y, text, style)
end

function SCREEN:Center(y, text, style)
	self:Text(math.floor((datanet.COLS - #tostring(text)) / 2) + 1, y, text, style)
end

--- Gives a whole row a style (a bar), keeping its text.
function SCREEN:Bar(y, style)
	if (!self.styles[y]) then
		return
	end

	for x = 1, datanet.COLS do
		self.styles[y][x] = style
	end
end

function SCREEN:Cursor(x, y)
	self.cursorX, self.cursorY = x, y
end

--- A row's text, for whoever reads a screen as text (checks, the harness).
function SCREEN:Row(y)
	return table.concat(self.chars[y] or {})
end

--- The screen as it's sent: rows joined by newlines, with a style byte (1 + style) wherever the style changes,
--- then the cursor.
function SCREEN:Encode()
	local rows = {}

	for y = 1, datanet.ROWS do
		local out, current = {}, -1

		for x = 1, datanet.COLS do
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

--- Rows of runs {column, text, style} from a screen's encoded text.
function datanet.DecodeScreen(text)
	local rows = {}

	for line in (text .. "\n"):gmatch("(.-)\n") do
		local spans, style, run = {}, datanet.STYLE_NORMAL, {}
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

--- A screen's encoded text as plain rows, the style bytes dropped.
function datanet.ScreenText(text)
	local rows = {}

	for line in (text .. "\n"):gmatch("(.-)\n") do
		rows[#rows + 1] = (line:gsub("[\1-\6]", ""))
	end

	return rows
end
