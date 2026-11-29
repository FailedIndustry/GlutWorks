-- Marks (marks): where each mark starts and how fast it gathers (the ground under foot, running, kneeling,
-- sitting, wearing the suit, mining), what water washes off, what everyone is told, what is saved, and bodies
-- keeping a character's marks and handing back what they gather. The painting is client-side and is seen in
-- play.

local Lib = GWH.Lib
local Scoped, Replace = Lib.Scoped, Lib.Replace

-- A stand-in for a player in the state given: water depth, on the ground, speed, crouched, the act it's in
-- (a sequence name), and what it stands on (a MatType, read through a replaced PLUGIN:Ground).
local function Someone(state)
	return {
		WaterLevel = function() return state.water or 0 end,
		OnGround = function() return state.ground != false end,
		GetVelocity = function() return Vector(state.speed or 0, 0, 0) end,
		Crouching = function() return state.crouched or false end,
		GetNetVar = function(_, key) if (key == "forcedSequence" and state.act) then return 1 end end,
		GetSequenceName = function() return state.act and state.act:upper() end,
		material = state.material or MAT_DIRT
	}
end

local function Near(a, b) return math.abs((a or 0) - b) < 0.0011 end
local function Zone(marks, kind, zone) return marks[kind] and marks[kind][zone] or 0 end

-- Runs fn(P) with PLUGIN:Ground reading a stand-in's `material`.
local function OnGround(fn)
	local P = ix.plugin.list.marks

	Scoped(function(defer)
		Replace(defer, P, "Ground", function(_, entity) return entity.material end)
		fn(P)
	end)
end

