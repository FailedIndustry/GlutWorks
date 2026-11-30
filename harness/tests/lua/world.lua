-- A stand-in for the engine, enough to load a plugin's real server files and drive them: entities that stand
-- somewhere, players with characters and inventories, items, the net library, traces and the data store. It is
-- no game: a trace hits only what a test tells it to, angles turn only about yaw, and nothing is drawn. What it
-- catches is the server glue calling something wrong.
require("shim")

local world = {}

world.entities = {}
world.players = {}
world.notices = {}
world.sounds = 0

local nextIndex = 1

-- ------------------------------------------------------------------ constants and small globals

MASK_SOLID, MASK_SHOT, MASK_SOLID_BRUSHONLY = 1, 2, 3
SOLID_VPHYSICS, SIMPLE_USE, USE_ON = 6, 3, 1
RENDERGROUP_BOTH = 2
COLLISION_GROUP_WORLD = 20
angle_zero = nil -- set once Angle exists
color_white = {r = 255, g = 255, b = 255, a = 255}
NULL = setmetatable({}, {__index = function() return function() end end})

function NULL:IsValid() return false end

function Color(r, g, b, a) return {r = r, g = g, b = b, a = a or 255} end
function AddCSLuaFile() end
function Model(path) return path end
function Material(path) return {path = path} end
function MsgC(...) end
function EffectData() return setmetatable({}, {__index = function() return function() end end}) end
function ErrorNoHalt(...) io.stderr:write("ErrorNoHalt: ", ..., "\n") end
function SafeRemoveEntity(entity) if (IsValid(entity)) then entity:Remove() end end

sound = {Play = function() world.sounds = world.sounds + 1 end}

-- ------------------------------------------------------------------ Angle

local ANGLE = {}
ANGLE.__index = ANGLE

function Angle(p, y, r)
	return setmetatable({p = p or 0, y = y or 0, r = r or 0}, ANGLE)
end

angle_zero = Angle()

function ANGLE:Forward()
	local yaw, pitch = math.rad(self.y), math.rad(self.p)

	return Vector(math.cos(yaw) * math.cos(pitch), math.sin(yaw) * math.cos(pitch), -math.sin(pitch))
end

function ANGLE:Right()
	local yaw = math.rad(self.y)

	return Vector(math.sin(yaw), -math.cos(yaw), 0)
end

function ANGLE:Up() return Vector(0, 0, 1) end

local VECTOR = getmetatable(Vector())

function VECTOR:Angle()
	local yaw = math.deg(math.atan2(self.y, self.x))
	local flat = math.sqrt(self.x * self.x + self.y * self.y)
	local pitch = math.deg(math.atan2(-self.z, flat))

	return Angle(pitch, yaw, 0)
end

function VECTOR:WithinAABox(a, b)
	return self.x >= math.min(a.x, b.x) and self.x <= math.max(a.x, b.x) and self.y >= math.min(a.y, b.y)
		and self.y <= math.max(a.y, b.y) and self.z >= math.min(a.z, b.z) and self.z <= math.max(a.z, b.z)
end

function VECTOR:IsZero() return self.x == 0 and self.y == 0 and self.z == 0 end

-- ------------------------------------------------------------------ entities

local ENTITY = {}
ENTITY.__index = ENTITY

world.ENTITY = ENTITY

-- scripted entity classes: class -> ENT table (with Base)
world.classes = {}

local function Lookup(class, key)
	local seen = 0
	local ent = world.classes[class]

	while (ent and seen < 10) do
		if (rawget(ent, key) ~= nil) then
			return rawget(ent, key)
		end

		ent = ent.Base and world.classes[ent.Base]
		seen = seen + 1
	end
end

function ents_Create(class)
	local entity = setmetatable({
		class = class, pos = Vector(), ang = Angle(), model = "", valid = true, nw = {}, index = nextIndex,
		mins = Vector(-8, -8, 0), maxs = Vector(8, 8, 16),
	}, {__index = function(self, key)
		local fromClass = Lookup(rawget(self, "class"), key)

		if (fromClass ~= nil) then
			return fromClass
		end

		return ENTITY[key]
	end})

	nextIndex = nextIndex + 1

	return entity
end

ents = {}

function ents.Create(class)
	if (not world.classes[class] and class ~= "prop_physics") then
		return NULL
	end

	return ents_Create(class)
end

