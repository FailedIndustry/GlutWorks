-- Marks (marks): what walking, kneeling, lying and wearing the suit leave on it, what water washes off, what
-- everyone is told, what is saved, and bodies keeping a character's marks and handing back what they gather.
-- The painting is client-side and is seen in play.

local Lib = GWH.Lib
local Scoped = Lib.Scoped

-- A stand-in for a player in the state given: water depth, on the ground, speed, crouched, outdoors.
local function Someone(state)
	return {
		WaterLevel = function() return state.water or 0 end,
		OnGround = function() return state.ground != false end,
		GetVelocity = function() return Vector(state.speed or 0, 0, 0) end,
		Crouching = function() return state.crouched or false end,
		EyePos = function() return Vector() end,
		ixWeatherExposure = ix.weather and {time = CurTime(), state = ix.weather.state,
			result = {outdoors = state.outdoors != false, precipitation = 0, wind = 0}}
	}
end

local function Near(a, b) return math.abs((a or 0) - b) < 0.0011 end
local function Zone(marks, kind, zone) return marks[kind] and marks[kind][zone] or 0 end

GWH.Check("marks: walking, kneeling and wearing the suit gather marks; water washes dust and barely shifts grime", function(fail)
	local P = ix.plugin.list.marks
	if (!P) then return {skipped = "marks not loaded"} end

	local rates = P.rates
	local marks = {}

	P:Wear(Someone({speed = 120}), marks, 600)
	if (!Near(Zone(marks, "dust", "hems"), 600 * rates.walk.hems)) then
		fail("ten minutes walking outdoors gave the hems " .. Zone(marks, "dust", "hems"))
	end
	if (!(Zone(marks, "dust", "hems") > Zone(marks, "dust", "seat") and Zone(marks, "dust", "seat") > Zone(marks, "dust", "body"))) then
		fail("walking should dust the hems before the seat and the seat before the jacket")
	end
	if (!Near(Zone(marks, "grime", "collar"), 600 * rates.wear.collar)) then fail("wearing the suit gave no grime at the collar") end

	if (ix.weather) then
		local indoors = {}

		P:Wear(Someone({speed = 120, outdoors = false}), indoors, 600)
		if (!Near(Zone(indoors, "dust", "hems"), 600 * rates.walk.hems * rates.indoors)) then
			fail("walking indoors gave the hems " .. Zone(indoors, "dust", "hems") .. ", not the indoor share")
		end
	end

	local still = {}

	P:Wear(Someone({speed = 0}), still, 600)
	if (Zone(still, "dust", "hems") > 0) then fail("standing still dusted the hems") end

	local kneeling = {}

	P:Wear(Someone({speed = 0, crouched = true}), kneeling, 300)
	if (!Near(Zone(kneeling, "dust", "knees"), 300 * rates.kneel)) then
		fail("five minutes crouched gave the knees " .. Zone(kneeling, "dust", "knees"))
	end

	-- waist deep: the legs wash quickly, the jacket slowly, and no dust is gathered walking in it
	local wading = {dust = {hems = 0.8, body = 0.8}}

	P:Wear(Someone({speed = 120, water = 2}), wading, 4)
	if (!Near(Zone(wading, "dust", "hems"), 0.8 - 4 * P.washing[2].dust.hems)) then
		fail("wading waist deep left the hems at " .. Zone(wading, "dust", "hems"))
	end
	if (!(Zone(wading, "dust", "body") > 0.7)) then fail("wading waist deep washed the jacket as fast as the legs") end

	-- under: dust gone in seconds, grime nearly untouched
	local under = {dust = {hems = 1, seat = 1, back = 1}, grime = {collar = 0.5}}

	P:Wear(Someone({water = 3}), under, 4)
	if (under.dust) then fail("four seconds under water left dust: " .. util.TableToJSON(under.dust)) end
	if (!(Zone(under, "grime", "collar") > 0.45)) then fail("water alone took the grime from 0.5 to " .. Zone(under, "grime", "collar")) end
end)

