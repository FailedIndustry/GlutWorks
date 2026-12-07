-- Displays (ix.display): a grid sent encoded comes back as the runs its client would paint, scaled runs included.

local function Same(a, b)
	if (#a != #b) then
		return false
	end

	for y = 1, #a do
		if (#a[y] != #b[y]) then
			return false
		end

		for i, span in ipairs(a[y]) do
			local other = b[y][i]

			if (span.column != other.column or span.text != other.text or span.style != other.style
				or span.scale != other.scale) then
				return false
			end
		end
	end

	return true
end

local function Show(rows)
	local out = {}

	for y, spans in ipairs(rows) do
		for _, span in ipairs(spans) do
			out[#out + 1] = string.format("%d:%d %q s%d x%s", y, span.column, span.text, span.style, span.scale or 1)
		end
	end

	return table.concat(out, ", ")
end

GWH.Check("displays: a grid with large counts encodes and decodes to the runs it paints", function(fail)
	local display = ix.display

	if (!display or !display.Grid) then
		return fail("ix.display.Grid is missing")
	end

	local grid = display.Grid(12, 10)

	grid:Text(2, 1, "LOCKS", display.DIM)
	local taken = grid:Big(6, "42", display.BRIGHT, 4)
	grid:Text(1, 10, "AB", display.ALERT)

	if (taken != 4) then
		fail("Big took scale " .. tostring(taken) .. " for two letters on 12 columns, not 4")
	end

	local runs = grid:Runs()
	local decoded = display.Decode((grid:Encode()))

	if (!Same(runs, decoded)) then
		fail("decoded runs differ: painted " .. Show(runs) .. "; decoded " .. Show(decoded))
	end

	local big

	for _, span in ipairs(runs[6]) do
		if (span.text:find("%S")) then
			big = span
		end
	end

	if (!big or big.text != "42" or big.scale != 4 or big.column != 3 or big.style != display.BRIGHT) then
		fail("the count is not one run of scale 4 centred at column 3: " .. Show({runs[6]}))
	end

	if (runs[1][1].scale != nil or runs[10][1].scale != nil) then
		fail("an unscaled run carries a scale")
	end

	-- a scale past what the encoding carries is held at the largest it does, and still round-trips
	local wide = display.Grid(40, 10)

	wide:Text(1, 10, "X", display.NORMAL, 30)

	if (wide:Runs()[10][1].scale != display.MAX_SCALE) then
		fail("scale 30 was not held at " .. display.MAX_SCALE)
	end

	if (!Same(wide:Runs(), display.Decode((wide:Encode())))) then
		fail("the largest scale does not round-trip")
	end
end)
