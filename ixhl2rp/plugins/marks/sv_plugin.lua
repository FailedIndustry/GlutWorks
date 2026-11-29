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

-- Blood. A wound puts `spurt[1] + spurt[2] * severity / 100` on its place at once, and while it's open
-- bleeds `open` a second there at severity 100 (in proportion below it: a bad wound left open soaks its place
-- in three minutes, a light one half of it in ten); lying on the ground, `pool` of that soaks the side
-- underneath as well. Fresh blood dries in `dry` seconds from full, from its edges in (it loses a share of
-- its reach a second): what it covered stays as a stain, the kind it `dries` into. Under the fresh blood
-- the stain is still `wet` (kept with the marks, never shown): water takes that with the fresh blood, so
-- blood rinsed at once leaves next to nothing and blood half dried leaves its dried half, while a stain
-- already set under new blood stays for soap.
PLUGIN.bleeding = {spurt = {0.1, 0.25}, open = 1 / 180, pool = 0.5, dry = 900}
PLUGIN.dries = {blood = "oldblood", xen = "oldxen"}
PLUGIN.wet = {blood = "wetblood", xen = "wetxen"}

-- A hit that draws blood spatters a player within `reach` units of it whom it is in front of, by up to
-- `amount` times its severity / 100, less with distance; a cut dealt at arm's length (`melee`) bloodies
-- the cuff of the hand that dealt it by `cuff` times that.
PLUGIN.spatter = {reach = 64, amount = 0.6, melee = 96, cuff = 0.5}

-- What water takes off per second, by how deep it is (Player:WaterLevel(): 1 the feet, 2 the waist,
-- 3 under); a number is every zone of the kind. Water takes dust and fresh blood: grime and dried blood
-- take soap (the laundromat, to come).
PLUGIN.washing = {
	[1] = {dust = {feet = 0.02}, blood = {footL = 0.05, footR = 0.05}, xen = {footL = 0.05, footR = 0.05}},
	[2] = {dust = {feet = 0.1, knees = 0.08, seat = 0.08, back = 0.03, front = 0.03},
		blood = {footL = 0.1, footR = 0.1, legL = 0.1, legR = 0.1, waist = 0.05, waistBack = 0.05},
		xen = {footL = 0.1, footR = 0.1, legL = 0.1, legR = 0.1, waist = 0.05, waistBack = 0.05}},
	[3] = {dust = 0.25, blood = 0.3, xen = 0.3}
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

local function Amount(marks, kind, zone)
	return marks[kind] and marks[kind][zone] or 0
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
		-- (only what shows: not the wet beneath fresh blood)
		for zone, amount in pairs(self.zones[kind] and zones or {}) do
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
				PLUGIN:Take(marks, name, z, amount)
			end
		end
	end

	Store(client, character, marks)
end

-- Takes `amount` of `kind` off `zone` of `marks`; with fresh blood, as much of the stain beneath as is still
-- wet goes too.
function PLUGIN:Take(marks, kind, zone, amount)
	local wet = self.wet[kind]

	if (wet) then
		local old = self.dries[kind]
		local under = math.min(amount, Amount(marks, kind, zone), Amount(marks, wet, zone), Amount(marks, old, zone))

		Change(marks, old, zone, -under)
		Change(marks, wet, zone, -under)
	end

	Change(marks, kind, zone, -amount)

	for fresh, old in pairs(self.dries) do
		if (kind == fresh or kind == old) then self:Settle(marks, fresh, zone) end
	end
end

-- Keeps what's wet of `fresh`'s stain in `zone` to what fresh blood still covers and the stain still holds
-- (soap taking the stain takes its wet with it).
function PLUGIN:Settle(marks, fresh, zone)
	local wet = self.wet[fresh]
	local left = math.min(Amount(marks, fresh, zone), Amount(marks, self.dries[fresh], zone))

	Change(marks, wet, zone, math.min(0, left - Amount(marks, wet, zone)))
end

-- Water `depth` deep (Player:WaterLevel()) washes `marks` for `delta` seconds.
function PLUGIN:Wash(marks, depth, delta)
	for kind, zones in pairs(self.washing[math.min(depth, 3)] or {}) do
		if (isnumber(zones)) then
			for _, zone in ipairs(self.zones[kind]) do
				self:Take(marks, kind, zone, zones * delta)
			end
		else
			for zone, rate in pairs(zones) do
				self:Take(marks, kind, zone, rate * delta)
			end
		end
	end
end

local XEN = {[BLOOD_COLOR_YELLOW] = true, [BLOOD_COLOR_GREEN] = true, [BLOOD_COLOR_ANTLION] = true,
	[BLOOD_COLOR_ANTLION_WORKER] = true}

-- The kind of mark `entity`'s blood makes: "blood", "xen" for Xen creatures (headcrabs, antlions,
-- vortigaunts), or nil when it doesn't bleed. A zombie bleeds its host's blood.
function PLUGIN:BloodKind(entity)
	local color = IsValid(entity) and entity:GetBloodColor()

	if (color == BLOOD_COLOR_RED or color == BLOOD_COLOR_ZOMBIE) then return "blood" end
	if (XEN[color]) then return "xen" end
