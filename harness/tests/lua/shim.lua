-- The few Garry's Mod globals the gamemode's pure libraries use, for running them in plain LuaJIT. Only what
-- they need is here; anything else they touch is a mistake to find.
SERVER, CLIENT = true, false

function istable(v) return type(v) == "table" end
function isstring(v) return type(v) == "string" end
function isnumber(v) return type(v) == "number" end
function isfunction(v) return type(v) == "function" end
function isbool(v) return type(v) == "boolean" end

function IsValid(v)
	return v ~= nil and v ~= false and (type(v) ~= "table" or not v.IsValid or v:IsValid())
end

function math.Clamp(value, low, high)
	return math.min(math.max(value, low), high)
end

function math.Round(value, decimals)
	local mult = 10 ^ (decimals or 0)

	return math.floor(value * mult + 0.5) / mult
end

function table.Count(t)
	local count = 0

	for _ in pairs(t) do
		count = count + 1
	end

	return count
end

function table.IsEmpty(t)
	return next(t) == nil
end

function table.Copy(t, seen)
	if (type(t) ~= "table") then
		return t
	end

	seen = seen or {}

	if (seen[t]) then
		return seen[t]
	end

	local copy = {}

	seen[t] = copy

	for k, v in pairs(t) do
		copy[table.Copy(k, seen)] = table.Copy(v, seen)
	end

	return setmetatable(copy, getmetatable(t))
end

function table.HasValue(t, value)
	for _, v in pairs(t) do
		if (v == value) then
			return true
		end
	end

	return false
end

function table.GetKeys(t)
	local keys = {}

	for k in pairs(t) do
		keys[#keys + 1] = k
	end

	return keys
end

function string.Explode(separator, text)
	local parts, start = {}, 1

	while (true) do
		local i, j = text:find(separator, start, true)

		if (not i) then
			parts[#parts + 1] = text:sub(start)
			break
		end

		parts[#parts + 1] = text:sub(start, i - 1)
		start = j + 1
	end

	return parts
end

function string.TrimLeft(text)
	return (text:gsub("^%s+", ""))
end

-- ------------------------------------------------------------------ Vector

local VECTOR = {}
VECTOR.__index = VECTOR

function Vector(x, y, z)
	return setmetatable({x = x or 0, y = y or 0, z = z or 0}, VECTOR)
end

VECTOR.__add = function(a, b) return Vector(a.x + b.x, a.y + b.y, a.z + b.z) end
VECTOR.__sub = function(a, b) return Vector(a.x - b.x, a.y - b.y, a.z - b.z) end
VECTOR.__unm = function(a) return Vector(-a.x, -a.y, -a.z) end
VECTOR.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
VECTOR.__tostring = function(a) return string.format("%g %g %g", a.x, a.y, a.z) end

VECTOR.__mul = function(a, b)
	if (type(a) == "number") then
		a, b = b, a
	end

	return Vector(a.x * b, a.y * b, a.z * b)
end

VECTOR.__div = function(a, b) return Vector(a.x / b, a.y / b, a.z / b) end

function isvector(v) return getmetatable(v) == VECTOR end

function VECTOR:Dot(b) return self.x * b.x + self.y * b.y + self.z * b.z end
function VECTOR:Length() return math.sqrt(self:Dot(self)) end
function VECTOR:Distance(b) return (self - b):Length() end
function VECTOR:DistToSqr(b) local d = self - b return d:Dot(d) end

function VECTOR:Cross(b)
	return Vector(self.y * b.z - self.z * b.y, self.z * b.x - self.x * b.z, self.x * b.y - self.y * b.x)
end

function VECTOR:GetNormalized()
	local length = self:Length()

	return length > 0 and self / length or Vector()
end

function LerpVector(t, a, b)
	return a + (b - a) * t
end

-- ------------------------------------------------------------------ hooks and timers

hook = {handlers = {}}

function hook.Add(name, id, fn)
	hook.handlers[name] = hook.handlers[name] or {}
	hook.handlers[name][id] = fn
end

function hook.Remove(name, id)
	if (hook.handlers[name]) then
		hook.handlers[name][id] = nil
	end
end

function hook.Run(name, ...)
	for _, fn in pairs(hook.handlers[name] or {}) do
		local a, b, c = fn(...)

		if (a ~= nil) then
			return a, b, c
		end
	end
end

timer = {pending = {}, repeating = {}}

-- a timer that fires once waits in `pending` for timer.Flush; one that repeats is kept in `repeating`, for a test
-- to run by name (timer.Fire)
function timer.Create(name, delay, reps, fn)
	if (reps == 0 or (reps or 1) > 1) then
		timer.repeating[name] = fn
	else
		timer.pending[name] = fn
	end
end

function timer.Exists(name)
	return timer.pending[name] ~= nil or timer.repeating[name] ~= nil
end

function timer.Fire(name)
	assert(timer.repeating[name], "no repeating timer " .. name)()
end

function timer.Simple(delay, fn)
	timer.pending[#timer.pending + 1] = fn
end

function timer.Remove(name)
	timer.pending[name] = nil
	timer.repeating[name] = nil
end

--- Runs every timer that's waiting, once: what the end of a tick does.
function timer.Flush()
	local pending = timer.pending

	timer.pending = {}

	for _, fn in pairs(pending) do
		fn()
	end
end

local clock = 1000

function CurTime() return clock end
function RealTime() return clock end

--- Moves the clock on.
function AdvanceTime(seconds)
	clock = clock + seconds
end

ix = ix or {}
