-- Load only the descriptor in an empty environment. Game APIs run later, inside setup.
local source = io.read("*a")
assert(source:byte(1) ~= 27, "expected a Lua source file")
local chunk = assert(loadstring(source, "@tour"))
local tour = setfenv(chunk, {})()
assert(type(tour) == "table", "return a table with steps and optional setup")
assert(tour.setup == nil or type(tour.setup) == "function", "setup must be a function")
assert(type(tour.steps) == "table" and #tour.steps > 0, "steps must be a non-empty list")
for index, step in pairs(tour.steps) do
	assert(type(index) == "number" and index >= 1 and index <= #tour.steps and index % 1 == 0,
		"steps must be a list")
	assert(type(step) == "string" and step:find("%S"), "each step needs a player action or observation")
end
for index = 1, #tour.steps do assert(tour.steps[index], "missing step " .. index) end
