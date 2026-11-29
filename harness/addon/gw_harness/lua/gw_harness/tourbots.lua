-- Bots in the blue suit for a review tour: `include("gw_harness/tourbots.lua")(client, count, ready, row)` adds
-- `count` bots, dresses each in the citizen suit with a number, stands them in a row `row.distance` (120) units
-- in front of `client` and `row.gap` (40) apart, facing it and frozen, and calls `ready(bots)` (left to right as
-- `client` sees them) once each has its character. A newcomer still on arriving's train is first put on the
-- platform (as /ArrivingSkip does), out in the world where the bots can stand. A bot's eye angles follow its
-- commands, so each is held facing `bot.gwTourYaw` (turn one by changing it). Returns the tour's cleanup,
-- which takes them out of the world and kicks them.
local SUITS = {
	{"models/player/zelpa/male_01_extended.mdl", "47112"},
	{"models/player/zelpa/female_01_extended.mdl", "52908"},
	{"models/player/zelpa/male_07_extended.mdl", "21960"},
	{"models/player/zelpa/female_03_extended.mdl", "13574"}
}

return function(client, count, ready, row)
	local before, name = {}, "gwTourBots" .. client:EntIndex()
	local distance, gap = row and row.distance or 120, row and row.gap or 40

	for _, bot in ipairs(player.GetBots()) do before[bot] = true end
	for _ = 1, count do RunConsoleCommand("bot") end

	local arriving = ix.plugin.list.arriving

	if (arriving and arriving:IsNameless(client:GetCharacter())) then
		ix.command.Run(client, "ArrivingSkip", {})
	end

	hook.Add("StartCommand", name, function(bot, command)
		if (bot.gwTourYaw) then
			command:ClearMovement()
			command:ClearButtons()
			command:SetViewAngles(Angle(0, bot.gwTourYaw, 0))
		end
	end)

	timer.Create(name, 0.25, 80, function()
		local bots = {}

		for _, bot in ipairs(player.GetBots()) do
			if (not before[bot] and bot:GetCharacter()) then bots[#bots + 1] = bot end
		end

		if (not IsValid(client) or #bots < count or arriving and arriving:IsAboard(client)) then return end

		timer.Remove(name)

		local yaw = client:EyeAngles().y
		local forward, right = Angle(0, yaw, 0):Forward(), Angle(0, yaw, 0):Right()

		for i, bot in ipairs(bots) do
			local suit = SUITS[(i - 1) % #SUITS + 1]

			bot:GetCharacter():SetModel(suit[1])
			bot:SetModel(suit[1])
			bot:SetBodygroup(bot:FindBodygroupByName("torso"), 0)
			bot:SetNetVar("patchNumber", suit[2])
			bot:SetPos(client:GetPos() + forward * distance + right * (i - (count + 1) / 2) * gap)
			bot.gwTourYaw = yaw + 180
			bot:SetEyeAngles(Angle(0, bot.gwTourYaw, 0))
			bot:Freeze(true)
		end

		ready(bots)
	end)

	return function()
		timer.Remove(name)
		hook.Remove("StartCommand", name)

		for _, bot in ipairs(player.GetBots()) do
			-- out of the world first, and kept out till the kick lands a frame later (Gears respawns the dead once
			-- their deathTime has passed): one that leaves alive leaves its body asleep where it stood (logoff)
			if (not before[bot]) then
				if (bot:Alive()) then bot:KillSilent() end
				bot:SetNetVar("deathTime", nil)
				bot:Kick("Tour over")
			end
		end
	end
end
