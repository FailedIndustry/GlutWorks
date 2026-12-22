-- Runs one test file of the gamemode's pure libraries in plain LuaJIT, from the repository root:
--   luajit harness/tests/lua/run.lua harness/tests/lua/test_grid.lua
-- A test file calls Test(name, fn) and the expectations below; any failure makes the exit code 1.
package.path = "harness/tests/lua/?.lua;" .. package.path

require("shim")

local glua = require("glua")
local failures, count = 0, 0

--- Loads a gamemode file (GMod Lua) by its path from the repository root.
function Load(path)
	return glua.DoFile(path)
end

function Test(name, fn)
	count = count + 1

	local ok, err = xpcall(fn, debug.traceback)

	if (not ok) then
		failures = failures + 1
		io.stderr:write("FAIL " .. name .. "\n  " .. tostring(err):gsub("\n", "\n  ") .. "\n")
	else
		io.stdout:write("ok   " .. name .. "\n")
	end
end

local function Show(v)
	if (type(v) == "string") then
		return string.format("%q", v)
	end

	return tostring(v)
end

function Expect(label, actual, expected)
	if (actual ~= expected) then
		error(label .. ": expected " .. Show(expected) .. ", got " .. Show(actual), 2)
	end
end

function ExpectTrue(label, value)
	if (not value) then
		error(label .. ": expected true, got " .. Show(value), 2)
	end
end

local path = assert(arg[1], "usage: run.lua <test file>")

glua.DoFile(path)

io.stdout:write(string.format("%d of %d passed in %s\n", count - failures, count, path))
os.exit(failures == 0 and 0 or 1)
