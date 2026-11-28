local PLUGIN = PLUGIN

ix.marks = ix.marks or {}

-- Seconds between updates of every player's and body's marks.
PLUGIN.tickTime = 5

-- How fast each zone gathers, per second, on the ground that marks most (1 is as marked as it gets; a
-- mark creeps further from where it starts as it grows).
PLUGIN.rates = {
	walk = 1 / 3600, -- the feet, on foot and moving on dirt: the shoes in ten minutes, to the knees in an hour
	run = 1.6, -- running kicks up this much more
	kneel = 1 / 600, -- the knees, crouched: ten minutes
	sit = 1 / 300, -- the seat, sitting on the ground (an act): five minutes
	lie = 1 / 240, -- the side a body lies on, still on the ground: four minutes
	wear = {collar = 1 / 36000}, -- the collar and cuffs, from wearing the suit at all: ten hours
	strike = 1 / 150 -- the hands, each blow struck at rock
}

-- How much of the ground comes off on the suit, by what it is made of (a trace's MatType); anything else
-- is `other`. The rates above are for 1.
PLUGIN.ground = {
	[MAT_SAND] = 1.2, [MAT_DIRT] = 1, [MAT_SLOSH] = 1, [MAT_GRASS] = 0.5, [MAT_FOLIAGE] = 0.5,
	[MAT_CONCRETE] = 0.25, [MAT_WOOD] = 0.15, [MAT_TILE] = 0.1, [MAT_METAL] = 0.1, [MAT_GRATE] = 0.1,
	[MAT_VENT] = 0.1, [MAT_PLASTIC] = 0.1, [MAT_GLASS] = 0.05, [MAT_SNOW] = 0,
	other = 0.2
}

-- The sequences of Helix's acts that put a player on the ground, and the zone that touches it.
PLUGIN.seated = {
	sit_ground = "seat", plazaidle4 = "seat", injured1 = "seat",
	d1_town05_wounded_idle_1 = "seat", d1_town05_wounded_idle_2 = "seat", d1_town05_winston_down = "back"
}

-- What water takes off per second, by how deep it is (Player:WaterLevel(): 1 the feet, 2 the waist,
-- 3 under). Water takes dust only: grime takes soap (the laundromat, to come).
PLUGIN.washing = {
	[1] = {dust = {feet = 0.02}},
	[2] = {dust = {feet = 0.1, knees = 0.08, seat = 0.08, back = 0.03, front = 0.03}},
	[3] = {dust = {feet = 0.25, knees = 0.25, seat = 0.25, back = 0.25, front = 0.25}}
}

-- Bodies made from living players. Each keeps what it gathers lying there (body.ixMarksGathered) and
-- wears its character's marks with that on top.
PLUGIN.bodies = PLUGIN.bodies or {}
-- What bodies gathered for characters who weren't loaded when the body went, added when they next are.
PLUGIN.pending = PLUGIN.pending or {}

-- Changes `kind`'s `zone` in `marks` by `delta`, kept between 0 and 1. Amounts keep their full precision:
-- the slowest sources add a ten-thousandth a tick, and clients see marks only in steps anyway.
local function Change(marks, kind, zone, delta)
	local zones = marks[kind] or {}
	local amount = math.Clamp((zones[zone] or 0) + delta, 0, 1)

	zones[zone] = amount > 0 and amount or nil
	marks[kind] = next(zones) and zones or nil
end

-- `marks` with `gathered` added on top, as a new table.
local function Plus(marks, gathered)
	local sum = table.Copy(marks)

	for kind, zones in pairs(gathered) do
		for zone, amount in pairs(zones) do
			Change(sum, kind, zone, amount)
		end
	end

	return sum
end

local function Same(a, b)
	if (a == nil or b == nil) then return a == b end

	for key, value in pairs(a) do
		if (istable(value) and !Same(value, b[key]) or !istable(value) and b[key] != value) then return false end
	end

	for key in pairs(b) do
		if (a[key] == nil) then return false end
	end

	return true
end

-- What clients are told of `marks`: each zone in steps of 1/STEPS and the seed that makes this character's
-- marks their own, or nil when none would show.
function PLUGIN:Sent(marks, seed)
	local sent

	for kind, zones in pairs(marks) do
		for zone, amount in pairs(zones) do
			local step = math.floor(amount * self.STEPS + 0.5)

			if (step > 0) then
				sent = sent or {seed = seed}
				sent[kind] = sent[kind] or {}
				sent[kind][zone] = step
			end
		end
	end

	return sent
end

function PLUGIN:Publish(entity, marks, seed)
	local sent = self:Sent(marks, seed)

	if (!Same(entity:GetNetVar("marks"), sent)) then
		entity:SetNetVar("marks", sent)
	end
end

local function Seed(character)
	return character:GetID() % 65536
end

--- The marks on `character`: {kind = {zone = 0..1}}. Change them through ix.marks.Add and ix.marks.Wash.
function ix.marks.Get(character)
	return character:GetData("marks") or {}
end

-- Shows on `body` its character's marks as they are now (or as they were when it went down, while the
-- character isn't loaded) with what the body has gathered on top.
function PLUGIN:Dress(body)
	local character = ix.char.loaded[body.ixMarksCharacter]
	local marks = character and ix.marks.Get(character) or body.ixMarks

	self:Publish(body, Plus(marks, body.ixMarksGathered), body.ixMarksSeed)
end

local function Store(client, character, marks)
	character:SetData("marks", next(marks) and marks or nil, true)
	PLUGIN:Publish(client, marks, Seed(character))

	-- a body the character is lying in wears the change too
	for body in pairs(PLUGIN.bodies) do
		if (IsValid(body) and body.ixMarksCharacter == character:GetID()) then
			PLUGIN:Dress(body)
		end
	end
end

local function Known(kind, zone)
	for _, name in ipairs(PLUGIN.zones[kind] or {}) do
		if (name == zone) then return true end
	end
end

--- Adds `amount` of `kind` to `zone` of `client`'s marks (every zone of the kind when `zone` is nil).
function ix.marks.Add(client, kind, zone, amount)
	local character = client:GetCharacter()

	if (!character or !PLUGIN.zones[kind] or zone and !Known(kind, zone)) then return end

	local marks = ix.marks.Get(character)

	for _, name in ipairs(zone and {zone} or PLUGIN.zones[kind]) do
		Change(marks, kind, name, amount)
	end

	Store(client, character, marks)
end

--- Takes `amount` of `kind` off `zone` (every zone of the kind when `zone` is nil; every kind when `kind` is).
function ix.marks.Wash(client, kind, zone, amount)
	local character = client:GetCharacter()

	if (!character) then return end

	local marks = ix.marks.Get(character)

	for name, zones in pairs(PLUGIN.zones) do
		if (!kind or name == kind) then
			for _, z in ipairs(zone and {zone} or zones) do
				Change(marks, name, z, -amount)
			end
		end
	end

	Store(client, character, marks)
end

function PLUGIN:Wash(marks, depth, delta)
	for kind, zones in pairs(self.washing[math.min(depth, 3)] or {}) do
		for zone, rate in pairs(zones) do
			Change(marks, kind, zone, -rate * delta)
		end
	end
end

-- What `entity` stands or lies on, as a MatType, or nil when it is off the ground.
function PLUGIN:Ground(entity)
	local pos = entity:GetPos()
	local trace = util.TraceLine({start = pos + Vector(0, 0, 8), endpos = pos - Vector(0, 0, 24), filter = entity,
		mask = MASK_PLAYERSOLID})

	return trace.Hit and trace.MatType or nil
end

-- How much of the ground under `entity` comes off on it: 0 off the ground.
function PLUGIN:Dirt(entity)
	local material = self:Ground(entity)

	return material and (self.ground[material] or self.ground.other) or 0
end

-- The zone `client` has on the ground through an act (sitting, lying wounded), or nil. Models name their
-- sequences in any case ("Sit_Ground").
function PLUGIN:Seated(client)
	local sequence = client:GetNetVar("forcedSequence")

	return sequence and self.seated[client:GetSequenceName(sequence):lower()]
end

-- A living player's marks over `delta` seconds: what they walk, kneel, sit and wade in, and wearing the suit.
function PLUGIN:Wear(client, marks, delta)
	local depth = client:WaterLevel()
	local rates = self.rates

	if (depth > 0) then
		self:Wash(marks, depth, delta)
	else
		local seated = self:Seated(client)

		if (seated) then
			Change(marks, "dust", seated, (seated == "seat" and rates.sit or rates.lie) * delta * self:Dirt(client))
		elseif (client:OnGround()) then
			local speed = client:GetVelocity():Length2D()

			if (speed > 30) then
				local running = speed > 180 and rates.run or 1

				Change(marks, "dust", "feet", rates.walk * running * delta * self:Dirt(client))
			end

			if (client:Crouching()) then
				Change(marks, "dust", "knees", rates.kneel * delta * self:Dirt(client))
			end
		end
	end

	for zone, rate in pairs(rates.wear) do
		Change(marks, "grime", zone, rate * delta)
	end
end

-- Which side of a body faces the ground: "back", "front", or nil when it lies on its side or isn't
-- lying at all. The chest bone's -Y axis points out of the chest.
function PLUGIN:DownSide(body)
	local bone = body:LookupBone("ValveBiped.Bip01_Spine2")
	local matrix = bone and body:GetBoneMatrix(bone)

	if (!matrix) then return end

	local outward = -matrix:GetRight()

	if (outward.z > 0.5) then return "back" end
	if (outward.z < -0.5) then return "front" end
end

-- A body over `delta` seconds: the side it lies on gathers dust while it lies still.
function PLUGIN:Lie(body, delta)
	local physics = body:GetPhysicsObject()
	local side = IsValid(physics) and physics:GetVelocity():Length() < 20 and self:DownSide(body)

	if (side) then
		Change(body.ixMarksGathered, "dust", side, self.rates.lie * delta * self:Dirt(body))
		self:Dress(body)
	end
end

function PLUGIN:MarksTick(delta)
	for _, client in player.Iterator() do
		local character = client:GetCharacter()

		if (character and client:Alive() and !IsValid(client.ixRagdoll) and client:GetMoveType() != MOVETYPE_NOCLIP) then
			local marks = ix.marks.Get(character)

			self:Wear(client, marks, delta)
			Store(client, character, marks)
		end
	end

	for body in pairs(self.bodies) do
		if (IsValid(body)) then
			self:Lie(body, delta)
		else
			self.bodies[body] = nil
		end
	end
end

function PLUGIN:InitializedPlugins()
	timer.Create("ixMarks", self.tickTime, 0, function()
		self:MarksTick(self.tickTime)
	end)
end

-- What a body gathered goes to its character: at once while the character is loaded, else when it next is.
-- Only what the body gathered: anything the character got while lying there is theirs already.
function PLUGIN:Adopt(id, gathered)
	if (!next(gathered)) then return end

	local character = ix.char.loaded[id]

	if (!character) then
		self.pending[id] = Plus(self.pending[id] or {}, gathered)
		return
	end

	local marks = Plus(ix.marks.Get(character), gathered)
	local client = character:GetPlayer()

	if (IsValid(client) and client:GetCharacter() == character) then
		Store(client, character, marks)
	else
		character:SetData("marks", next(marks) and marks or nil, true)
	end
end

function PLUGIN:PlayerLoadedCharacter(client, character)
	local id = character:GetID()
	local gathered = self.pending[id]

	if (gathered) then
		local marks = Plus(ix.marks.Get(character), gathered)

		character:SetData("marks", next(marks) and marks or nil, true)
		self.pending[id] = nil
	end

	self:Publish(client, ix.marks.Get(character), Seed(character))
end

-- Every body made from a player wears their marks; one made from the living (knocked out, asleep) lies
-- in them and keeps what it gathers for its character.
function PLUGIN:OnPlayerRagdollCreated(client, ragdoll)
	local character = client:GetCharacter()

	if (!character) then return end

	ragdoll:SetNetVar("marks", client:GetNetVar("marks"))

	if (client:Alive()) then
		ragdoll.ixMarks = table.Copy(ix.marks.Get(character))
		ragdoll.ixMarksGathered = {}
		ragdoll.ixMarksCharacter = character:GetID()
		ragdoll.ixMarksSeed = Seed(character)
		self.bodies[ragdoll] = true
	end
end

function PLUGIN:EntityRemoved(entity)
	if (!self.bodies[entity]) then return end

	self.bodies[entity] = nil

	if (entity.ixMarksCharacter and !entity:GetNetVar("isDeadPlayer")) then
		self:Adopt(entity.ixMarksCharacter, entity.ixMarksGathered)
	end
end

-- A blow struck at rock from close by (mining an ore node) grimes the hands that struck it.
function PLUGIN:EntityTakeDamage(target, damage)
	local attacker = damage:GetAttacker()

	if (target.IsOreNode and !target:IsDepleted() and IsValid(attacker) and attacker:IsPlayer()
		and (damage:IsDamageType(DMG_CLUB) or damage:IsDamageType(DMG_SLASH))
		and attacker:GetPos():DistToSqr(target:GetPos()) < 160 * 160) then
		ix.marks.Add(attacker, "grime", "hands", self.rates.strike)
	end
end