GWH.Check("marks: each starts where the suit meets what marks it, as fast as the ground under foot gives", function(fail)
	if (!ix.plugin.list.marks) then return {skipped = "marks not loaded"} end

	OnGround(function(P)
		local rates, ground = P.rates, P.ground
		local marks = {}

		P:Wear(Someone({speed = 120}), marks, 600)
		if (!Near(Zone(marks, "dust", "feet"), 600 * rates.walk)) then
			fail("ten minutes walking on dirt gave the feet " .. Zone(marks, "dust", "feet"))
		end
		for _, zone in ipairs({"knees", "seat", "back", "front"}) do
			if (Zone(marks, "dust", zone) > 0) then fail("walking dusted the " .. zone) end
		end
		if (!Near(Zone(marks, "grime", "collar"), 600 * rates.wear.collar)) then fail("wearing the suit gave no grime at the collar") end

		-- a clean suit gathers from the slowest sources too, a tick at a time as the server ticks it
		for _, material in ipairs({MAT_TILE, MAT_GLASS}) do
			local ticked = {}

			for _ = 1, 600 / P.tickTime do P:Wear(Someone({speed = 120, material = material}), ticked, P.tickTime) end
			if (!Near(Zone(ticked, "dust", "feet"), 600 * rates.walk * ground[material])) then
				fail(string.format("ten minutes walking on %s, a tick at a time, gave the feet %s, not %.4f", material == MAT_TILE
					and "tile" or "glass", Zone(ticked, "dust", "feet"), 600 * rates.walk * ground[material]))
			end
			if (!Near(Zone(ticked, "grime", "collar"), 600 * rates.wear.collar)) then
				fail("ten minutes wearing a clean suit, a tick at a time, gave the collar " .. Zone(ticked, "grime", "collar"))
			end
		end

		local running = {}

		P:Wear(Someone({speed = 250}), running, 600)
		if (!Near(Zone(running, "dust", "feet"), 600 * rates.walk * rates.run)) then
			fail("ten minutes running gave the feet " .. Zone(running, "dust", "feet") .. ", no more than walking")
		end

		-- the ground decides: sand most, then dirt, grass, concrete, tile; snow nothing
		local by = {}

		for _, material in ipairs({MAT_SAND, MAT_DIRT, MAT_GRASS, MAT_CONCRETE, MAT_TILE, MAT_SNOW}) do
			local walked = {}

			P:Wear(Someone({speed = 120, material = material}), walked, 600)
			by[#by + 1] = Zone(walked, "dust", "feet")

			if (!Near(by[#by], 600 * rates.walk * ground[material])) then
				fail("ten minutes walking on material " .. material .. " gave the feet " .. by[#by])
			end
		end
		for i = 2, #by - 1 do
			if (!(by[i - 1] > by[i])) then fail("the ground doesn't order the dust: " .. table.concat(by, ", ")) break end
		end
		if (by[#by] > 0) then fail("walking on snow dusted the feet") end

		local still = {}

		P:Wear(Someone({speed = 0}), still, 600)
		if (Zone(still, "dust", "feet") > 0) then fail("standing still dusted the feet") end

		local kneeling = {}

		P:Wear(Someone({speed = 0, crouched = true}), kneeling, 300)
		if (!Near(Zone(kneeling, "dust", "knees"), 300 * rates.kneel)) then
			fail("five minutes crouched on dirt gave the knees " .. Zone(kneeling, "dust", "knees"))
		end

		-- an act on the ground: sitting dusts the seat, lying back the back, and neither walks
		local sitting, lying = {}, {}

		P:Wear(Someone({act = "sit_ground", speed = 120}), sitting, 60)
		if (!Near(Zone(sitting, "dust", "seat"), 60 * rates.sit)) then fail("a minute sitting on dirt gave the seat " .. Zone(sitting, "dust", "seat")) end
		if (Zone(sitting, "dust", "feet") > 0) then fail("sitting dusted the feet") end

		P:Wear(Someone({act = "d1_town05_winston_down"}), lying, 60)
		if (!Near(Zone(lying, "dust", "back"), 60 * rates.lie)) then fail("a minute lying back on dirt gave the back " .. Zone(lying, "dust", "back")) end

		-- waist deep: the legs wash quickly, the back slowly, and no dust is gathered walking in it
		local wading = {dust = {feet = 0.8, back = 0.8}}

		P:Wear(Someone({speed = 120, water = 2}), wading, 4)
		if (!Near(Zone(wading, "dust", "feet"), 0.8 - 4 * P.washing[2].dust.feet)) then
			fail("wading waist deep left the feet at " .. Zone(wading, "dust", "feet"))
		end
		if (!(Zone(wading, "dust", "back") > 0.65)) then fail("wading waist deep washed the back as fast as the legs") end

		-- under: dust gone in seconds, grime untouched (it takes soap)
		local under = {dust = {feet = 1, seat = 1, back = 1}, grime = {collar = 0.5, hands = 0.5}}

		P:Wear(Someone({water = 3}), under, 600)
		if (under.dust) then fail("ten minutes under water left dust: " .. util.TableToJSON(under.dust)) end
		if (Zone(under, "grime", "hands") != 0.5) then fail("water alone took the hands' grime from 0.5 to " .. Zone(under, "grime", "hands")) end
	end)

	-- the real ground under a bot is read
	local bot = GWH.Bot()
	local P = ix.plugin.list.marks

	if (bot and bot:OnGround() and !P:Ground(bot)) then fail("the ground under a bot standing on it wasn't found") end
end)

GWH.Check("marks: blows struck at rock grime the hands that struck them", function(fail)
	local P = ix.plugin.list.marks
	if (!P) then return {skipped = "marks not loaded"} end
	if (!scripted_ents.Get("ix_orenode_iron")) then return {skipped = "mining not loaded"} end

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local character = bot:GetCharacter()

	Scoped(function(defer)
		local saved, sent = character:GetData("marks"), bot:GetNetVar("marks")
		local node = ents.Create("ix_orenode_iron")

		defer(function()
			if (IsValid(node)) then node:Remove() end
			character:SetData("marks", saved, true)
			bot:SetNetVar("marks", sent)
		end)

		node:SetPos(bot:GetPos() + Vector(0, 0, 100))
		node:Spawn()
		character:SetData("marks", nil, true)

		local function Strike(kind)
			local info = DamageInfo()

			info:SetDamage(1)
			info:SetAttacker(bot)
			info:SetInflictor(bot)
			info:SetDamageType(kind or DMG_CLUB)
			info:SetDamagePosition(node:WorldSpaceCenter())
			node:TakeDamageInfo(info)

			return Zone(ix.marks.Get(character), "grime", "hands")
		end

		if (!Near(Strike(), P.rates.strike)) then fail("a blow at the rock gave the hands " .. Zone(ix.marks.Get(character), "grime", "hands")) end
		if (!Near(Strike(DMG_SLASH), 2 * P.rates.strike)) then fail("a slash at the rock didn't grime the hands") end
		if (!Near(Strike(DMG_BULLET), 2 * P.rates.strike)) then fail("a shot at the rock grimed the hands") end

		node.respawnAt = os.time() + 600
		if (!Near(Strike(), 2 * P.rates.strike)) then fail("a blow at a mined-out node grimed the hands") end
		node.respawnAt = nil

		node:SetPos(bot:GetPos() + Vector(0, 0, 400))
		if (!Near(Strike(), 2 * P.rates.strike)) then fail("a blow from 400 units away grimed the hands") end
	end)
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

		ix.marks.Add(bot, "dust", "feet", 0.5)

		local told = bot:GetNetVar("marks")

		if (!told or told.seed != character:GetID() % 65536 or !told.dust or told.dust.feet != P.STEPS / 2) then
			fail("half dusted feet were told as " .. util.TableToJSON(told or {}))
		end

		-- within a step nothing is sent again (no repaint); across one it is
		ix.marks.Add(bot, "dust", "feet", 0.01)
		if (bot:GetNetVar("marks") != told) then fail("a change within a step was sent again") end

		ix.marks.Add(bot, "dust", "feet", 0.02)
		if (bot:GetNetVar("marks") == told or bot:GetNetVar("marks").dust.feet != 17) then fail("a change across a step wasn't sent") end

		if (!Near(ix.marks.Get(character).dust.feet, 0.53)) then
			fail("the character keeps the feet at " .. tostring(ix.marks.Get(character).dust.feet) .. ", not 0.53")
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
		ix.marks.Add(bot, "dust", "feet", 0.5)

		local body = bot:CreateServerRagdoll(true)

		bodies[#bodies + 1] = body
		if (!IsValid(body)) then return fail("CreateServerRagdoll made no body") end
		if (!body:GetNetVar("marks") or body:GetNetVar("marks").dust.feet != P.STEPS / 2) then
			fail("a body made from the player wears " .. util.TableToJSON(body:GetNetVar("marks") or {}))
		end
		if (!P.bodies[body]) then return fail("a living player's body isn't kept to gather marks") end

		-- lying there: the body gathers on its side, and wears what its character gets meanwhile
		body.ixMarksGathered = {dust = {back = 0.4}}
		P:Dress(body)
		ix.marks.Add(bot, "dust", "knees", 0.25)

		local worn = body:GetNetVar("marks") or {}

		if (!(worn.dust and worn.dust.back and worn.dust.knees)) then
			fail("a body lying there wears " .. util.TableToJSON(worn) .. ", not what it gathered and its character's new dust")
		end

		-- when it goes, its player takes back what it gathered and keeps what they got meanwhile
		P:EntityRemoved(body)
		if (!Near(Zone(ix.marks.Get(character), "dust", "back"), 0.4)) then fail("the player didn't take back the body's dust") end
		if (!Near(Zone(ix.marks.Get(character), "dust", "feet"), 0.5)) then fail("the player lost their own dust taking the body's") end
		if (!Near(Zone(ix.marks.Get(character), "dust", "knees"), 0.25)) then fail("the body's copy overwrote what the player got while down") end
		if (!bot:GetNetVar("marks").dust.back) then fail("the dust from lying wasn't sent") end

		-- a character away (asleep) gets theirs when they are next loaded, on top of what they have
		P.pending[character:GetID()] = {dust = {front = 0.25, feet = 0.1}}
		P:PlayerLoadedCharacter(bot, character)
		if (!Near(Zone(ix.marks.Get(character), "dust", "front"), 0.25)) then fail("marks kept for a character away weren't applied on load") end
		if (!Near(Zone(ix.marks.Get(character), "dust", "feet"), 0.6)) then fail("marks kept for a character away replaced theirs on load") end
		if (P.pending[character:GetID()]) then fail("marks kept for a character were applied but kept") end

		-- a corpse hands nothing back
		local corpse = bot:CreateServerRagdoll(true)

		bodies[#bodies + 1] = corpse
		corpse:SetNetVar("isDeadPlayer", true)
		corpse.ixMarksGathered = {dust = {back = 1}}
		P:EntityRemoved(corpse)
		if (Near(Zone(ix.marks.Get(character), "dust", "back"), 1)) then fail("a corpse handed its dust to the living") end
	end)
end)

GWH.Check("marks: a wound bleeds where it was struck, on that side, and goes on while it's open", function(fail)
	local P = ix.plugin.list.marks
	if (!P) then return {skipped = "marks not loaded"} end
	if (!ix.body or !ix.body.AddWound) then return {skipped = "body not loaded"} end

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local character = bot:GetCharacter()

	Scoped(function(defer)
		local saved, sent, wounds = character:GetData("marks"), bot:GetNetVar("marks"), character:GetData("wounds")

		defer(function()
			character:SetData("marks", saved, true)
			character:SetData("wounds", wounds)
			ix.body.SyncWounds(bot)
			bot:SetNetVar("marks", sent)
			bot.ixMarksHit, bot.ixMarksWounds = nil, nil
		end)

		character:SetData("marks", nil, true)
		character:SetData("wounds", {})
		bot.ixMarksWounds = nil

		if (P:BloodKind(bot) != "blood") then return fail("a player bleeds " .. tostring(P:BloodKind(bot))) end

		local facing = Angle(0, bot:EyeAngles().y, 0)

		-- a hit landing this tick at chest height, `forward` units in front of the bot and `right` to its right
		local function Hit(forward, right)
			bot.ixMarksHit = {pos = bot:GetPos() + Vector(0, 0, 48) + facing:Forward() * forward + facing:Right() * right,
				at = CurTime()}
		end

		local function Spurt(severity) return P.bleeding.spurt[1] + P.bleeding.spurt[2] * severity / 100 end
		local function Blood(zone) return Zone(ix.marks.Get(character), "blood", zone) end

		Hit(0, -10)
		ix.body.AddWound(bot, "arms", "cut", 40)
		if (!Near(Blood("armL"), Spurt(40))) then fail("a cut to the left arm put " .. Blood("armL") .. " on the left sleeve") end
		if (Blood("armR") > 0) then fail("a cut to the left arm bled on the right sleeve") end

		Hit(-8, 0)
		ix.body.AddWound(bot, "chest", "gunshot", 60)
		if (!Near(Blood("chestBack"), Spurt(60))) then fail("a shot in the back of the chest put " .. Blood("chestBack") .. " there") end
		if (Blood("chest") > 0) then fail("a shot in the back bled on the front") end

		-- another shot on that open wound worsens it, but spurts only as much as the shot itself
		Hit(-8, 0)
		bot.ixMarksHit.severity = 30
		ix.body.AddWound(bot, "chest", "gunshot", 30)
		if (!Near(Blood("chestBack"), Spurt(60) + Spurt(30))) then
			fail("a second shot on an open wound put " .. Blood("chestBack") .. " there, as if it were the whole wound")
		end

		-- no hit this tick (an admin's wound): the front, the left
		bot.ixMarksHit = nil
		ix.body.AddWound(bot, "legs", "cut", 20)
		if (!Near(Blood("legL"), Spurt(20))) then fail("a wound with no hit to place it didn't bleed on the left thigh") end

		local zones = {}

		for region, expected in pairs({head = "head", waist = "waist", feet = "footR"}) do
			zones[#zones + 1] = P:WoundZone(bot, region, region == "feet" and bot:GetPos() + facing:Right() * 8 or nil)
			if (zones[#zones] != expected) then fail("a wound to the " .. region .. " bleeds on " .. zones[#zones]) end
		end

		-- open, they go on bleeding where they were struck; dressed, they stop
		local marks = ix.marks.Get(character)
		local before = table.Copy(marks)

		P:Bleed(bot, marks, 60)
		if (!Near(Zone(marks, "blood", "armL") - Zone(before, "blood", "armL"), P.bleeding.open * 0.4 * 60)) then
			fail("a minute of an open cut to the arm bled " .. Zone(marks, "blood", "armL") - Zone(before, "blood", "armL"))
		end
		if (Zone(marks, "blood", "chest") > 0) then fail("the shot in the back bled on the front") end

		ix.body.TreatWound(bot, "arms")

		local dressed = Zone(marks, "blood", "armL")

		P:Bleed(bot, marks, 60)
		if (Zone(marks, "blood", "armL") != dressed) then fail("a dressed wound went on bleeding") end

		-- a wound older than the connection bleeds where its region is bloodiest; lying on it, there too
		bot.ixMarksWounds = nil

		local back = Zone(marks, "blood", "chestBack")

		P:Bleed(bot, marks, 60, "back")
		if (!(Zone(marks, "blood", "chestBack") > back) or Zone(marks, "blood", "chest") > 0) then
			fail("a wound from before the connection didn't bleed where its region was bloodiest")
		end
		if (!(Zone(marks, "blood", "back") > 0)) then fail("lying on the back while bleeding didn't soak it") end
	end)
end)

GWH.Check("marks: fresh blood dries from its edges into a stain; water takes it and what's wet beneath, not what dried", function(fail)
	local P = ix.plugin.list.marks
	if (!P) then return {skipped = "marks not loaded"} end

	local dry = P.bleeding.dry
	local marks = {blood = {chest = 0.6}, xen = {cuffR = 0.3}}

	P:Dry(marks, dry / 3)
	if (!Near(Zone(marks, "blood", "chest"), 0.6 - 1 / 3) or !Near(Zone(marks, "oldblood", "chest"), 0.6)) then
		fail("a third of the drying time left " .. util.TableToJSON(marks))
	end
	if (!Near(Zone(marks, "oldxen", "cuffR"), 0.3)) then fail("Xen ichor didn't dry into its own stain") end

	P:Dry(marks, dry)
	if (marks.blood or marks.xen or !Near(Zone(marks, "oldblood", "chest"), 0.6)) then
		fail("dried for the whole time: " .. util.TableToJSON(marks))
	end

	-- water takes the wet, not the dried
	local soaked = {blood = {chest = 1, legL = 1}, oldblood = {chest = 1}}

	P:Wash(soaked, 3, 10)
	if (soaked.blood) then fail("ten seconds under water left fresh blood: " .. util.TableToJSON(soaked.blood)) end
	if (Zone(soaked, "oldblood", "chest") != 1) then fail("water took dried blood") end

	-- rinsed as it dries: blood a tick old leaves next to nothing, a third dried leaves its dried third, and a
	-- stain set before new blood came stays whole
	local function Rinsed(rinsed, after)
		P:Dry(rinsed, after)
		P:Wash(rinsed, 3, 10)

		return rinsed
	end

	local fresh = Rinsed({blood = {chest = 0.6}}, P.tickTime)
	if (fresh.blood or Zone(fresh, "oldblood", "chest") > 0.01) then
		fail("blood rinsed a tick after it bled left " .. util.TableToJSON(fresh))
	end

	local third = Rinsed({blood = {chest = 0.6}}, dry / 3)
	if (!Near(Zone(third, "oldblood", "chest"), 1 / 3)) then fail("blood a third dried, rinsed, left " .. util.TableToJSON(third)) end

	local over = Rinsed({blood = {chest = 0.6}, oldblood = {chest = 0.5}}, P.tickTime)
	if (!Near(Zone(over, "oldblood", "chest"), 0.5)) then fail("rinsing new blood took the stain beneath: " .. util.TableToJSON(over)) end

	local under = Rinsed({blood = {chest = 0.2}, oldblood = {chest = 0.8}}, P.tickTime)
	if (!Near(Zone(under, "oldblood", "chest"), 0.8)) then fail("rinsing a little new blood wore the stain: " .. util.TableToJSON(under)) end

	-- soap takes every kind, in whichever order: none of the stain's wet is left behind it
	for _, order in ipairs({{"oldblood", "blood"}, {"blood", "oldblood"}}) do
		local soaped = {blood = {chest = 0.6}}

		P:Dry(soaped, P.tickTime)
		for _, kind in ipairs(order) do P:Take(soaped, kind, "chest", 1) end
		if (next(soaped)) then fail("soap taking " .. table.concat(order, " then ") .. " left " .. util.TableToJSON(soaped)) end
	end

	local scrubbed = {blood = {chest = 0.6}}

	P:Dry(scrubbed, P.tickTime)
	P:Take(scrubbed, "oldblood", "chest", 0.4)
	if (Zone(scrubbed, "wetblood", "chest") > Zone(scrubbed, "oldblood", "chest") + 1e-6) then
		fail("scrubbing some of the stain left more of it wet than there is: " .. util.TableToJSON(scrubbed))
	end

	local drying = {blood = {chest = 0.6}}

	P:Dry(drying, P.tickTime)

	local sent = P:Sent(drying, 1)

	if (!drying.wetblood or !sent or !sent.oldblood or sent.wetblood) then
		fail("drying blood kept " .. util.TableToJSON(drying) .. " and sent " .. util.TableToJSON(sent or {}))
	end

	local wading = {blood = {legL = 1, chest = 1}}

	P:Wash(wading, 2, 4)
	if (!(Zone(wading, "blood", "legL") < 1) or Zone(wading, "blood", "chest") != 1) then
		fail("wading waist deep washed " .. util.TableToJSON(wading.blood or {}))
	end
end)

GWH.Check("marks: the hit that kills bleeds on the body made from the player", function(fail)
	local P = ix.plugin.list.marks
	if (!P) then return {skipped = "marks not loaded"} end
	if (!ix.body or !ix.body.HitGroupToRegion) then return {skipped = "body not loaded"} end

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local character = bot:GetCharacter()

	Scoped(function(defer)
		local saved, sent = character:GetData("marks"), bot:GetNetVar("marks")

		defer(function()
			character:SetData("marks", saved, true)
			bot:SetNetVar("marks", sent)
			bot.ixMarksHit, bot.ixMarksWounds = nil, nil
		end)

		character:SetData("marks", nil, true)

		local function Total()
			local sum = 0

			for _, amount in pairs(ix.marks.Get(character).blood or {}) do sum = sum + amount end

			return sum
		end

		bot.ixMarksHit = {pos = bot:GetPos() + Vector(0, 0, 48), at = CurTime(), wound = "gunshot", severity = 50,
			damageType = DMG_BULLET}
		P:Killed(bot)
		if (!Near(Total(), P.bleeding.spurt[1] + P.bleeding.spurt[2] * 0.5)) then fail("the killing shot bled " .. Total()) end

		P:Killed(bot)
		if (!Near(Total(), P.bleeding.spurt[1] + P.bleeding.spurt[2] * 0.5)) then fail("one killing shot bled twice") end

		-- a blow that draws no blood, or one from another tick, bleeds nothing
		character:SetData("marks", nil, true)
		bot.ixMarksHit = {at = CurTime(), damageType = DMG_CLUB}
		P:Killed(bot)
		bot.ixMarksHit = {at = CurTime() - 1, wound = "cut", severity = 50, damageType = DMG_SLASH}
		P:Killed(bot)
		if (Total() > 0) then fail("a blow that draws no blood, or an old one, bled on the body") end
	end)
end)

GWH.Check("marks: a hit that draws blood spatters whoever is close in front of it, and the hand that cut", function(fail)
	local P = ix.plugin.list.marks
	if (!P) then return {skipped = "marks not loaded"} end
	if (!ix.body or !ix.body.DamageWound) then return {skipped = "body not loaded"} end

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local character = bot:GetCharacter()

	Scoped(function(defer)
		local saved, sent = character:GetData("marks"), bot:GetNetVar("marks")
		local npc = ents.Create("npc_headcrab")

		defer(function()
			if (IsValid(npc)) then npc:Remove() end
			character:SetData("marks", saved, true)
			bot:SetNetVar("marks", sent)
		end)

		npc:SetPos(bot:GetPos() + Vector(0, 0, 200))
		npc:Spawn()

		if (P:BloodKind(npc) != "xen") then return fail("a headcrab bleeds " .. tostring(P:BloodKind(npc))) end

		local facing = Angle(0, bot:EyeAngles().y, 0)

		-- a hit on the headcrab `forward` units in front of the bot's middle
		local function Hit(kind, forward, damage, took)
			character:SetData("marks", nil, true)

			local info = DamageInfo()

			info:SetDamage(damage or 20)
			info:SetDamageType(kind)
			info:SetAttacker(bot)
			info:SetInflictor(bot)
			info:SetDamagePosition(bot:WorldSpaceCenter() + facing:Forward() * forward)
			P:PostEntityTakeDamage(npc, info, took != false)

			return ix.marks.Get(character)
		end

		local _, severity = ix.body.DamageWound((function()
			local info = DamageInfo()
			info:SetDamage(20)
			info:SetDamageType(DMG_SLASH)
			return info
		end)())

		local cut = Hit(DMG_SLASH, 32)

		if (!Near(Zone(cut, "xen", "spatter"), P.spatter.amount * severity / 100 * (1 - 32 / P.spatter.reach))) then
			fail("cutting a headcrab 32 units in front spattered " .. Zone(cut, "xen", "spatter"))
		end
		if (!Near(Zone(cut, "xen", "cuffR"), P.spatter.cuff * severity / 100)) then fail("the hand that cut wasn't bloodied") end
		if (cut.blood) then fail("a headcrab's ichor marked as human blood") end

		local shot = Hit(DMG_BULLET, 32)

		if (!(Zone(shot, "xen", "spatter") > 0) or Zone(shot, "xen", "cuffR") > 0) then
			fail("a shot from close by spattered " .. util.TableToJSON(shot))
		end

		if (Zone(Hit(DMG_SLASH, -32), "xen", "spatter") > 0) then fail("a hit behind spattered the front") end
		if (next(Hit(DMG_SLASH, 32, 20, false))) then fail("a blow that didn't land spattered") end
		if (next(Hit(DMG_CLUB, 32))) then fail("a blunt blow spattered") end
		if (next(Hit(DMG_SLASH, 32, 3))) then fail("a scratch spattered") end
		if (next(Hit(DMG_SLASH, 2 * P.spatter.reach))) then fail("a hit beyond reach spattered") end
	end)
end)