end

local SIDED = {chest = {"chest", "chestBack"}, waist = {"waist", "waistBack"}}
local LIMBS = {arms = {"armL", "armR"}, legs = {"legL", "legR"}, feet = {"footL", "footR"}}

-- The zone a wound to `region` of `entity` bleeds from: by which side of them `pos` is, the front and the
-- left when there's no `pos`. The head bleeds onto the collar.
function PLUGIN:WoundZone(entity, region, pos)
	local front, left = true, true

	if (pos) then
		local facing = Angle(0, entity:IsPlayer() and entity:EyeAngles().y or entity:GetAngles().y, 0)
		local offset = pos - entity:GetPos()

		front, left = offset:Dot(facing:Forward()) >= 0, offset:Dot(facing:Right()) <= 0
	end

	if (SIDED[region]) then return SIDED[region][front and 1 or 2] end
	if (LIMBS[region]) then return LIMBS[region][left and 1 or 2] end

	return "head"
end

-- The zone `client`'s wound to `region` bleeds into: where it was struck, or (the wound older than this
-- connection) the zone of that region with the most of `kind` on it.
function PLUGIN:BleedZone(client, marks, kind, region)
	local known = client.ixMarksWounds and client.ixMarksWounds[region]

	if (known) then return known end

	local zones, best = marks[kind] or {}, self:WoundZone(client, region)

	for _, zone in ipairs(SIDED[region] or LIMBS[region] or {}) do
		if ((zones[zone] or 0) > (zones[best] or 0)) then best = zone end
	end

	return best
end

-- `client`'s open wounds bleed into `marks` over `delta` seconds, and into `down` (the side on the ground)
-- as well when they're lying on it.
function PLUGIN:Bleed(client, marks, delta, down)
	local kind = self:BloodKind(client)

	if (!kind or !ix.body) then return end

	for region, wound in pairs(ix.body.GetWounds(client)) do
		if (istable(wound) and wound.state == "open" and isnumber(wound.severity)) then
			local amount = self.bleeding.open * math.min(wound.severity, 100) / 100 * delta

			Change(marks, kind, self:BleedZone(client, marks, kind, region), amount)

			if (down) then Change(marks, kind, down, amount * self.bleeding.pool) end
		end
	end
end

-- Fresh blood in `marks` dries over `delta` seconds: it gives up its reach from the edges in, and what it
-- covered stays as a stain, wet where the fresh blood still lies on it.
function PLUGIN:Dry(marks, delta)
	for fresh, old in pairs(self.dries) do
		local wet, zones = self.wet[fresh], {}

		for zone in pairs(marks[fresh] or {}) do zones[zone] = true end
		for zone in pairs(marks[wet] or {}) do zones[zone] = true end

		for zone in pairs(zones) do
			local amount, stain = Amount(marks, fresh, zone), Amount(marks, old, zone)

			if (amount > stain) then
				Change(marks, old, zone, amount - stain)
				Change(marks, wet, zone, amount - stain)
			end

			Change(marks, fresh, zone, -delta / self.bleeding.dry)

			-- dried from its edges in: only what fresh blood still covers is wet
			self:Settle(marks, fresh, zone)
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

	-- lying on the back through an act, open wounds soak it too
	self:Bleed(client, marks, delta, depth == 0 and self:Seated(client) == "back" and "back" or nil)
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

-- A body over `delta` seconds: the side it lies on gathers dust while it lies still; the open wounds of
-- the character lying in it go on bleeding, into that side as well; and what blood it gathered dries.
function PLUGIN:Lie(body, delta)
	local physics = body:GetPhysicsObject()
	local side = self:DownSide(body)
	local gathered = body.ixMarksGathered

	if (side and IsValid(physics) and physics:GetVelocity():Length() < 20) then
		Change(gathered, "dust", side, self.rates.lie * delta * self:Dirt(body))
	end

	local character = ix.char.loaded[body.ixMarksCharacter]
	local client = character and character:GetPlayer()

	if (IsValid(client) and client:GetCharacter() == character and client:Alive()) then
		self:Bleed(client, gathered, delta, side)
	end

	self:Dry(gathered, delta)
	self:Dress(body)
end

