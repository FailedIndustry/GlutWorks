local PLUGIN = PLUGIN

PLUGIN.name = "Weather"
PLUGIN.author = "GlutWorks"
PLUGIN.description = "A server-wide weather cycle, the outdoor temperature, and the rain, snow, wind, fog and thunder players see and hear."

gr.weather = gr.weather or {}

-- Precipitation falls as snow at or below this outdoor temperature (°C).
gr.weather.SNOW_TEMPERATURE = 1
-- Fraction of the way a covered spot's temperature is pulled from the outdoor one toward weatherIndoorTemperature.
gr.weather.INDOOR_DAMPING = 0.7
-- Fraction of the wind that still reaches a player under cover.
gr.weather.INDOOR_WIND = 0.15
-- Seconds the server keeps a player's GetExposure result.
gr.weather.EXPOSURE_CACHE = 1

gr.util.Include("sh_types.lua")

-- Thunder sounds, by index; the server picks one per strike so every client plays the same.
gr.weather.thunderSounds = {
	"ambient/weather/thunder1.wav",
	"ambient/weather/thunder2.wav",
	"ambient/weather/thunder3.wav",
	"ambient/weather/thunder4.wav",
	"ambient/weather/thunder5.wav",
	"ambient/weather/thunder6.wav"
}

gr.config.Add("weatherEnabled", true, "Whether the weather changes. When off the sky stays clear; the temperature still follows the season and the hour.", function(oldValue, newValue)
	if (SERVER) then
		PLUGIN:OnEnabledChanged(newValue)
	end
end, {category = "Weather"})

gr.config.Add("weatherMinDuration", 10, "Shortest time a weather type lasts, in minutes.", nil, {
	data = {min = 1, max = 240},
	category = "Weather"
})

gr.config.Add("weatherMaxDuration", 30, "Longest time a weather type lasts, in minutes.", nil, {
	data = {min = 1, max = 240},
	category = "Weather"
})

gr.config.Add("weatherTransitionTime", 90, "Seconds the sky takes to change from one weather type to the next.", nil, {
	data = {min = 0, max = 600},
	category = "Weather"
})

gr.config.Add("weatherMeanTemperature", 12, "Annual mean outdoor temperature, in °C.", nil, {
	data = {min = -30, max = 40},
	category = "Weather"
})

gr.config.Add("weatherSeasonSwing", 6, "How far the season moves the temperature above or below the mean (warmest in July), in °C. 0 disables seasons.", nil, {
	data = {min = 0, max = 30},
	category = "Weather"
})

gr.config.Add("weatherDaySwing", 5, "How far the hour moves the temperature above or below the day's mean (coldest at 05:00, warmest at 15:00), in °C.", nil, {
	data = {min = 0, max = 20},
	category = "Weather"
})

gr.config.Add("weatherIndoorTemperature", 15, "Temperature that being under cover pulls toward, in °C.", nil, {
	data = {min = -10, max = 30},
	category = "Weather"
})

-- The state is replaced wholesale (never edited in place) so a reference held by a caller stays as it was.
gr.weather.state = gr.weather.state or {
	type = "clear",
	previous = "clear",
	changedAt = 0,
	transition = 0,
	endsAt = 0
}

--- The ID of the current weather type: during a transition, the one being moved to.
function gr.weather.Get()
	return gr.weather.state.type
end

--- The current state: type, previous, changedAt (CurTime), transition (seconds) and endsAt (CurTime).
function gr.weather.GetState()
	return gr.weather.state
end

--- How far the transition from the previous type to the current one has gone at `time` (default now), 0..1,
-- eased so the change starts and ends gently.
function gr.weather.GetBlend(time, state)
	state = state or gr.weather.state
	time = time or CurTime()

	if (state.transition <= 0) then
		return 1
	end

	local fraction = math.Clamp((time - state.changedAt) / state.transition, 0, 1)

	return fraction * fraction * (3 - 2 * fraction)
end

--- A weather value ("precipitation", "wind", "cloud", "fog" or "temperature", the last being the type's °C
-- offset) blended from the previous type to the current one. `time` defaults to now.
function gr.weather.GetValue(key, time, state)
	state = state or gr.weather.state

	local types = gr.weather.types
	local current = types[state.type] or types.clear
	local previous = types[state.previous] or current
	local to, from = current[key], previous[key]

	if (!isnumber(to)) then
		return 0
	end

	from = isnumber(from) and from or to

	return Lerp(gr.weather.GetBlend(time, state), from, to)
end

-- The day/night offset for a fractional hour, -1 at 05:00 and +1 at 15:00, cosine on both sides (a 10 hour
-- warming and a 14 hour cooling).
local function DayCurve(hour)
	hour = hour % 24

	if (hour >= 5 and hour < 15) then
		return -math.cos(math.pi * (hour - 5) / 10)
	end

	return math.cos(math.pi * ((hour - 15) % 24) / 14)
end

