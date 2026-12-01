-- datanet layer 1: the screen grid, text helpers, cable lengths and segments.
Load("ixhl2rp/plugins/datanet/libs/sh_datanet.lua")
Load("ixhl2rp/plugins/datanet/libs/sh_graph.lua")
Load("ixhl2rp/plugins/datanet/libs/sh_grid.lua")

local datanet = ix.datanet

Test("a screen is the grid's size and starts blank", function()
	local screen = datanet.NewScreen()

	Expect("rows", #screen.chars, datanet.ROWS)
	Expect("columns", #screen.chars[1], datanet.COLS)
	Expect("blank row", screen:Row(5), string.rep(" ", datanet.COLS))
end)

Test("text is clipped at the edges, right and center align", function()
	local screen = datanet.NewScreen()

	screen:Text(60, 1, "ABCDEFGH")
	Expect("clipped", screen:Row(1):sub(60), "ABCDE")
	screen:Right(2, "END", nil, 1)
	Expect("right aligned", screen:Row(2):sub(-4), "END ")
	screen:Center(3, "MID")
	Expect("centred", screen:Row(3):sub(31, 33), "MID")
	screen:Text(0, 4, "XY")
	Expect("left edge", screen:Row(4):sub(1, 1), "Y")
end)

Test("a screen encodes with style bytes and decodes to the same runs", function()
	local screen = datanet.NewScreen()

	screen:Bar(1, datanet.STYLE_INVERSE)
	screen:Text(2, 1, "BAR", datanet.STYLE_INVERSE)
	screen:Text(5, 3, "ALERT", datanet.STYLE_ALERT)
	screen:Cursor(7, 9)

	local text, x, y = screen:Encode()

	Expect("cursor x", x, 7)
	Expect("cursor y", y, 9)

	local rows = datanet.DecodeScreen(text)

	Expect("decoded rows", #rows, datanet.ROWS)
	Expect("bar run style", rows[1][1].style, datanet.STYLE_INVERSE)
	Expect("bar run text", rows[1][1].text:sub(1, 4), " BAR")

	local found

	for _, span in ipairs(rows[3]) do
		if (span.style == datanet.STYLE_ALERT) then
			found = span
		end
	end

	ExpectTrue("alert run found", found)
	Expect("alert run column", found.column, 5)
	Expect("alert run text", found.text, "ALERT")

	local plain = datanet.ScreenText(text)

	Expect("plain row", plain[3]:sub(5, 9), "ALERT")
	Expect("plain width", #plain[1], datanet.COLS)
end)

Test("Clean keeps printable ASCII and stands in for the rest", function()
	Expect("ascii", datanet.Clean("Hello, World!"), "Hello, World!")
	Expect("tab and newline", datanet.Clean("a\tb\nc"), "a b c")
	Expect("one ? per multibyte character", datanet.Clean("caf\195\169!"), "caf?!")
	Expect("control byte", datanet.Clean("a\1b"), "a?b")
	Expect("length", datanet.Clean("abcdef", 3), "abc")
	Expect("nil", datanet.Clean(nil), "")
end)

Test("Wrap breaks at spaces and never loses a letter", function()
	local lines = datanet.Wrap("the quick brown fox jumps over the lazy dog", 12)

	for _, line in ipairs(lines) do
		ExpectTrue("line fits: " .. line, #line <= 12)
	end

	Expect("joined", table.concat(lines, " "), "the quick brown fox jumps over the lazy dog")

	local long = datanet.Wrap(string.rep("x", 30), 12)

	Expect("hard breaks", #long, 3)
	Expect("hard break total", #table.concat(long), 30)
end)

Test("cable meters count sag and ties, in tenths", function()
	local a, b = Vector(0, 0, 0), Vector(datanet.UNITS_PER_METER * 10, 0, 0)

	-- ten meters straight: 10 * 1.1 + 0.5 = 11.5
	Expect("ten meters", datanet.CableMeters(a, b), 11.5)
	Expect("touching", datanet.CableMeters(a, a), 0.5)
end)

Test("a link has one key whichever way round", function()
	Expect("key", datanet.LinkKey("T-1111", "J-2222"), datanet.LinkKey("J-2222", "T-1111"))
	Expect("sorted", datanet.LinkKey("T-1111", "J-2222"), "J-2222|T-1111")
end)

local function Set(...)
	local set = {}

	for _, id in ipairs({...}) do
		set[id] = true
	end

	return set
end

Test("segments follow links and are named by their smallest node", function()
	local nodes = Set("T-1", "J-2", "W-3", "W-4", "T-5")
	local links = {{a = "T-1", b = "J-2"}, {a = "J-2", b = "W-3"}, {a = "W-3", b = "W-4"}}
	local segmentOf, members = datanet.ComputeSegments(nodes, links)

	Expect("T-1 and W-4 together", segmentOf["T-1"], segmentOf["W-4"])
	Expect("named by smallest", segmentOf["W-4"], "J-2")
	Expect("lonely one alone", segmentOf["T-5"], "T-5")
	Expect("members", table.concat(members["J-2"], ","), "J-2,T-1,W-3,W-4")
end)

Test("a link to a node that isn't there joins nothing", function()
	local segmentOf = datanet.ComputeSegments(Set("T-1", "T-2"), {{a = "T-1", b = "X-9"}, {a = "X-9", b = "T-2"}})

	ExpectTrue("still apart", segmentOf["T-1"] ~= segmentOf["T-2"])
end)

Test("hops count links from a node", function()
	local nodes = Set("A", "B", "C", "D")
	local adjacency = datanet.Adjacency(nodes, {{a = "A", b = "B"}, {a = "B", b = "C"}, {a = "A", b = "C"}})
	local hops = datanet.Hops(adjacency, "A")

	Expect("self", hops.A, 0)
	Expect("B", hops.B, 1)
	Expect("C by the short way", hops.C, 1)
	Expect("D unreached", hops.D, nil)
end)

Test("changed nodes are those whose segment's members changed", function()
	local nodes = Set("A", "B", "C")
	local before, beforeMembers = datanet.ComputeSegments(nodes, {{a = "A", b = "B"}})
	local after, afterMembers = datanet.ComputeSegments(nodes, {{a = "A", b = "B"}, {a = "B", b = "C"}})
	local changed = datanet.ChangedNodes(before, beforeMembers, after, afterMembers)

	ExpectTrue("A changed (C joined it)", changed.A)
	ExpectTrue("C changed", changed.C)

	local same = datanet.ChangedNodes(after, afterMembers, after, afterMembers)

	ExpectTrue("nothing changed", next(same) == nil)

	local gone, goneMembers = datanet.ComputeSegments(Set("A", "B"), {{a = "A", b = "B"}})
	local left = datanet.ChangedNodes(after, afterMembers, gone, goneMembers)

	ExpectTrue("C went", left.C)
	ExpectTrue("A changed when C went", left.A)
end)