function ents.FindByClass(class)
	local list = {}

	for _, entity in ipairs(world.entities) do
		if (entity.valid and entity.class == class) then
			list[#list + 1] = entity
		end
	end

	return list
end

function ents.FindInSphere(position, radius)
	local list = {}

	for _, entity in ipairs(world.entities) do
		if (entity.valid and entity.pos:Distance(position) <= radius) then
			list[#list + 1] = entity
		end
	end

	return list
end

function ents.FindInBox(mins, maxs)
	local list = {}

	for _, entity in ipairs(world.entities) do
		local a, b = entity:WorldSpaceAABB()

		if (entity.valid and a.x <= maxs.x and b.x >= mins.x and a.y <= maxs.y and b.y >= mins.y and a.z <= maxs.z
			and b.z >= mins.z) then
			list[#list + 1] = entity
		end
	end

	return list
end

function ents.GetAll()
	return world.entities
end

function Entity(index)
	for _, entity in ipairs(world.entities) do
		if (entity.index == index) then
			return entity
		end
	end

	return NULL
end

function ENTITY:IsValid() return self.valid end
function ENTITY:IsMarkedForDeletion() return not self.valid end
function ENTITY:GetClass() return self.class end
function ENTITY:EntIndex() return self.index end
function ENTITY:IsPlayer() return false end
function ENTITY:IsNPC() return false end
function ENTITY:IsMarkedForDeletion() return not self.valid end
function ENTITY:IsWorld() return false end
function ENTITY:IsRagdoll() return false end
function ENTITY:IsDormant() return false end
function ENTITY:SetPos(pos) self.pos = pos end
function ENTITY:GetPos() return self.pos end
function ENTITY:SetAngles(ang) self.ang = ang end
function ENTITY:GetAngles() return self.ang end
function ENTITY:SetModel(model) self.model = model end
function ENTITY:GetModel() return self.model end
function ENTITY:PhysicsInit() end
function ENTITY:SetSolid() end
function ENTITY:SetUseType() end
function ENTITY:SetMoveType() end
function ENTITY:SetCollisionGroup() end
function ENTITY:DrawShadow() end
function ENTITY:SetColor(color) self.color = color end
function ENTITY:SetNoDraw() end
function ENTITY:SetHealth(health) self.health = health end
function ENTITY:Health() return self.health or 100 end
function ENTITY:EmitSound() world.sounds = world.sounds + 1 end
function ENTITY:OBBMins() return self.mins end
function ENTITY:OBBMaxs() return self.maxs end
function ENTITY:WorldSpaceAABB() return self.pos + self.mins, self.pos + self.maxs end
function ENTITY:WorldSpaceCenter() return self.pos + Vector(0, 0, (self.mins.z + self.maxs.z) / 2) end
function ENTITY:NearestPoint() return self:WorldSpaceCenter() end
function ENTITY:Activate() end
function ENTITY:GetPhysicsObject() return {IsValid = function() return true end, EnableMotion = function() end} end
function ENTITY:SetNW2String(key, value) self.nw[key] = value end
function ENTITY:GetNW2String(key, default) local v = self.nw[key] if (v == nil) then return default end return v end
ENTITY.SetNW2Int, ENTITY.GetNW2Int = ENTITY.SetNW2String, ENTITY.GetNW2String
ENTITY.SetNWInt, ENTITY.GetNWInt = ENTITY.SetNW2Int, ENTITY.GetNW2Int
ENTITY.SetNW2Bool, ENTITY.GetNW2Bool = ENTITY.SetNW2String, ENTITY.GetNW2String
ENTITY.SetNWEntity, ENTITY.GetNWEntity = ENTITY.SetNW2String, ENTITY.GetNW2String
ENTITY.SetNetVar, ENTITY.GetNetVar = ENTITY.SetNW2String, ENTITY.GetNW2String

function ENTITY:LocalToWorld(offset)
	local yaw = math.rad(self.ang.y)
	local c, s = math.cos(yaw), math.sin(yaw)

	return self.pos + Vector(offset.x * c - offset.y * s, offset.x * s + offset.y * c, offset.z)
end

function ENTITY:WorldToLocal(position)
	local d = position - self.pos
	local yaw = -math.rad(self.ang.y)
	local c, s = math.cos(yaw), math.sin(yaw)

	return Vector(d.x * c - d.y * s, d.x * s + d.y * c, d.z)
end

function ENTITY:Spawn()
	world.entities[#world.entities + 1] = self

	local init = Lookup(self.class, "Initialize")

	if (init) then
		init(self)
	end

	hook.Run("OnEntityCreated", self)
end

function ENTITY:Remove()
	if (not self.valid) then
		return
	end

	local onRemove = Lookup(self.class, "OnRemove")

	if (onRemove) then
		onRemove(self)
	end

	hook.Run("EntityRemoved", self)
	self.valid = false

	for i, entity in ipairs(world.entities) do
		if (entity == self) then
			table.remove(world.entities, i)
			break
		end
	end
end

--- Loads a scripted entity file into a class.
function world.LoadEntity(path, class)
	local saved = ENT

	ENT = {}
	Load(path)
	world.classes[class] = ENT
	ENT = saved

	return world.classes[class]
end

--- Makes an entity of a class stand at a position, facing a yaw, as staff or a plugin spawns it.
function world.Spawn(class, position, yaw, prepare)
	local entity = ents.Create(class)

	assert(entity ~= NULL, "no entity class " .. class)
	entity:SetPos(position or Vector())
	entity:SetAngles(Angle(0, yaw or 0, 0))

	if (prepare) then
		prepare(entity)
	end

	entity:Spawn()

	return entity
end

-- ------------------------------------------------------------------ items and inventories

ix.item = ix.item or {}
ix.item.list = ix.item.list or {}
ix.item.instances = {}

local nextItem = 1
local ITEM = {}
ITEM.__index = ITEM

function ITEM:GetData(key, default)
	local v = self.data[key]

	if (v == nil) then
		return default
	end

	return v
end

function ITEM:SetData(key, value) self.data[key] = value end
function ITEM:GetID() return self.id end

function ITEM:Remove()
	if (self.inventory) then
		self.inventory.items[self.id] = nil
	end

	ix.item.instances[self.id] = nil
end

--- Registers an item definition for the tests: {uniqueID, stackLimit, ...}.
function world.DefineItem(uniqueID, fields)
	fields = fields or {}
	fields.uniqueID = uniqueID
	ix.item.list[uniqueID] = fields

	return fields
end

function world.NewItem(uniqueID, data)
	local definition = ix.item.list[uniqueID]

	assert(definition, "no item " .. tostring(uniqueID))

	local item = setmetatable({id = nextItem, uniqueID = uniqueID, data = table.Copy(data or {})}, {
		__index = function(self, key)
			if (ITEM[key] ~= nil) then
				return ITEM[key]
			end

			return definition[key]
		end,
	})

	nextItem = nextItem + 1
	ix.item.instances[item.id] = item

	return item
end

local INVENTORY = {}
INVENTORY.__index = INVENTORY

function world.NewInventory()
	return setmetatable({items = {}, full = false}, INVENTORY)
end

function INVENTORY:Add(uniqueID, quantity, data)
	if (self.full) then
		return false, "noFit"
	end

	local definition = ix.item.list[uniqueID]

	if (not definition) then
		return false, "invalidItem"
	end

	for _ = 1, (definition.stackLimit and 1 or (quantity or 1)) do
		local item = world.NewItem(uniqueID, data)

		if (definition.stackLimit) then
			item.data.quantity = item.data.quantity or quantity or 1
		end

		item.inventory = self
		self.items[item.id] = item
	end

	return true
end

function INVENTORY:GetItems()
	return self.items
end

function INVENTORY:Iter()
	return pairs(self.items)
end

function INVENTORY:GetItemsByUniqueID(uniqueID)
	local list = {}

	for _, item in pairs(self.items) do
		if (item.uniqueID == uniqueID) then
			list[#list + 1] = item
		end
	end

	table.sort(list, function(a, b) return a.id < b.id end)

	return list
end

function INVENTORY:HasItem(uniqueID)
	return self:GetItemsByUniqueID(uniqueID)[1]
end

ix.item.Spawn = function(uniqueID, position, callback, angles, data)
	local item = world.NewItem(uniqueID, data)
	local entity = world.Spawn("ix_item", position)

	entity.item = item
	item.entity = entity
	item.worldPos = position

	if (callback) then
		callback(item, entity)
	end

	return item
end

world.classes.ix_item = {}

-- the stacking plugin's counting, over a stack's data.quantity
ix.stack = {}

function ix.stack.Count(inventory, uniqueID)
	local total = 0

	for _, item in pairs(inventory and inventory.items or {}) do
		if (item.uniqueID == uniqueID) then
			total = total + (item.data.quantity or 1)
		end
	end

	return math.floor(total * 10 + 0.5) / 10
end

function ix.stack.Take(inventory, uniqueID, quantity)
	if (ix.stack.Count(inventory, uniqueID) + 1e-6 < quantity) then
		return false
	end

	local left = quantity

	for id, item in pairs(inventory.items) do
		if (item.uniqueID == uniqueID and left > 1e-6) then
			local have = item.data.quantity or 1
			local take = math.min(have, left)

			item.data.quantity = math.floor((have - take) * 10 + 0.5) / 10
			left = left - take

			if (item.data.quantity <= 1e-6) then
				inventory.items[id] = nil
			end
		end
	end

	return true
end

function ix.stack.Give(inventory, uniqueID, quantity)
	if (not inventory) then
		return false, quantity
	end

	inventory:Add(uniqueID, quantity)

	return true, 0
end

function ix.stack.GiveOrDrop(client, uniqueID, quantity)
	return ix.stack.Give(client:GetCharacter():GetInventory(), uniqueID, quantity)
end

-- ------------------------------------------------------------------ players

local PLAYER = setmetatable({}, {__index = ENTITY})
PLAYER.__index = PLAYER

world.PLAYER = PLAYER

function world.NewPlayer(name, position)
	local inventory = world.NewInventory()
	local character = {
		name = name, data = {}, inventory = inventory, id = #world.players + 1, faction = "citizen",
	}

	function character:GetInventory() return self.inventory end
	function character:GetName() return self.name end
	function character:GetID() return self.id end
	function character:GetData(key, default) local v = self.data[key] if (v == nil) then return default end return v end
	function character:SetData(key, value) self.data[key] = value end
	function character:GetPlayer() return self.player end

	local client = setmetatable({
		class = "player", pos = position or Vector(), ang = Angle(), valid = true, nw = {}, index = nextIndex,
		mins = Vector(-16, -16, 0), maxs = Vector(16, 16, 72), localVars = {}, character = character,
		notices = {}, alive = true, combine = false, team = 1,
	}, PLAYER)

	character.player = client
	nextIndex = nextIndex + 1
	world.players[#world.players + 1] = client
	world.entities[#world.entities + 1] = client

	return client
end

function PLAYER:IsPlayer() return true end
function PLAYER:Name() return self.character and self.character.name or "Player" end
function PLAYER:Nick() return self:Name() end
function PLAYER:GetCharacter() return self.character end
function PLAYER:Alive() return self.alive end
function PLAYER:IsRestricted() return false end
function PLAYER:IsCombine() return self.combine end
function PLAYER:IsAdmin() return self.admin == true end
function PLAYER:Team() return self.team end
function PLAYER:SteamID64() return "7656" .. self.index end
function PLAYER:GetShootPos() return self.pos + Vector(0, 0, 64) end
function PLAYER:EyePos() return self:GetShootPos() end
function PLAYER:GetAimVector() return self.ang:Forward() end
function PLAYER:EyeAngles() return self.ang end
function PLAYER:SetEyeAngles(ang) self.ang = ang end
function PLAYER:SetLocalVar(key, value) self.localVars[key] = value end
function PLAYER:GetLocalVar(key, default) local v = self.localVars[key] if (v == nil) then return default end return v end
function PLAYER:SetAction(text) self.action = text end
function PLAYER:KeyDown() return false end
function PLAYER:SetVelocity(velocity) self.pushed = velocity end
function PLAYER:GetActiveWeapon() return NULL end
function PLAYER:ChatPrint(text) self.notices[#self.notices + 1] = text end
function PLAYER:GetEyeTrace() return {Entity = self.aimed or NULL, HitPos = self.pos} end

function PLAYER:Notify(text)
	self.notices[#self.notices + 1] = text
	world.notices[#world.notices + 1] = text
end

function PLAYER:NotifyLocalized(text) self:Notify(text) end

-- a stared action finishes at once, unless the test holds it
function PLAYER:DoStaredAction(entity, callback, time, onCancel)
	if (world.holdActions) then
		self.heldAction = {callback = callback, cancel = onCancel}
		return
	end

	callback()
end

function PLAYER:LastNotice()
	return self.notices[#self.notices]
end

player = {GetAll = function() return world.players end}

-- ------------------------------------------------------------------ net

net = {receivers = {}, sent = {}}

local outgoing

function net.Start(name) outgoing = {name = name, values = {}} end

for _, kind in ipairs({"String", "UInt", "Int", "Float", "Bool", "Entity", "Vector", "Angle", "Table", "Data", "Type",
	"Double", "Color"}) do
	net["Write" .. kind] = function(value) outgoing.values[#outgoing.values + 1] = value end
end

local function Sent(to)
	outgoing.to = to
	net.sent[#net.sent + 1] = outgoing
end

function net.Send(to) Sent(to) end
function net.Broadcast() Sent("all") end
function net.SendToServer() Sent("server") end
function net.Receive(name, fn) net.receivers[name] = fn end

local incoming

for _, kind in ipairs({"String", "UInt", "Int", "Float", "Bool", "Entity", "Vector", "Angle", "Table", "Data", "Type",
	"Double", "Color"}) do
	net["Read" .. kind] = function()
		local value = table.remove(incoming, 1)

		return value
	end
end

--- Delivers a message to a server receiver as a client would send it, its values in read order.
function world.Receive(name, client, ...)
	local fn = assert(net.receivers[name], "no receiver " .. name)

	incoming = {...}
	fn(0, client)
end

--- The messages of one name sent since the last time asked.
function world.TakeSent(name)
	local found, kept = {}, {}

	for _, message in ipairs(net.sent) do
		if (message.name == name) then
			found[#found + 1] = message
		else
			kept[#kept + 1] = message
		end
	end

	net.sent = kept

	return found
end

netstream = {Start = function(to, name, ...) net.sent[#net.sent + 1] = {name = name, to = to, values = {...}} end,
	Hook = function(name, fn) net.receivers[name] = fn end}

-- ------------------------------------------------------------------ util, traces, filters

util = util or {}

function util.AddNetworkString() end
function util.Effect() end
function util.Compress(text) return text end
function util.Decompress(text) return text end

-- what a trace hits: a test sets world.traceHit to a function(start, endpos, data) returning a trace result
world.traceHit = nil

function util.TraceLine(data)
	local result = world.traceHit and world.traceHit(data.start, data.endpos, data)

	if (result) then
		result.HitPos = result.HitPos or data.endpos
		result.Hit = result.Hit ~= false
		result.HitNormal = result.HitNormal or Vector(0, 0, 1)
		return result
	end

	return {Hit = false, HitPos = data.endpos, HitNormal = Vector(0, 0, 1), Fraction = 1}
end

util.TraceHull = util.TraceLine

local FILTER = {}
FILTER.__index = FILTER

function RecipientFilter()
	return setmetatable({players = {}}, FILTER)
end

function FILTER:AddPVS()
	for _, client in ipairs(world.players) do
		self.players[client] = true
	end
end

function FILTER:AddAllPlayers() self:AddPVS() end
function FILTER:RemovePlayer(client) self.players[client] = nil end
function FILTER:AddPlayer(client) self.players[client] = true end

function FILTER:GetPlayers()
	local list = {}

	for client in pairs(self.players) do
		list[#list + 1] = client
	end

	return list
end

function FILTER:GetCount() return #self:GetPlayers() end

-- ------------------------------------------------------------------ Helix pieces

ix.date = {GetFormatted = function(format) return format:find("%%d") and "29.11.2026 12:00" or "12:00" end}
ix.area = {stored = {}}
ix.util = ix.util or {}
ix.util.Include = function() end
ix.plugin = {list = {}}
-- Helix's data store, in memory
ix.data = {stored = {}}

function ix.data.Get(key, default) local v = ix.data.stored[key] if (v == nil) then return default end return table.Copy(v) end
function ix.data.Set(key, value) ix.data.stored[key] = table.Copy(value) end

ix.log = {Add = function() end, AddRaw = function() end, AddType = function() end}
ix.config = {Get = function(_, default) return default end, Add = function() end}

Schema = {displayed = {}}
FACTION_ADMIN = 99

function Schema:HasCommandRank(client) return client.command == true end

ix.type = {text = 1, optional = 2, player = 4, number = 8, string = 16, bool = 32, character = 64}
ix.command = {list = {}}

function ix.command.Add(name, info) ix.command.list[name] = info end

function Schema:AddCombineDisplayMessage(text, color)
	self.displayed[#self.displayed + 1] = text
end

--- A plugin table for a file to fill (PLUGIN), with Helix's data store in memory. Its methods are called by
--- hook.Run first, as Helix's hook.Call does.
function world.NewPlugin(uniqueID)
	local plugin = {uniqueID = uniqueID, stored = nil}

	function plugin:SetData(value) self.stored = table.Copy(value) end
	function plugin:GetData(default) return table.Copy(self.stored) or default or {} end

	ix.plugin.list[uniqueID] = plugin
	world.plugins = world.plugins or {}
	world.plugins[#world.plugins + 1] = plugin

	return plugin
end

local runHandlers = hook.Run

function hook.Run(name, ...)
	for _, plugin in ipairs(world.plugins or {}) do
		local method = plugin[name]

		if (type(method) == "function") then
			local a, b, c = method(plugin, ...)

			if (a ~= nil) then
				return a, b, c
			end
		end
	end

	return runHandlers(name, ...)
end

--- Runs whatever is waiting on a timer, as the end of a tick would, until nothing new is waiting.
function world.Tick()
	for _ = 1, 10 do
		if (next(timer.pending) == nil) then
			return
		end

		timer.Flush()
	end
end

-- ------------------------------------------------------------------ JSON, sorting, the database

-- JSON round trips go through a deep copy: what the tests care about is that what was saved comes back, not the
-- encoding
function util.TableToJSON(t) return {json = table.Copy(t)} end
function util.JSONToTable(s) return type(s) == "table" and table.Copy(s.json) or nil end

function SortedPairsByMemberValue(t, member, bDescending)
	local keys = {}

	for k in pairs(t) do
		keys[#keys + 1] = k
	end

	table.sort(keys, function(a, b)
		local x, y = t[a][member], t[b][member]

		if (bDescending) then
			return x > y
		end

		return x < y
	end)

	local i = 0

	return function()
		i = i + 1

		if (keys[i] ~= nil) then
			return keys[i], t[keys[i]]
		end
	end
end

function SortedPairs(t)
	local keys = {}

	for k in pairs(t) do
		keys[#keys + 1] = k
	end

	table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)

	local i = 0

	return function()
		i = i + 1

		if (keys[i] ~= nil) then
			return keys[i], t[keys[i]]
		end
	end
end

-- a database of tables of rows, as Helix's query builder sees it (callbacks run at once, as sqlite's do)
world.db = {}

local QUERY = {}
QUERY.__index = QUERY

local function Query(kind, name)
	return setmetatable({kind = kind, name = name, values = {}, updates = {}, wheres = {}}, QUERY)
end

-- like Helix's builder, what an insert and an update set are kept apart, and an update with nothing to set fails
function QUERY:Create() return self end
function QUERY:PrimaryKey() return self end
function QUERY:Insert(key, value) self.values[key] = value return self end
function QUERY:Update(key, value) self.updates[key] = value return self end
function QUERY:Where(key, value) self.wheres[key] = value return self end
function QUERY:Select() return self end
function QUERY:Limit() return self end
function QUERY:OrderByDesc() return self end
function QUERY:Callback(fn) self.callback = fn return self end

local function Matches(row, wheres)
	for key, value in pairs(wheres) do
		if (tostring(row[key]) ~= tostring(value)) then
			return false
		end
	end

	return true
end

function QUERY:Execute()
	local rows = world.db[self.name]

	if (self.kind == "create") then
		world.db[self.name] = rows or {}
	elseif (self.kind == "drop") then
		world.db[self.name] = nil
	elseif (self.kind == "insert") then
		rows[#rows + 1] = table.Copy(self.values)
	elseif (self.kind == "update") then
		if (next(self.updates) == nil) then
			error("UPDATE " .. self.name .. " with nothing to set", 2)
		end

		for _, row in ipairs(rows) do
			if (Matches(row, self.wheres)) then
				for k, v in pairs(self.updates) do
					row[k] = v
				end
			end
		end
	elseif (self.kind == "delete") then
		for i = #rows, 1, -1 do
			if (Matches(rows[i], self.wheres)) then
				table.remove(rows, i)
			end
		end
	elseif (self.kind == "select") then
		local found = {}

		for _, row in ipairs(rows or {}) do
			if (Matches(row, self.wheres)) then
				found[#found + 1] = table.Copy(row)
			end
		end

		if (self.callback) then
			self.callback(found)
		end
	end
end

mysql = {}

function mysql:Create(name) return Query("create", name) end
function mysql:Drop(name) return Query("drop", name) end
function mysql:Insert(name) return Query("insert", name) end
function mysql:Update(name) return Query("update", name) end
function mysql:Delete(name) return Query("delete", name) end
function mysql:Select(name) return Query("select", name) end

return world