--- The outdoor temperature (°C) for a fractional hour (0..24), a fractional month (1..13, mid-July warmest)
-- and a weather offset. Pure: the same arguments give the same answer on either realm.
function gr.weather.ComputeTemperature(hour, month, weatherOffset)
	local mean = gr.config.Get("weatherMeanTemperature", 12)
	local season = gr.config.Get("weatherSeasonSwing", 6) * math.cos(2 * math.pi * (month - 7.5) / 12)
	local day = gr.config.Get("weatherDaySwing", 5) * DayCurve(hour)

	return mean + season + day + (weatherOffset or 0)
end

--- The fractional hour and month of the in-game date.
function gr.weather.GetDateParts()
	local date = gr.date.Get()
	local hour = date:gethours() + date:getminutes() / 60
	local month = date:getmonth() + (date:getday() - 1) / 31

	return hour, month
end

--- The outdoor air temperature (°C) now: mean, season, hour and the blended weather offset.
function gr.weather.GetTemperature()
	local hour, month = gr.weather.GetDateParts()

	return gr.weather.ComputeTemperature(hour, month, gr.weather.GetValue("temperature"))
end

--- "rain", "snow" or nil (nothing falling). Both arguments default to the current values.
function gr.weather.GetPrecipitationKind(precipitation, temperature)
	precipitation = precipitation or gr.weather.GetValue("precipitation")

	if (precipitation < 0.01) then
		return
	end

	temperature = temperature or gr.weather.GetTemperature()

	return temperature <= gr.weather.SNOW_TEMPERATURE and "snow" or "rain"
end

local function SkyTraceFilter(entity)
	return !(entity:IsPlayer() or entity:IsNPC() or entity:IsRagdoll() or entity:IsWeapon())
end

gr.weather.SkyTraceFilter = SkyTraceFilter

local skyTrace = {mask = MASK_SOLID, filter = SkyTraceFilter}
local skyOffset = Vector(0, 0, 32768)

--- Whether there is open sky straight above pos.
function gr.weather.IsOutdoors(pos)
	skyTrace.start = pos
	skyTrace.endpos = pos + skyOffset

	local trace = util.TraceLine(skyTrace)

	if (trace.StartSolid) then
		return false
	end

	return trace.HitSky or !trace.Hit
end

--- The temperature (°C) at pos: the outdoor one under open sky, otherwise pulled most of the way toward
-- weatherIndoorTemperature. `bOutdoors` skips the trace when the caller already knows.
function gr.weather.GetTemperatureAt(pos, bOutdoors)
	local outdoor = gr.weather.GetTemperature()

	if (bOutdoors == nil) then
		bOutdoors = gr.weather.IsOutdoors(pos)
	end

	if (bOutdoors) then
		return outdoor
	end

	local indoor = gr.config.Get("weatherIndoorTemperature", 15)

	return Lerp(gr.weather.INDOOR_DAMPING, outdoor, indoor)
end

--- What reaches pos: {outdoors, precipitation 0..1, wind 0..1}. Uncached.
function gr.weather.GetExposureAt(pos)
	local bOutdoors = gr.weather.IsOutdoors(pos)
	local wind = gr.weather.GetValue("wind")

	return {
		outdoors = bOutdoors,
		precipitation = bOutdoors and gr.weather.GetValue("precipitation") or 0,
		wind = bOutdoors and wind or wind * gr.weather.INDOOR_WIND
	}
end

--- What reaches the player: {outdoors, precipitation, wind}, from their eyes. The server keeps the answer for
-- EXPOSURE_CACHE seconds; clear `client.grWeatherExposure` to force a new one.
function gr.weather.GetExposure(client)
	local cached = client.grWeatherExposure
	local now = CurTime()

	if (SERVER and cached and cached.state == gr.weather.state and now - cached.time < gr.weather.EXPOSURE_CACHE) then
		return cached.result
	end

	local result = gr.weather.GetExposureAt(client:EyePos())
	client.grWeatherExposure = {time = now, state = gr.weather.state, result = result}

	return result
end

gr.util.Include("sv_plugin.lua")
gr.util.Include("cl_plugin.lua")

gr.command.Add("WeatherSet", {
	description = "@cmdWeatherSet",
	adminOnly = true,
	arguments = {
		gr.type.string,
		bit.bor(gr.type.number, gr.type.optional)
	},
	OnRun = function(self, client, id, minutes)
		id = string.lower(id)

		if (!gr.weather.types[id]) then
			local valid = table.GetKeys(gr.weather.types)
			table.sort(valid)

			return "@weatherUnknown", table.concat(valid, ", ")
		end

		if (!gr.config.Get("weatherEnabled", true)) then
			return "@weatherDisabled"
		end

		local duration = minutes and math.Clamp(minutes, 1, 1440) * 60 or nil

		gr.weather.Set(id, duration)

		for _, v in ipairs(player.GetAll()) do
			if (self:OnCheckAccess(v)) then
				v:NotifyLocalized("weatherSetBy", client:GetName(), L(gr.weather.types[id].name, v))
			end
		end
	end
})