function PLUGIN:MarksTick(delta)
	for _, client in player.Iterator() do
		local character = client:GetCharacter()

		if (character and client:Alive()) then
			local marks = ix.marks.Get(character)

			-- down in a body, the body gathers (Lie); blood dries whatever they're doing
			if (!IsValid(client.ixRagdoll) and client:GetMoveType() != MOVETYPE_NOCLIP) then
				self:Wear(client, marks, delta)
			end

			self:Dry(marks, delta)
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

	-- where the last character's wounds were struck
	client.ixMarksWounds = nil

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

	-- a body made at death takes the blood of the hit that killed
	if (!client:Alive()) then self:Killed(client) end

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

-- A blow struck at rock from close by (mining an ore node) grimes the hands that struck it. Where a hit
-- lands on a player is kept, for the wound it may make (body's, after this) and the blood it draws.
function PLUGIN:EntityTakeDamage(target, damage)
	local attacker = damage:GetAttacker()

	if (target:IsPlayer()) then
		local pos = damage:GetDamagePosition()
		local wound, severity

		if (ix.body and ix.body.DamageWound) then wound, severity = ix.body.DamageWound(damage) end

		target.ixMarksHit = {pos = !pos:IsZero() and pos or nil, at = CurTime(), wound = wound, severity = severity,
			damageType = damage:GetDamageType()}
	end

	if (target.IsOreNode and !target:IsDepleted() and IsValid(attacker) and attacker:IsPlayer()
		and (damage:IsDamageType(DMG_CLUB) or damage:IsDamageType(DMG_SLASH))
		and attacker:GetPos():DistToSqr(target:GetPos()) < 160 * 160) then
		ix.marks.Add(attacker, "grime", "hands", self.rates.strike)
	end
end

-- The blood a wound to `region` of `client` puts on their suit at once, where `pos` struck it (nil: the
-- front, the left); the zone is kept for its bleeding.
function PLUGIN:Spurt(client, region, severity, pos)
	local kind = self:BloodKind(client)

	if (!kind) then return end

	local zone = self:WoundZone(client, region, pos)
	local spurt = self.bleeding.spurt

	client.ixMarksWounds = client.ixMarksWounds or {}
	client.ixMarksWounds[region] = zone
	ix.marks.Add(client, kind, zone, spurt[1] + spurt[2] * math.min(severity, 100) / 100)
end

-- A wound bleeds at once where it was struck: the hit kept this tick, if it made it, and as much as that hit,
-- since a hit on a wound already open worsens that wound (body reports the worsened one). A wound with no hit
-- (an admin's) bleeds as much as it is.
function PLUGIN:OnCharacterWounded(client, wound)
	local hit = client.ixMarksHit
	local struck = hit and hit.at == CurTime() and !hit.bled

	if (struck) then hit.bled = true end

	self:Spurt(client, wound.region, struck and hit.severity or wound.severity, struck and hit.pos or nil)
end

function PLUGIN:OnWoundHealed(client, region)
	if (client.ixMarksWounds) then client.ixMarksWounds[region] = nil end
end

-- The hit that kills makes no wound (body wounds only the living) but bleeds all the same, before the
-- body made from the player takes their marks.
function PLUGIN:Killed(client)
	local hit = client.ixMarksHit

	if (!hit or hit.bled or hit.at != CurTime() or !hit.wound) then return end

	hit.bled = true
	self:Spurt(client, ix.body.HitGroupToRegion(client:LastHitGroup(), hit.damageType), hit.severity, hit.pos)
end

function PLUGIN:PlayerDeath(client)
	self:Killed(client)
end

-- A hit that draws blood (what would wound a player: a cut or a shot) spatters whoever stands close in
-- front of it, and the cuff of the hand that cut it at arm's length.
function PLUGIN:PostEntityTakeDamage(target, damage, took)
	if (!took or !ix.body or !ix.body.DamageWound) then return end

	local kind = self:BloodKind(target)
	local wound, severity = ix.body.DamageWound(damage)

	if (!kind or !wound) then return end

	local pos, spatter = damage:GetDamagePosition(), self.spatter
	local attacker, share = damage:GetAttacker(), severity / 100

	if (pos:IsZero()) then pos = target:WorldSpaceCenter() end

	for _, client in player.Iterator() do
		if (client != target and client:Alive() and client:GetCharacter() and client:GetMoveType() != MOVETYPE_NOCLIP) then
			local offset = pos - client:WorldSpaceCenter()
			local distance = offset:Length()

			if (distance < spatter.reach and offset:Dot(Angle(0, client:EyeAngles().y, 0):Forward()) > 0) then
				ix.marks.Add(client, kind, "spatter", spatter.amount * share * (1 - distance / spatter.reach))
			end

			if (client == attacker and wound == "cut" and distance < spatter.melee) then
				ix.marks.Add(client, kind, "cuffR", spatter.cuff * share)
			end
		end
	end
end