GWH.Check("marks: everyone is told them in steps with the character's seed, and they are saved on the character", function(fail)
	local P = ix.plugin.list.marks
	if (!P) then return {skipped = "marks not loaded"} end

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local character = bot:GetCharacter()

	Scoped(function(defer)
		local saved, sent = character:GetData("marks"), bot:GetNetVar("marks")

		defer(function()
			character:SetData("marks", saved, true)
			bot:SetNetVar("marks", sent)
		end)

		-- a character saved before marks existed has none, and wears none
		character:SetData("marks", nil, true)
		P:PlayerLoadedCharacter(bot, character)
		if (bot:GetNetVar("marks") != nil) then fail("a character with no marks saved is sent some") end

		ix.marks.Add(bot, "dust", "hems", 0.5)

		local told = bot:GetNetVar("marks")

		if (!told or told.seed != character:GetID() % 65536 or !told.dust or told.dust.hems != P.STEPS / 2) then
			fail("half dusted hems were told as " .. util.TableToJSON(told or {}))
		end

		-- within a step nothing is sent again (no repaint); across one it is
		ix.marks.Add(bot, "dust", "hems", 0.01)
		if (bot:GetNetVar("marks") != told) then fail("a change within a step was sent again") end

		ix.marks.Add(bot, "dust", "hems", 0.02)
		if (bot:GetNetVar("marks") == told or bot:GetNetVar("marks").dust.hems != 17) then fail("a change across a step wasn't sent") end

		if (!Near(ix.marks.Get(character).dust.hems, 0.53)) then
			fail("the character keeps the hems at " .. tostring(ix.marks.Get(character).dust.hems) .. ", not 0.53")
		end

		-- traces too small to show are kept but not sent
		ix.marks.Wash(bot, nil, nil, 1)
		ix.marks.Add(bot, "dust", "knees", 0.01)
		if (bot:GetNetVar("marks") != nil) then fail("a trace under half a step was sent") end
		if (!Near(Zone(ix.marks.Get(character), "dust", "knees"), 0.01)) then fail("the trace wasn't kept") end

		ix.marks.Wash(bot, "dust", nil, 1)
		if (character:GetData("marks") != nil) then fail("a washed character still saves marks: " .. util.TableToJSON(character:GetData("marks"))) end
	end)
end)

GWH.Check("marks: a body wears its player's marks and hands back what it gathers lying there", function(fail)
	local P = ix.plugin.list.marks
	if (!P) then return {skipped = "marks not loaded"} end

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local character = bot:GetCharacter()

	Scoped(function(defer)
		local saved, sent = character:GetData("marks"), bot:GetNetVar("marks")
		local bodies = {}

		defer(function()
			for _, body in ipairs(bodies) do
				P.bodies[body] = nil
				if (IsValid(body)) then body:Remove() end
			end

			P.pending[character:GetID()] = nil
			character:SetData("marks", saved, true)
			bot:SetNetVar("marks", sent)
		end)

		character:SetData("marks", nil, true)
		ix.marks.Add(bot, "dust", "hems", 0.5)

		local body = bot:CreateServerRagdoll(true)

		bodies[#bodies + 1] = body
		if (!IsValid(body)) then return fail("CreateServerRagdoll made no body") end
		if (!body:GetNetVar("marks") or body:GetNetVar("marks").dust.hems != P.STEPS / 2) then
			fail("a body made from the player wears " .. util.TableToJSON(body:GetNetVar("marks") or {}))
		end
		if (!P.bodies[body]) then return fail("a living player's body isn't kept to gather marks") end

		-- lying there: the body gathers, and its player takes it back when it goes
		body.ixMarks.dust.back = 0.4
		P:EntityRemoved(body)
		if (!Near(Zone(ix.marks.Get(character), "dust", "back"), 0.4)) then fail("the player didn't take back the body's dust") end
		if (!Near(Zone(ix.marks.Get(character), "dust", "hems"), 0.5)) then fail("the player lost their own dust taking the body's") end
		if (!bot:GetNetVar("marks").dust.back) then fail("the dust from lying wasn't sent") end

		-- a character away (asleep) gets theirs when they are next loaded
		P.pending[character:GetID()] = {dust = {front = 0.25}}
		P:PlayerLoadedCharacter(bot, character)
		if (!Near(Zone(ix.marks.Get(character), "dust", "front"), 0.25)) then fail("marks kept for a character away weren't applied on load") end
		if (P.pending[character:GetID()]) then fail("marks kept for a character were applied but kept") end

		-- a corpse hands nothing back
		local corpse = bot:CreateServerRagdoll(true)

		bodies[#bodies + 1] = corpse
		corpse:SetNetVar("isDeadPlayer", true)
		corpse.ixMarks = {dust = {back = 1}}
		P:EntityRemoved(corpse)
		if (Near(Zone(ix.marks.Get(character), "dust", "back"), 1)) then fail("a corpse handed its dust to the living") end
	end)
end)
