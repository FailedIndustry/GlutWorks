
--[[--
Persistent date and time handling.

All of Lua's time functions are dependent on the Unix epoch, which means we can't have dates that go further than 1970. This
library remedies this problem. Time/date is represented by a `date` object that is queried, instead of relying on the seconds
since the epoch.

## Futher documentation
This library makes use of a third-party date library found at https://github.com/Tieske/date - you can find all documentation
regarding the `date` object and its methods there.
]]
-- @module gr.date

gr.date = gr.date or {}
gr.date.lib = gr.date.lib or include("thirdparty/sh_date.lua")
gr.date.timeScale = gr.date.timeScale or gr.config.Get("secondsPerMinute", 60) -- seconds per minute
gr.date.current = gr.date.current or gr.date.lib() -- current in-game date/time
gr.date.start = gr.date.start or CurTime() -- arbitrary start time for calculating date/time offset

if (SERVER) then
	util.AddNetworkString("grDateSync")

	--- Loads the date from disk.
	-- @realm server
	-- @internal
	function gr.date.Initialize()
		local currentDate = gr.data.Get("date", nil, false, true)

		-- construct new starting date if we don't have it saved already
		if (!currentDate) then
			currentDate = {
				year = gr.config.Get("year"),
				month = gr.config.Get("month"),
				day = gr.config.Get("day"),
				hour = tonumber(os.date("%H")) or 0,
				min = tonumber(os.date("%M")) or 0,
				sec = tonumber(os.date("%S")) or 0
			}

			currentDate = gr.date.lib.serialize(gr.date.lib(currentDate))
			gr.data.Set("date", currentDate, false, true)
		end

		gr.date.timeScale = gr.config.Get("secondsPerMinute", 60)
		gr.date.current = gr.date.lib.construct(currentDate)
	end

	--- Updates the internal in-game date/time representation and resets the offset.
	-- @realm server
	-- @internal
	function gr.date.ResolveOffset()
		gr.date.current = gr.date.Get()
		gr.date.start = CurTime()
	end

	--- Updates the time scale of the in-game date/time. The time scale is given in seconds per minute (i.e how many real life
	-- seconds it takes for an in-game minute to pass). You should avoid using this function and use the in-game config menu to
	-- change the time scale instead.
	-- @realm server
	-- @internal
	-- @number secondsPerMinute New time scale
	function gr.date.UpdateTimescale(secondsPerMinute)
		gr.date.ResolveOffset()
		gr.date.timeScale = secondsPerMinute
	end

	--- Sends the current date to a player. This is done automatically when the player joins the server.
	-- @realm server
	-- @internal
	-- @player[opt=nil] client Player to send the date to, or `nil` to send to everyone
	function gr.date.Send(client)
		net.Start("grDateSync")

		net.WriteFloat(gr.date.timeScale)
		net.WriteTable(gr.date.current)
		net.WriteFloat(gr.date.start)

		if (client) then
			net.Send(client)
		else
			net.Broadcast()
		end
	end

	--- Saves the current in-game date to disk.
	-- @realm server
	-- @internal
	function gr.date.Save()
		gr.date.bSaving = true

		gr.date.ResolveOffset() -- resolve offset so we save the actual time to disk
		gr.data.Set("date", gr.date.lib.serialize(gr.date.current), false, true)

		-- update config to reflect current saved date
		gr.config.Set("year", gr.date.current:getyear())
		gr.config.Set("month", gr.date.current:getmonth())
		gr.config.Set("day", gr.date.current:getday())

		gr.date.bSaving = nil
	end
else
	net.Receive("grDateSync", function()
		local timeScale = net.ReadFloat()
		local currentDate = gr.date.lib.construct(net.ReadTable())
		local startTime = net.ReadFloat()

		gr.date.timeScale = timeScale
		gr.date.current = currentDate
		gr.date.start = startTime
	end)
end

--- Returns the currently set date.
-- @realm shared
-- @treturn date Current in-game date
function gr.date.Get()
	local minutesSinceStart = (CurTime() - gr.date.start) / gr.date.timeScale

	return gr.date.current:copy():addminutes(minutesSinceStart)
end

--- Returns a string formatted version of a date.
-- @realm shared
-- @string format Format string
-- @date[opt=nil] currentDate Date to format. If nil, it will use the currently set date
-- @treturn string Formatted date
function gr.date.GetFormatted(format, currentDate)
	return (currentDate or gr.date.Get()):fmt(format)
end

--- Returns a serialized version of a date. This is useful when you need to network a date to clients, or save a date to disk.
-- @realm shared
-- @date[opt=nil] currentDate Date to serialize. If nil, it will use the currently set date
-- @treturn table Serialized date
function gr.date.GetSerialized(currentDate)
	return gr.date.lib.serialize(currentDate or gr.date.Get())
end

--- Returns a date object from a table or serialized date.
-- @realm shared
-- @param currentDate Date to construct
-- @treturn date Constructed date object
function gr.date.Construct(currentDate)
	return gr.date.lib.construct(currentDate)
end
