if SERVER then AddCSLuaFile() end

local tours, active = {}, {}

local function finish(client)
	local run = active[client]
	active[client] = nil
	if run and run.cleanup then run.cleanup() end
end

hook.Add("PrePlayerLoadedCharacter", "gw_review_tour", finish)
hook.Add("PlayerDisconnected", "gw_review_tour", finish)
hook.Add("InitPostEntity", "gw_review_tour", function()
	if SERVER then
		for _, filename in ipairs(file.Find("gw_harness/tours/*.lua", "LUA")) do
			tours[string.sub(filename, 1, -5)] = "gw_harness/tours/" .. filename
		end
	end

	gr.command.Add("Tour", {
		description = "Play a review claim. Use next, back, or stop during a tour.",
		arguments = {gr.type.string},
		OnRun = function(_, client, action)
			if not IsValid(client) or not client:GetCharacter() then return "Choose a character first." end
			local run = active[client]
			if action == "stop" then
				finish(client)
				return "Tour stopped."
			elseif action == "next" or action == "back" then
				if not run then return "Start the tour named on the pull request first." end
				run.step = math.max(1, run.step + (action == "next" and 1 or -1))
				if run.step > #run.tour.steps then
					finish(client)
					return "Tour complete."
				end
			else
				local path = tours[action]
				if not path then return "Unknown tour. Use the name on the pull request." end
				finish(client)
				local tour = include(path)
				run = {tour = tour, step = 1, cleanup = tour.setup and tour.setup(client)}
				active[client] = run
			end
			return string.format("%d/%d  %s  (/Tour next)", run.step, #run.tour.steps, run.tour.steps[run.step])
		end
	})
end)

if SERVER then
	hook.Add("PlayerLoadedCharacter", "gw_selected_tour", function(client, character)
		local claim = GWH.cfg.tour
		if claim and not client:IsBot() then
			timer.Simple(0, function()
				if IsValid(client) and client:GetCharacter() == character then
					gr.command.Run(client, "Tour", {claim})
				end
			end)
		end
	end)
end
