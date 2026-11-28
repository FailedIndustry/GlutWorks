local PLUGIN = PLUGIN

ix.marks = ix.marks or {}

-- Seconds between updates of every player's and body's marks.
PLUGIN.tickTime = 5

-- How fast each zone gathers, per second (1 is as marked as it gets).
PLUGIN.rates = {
	-- on foot and moving, outdoors: the hems in about two hours of walking, the seat in four, the jacket in six
	walk = {hems = 1 / 7200, seat = 1 / 14400, body = 1 / 21600},
	indoors = 0.35, -- walking indoors gathers this share of it
	kneel = 1 / 600, -- the knees, crouched: ten minutes
	lie = 1 / 240, -- the side a body lies on, still on the ground: four minutes
	wear = {collar = 1 / 36000} -- the collar and cuffs, from wearing the suit at all: ten hours
}

-- What water takes off per second, by how deep it is (Player:WaterLevel(): 1 the feet, 2 the waist,
-- 3 under). Water alone barely shifts grime; it takes soap (the laundromat, to come).
PLUGIN.washing = {
	[1] = {dust = {hems = 0.02}},
	[2] = {dust = {hems = 0.1, seat = 0.08, knees = 0.08, back = 0.03, front = 0.03, body = 0.02}},
	[3] = {dust = {hems = 0.25, seat = 0.25, knees = 0.25, back = 0.25, front = 0.25, body = 0.25},
		grime = {collar = 0.004}}
}

-- Bodies made from living players, each carrying its own copy of the marks it lies in.
PLUGIN.bodies = PLUGIN.bodies or {}
-- What a body left of a character's marks, kept until that character is next loaded.
PLUGIN.pending = PLUGIN.pending or {}

-- Changes `kind`'s `zone` in `marks` by `delta`, kept between 0 and 1.
local function Change(marks, kind, zone, delta)
	local zones = marks[kind] or {}
	local amount = math.Clamp((zones[zone] or 0) + delta, 0, 1)

	zones[zone] = amount >= 0.0005 and math.Round(amount, 4) or nil
	marks[kind] = next(zones) and zones or nil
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

local function Store(client, character, marks)
	character:SetData("marks", next(marks) and marks or nil, true)
	PLUGIN:Publish(client, marks, Seed(character))
end

--- Adds `amount` of `kind` to `zone` of `client`'s marks (every zone of the kind when `zone` is nil).
function ix.marks.Add(client, kind, zone, amount)
	local character = client:GetCharacter()

	if (!character or !PLUGIN.zones[kind]) then return end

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

-- A living player's marks over `delta` seconds: what they walk, kneel and wade in, and wearing the suit.
function PLUGIN:Wear(client, marks, delta)
	local depth = client:WaterLevel()
	local rates = self.rates

	if (depth > 0) then
		self:Wash(marks, depth, delta)
	elseif (client:OnGround()) then
		if (client:GetVelocity():Length2D() > 30) then
			local place = 1

			if (ix.weather and !ix.weather.GetExposure(client).outdoors) then
				place = rates.indoors
			end

			for zone, rate in pairs(rates.walk) do
				Change(marks, "dust", zone, rate * delta * place)
			end
		end

		if (client:Crouching()) then
			Change(marks, "dust", "knees", rates.kneel * delta)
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
		Change(body.ixMarks, "dust", side, self.rates.lie * delta)
		self:Publish(body, body.ixMarks, body.ixMarksSeed)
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

-- A body left by a character who is back takes its marks with them; one whose character is away keeps
-- them for when they are loaded.
function PLUGIN:Adopt(id, marks)
	local character = ix.char.loaded[id]
	local client = character and character:GetPlayer()

	if (IsValid(client) and client:GetCharacter() == character) then
		Store(client, character, marks)
	else
		self.pending[id] = marks
	end
end

function PLUGIN:PlayerLoadedCharacter(client, character)
	local id = character:GetID()

	if (self.pending[id]) then
		character:SetData("marks", next(self.pending[id]) and self.pending[id] or nil, true)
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
		ragdoll.ixMarksCharacter = character:GetID()
		ragdoll.ixMarksSeed = Seed(character)
		self.bodies[ragdoll] = true
	end
end

function PLUGIN:EntityRemoved(entity)
	if (!self.bodies[entity]) then return end

	self.bodies[entity] = nil

	if (entity.ixMarksCharacter and !entity:GetNetVar("isDeadPlayer")) then
		self:Adopt(entity.ixMarksCharacter, entity.ixMarks)
	end
end
