-- Datanet (datanet), layer 3, authority: the regime's root and registry; papers signed at the intake desk; Combine
-- locks reading the cards carried and never the uniform (and the sprint press on a locked door); each fallback on a
-- lock that can ask nothing; a revocation heard at a hub-cabled lock and not at one cut off on its module, until a
-- stick from a served terminal brings it; logging in with a PIN chosen at first use and held after three wrong tries,
-- the apps following the card's scopes; PERSONNEL issuing to someone standing there and revoking; a key exported to
-- a stick and printing a card at an unclaimed terminal that passes a regime lock until LEDGER catches it; a casing
-- opened with a toolkit and the key store read onto a stick; FOUND AN AUTHORITY, a new lock pairing with its card,
-- and a root planted through an open casing; forcefields passing per mode and cycled by a unit's card; and the staff
-- commands. Consoles are worked key by key through the ixDatanetKey receiver, options through PlayerInteractEntity.
--
-- Every check runs in one tick, where timers never fire: segments are worked out by calling RecomputeTopology, a
-- timed action (fitting a module, opening a casing) finishes at once through the bot's DoStaredAction, and a removed
-- device leaves the network at once (RemoveNow). Each check takes away what it made: devices (and what is fitted to
-- them), sessions, the keys and replicas it made (and their rows), the bots' cards. The regime's own keys are never
-- touched; without them every check is skipped.

local Lib = GWH.Lib
local Scoped, Replace, Fresh, Inventory, HasNotice, GiveItem = Lib.Scoped, Lib.Replace, Lib.Fresh, Lib.Inventory,
	Lib.HasNotice, Lib.GiveItem

local S = Lib.NewS()

-- Why these checks can't run, or nil.
local function Missing()
	local datanet = ix.datanet

	if (!datanet or !datanet.CheckCard or !datanet.UseLock or !datanet.kinds or !datanet.kinds.ix_combinelock) then
		return "datanet's authority (layer 3) is not loaded"
	end

	if (!datanet.regime or !datanet.GetKey(datanet.regime.root) or !datanet.GetKey(datanet.regime.registry)) then
		return "the regime's keys are absent"
	end
end

local function Registry()
	return ix.datanet.GetKey(ix.datanet.regime.registry)
end

local function SecretOf(kid)
	local key = ix.datanet.GetKey(kid)

	return key and key.secret or nil
end

-- What a check changes of the datanet's own stores, put back when it ends: every key and replica it made goes, from
-- memory and from their tables (the regime's keys were there before it, and are kept whatever happens), and the
-- Combine visors are spied on rather than told. Returns the visor lines shown meanwhile.
local function Kept(defer)
	local datanet = ix.datanet
	local keys, replicas, shown = {}, {}, {}

	for id in pairs(datanet.keys) do
		keys[id] = true
	end

	for id in pairs(datanet.replicas) do
		replicas[id] = true
	end

	defer(function()
		local regime = datanet.regime
		local made, gone = {}, {}

		for id in pairs(datanet.keys) do
			if (!keys[id] and id != regime.root and id != regime.registry) then
				made[#made + 1] = id
			end
		end

		for _, id in ipairs(made) do
			datanet.keys[id] = nil

			local query = mysql:Delete("ix_dnet_keys")
				query:Where("id", id)
			query:Execute()
		end

		for id in pairs(datanet.replicas) do
			if (!replicas[id]) then
				gone[#gone + 1] = id
			end
		end

		for _, id in ipairs(gone) do
			datanet.replicas[id] = nil
			datanet.dirtyReplicas[id] = nil

			local query = mysql:Delete("ix_dnet_replicas")
				query:Where("id", id)
			query:Execute()
		end
	end)

	Replace(defer, Schema, "AddCombineDisplayMessage", function(_, text)
		shown[#shown + 1] = tostring(text)
	end)

	return shown
end

-- Whether any visor line holds the text.
local function Shown(shown, text)
	for _, line in ipairs(shown) do
		if (line:find(text, 1, true)) then
			return true
		end
	end

	return false
end

-- Takes a device out of the network now, as the end of the tick will: its session goes, what is fitted to it goes
-- with it (Kept takes its replica) rather than onto the floor, and the datanet's own EntityRemoved handler drops it
-- and its cables. The handler does nothing a second time, when the entity really goes.
local function RemoveNow(entity)
	if (!IsValid(entity)) then
		return
	end

	local removed = hook.GetTable().EntityRemoved and hook.GetTable().EntityRemoved.ixDatanetDevices

	ix.datanet.sessions[entity] = nil

	if (entity.dnet) then
		entity.dnet.slots = {}
	end

	if (removed) then
		removed(entity)
	end

	SafeRemoveEntity(entity)
end

-- Registered early, so it runs late: once every device a check placed is gone, the radio links and segments are
-- worked out again, so the next check starts from what really stands.
local function Tidy(defer)
	defer(function()
		ix.datanet.ScanRadio()
		ix.datanet.RecomputeTopology()
	end)
end

-- The way from the bot with the most open floor (as 57_datanet.lua finds it).
local function OpenYaw(bot, room)
	local origin = bot:GetPos() + Vector(0, 0, 8)

	for _, half in ipairs({40, 16}) do
		for _, yaw in ipairs({0, 90, -90, 180, 45, -45, 135, -135}) do
			local trace = util.TraceHull({
				start = origin, endpos = origin + Angle(0, yaw, 0):Forward() * room,
				mins = Vector(-half, -half, 0), maxs = Vector(half, half, 48), filter = bot, mask = MASK_PLAYERSOLID
			})

			if (!trace.Hit and !trace.StartSolid) then
				return yaw
			end
		end
	end

	return 0
end

-- The bot on a spawn point, on its feet, empty-handed, in its own faction, facing open floor level, passing no
-- field. Returns the yaw it faces; everything is put back when the check ends.
local function Ready(defer, bot)
	local home, facing, team = bot:GetPos(), bot:EyeAngles(), bot:Team()

	local function Clean()
		Lib.ResetBotFully(bot)
		Fresh(bot)
		ix.datanet.EndRun(bot)
		bot.ixDatanetKeyWindow = nil
		bot.ixDnetBusy = nil
		bot.ixDnetPass = nil
		bot:SetLocalVar("dnetPass", nil)
		bot:SetAction()
	end

	defer(function()
		bot:SetPos(home)
		bot:SetEyeAngles(facing)
	end)

	defer(function()
		Clean()

		if (bot:Team() != team) then
			bot:SetTeam(team)
		end
	end)

	Lib.ResetBotFully(bot)

	if (bot:IsFrozen()) then
		bot:Freeze(false)
	end

	Lib.Datanet.StandOnDeviceFloor(bot)
	Lib.ClearAround(bot)
	Clean()

	local yaw = OpenYaw(bot, 110)

	bot:SetEyeAngles(Angle(0, yaw, 0))

	return yaw
end

-- A device of `class` `forward` units ahead of the bot along `yaw`, `right` to its right, standing on the floor
-- there, its front to the bot. It's taken out (session, links and all) when the check ends.
local function Place(defer, bot, yaw, class, forward, right)
	local heading = Angle(0, yaw, 0)
	local spot = bot:GetPos() + heading:Forward() * forward + heading:Right() * right
	local floor = util.TraceLine({start = spot + Vector(0, 0, 40), endpos = spot - Vector(0, 0, 120), mask = MASK_SOLID_BRUSHONLY})
	local ground = (floor.Hit and !floor.StartSolid) and floor.HitPos or spot
	local entity = ents.Create(class)

	if (!IsValid(entity)) then
		error("could not create " .. class)
	end

	entity:SetPos(ground)
	entity:SetAngles(Angle(0, yaw + 180, 0))
	entity:Spawn()
	entity:Activate()
	entity:SetPos(ground + Vector(0, 0, -entity:OBBMins().z))

	defer(function() RemoveNow(entity) end)

	return entity
end

-- A lock or field the schema spawns is adopted half a second after it appears (staff placing one adopt it at once);
-- here at once, and claimed for a realm (the regime's by default) unless `realm` is false.
local function Adopted(entity, realm)
	ix.datanet.Adopt(entity)

	if (realm != false) then
		ix.datanet.Claim(entity, realm or ix.datanet.regime.root)
	end

	return entity
end

-- A device placed and claimed for the regime.
local function Regime(defer, bot, yaw, class, forward, right)
	return Adopted(Place(defer, bot, yaw, class, forward, right))
end

-- A forcefield well above the bot, out of everyone's way (its wall runs 480 units to its side), claimed for the
-- regime. Nothing of it is reached by hand: a post is worked by its Use.
local function Field(defer, bot)
	local field = ents.Create("ix_forcefield")

	field:SetPos(bot:GetPos() + Vector(0, 0, 400))
	field:SetAngles(Angle(0, 0, 0))
	field:Spawn()
	field:Activate()

	defer(function() RemoveNow(field) end)

	return Adopted(field)
end

-- What a solid line from the bot's eyes to a device's nearest point meets first, for a failure message.
local function Blocker(bot, entity)
	local eyes = bot:GetShootPos()
	local trace = util.TraceLine({start = eyes, endpos = entity:NearestPoint(eyes), filter = bot, mask = MASK_SOLID})
	local hit = trace.Entity

	return string.format("%.0f units from the eyes, line meets %s, bot at %s", eyes:Distance(entity:NearestPoint(eyes)),
		!trace.Hit and "nothing" or (IsValid(hit) and hit:GetClass() or "the world"), tostring(bot:GetPos()))
end

-- Whether the bot reaches every one of the devices; fails naming the first it doesn't.
local function Reaches(fail, bot, ...)
	for _, entity in ipairs({...}) do
		if (!ix.datanet.CanReach(bot, entity)) then
			fail("the bot cannot reach a " .. entity:GetClass() .. " placed in front of it: " .. Blocker(bot, entity))
			return false
		end
	end

	return true
end

-- A timed action of the bot's (fitting a module, opening a casing, reading a key store) finishes at once: the checks
-- run in one tick.
local function Instant(defer, bot)
	local meta = FindMetaTable("Player")
	local stared = meta.DoStaredAction

	Replace(defer, meta, "DoStaredAction", function(client, entity, callback, time, onCancel, ...)
		if (client == bot) then
			callback()
			return
		end

		return stared(client, entity, callback, time, onCancel, ...)
	end)
end

-- Chooses an option of a device as the held-Use menu sends it; returns the notices said meanwhile.
local function Choose(bot, entity, option, data)
	return S.Notices(bot, function()
		hook.Run("PlayerInteractEntity", bot, entity, option, data)
	end)
end

-- A regime card (or one of `key`'s) at a tier, in someone's hands, naming them.
local function Card(client, tier, key)
	local character = client:GetCharacter()
	local item = GiveItem(Inventory(client), "dnet_card")

	ix.datanet.IssueCard(key or Registry(), item, {char = character:GetID(), name = character:GetName(),
		number = tostring(character:GetData("cid", ""))}, tier, "GWH CHECK")

	return item
end

-- Their hands emptied, and one card in them.
local function OnlyCard(client, tier, key)
	Fresh(client)

	return Card(client, tier, key)
end

local function Serial(item)
	local card = ix.datanet.CardOf(item)

	return card and card.cert.serial or ""
end

-- How a reader takes the cards someone carries, without working it: whether they pass, and how.
local function Reads(reader, client, required)
	local ok, how = ix.datanet.ReaderCheck(reader, client, required or ix.datanet.LockNeed(reader))

	return ok, how
end

-- Works a lock as a press on it does (its rest between presses cleared); returns the notices said.
local function Toggle(lock, client)
	lock.nextUseTime = 0

	return S.Notices(client, function()
		lock:Toggle(client)
	end)
end

-- Whether a replica's access log has a row of that action (and, if given, naming that card).
local function Logged(replica, action, card)
	for _, row in ipairs(replica and ix.datanet.ReplicaRows(replica, "audit") or {}) do
		if (row.data.action == action and (!card or row.data.card == card)) then
			return true
		end
	end

	return false
end

-- Presses one key at a terminal through the ixDatanetKey receiver, read as the client writes it: the entity, the
-- key in 4 bits, then the letters (KEY_CHAR) or how many presses. The receiver's rate window is cleared first.
local function Key(terminal, client, key, value)
	client.ixDatanetKeyWindow = nil
	S.Net("ixDatanetKey", client, {terminal, key, value or 1})
end

-- The screen a terminal shows now, as one string of plain rows (drawn again first).
local function Screen(terminal)
	ix.datanet.Render(ix.datanet.GetSession(terminal))

	return table.concat(ix.datanet.ScreenRows(terminal), "\n")
end

local function Has(terminal, text)
	return Screen(terminal):find(text, 1, true) != nil
end

-- Whether a list on the screen has a row that reads exactly the text (chosen or not).
local function Listed(terminal, text)
	Screen(terminal)

	for _, row in ipairs(ix.datanet.ScreenRows(terminal)) do
		if (row:match("^%s*>?%s*(.-)%s*$") == text) then
			return true
		end
	end

	return false
end

-- Moves a list's choice down until the chosen row (the one marked "> ") holds the text. Returns whether it found it.
local function SelectRow(terminal, client, text)
	for _ = 1, 30 do
		Screen(terminal)

		for _, row in ipairs(ix.datanet.ScreenRows(terminal)) do
			if (row:find("> ", 1, true) and row:find(text, 1, true)) then
				return true
			end
		end

		Key(terminal, client, ix.datanet.KEY_DOWN)
	end

	return false
end

-- Opens a main-menu app by selecting its named row, as a player reads the menu. Returns whether it was
-- there.
local function Open(terminal, client, name)
	local session = ix.datanet.GetSession(terminal)

	-- from the main menu, wherever the session was
	while (#session.stack > 1) do
		ix.datanet.Pop(session)
	end

	-- Later apps can be below the fold or numbered beyond the single-key shortcuts.
	Key(terminal, client, ix.datanet.KEY_PAGEUP)
	Key(terminal, client, ix.datanet.KEY_PAGEUP)
	if (!SelectRow(terminal, client, name)) then return false end

	Key(terminal, client, ix.datanet.KEY_ENTER)
	return true
end

-- The figure the cards page gives a carried card.
local function CardFigure(client, item)
	for i, held in ipairs(ix.datanet.CardsCarried(client)) do
		if (held.item == item) then
			return tostring(i)
		end
	end

	return "1"
end

-- Steps up to a claimed terminal and logs in: PRESENT A CARD, the card (the first carried, or `item`), its PIN (twice
-- when it has none yet). Returns whether the session holds a card now.
local function Login(terminal, client, pin, item)
	local datanet = ix.datanet

	datanet.Operate(terminal, client)
	datanet.Reset(datanet.GetSession(terminal))
	Key(terminal, client, datanet.KEY_CHAR, "1")
	Key(terminal, client, datanet.KEY_CHAR, item and CardFigure(client, item) or "1")
	Key(terminal, client, datanet.KEY_CHAR, pin)
	Key(terminal, client, datanet.KEY_ENTER)

	if (datanet.Page(datanet.GetSession(terminal)).state.first) then
		Key(terminal, client, datanet.KEY_CHAR, pin)
		Key(terminal, client, datanet.KEY_ENTER)
	end

	return datanet.GetSession(terminal).cert != nil
end

-- Logs off and steps away.
local function Leave(terminal, client)
	ix.datanet.Reset(ix.datanet.GetSession(terminal))
	Key(terminal, client, ix.datanet.KEY_LEAVE)
end

-- The cards a client carries now that are not in `before` (a set of items).
local function NewCards(client, before)
	local list = {}

	for _, held in ipairs(ix.datanet.CardsCarried(client)) do
		if (!before[held.item]) then
			list[#list + 1] = held.item
		end
	end

	return list
end

local function CardSet(client)
	local set = {}

	for _, held in ipairs(ix.datanet.CardsCarried(client)) do
		set[held.item] = true
	end

	return set
end

-- A second person ("GWH Target") standing `forward` units along `yaw` from the bot and `right` to its right,
-- empty-handed; put back where it stood when the check ends.
local function Other(defer, bot, yaw, forward, right)
	local other = S.Target()

	if (!IsValid(other) or other == bot) then
		return
	end

	local home = other:GetPos()

	defer(function()
		if (IsValid(other)) then
			Fresh(other)
			other.ixDnetPass = nil
			other:SetLocalVar("dnetPass", nil)
			other:SetPos(home)
		end
	end)

	Lib.ResetBotFully(other)
	Fresh(other)

	local heading = Angle(0, yaw, 0)

	other:SetPos(bot:GetPos() + heading:Forward() * forward + heading:Right() * right)

	return other
end

GWH.Check("datanet authority: the regime's root and registry are there and stored, the registry signed by the root", function(fail)
	local missing = Missing()
	if (missing) then return {skipped = missing} end

	local datanet = ix.datanet
	local root, registry = datanet.GetKey(datanet.regime.root), Registry()

	if (root.name != "CIVIL AUTHORITY") then fail("the regime's root is named " .. tostring(root.name)) end
	if (root.parent != nil) then fail("the regime's root has a parent, " .. tostring(root.parent)) end
	if (root.role != "regime-root") then fail("the regime's root has the role " .. tostring(root.role)) end
	if (registry.name != "CIVIL REGISTRY") then fail("the regime's registry is named " .. tostring(registry.name)) end
	if (registry.parent != root.id or registry.realm != root.id) then
		fail("the registry's parent is " .. tostring(registry.parent) .. " and realm " .. tostring(registry.realm) .. ", not " .. root.id)
	end
	if (!isstring(root.secret) or #root.secret < 32) then fail("the root's secret is " .. tostring(root.secret and #root.secret) .. " characters") end
	if (root.secret == registry.secret) then fail("the root and the registry share a secret") end

	-- made once: one live key of each role
	local roles = {}

	for _, key in pairs(datanet.keys) do
		if (key.role and !key.retired) then
			roles[key.role] = (roles[key.role] or 0) + 1
		end
	end

	if (roles["regime-root"] != 1) then fail(tostring(roles["regime-root"]) .. " live keys have the role regime-root") end
	if (roles["regime-registry"] != 1) then fail(tostring(roles["regime-registry"]) .. " live keys have the role regime-registry") end

	-- the chain a registry card carries: the registry's certificate signed with the root's secret, the root's by itself
	local chain = datanet.KeyChain(registry.id)

	if (#chain != 2) then
		fail("the registry's chain has " .. #chain .. " links, not 2")
	else
		if (chain[1].kid != registry.id or chain[1].parent != root.id) then fail("the chain's first link is not the registry under the root") end
		if (datanet.Sign(root.secret, chain[1]) != chain[1].sig) then fail("the registry's certificate is not signed with the root's secret") end
		if (chain[2].kid != root.id or chain[2].parent != nil) then fail("the chain does not end at the root") end
		if (datanet.Sign(root.secret, chain[2]) != chain[2].sig) then fail("the root's certificate is not signed by itself") end
	end

	-- both stored, secret and all (SQLite answers at once; a server on MySQL answers later, and is not asked)
	for _, key in ipairs({root, registry}) do
		local rows
		local query = mysql:Select("ix_dnet_keys")
			query:Where("id", key.id)
			query:Callback(function(result) rows = istable(result) and result or {} end)
		query:Execute()

		if (rows and #rows == 0) then
			fail(key.name .. " (" .. key.id .. ") is not in ix_dnet_keys")
		elseif (rows and rows[1].secret != key.secret) then
			fail(key.name .. "'s stored secret is not the one in memory")
		end
	end
end)

GWH.Check("datanet authority: papers handed out at the intake desk are signed by the registry, once", function(fail)
	local missing = Missing()
	if (missing) then return {skipped = missing} end

	local datanet = ix.datanet
	local plugin = ix.plugin.list.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end
	if (!ix.item.list.cid) then return {skipped = "the schema's cid item is missing"} end

	Scoped(function(defer)
		Kept(defer)
		Ready(defer, bot)

		local character = bot:GetCharacter()
		local papers = GiveItem(Inventory(bot), "cid")
		local stranger = GiveItem(Inventory(bot), "cid")

		papers:SetData("name", character:GetName())
		papers:SetData("id", "48213")
		stranger:SetData("name", "Someone Else")
		stranger:SetData("id", "99999")

		-- the arriving plugin's hook, its wait for the papers to reach the pockets run at once
		local function Registered()
			Scoped(function(inner)
				Replace(inner, timer, "Simple", function(_, fn) fn() end)
				plugin:CharacterRegistered(bot, character, character:GetName(), "48213")
			end)
		end

		Registered()

		local card = datanet.CardOf(papers)

		if (!card) then return fail("CharacterRegistered left the new papers unsigned") end

		local cert = card.cert

		if (cert.iss != datanet.regime.registry) then fail("the papers are signed by " .. tostring(cert.iss) .. ", not the registry") end
		if (cert.realm != datanet.regime.root) then fail("the papers' realm is " .. tostring(cert.realm)) end
		if (cert.tierName != "CITIZEN") then fail("the papers are " .. tostring(cert.tierName) .. ", not CITIZEN") end
		if ((cert.sub or {}).name != character:GetName()) then fail("the papers name " .. tostring((cert.sub or {}).name)) end
		if ((cert.sub or {}).number != "48213") then fail("the papers carry the number " .. tostring((cert.sub or {}).number)) end
		if ((cert.sub or {}).char != character:GetID()) then fail("the papers name character " .. tostring((cert.sub or {}).char)) end
		if (datanet.HasScope(cert.scopes, "door.secure")) then fail("a citizen's papers open a secure door") end

		local ok, reason = datanet.CheckCard(card, {secretOf = SecretOf, trusted = {[datanet.regime.root] = true}})

		if (!ok) then fail("the signed papers do not check out: " .. tostring(reason)) end

		if (datanet.CardOf(stranger)) then fail("papers with another number were signed too") end

		-- once: registering again leaves the certificate as it was
		Registered()

		if (Serial(papers) != cert.serial) then fail("registering again signed the papers again") end

		if (ix.item.list.cid.ixDatanetDescription and !papers:GetDescription():find(cert.serial, 1, true)) then
			fail("the papers' description does not say what their chip reads: " .. papers:GetDescription())
		end
	end)
end)

GWH.Check("datanet authority: a Combine lock reads the cards carried, never the uniform", function(fail)
	local missing = Missing()
	if (missing) then return {skipped = missing} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		local shown = Kept(defer)

		Tidy(defer)

		local yaw = Ready(defer, bot)
		local team = bot:Team()
		local hub = Regime(defer, bot, yaw, "ix_dnet_hub", 90, 50)
		local lock = Regime(defer, bot, yaw, "ix_combinelock", 50, -30)

		datanet.Connect(hub, lock, 2)
		datanet.RecomputeTopology()

		if (#datanet.HubsFor(lock) == 0) then return fail("a lock cabled to a regime hub reaches no hub") end
		if (lock:GetLocked()) then return fail("a new lock starts locked") end

		-- a unit's uniform and no card
		if (FACTION_MPF) then
			bot:SetTeam(FACTION_MPF)
		end

		Toggle(lock, bot)

		if (lock:GetLocked()) then fail("a uniform with no card worked the lock") end
		if (!lock:GetDisplayError()) then fail("a lock that refused showed no error") end
		if (select(2, Reads(lock, bot)) != "nocard") then fail("no card read as " .. tostring(select(2, Reads(lock, bot)))) end

		-- still in uniform, a citizen's card: too low
		OnlyCard(bot, 1)
		Toggle(lock, bot)

		if (lock:GetLocked()) then fail("a citizen's card in a unit's uniform worked the lock") end
		if (select(2, Reads(lock, bot)) != "low") then fail("a citizen's card read as " .. tostring(select(2, Reads(lock, bot)))) end

		-- in citizen clothes, a unit's card: it shuts, checked against the hub, and the hub's log has it
		bot:SetTeam(team)

		local card = OnlyCard(bot, 2)

		Toggle(lock, bot)

		if (!lock:GetLocked()) then fail("a unit's card in citizen clothes did not work the lock") end

		local ok, how = Reads(lock, bot)

		if (!ok or how != "card") then fail("a unit's card at a hub-cabled lock read as " .. tostring(how)) end
		if (!Logged(datanet.HubReplica(hub), "DOOR LOCKED", Serial(card))) then fail("the hub's access log has no DOOR LOCKED by the card") end

		Toggle(lock, bot)

		if (lock:GetLocked()) then fail("the unit's card did not open the lock again") end
		if (!Logged(datanet.HubReplica(hub), "DOOR UNLOCKED", Serial(card))) then fail("the hub's access log has no DOOR UNLOCKED by the card") end
		if (#shown > 0) then fail("working a lock with good cards told the visors: " .. shown[1]) end

		-- sprinting with Use on the door it's fitted to works the lock, and leaves the door to it
		local door = ents.Create("prop_door_rotating")

		if (!IsValid(door)) then return end

		door:SetModel("models/props_c17/door01_left.mdl")
		door:SetKeyValue("hardware", "1")
		door:SetKeyValue("distance", "90")
		door:SetKeyValue("speed", "100")
		door:SetKeyValue("spawnflags", "8192")
		door:SetPos(bot:GetPos() + Vector(0, 0, 1000))
		door:Spawn()
		door:Activate()
		defer(function() SafeRemoveEntity(door) end)

		lock:SetDoor(door, lock:GetLockPosition(door, door:GetForward():Angle()))

		if (door.ixLock != lock) then return fail("SetDoor did not fit the lock to the door") end

		local keyDown = FindMetaTable("Player").KeyDown

		Replace(defer, FindMetaTable("Player"), "KeyDown", function(client, key)
			if (client == bot and key == IN_SPEED) then return true end

			return keyDown(client, key)
		end)

		lock.nextUseTime = 0

		if (Schema:PlayerUse(bot, door) != false) then fail("a sprinting press at a locked door was left to the door") end
		if (!lock:GetLocked()) then fail("a sprinting press at a door with a unit's card did not work its lock") end

		-- a citizen sprinting at it gets nowhere
		OnlyCard(bot, 1)
		lock.nextUseTime = 0
		Schema:PlayerUse(bot, door)

		if (!lock:GetLocked()) then fail("a sprinting press with a citizen's card opened the lock") end
	end)
end)

GWH.Check("datanet authority: a lock that can ask nothing follows its fallback, SIGNATURE, CLOSED or OPEN", function(fail)
	local missing = Missing()
	if (missing) then return {skipped = missing} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		Kept(defer)
		Tidy(defer)

		local yaw = Ready(defer, bot)
		local lock = Regime(defer, bot, yaw, "ix_combinelock", 50, 0)

		datanet.RecomputeTopology()

		if (datanet.View(lock, "revocations")) then return fail("a lock with no cable and no module has a source") end
		if (datanet.Fallback(lock) != "signature") then fail("a lock's fallback starts as " .. tostring(datanet.Fallback(lock))) end

		-- SIGNATURE: a card that checks out passes, nobody else
		OnlyCard(bot, 2)

		local ok, how = Reads(lock, bot)

		if (!ok or how != "signature") then fail("SIGNATURE read a unit's card as " .. tostring(how)) end

		Toggle(lock, bot)

		if (!lock:GetLocked()) then fail("SIGNATURE did not let a unit's card work the lock") end

		Fresh(bot)
		ok, how = Reads(lock, bot)

		if (ok or how != "nocard") then fail("SIGNATURE read no card as " .. tostring(how)) end

		-- CLOSED: no one, and the one at it is told why
		datanet.SetSetting(lock, "fallback", "closed")
		OnlyCard(bot, 2)
		ok, how = Reads(lock, bot)

		if (ok or how != "nosource") then fail("CLOSED read a unit's card as " .. tostring(how)) end

		local notices = Toggle(lock, bot)

		if (!lock:GetLocked()) then fail("CLOSED let a unit's card open the lock") end
		if (!HasNotice(notices, "can't reach anything to ask")) then fail("a refusal for want of a source said: " .. table.concat(notices, " | ")) end

		-- OPEN: anyone, with no card at all
		datanet.SetSetting(lock, "fallback", "open")
		Fresh(bot)
		ok, how = Reads(lock, bot)

		if (!ok or how != "open") then fail("OPEN read no card as " .. tostring(how)) end

		Toggle(lock, bot)

		if (lock:GetLocked()) then fail("OPEN did not let someone with no card open the lock") end

		-- ...but only while nothing answers: cabled to a hub, the lock asks it
		local hub = Regime(defer, bot, yaw, "ix_dnet_hub", 90, 50)

		datanet.Connect(hub, lock, 2)
		datanet.RecomputeTopology()
		ok, how = Reads(lock, bot)

		if (ok) then fail("OPEN on a lock a hub answers for let in someone with no card (" .. tostring(how) .. ")") end
	end)
end)

GWH.Check("datanet authority: a revoked card dies at a hub-cabled lock, lives at one cut off on its module, until a stick brings it", function(fail)
	local missing = Missing()
	if (missing) then return {skipped = missing} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		local shown = Kept(defer)

		Tidy(defer)

		local yaw = Ready(defer, bot)
		local hub = Regime(defer, bot, yaw, "ix_dnet_hub", 110, 60)
		local terminal = Regime(defer, bot, yaw, "ix_dnet_terminal", 50, -45)
		local far = Regime(defer, bot, yaw, "ix_combinelock", 50, 40)
		local near = Regime(defer, bot, yaw, "ix_combinelock", 100, -10)

		Instant(defer, bot)

		if (!Reaches(fail, bot, terminal, far)) then return end

		datanet.Connect(hub, terminal, 2)
		datanet.Connect(hub, near, 2)
		datanet.RecomputeTopology()

		local unit = OnlyCard(bot, 2)
		local serial = Serial(unit)
		local name = bot:GetCharacter():GetName()

		-- the far lock gets a module, meets the hub once, and loses its cable
		GiveItem(Inventory(bot), "dnet_module")
		Choose(bot, far, "Fit data module", {dnet = "fit", slot = "module"})

		local module = datanet.ModuleReplica(far)

		if (!module) then return fail("Fit data module fitted no module to the lock") end
		if (module.realm != datanet.regime.root) then fail("a module fitted to a regime lock is of realm " .. tostring(module.realm)) end

		datanet.Connect(hub, far, 2)
		datanet.RecomputeTopology()
		datanet.Disconnect(datanet.NodeID(hub), datanet.NodeID(far))
		datanet.RecomputeTopology()

		if (#datanet.HubsFor(far) > 0) then return fail("the far lock still reaches a hub with its cable pulled") end

		-- revoked at the hub
		if (datanet.Revoke(near, serial, "card", name, "LOST", "GWH CHECK") != "hub") then
			return fail("a revocation through a hub-cabled lock did not reach the hub")
		end

		Toggle(near, bot)

		if (near:GetLocked()) then fail("a revoked card worked the hub-cabled lock") end
		if (select(2, Reads(near, bot)) != "dead") then fail("a revoked card at the hub-cabled lock read as " .. tostring(select(2, Reads(near, bot)))) end
		if (!Shown(shown, "REVOKED")) then fail("a revoked card at a hub-cabled lock told no visor: " .. table.concat(shown, " | ")) end
		if (!Logged(datanet.HubReplica(hub), "DEAD CARD", serial)) then fail("the hub's log has no DEAD CARD for the revoked card") end

		-- the far lock heard nothing
		Toggle(far, bot)

		if (!far:GetLocked()) then fail("the cut-off lock did not open for the card it never heard revoked") end

		local ok, how = Reads(far, bot)

		if (!ok or how != "card") then fail("the cut-off lock read the card as " .. tostring(how) .. ", not checked on its module") end

		-- a stick: REVOCATIONS copied onto it at the served terminal, by someone who may read them
		local command = Card(bot, 3)

		GiveItem(Inventory(bot), "dnet_stick")
		Choose(bot, terminal, "Insert data stick", {dnet = "fit", slot = "stick"})

		if (!datanet.Fitted(terminal, "stick")) then return fail("Insert data stick fitted no stick to the terminal") end
		if (!Login(terminal, bot, "4242", command)) then return fail("a command card did not log in at the served terminal:\n" .. Screen(terminal)) end
		if (!Open(terminal, bot, "DATA STICK")) then return fail("no DATA STICK on a command card's menu:\n" .. Screen(terminal)) end
		if (!SelectRow(terminal, bot, "REVOCATIONS")) then return fail("DATA STICK lists no REVOCATIONS:\n" .. Screen(terminal)) end

		Key(terminal, bot, datanet.KEY_CHAR, "c")

		local stick = datanet.StickReplica(datanet.GetSession(terminal))

		if (!stick or !datanet.ReplicaGet(stick, "revocations", serial)) then
			return fail("copying REVOCATIONS left the revocation off the stick:\n" .. Screen(terminal))
		end

		Leave(terminal, bot)
		Choose(bot, terminal, "Take out data stick", {dnet = "unfit", slot = "stick"})
		command:Remove()

		if (#Inventory(bot):GetItemsByUniqueID("dnet_stick") != 1) then return fail("the stick did not come back out of the terminal") end

		-- into the far lock: it merges with the module at once
		Choose(bot, far, "Insert data stick", {dnet = "fit", slot = "stick"})

		if (!datanet.ReplicaGet(datanet.ModuleReplica(far), "revocations", serial)) then
			fail("a stick carrying a revocation, fitted to the cut-off lock, did not give it to its module")
		end

		local before = #shown

		Toggle(far, bot)

		if (!far:GetLocked()) then fail("the cut-off lock, told by the stick, opened for the revoked card") end

		ok, how = Reads(far, bot)

		if (ok or how != "dead") then fail("the told lock read the revoked card as " .. tostring(how)) end
		if (#shown != before) then fail("a lock that reaches no hub told the visors at once: " .. shown[#shown]) end
		if (!far.dnet.alarms or #far.dnet.alarms == 0) then fail("the cut-off lock kept no alarm to raise later") end
		if (!Logged(datanet.ModuleReplica(far), "DEAD CARD", serial)) then fail("the cut-off lock's module has no DEAD CARD line") end

		-- cabled again, it raises what waited, late
		datanet.Connect(hub, far, 2)
		datanet.RecomputeTopology()

		if (far.dnet.alarms) then fail("the lock, cabled again, still holds its alarms") end
		if (!Shown(shown, "EARLIER")) then fail("the lock's late alarm reached no visor: " .. table.concat(shown, " | ")) end
	end)
end)

GWH.Check("datanet authority: a claimed terminal asks for a card and a PIN chosen at first use, holds it after three wrong, and shows what it grants", function(fail)
	local missing = Missing()
	if (missing) then return {skipped = missing} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		Kept(defer)
		Tidy(defer)

		local yaw = Ready(defer, bot)
		local hub = Regime(defer, bot, yaw, "ix_dnet_hub", 90, 50)
		local terminal = Regime(defer, bot, yaw, "ix_dnet_terminal", 50, -30)

		datanet.Connect(hub, terminal, 2)
		datanet.RecomputeTopology()

		local card = OnlyCard(bot, 1)
		local serial = Serial(card)
		local session = datanet.GetSession(terminal)

		datanet.Operate(terminal, bot)
		datanet.Reset(session)

		if (!Has(terminal, "PRESENT A CARD")) then return fail("a claimed terminal does not ask for a card:\n" .. Screen(terminal)) end
		if (!Has(terminal, "CIVIL AUTHORITY")) then fail("a claimed terminal does not name its realm:\n" .. Screen(terminal)) end

		-- the PIN, chosen at first use: typed twice, its keys lit on the pad as they're pressed
		Key(terminal, bot, datanet.KEY_CHAR, "1")

		if (!Has(terminal, "PRESENT WHICH CARD?")) then return fail("PRESENT A CARD did not list the cards:\n" .. Screen(terminal)) end

		Key(terminal, bot, datanet.KEY_CHAR, "1")

		if (!Has(terminal, "THIS CARD HAS NO PIN")) then return fail("a card with no PIN was not asked for one:\n" .. Screen(terminal)) end

		Key(terminal, bot, datanet.KEY_CHAR, "4821")

		if (datanet.Page(session).state.lit != "1") then fail("the keypad lit " .. tostring(datanet.Page(session).state.lit) .. ", not the last key pressed") end

		Key(terminal, bot, datanet.KEY_ENTER)

		if (!Has(terminal, "THE SAME PIN AGAIN")) then fail("a new PIN was not asked for twice:\n" .. Screen(terminal)) end

		Key(terminal, bot, datanet.KEY_CHAR, "4821")
		Key(terminal, bot, datanet.KEY_ENTER)

		if (!session.cert) then return fail("choosing a PIN twice did not log in:\n" .. Screen(terminal)) end
		if (card:GetData("pin") != datanet.PinHash(serial, "4821")) then fail("the card does not keep its PIN's hash") end
		if (session.cert.serial != serial) then fail("the session is logged in as " .. tostring(session.cert.serial)) end

		-- a citizen's menu
		local screen = Screen(terminal)

		if (!screen:find("NOTICES", 1, true)) then fail("a citizen's menu has no NOTICES:\n" .. screen) end
		if (screen:find("PERSONNEL", 1, true)) then fail("a citizen's menu has PERSONNEL:\n" .. screen) end
		if (screen:find("NETWORK", 1, true)) then fail("a citizen's menu has NETWORK:\n" .. screen) end

		Key(terminal, bot, datanet.KEY_BACK)

		if (session.cert) then fail("Backspace at the main menu did not log off") end

		-- three wrong PINs hold the card
		Key(terminal, bot, datanet.KEY_CHAR, "1")
		Key(terminal, bot, datanet.KEY_CHAR, "1")

		if (!Has(terminal, "PIN:")) then return fail("a card with a PIN was not asked for it:\n" .. Screen(terminal)) end

		Key(terminal, bot, datanet.KEY_CHAR, "0000")
		Key(terminal, bot, datanet.KEY_ENTER)

		if (!Has(terminal, "2 TRIES LEFT")) then fail("a wrong PIN did not say how many tries are left:\n" .. Screen(terminal)) end

		for _ = 1, 2 do
			Key(terminal, bot, datanet.KEY_CHAR, "0000")
			Key(terminal, bot, datanet.KEY_ENTER)
		end

		if (!card:GetData("held")) then return fail("three wrong PINs did not hold the card") end
		if (session.cert) then fail("a held card logged in") end
		if (!Has(terminal, "CARD HELD")) then fail("the third wrong PIN did not say the card is held:\n" .. Screen(terminal)) end

		Key(terminal, bot, datanet.KEY_CHAR, "1")

		if (!Has(terminal, "CARD HELD AFTER WRONG PINS")) then fail("a held card presented again was not refused:\n" .. Screen(terminal)) end

		-- a unit's card shows more, and a command's more again
		OnlyCard(bot, 2)

		if (!Login(terminal, bot, "1111")) then return fail("a unit's card did not log in:\n" .. Screen(terminal)) end

		screen = Screen(terminal)

		if (!screen:find("PERSONNEL", 1, true)) then fail("a unit's menu has no PERSONNEL:\n" .. screen) end
		if (!screen:find("NETWORK", 1, true)) then fail("a unit's menu has no NETWORK:\n" .. screen) end
		if (screen:find("CLAIM NODES", 1, true)) then fail("a unit's menu has CLAIM NODES:\n" .. screen) end

		local command = OnlyCard(bot, 3)

		if (!Login(terminal, bot, "2222")) then return fail("a command card did not log in:\n" .. Screen(terminal)) end
		if (!Has(terminal, "CLAIM NODES")) then fail("a command card's menu has no CLAIM NODES:\n" .. Screen(terminal)) end

		-- revoked while logged in: out at the next key
		datanet.Revoke(terminal, Serial(command), "card", "", "", "GWH CHECK")
		Key(terminal, bot, datanet.KEY_DOWN)

		if (session.cert) then fail("a card revoked while logged in kept its session") end
		if (!Has(terminal, "CARD NO GOOD HERE")) then fail("a session ended by a revocation did not say why:\n" .. Screen(terminal)) end

		Leave(terminal, bot)
	end)
end)

GWH.Check("datanet authority: PERSONNEL issues a card to someone standing there, and revokes one below its operator", function(fail)
	local missing = Missing()
	if (missing) then return {skipped = missing} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		Kept(defer)
		Tidy(defer)

		local yaw = Ready(defer, bot)
		local other = Other(defer, bot, yaw, -40, 30)

		if (!other) then return fail("no second bot to issue a card to") end

		local hub = Regime(defer, bot, yaw, "ix_dnet_hub", 90, 50)
		local terminal = Regime(defer, bot, yaw, "ix_dnet_terminal", 50, -30)

		datanet.SealKey(terminal, Registry().id)
		datanet.Connect(hub, terminal, 2)
		datanet.RecomputeTopology()

		local officer = OnlyCard(bot, 3)
		local name = string.upper(datanet.Clean(other:GetCharacter():GetName(), 30))

		if (!Login(terminal, bot, "3333")) then return fail("a command card did not log in:\n" .. Screen(terminal)) end
		if (!Open(terminal, bot, "PERSONNEL")) then return fail("no PERSONNEL on a command card's menu:\n" .. Screen(terminal)) end
		if (!Has(terminal, "THIS NODE ISSUES WITH CIVIL REGISTRY")) then fail("PERSONNEL does not name the key it issues with:\n" .. Screen(terminal)) end

		Key(terminal, bot, datanet.KEY_CHAR, "1")

		if (!Has(terminal, "WHO IS IT FOR")) then return fail("ISSUE A CARD did not ask who for:\n" .. Screen(terminal)) end
		if (!SelectRow(terminal, bot, name)) then return fail("the person standing by the terminal is not listed (" .. name .. "):\n" .. Screen(terminal)) end

		Key(terminal, bot, datanet.KEY_ENTER)

		if (!Listed(terminal, "UNIT") or Listed(terminal, "COMMAND") or Listed(terminal, "ADMINISTRATION")) then
			fail("a command card is offered tiers other than those below it:\n" .. Screen(terminal))
		end

		if (!SelectRow(terminal, bot, "CITIZEN")) then return fail("no CITIZEN tier offered:\n" .. Screen(terminal)) end

		Key(terminal, bot, datanet.KEY_ENTER)

		if (!SelectRow(terminal, bot, "PRINT A NEW CARD")) then return fail("no PRINT A NEW CARD offered:\n" .. Screen(terminal)) end

		local before = CardSet(bot)

		Key(terminal, bot, datanet.KEY_ENTER)

		if (!Has(terminal, "ISSUED TO " .. datanet.Clean(name, 24) .. " AS CITIZEN")) then fail("issuing did not say to whom and as what:\n" .. Screen(terminal)) end

		local printed = NewCards(bot, before)[1]

		if (!printed) then return fail("PRINT A NEW CARD put no new card in the officer's hands") end

		local cert = datanet.CardOf(printed) and datanet.CardOf(printed).cert

		if (!cert) then return fail("the printed card is blank (the certificate went onto another card?)") end
		if (cert.tierName != "CITIZEN" or (cert.sub or {}).char != other:GetCharacter():GetID()) then
			fail("the printed card is " .. tostring(cert.tierName) .. " for character " .. tostring((cert.sub or {}).char))
		end
		if (Serial(officer) == cert.serial or !datanet.CardOf(officer) or datanet.CardOf(officer).cert.tierName != "COMMAND") then
			fail("printing a card overwrote the officer's own")
		end
		if (!datanet.ReplicaGet(datanet.HubReplica(hub), "issued", cert.serial)) then fail("the issue is not on record at the hub") end
		if (!Logged(datanet.HubReplica(hub), "CARD ISSUED")) then fail("the hub's log has no CARD ISSUED") end

		-- back at PERSONNEL: revoke it
		if (!SelectRow(terminal, bot, "REVOKE A CARD")) then return fail("issuing did not go back to PERSONNEL:\n" .. Screen(terminal)) end

		Key(terminal, bot, datanet.KEY_ENTER)

		-- the officer's own card is on the list, and not below them
		if (SelectRow(terminal, bot, Serial(officer))) then
			Key(terminal, bot, datanet.KEY_ENTER)

			if (!Has(terminal, "NOT BELOW YOURS")) then fail("revoking a card of the officer's own tier was not refused:\n" .. Screen(terminal)) end
			if (datanet.ReplicaGet(datanet.HubReplica(hub), "revocations", Serial(officer))) then fail("the officer revoked their own card") end

			Key(terminal, bot, datanet.KEY_PAGEUP)
		end

		if (!SelectRow(terminal, bot, cert.serial)) then return fail("REVOKE A CARD does not list the card just issued:\n" .. Screen(terminal)) end

		Key(terminal, bot, datanet.KEY_ENTER)

		if (!datanet.ReplicaGet(datanet.HubReplica(hub), "revocations", cert.serial)) then fail("the card was not revoked at the hub:\n" .. Screen(terminal)) end
		if (!Has(terminal, "CARD " .. cert.serial .. " REVOKED")) then fail("revoking did not say so:\n" .. Screen(terminal)) end

		Leave(terminal, bot)
	end)
end)

GWH.Check("datanet authority: a key exported to a stick prints cards at an unclaimed terminal that pass, until LEDGER catches them", function(fail)
	local missing = Missing()
	if (missing) then return {skipped = missing} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		local shown = Kept(defer)

		Tidy(defer)

		local yaw = Ready(defer, bot)
		local registry = Registry()
		local hub = Regime(defer, bot, yaw, "ix_dnet_hub", 110, 60)
		local office = Regime(defer, bot, yaw, "ix_dnet_terminal", 50, -45)
		local den = Place(defer, bot, yaw, "ix_dnet_terminal", 50, 45)
		local door = Regime(defer, bot, yaw, "ix_combinelock", 100, -10)

		if (!Reaches(fail, bot, office, den)) then return end

		datanet.SealKey(office, registry.id)
		datanet.Connect(hub, office, 2)
		datanet.Connect(hub, door, 2)
		datanet.RecomputeTopology()

		-- an administrator copies the registry onto a stick
		local admin = OnlyCard(bot, 4)

		GiveItem(Inventory(bot), "dnet_stick")
		Choose(bot, office, "Insert data stick", {dnet = "fit", slot = "stick"})

		if (!Login(office, bot, "4444")) then return fail("an administration card did not log in:\n" .. Screen(office)) end
		if (!Open(office, bot, "KEYS")) then return fail("no KEYS on an administration card's menu:\n" .. Screen(office)) end
		if (!Has(office, "CIVIL REGISTRY") or !Has(office, "SEALED")) then fail("KEYS does not list the registry sealed here:\n" .. Screen(office)) end

		Key(office, bot, datanet.KEY_CHAR, "c")

		if (!Has(office, "COPIED TO THE STICK")) then fail("COPY TO STICK did not say so:\n" .. Screen(office)) end
		if (!table.HasValue(datanet.StickKeys(office), registry.id)) then return fail("the registry is not on the stick") end
		if (!Shown(shown, "COPIED TO A STICK")) then fail("a key exported told no visor: " .. table.concat(shown, " | ")) end

		Leave(office, bot)
		Choose(bot, office, "Take out data stick", {dnet = "unfit", slot = "stick"})
		admin:Remove()

		-- at a terminal nobody claimed, the stick's key prints a unit's card
		Choose(bot, den, "Insert data stick", {dnet = "fit", slot = "stick"})

		if (!datanet.Fitted(den, "stick")) then return fail("the stick did not go into the unclaimed terminal") end

		datanet.Operate(den, bot)
		datanet.Reset(datanet.GetSession(den))

		if (!Open(den, bot, "KEYS")) then return fail("no KEYS at an unclaimed terminal with a key on its stick:\n" .. Screen(den)) end
		if (!Has(den, "CIVIL REGISTRY") or !Has(den, "ON STIC")) then fail("KEYS does not list the registry on the stick:\n" .. Screen(den)) end

		Key(den, bot, datanet.KEY_CHAR, "p")

		if (!SelectRow(den, bot, string.upper(datanet.Clean(bot:GetCharacter():GetName(), 30)))) then
			return fail("the forger is not listed to issue to:\n" .. Screen(den))
		end

		Key(den, bot, datanet.KEY_ENTER)

		if (!SelectRow(den, bot, "UNIT")) then return fail("no UNIT tier offered by a key on a stick:\n" .. Screen(den)) end

		Key(den, bot, datanet.KEY_ENTER)

		if (!SelectRow(den, bot, "PRINT A NEW CARD")) then return fail("no PRINT A NEW CARD:\n" .. Screen(den)) end

		Key(den, bot, datanet.KEY_ENTER)

		local forged = Inventory(bot):GetItemsByUniqueID("dnet_card")[1]
		local card = forged and datanet.CardOf(forged)

		if (!card) then return fail("the unclaimed terminal printed no card:\n" .. Screen(den)) end
		if (card.cert.iss != registry.id or card.cert.tierName != "UNIT") then fail("the forged card is " .. tostring(card.cert.tierName) .. " by " .. tostring(card.cert.iss)) end
		if (datanet.ReplicaGet(datanet.HubReplica(hub), "issued", card.cert.serial)) then fail("a card printed off the network is on the regime's record") end

		Leave(den, bot)

		-- it opens the regime's door...
		Toggle(door, bot)

		if (!door:GetLocked()) then fail("a card printed with the registry's key did not work a regime lock") end

		-- ...until the door checks the record of issue
		datanet.SetSetting(door, "ledger", true)
		Toggle(door, bot)

		if (!door:GetLocked()) then fail("a lock with LEDGER on let the forged card open it") end

		local ok, how = Reads(door, bot)

		if (ok or how != "dead") then fail("LEDGER read the forged card as " .. tostring(how)) end
		if (!Shown(shown, "UNRECORDED")) then fail("a forged card caught by LEDGER told no visor: " .. table.concat(shown, " | ")) end

		-- a card on record still passes it, with the forged one in the same pocket
		Card(bot, 2)
		ok, how = Reads(door, bot)

		if (!ok or how != "card") then fail("LEDGER refused a card on record (" .. tostring(how) .. ")") end
	end)
end)

GWH.Check("datanet authority: a toolkit opens a casing, an open casing's key store reads onto a stick, and a networked one reports it", function(fail)
	local missing = Missing()
	if (missing) then return {skipped = missing} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		local shown = Kept(defer)

		Tidy(defer)

		local yaw = Ready(defer, bot)
		local registry = Registry()
		local office = Regime(defer, bot, yaw, "ix_dnet_terminal", 50, -40)
		local watched = Regime(defer, bot, yaw, "ix_dnet_terminal", 50, 40)
		local hub = Regime(defer, bot, yaw, "ix_dnet_hub", 110, 60)

		Instant(defer, bot)

		if (!Reaches(fail, bot, office, watched)) then return end

		datanet.SealKey(office, registry.id)
		datanet.Connect(hub, watched, 2)
		datanet.RecomputeTopology()

		-- no tools, no way in
		local notices = Choose(bot, office, "Open the casing", {dnet = "opencasing"})

		if (datanet.CasingOpen(office)) then fail("a casing came open with no toolkit") end
		if (!HasNotice(notices, "You need tools")) then fail("opening a casing with no tools said: " .. table.concat(notices, " | ")) end

		-- cut off: open, and nobody told yet
		GiveItem(Inventory(bot), "dnet_toolkit")
		GiveItem(Inventory(bot), "dnet_stick")
		Choose(bot, office, "Open the casing", {dnet = "opencasing"})

		if (!datanet.CasingOpen(office)) then return fail("Open the casing with a toolkit left it shut") end
		if (office:GetNW2Bool("ixDnetCasing", false) != true) then fail("an open casing is not shown to clients") end
		if (#shown > 0) then fail("a cut-off device told the visors its casing opened: " .. shown[1]) end
		if (!office.dnet.alarms or !table.HasValue(office.dnet.alarms, "CASING BEING OPENED")) then fail("a cut-off device kept no alarm of its casing") end

		-- the key store onto the stick
		notices = Choose(bot, office, "Read the key store onto the stick", {dnet = "dumpkeys"})

		if (!HasNotice(notices, "nothing fitted")) then fail("reading the key store with no stick fitted said: " .. table.concat(notices, " | ")) end

		Choose(bot, office, "Insert data stick", {dnet = "fit", slot = "stick"})
		notices = Choose(bot, office, "Read the key store onto the stick", {dnet = "dumpkeys"})

		if (!table.HasValue(datanet.StickKeys(office), registry.id)) then return fail("the registry did not come onto the stick") end
		if (!HasNotice(notices, "1 key copied onto the stick")) then fail("reading the key store said: " .. table.concat(notices, " | ")) end
		if (!office.dnet.outbox or #office.dnet.outbox < 2) then fail("the cut-off device's outbox did not keep both tamper lines") end

		Choose(bot, office, "Take out data stick", {dnet = "unfit", slot = "stick"})

		local stick = Inventory(bot):GetItemsByUniqueID("dnet_stick")[1]

		if (!stick or !table.HasValue(stick:GetData("keys", {}), registry.id)) then fail("the stick taken out does not carry the registry") end

		Choose(bot, office, "Close the casing", {dnet = "closecasing"})

		if (datanet.CasingOpen(office)) then fail("Close the casing left it open") end

		-- a device a hub answers for reports the screws at once
		Choose(bot, watched, "Open the casing", {dnet = "opencasing"})

		if (!Shown(shown, "CASING")) then fail("opening a networked device's casing told no visor") end
	end)
end)

GWH.Check("datanet authority: a realm founded at an unclaimed terminal, a new lock pairing with its card, and its root planted in a regime lock", function(fail)
	local missing = Missing()
	if (missing) then return {skipped = missing} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		Kept(defer)
		Tidy(defer)

		local yaw = Ready(defer, bot)
		local den = Place(defer, bot, yaw, "ix_dnet_terminal", 50, -40)
		local hideout = Adopted(Place(defer, bot, yaw, "ix_combinelock", 50, 40), false)
		local door = Regime(defer, bot, yaw, "ix_combinelock", 60, 0)

		Instant(defer, bot)

		if (!Reaches(fail, bot, door)) then return end

		datanet.RecomputeTopology()
		datanet.Operate(den, bot)
		datanet.Reset(datanet.GetSession(den))

		if (!Open(den, bot, "FOUND AN AUTHORITY")) then return fail("no FOUND AN AUTHORITY at an unclaimed terminal:\n" .. Screen(den)) end

		Key(den, bot, datanet.KEY_CHAR, "GWH CELL")
		Key(den, bot, datanet.KEY_ENTER)

		local founder = Inventory(bot):GetItemsByUniqueID("dnet_card")[1]
		local card = founder and datanet.CardOf(founder)
		local realm = datanet.DeviceRealm(den)

		if (!card) then return fail("founding gave no card:\n" .. Screen(den)) end
		if (realm == "" or realm == datanet.regime.root) then return fail("the founding terminal's realm is '" .. realm .. "'") end
		if (datanet.RealmName(realm) != "GWH CELL") then fail("the new realm is named " .. datanet.RealmName(realm)) end
		if (#datanet.DeviceKeys(den) != 1 or datanet.DeviceKeys(den)[1] != realm) then fail("the new root is not sealed into the terminal") end
		if (card.cert.realm != realm or card.cert.tierName != "FOUNDER") then fail("the founder's card is " .. tostring(card.cert.tierName) .. " of " .. tostring(card.cert.realm)) end
		if (!Has(den, "PRESENT A CARD")) then fail("the founded terminal does not ask for a card:\n" .. Screen(den)) end
		if (!Login(den, bot, "7777")) then return fail("the founder's card did not log in at its terminal:\n" .. Screen(den)) end
		if (!Has(den, "PERSONNEL") or !Has(den, "CLAIM NODES")) then fail("the founder's menu lacks PERSONNEL or CLAIM NODES:\n" .. Screen(den)) end

		Leave(den, bot)

		-- a lock nobody claimed pairs with the first good card shown to it
		Toggle(hideout, bot)

		if (!hideout:GetLocked()) then fail("an unclaimed lock did not work for the founder's card") end
		if (datanet.DeviceRealm(hideout) != realm) then return fail("the unclaimed lock did not pair with the founder's realm") end

		local paired = false

		for _, waiting in ipairs(hideout.dnet.outbox or {}) do
			paired = paired or waiting.row.action == "PAIRED"
		end

		if (!paired) then fail("the pairing is not in the lock's outbox") end

		-- a regime unit's card is nothing there, and the founder's nothing at the regime's door
		local data = table.Copy(founder.data)

		OnlyCard(bot, 2)

		if (Reads(hideout, bot)) then fail("a regime unit's card passes the paired lock") end

		Fresh(bot)
		founder = GiveItem(Inventory(bot), "dnet_card")

		for key, value in pairs(data) do
			founder:SetData(key, value)
		end

		if (Reads(door, bot)) then fail("the founder's card passes a regime lock that never trusted the realm") end

		-- the regime's door opened with tools, and a stick carrying the realm's root pushed in
		local stick = GiveItem(Inventory(bot), "dnet_stick")

		stick:SetData("roots", {realm})
		GiveItem(Inventory(bot), "dnet_toolkit")
		Choose(bot, door, "Open the casing", {dnet = "opencasing"})

		if (!datanet.CasingOpen(door)) then return fail("a toolkit did not open a lock's casing") end

		Choose(bot, door, "Insert data stick", {dnet = "fit", slot = "stick"})

		if (!datanet.Trust(door)[realm]) then return fail("a stick pushed into an open lock did not plant the realm's root") end
		if (!datanet.Trust(door)[datanet.regime.root]) then fail("planting a root made the lock forget the regime") end

		Toggle(door, bot)

		if (!door:GetLocked()) then fail("the regime's lock, its root planted, did not open for the founder's card") end
	end)
end)

GWH.Check("datanet authority: a forcefield passes the cards its mode names, a unit's card cycles it, and the client is told", function(fail)
	local missing = Missing()
	if (missing) then return {skipped = missing} end

	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local collide = hook.GetTable().ShouldCollide and hook.GetTable().ShouldCollide.ix_forcefields

	if (!collide) then return fail("the forcefields' collision hook is gone") end

	Scoped(function(defer)
		Kept(defer)
		Tidy(defer)

		local yaw = Ready(defer, bot)
		local citizen = Other(defer, bot, yaw, -60, 0)

		if (!citizen) then return fail("no second bot to stand at the field") end

		local field = Field(defer, bot)

		OnlyCard(bot, 2)
		OnlyCard(citizen, 1)

		local function Use(client)
			field.nextUse = 0

			return S.Notices(client, function() field:Use(client) end)
		end

		-- who passes is worked out on the fields' half-second tick; the collision check only reads it, and must never
		-- read cards itself (it runs inside the physics)
		local function Blocks(client)
			ix.datanet.FieldTick()

			local check, asked = ix.datanet.ReaderCheck, false

			ix.datanet.ReaderCheck = function(...)
				asked = true

				return check(...)
			end

			local blocked = collide(client, field) == true

			ix.datanet.ReaderCheck = check

			if (asked) then
				fail("the collision check read a card itself")
			end

			return blocked
		end

		if (field:GetMode() != 1) then return fail("a new field's mode is " .. tostring(field:GetMode())) end
		if (Blocks(citizen)) then fail("a field that is off stopped a citizen") end

		-- a citizen's card can't set it
		Use(citizen)

		if (field:GetMode() != 1) then fail("a citizen's card set the field's mode") end

		-- a unit's card: any live card
		local notices = Use(bot)

		if (field:GetMode() != 2) then return fail("a unit's card did not set the field to its second mode (" .. tostring(field:GetMode()) .. ")") end
		if (!HasNotice(notices, "Barrier mode")) then fail("setting the field said: " .. table.concat(notices, " | ")) end
		if (Blocks(citizen)) then fail("a field that wants any live card stopped a citizen's card") end

		local passes = citizen:GetLocalVar("dnetPass", {})

		if (passes[field:EntIndex()] != true) then fail("the citizen's client was not told it passes the field (dnetPass)") end

		Fresh(citizen)

		if (!Blocks(citizen)) then fail("a field that wants a live card let through someone with none") end
		if (citizen:GetLocalVar("dnetPass", {})[field:EntIndex()] != nil) then fail("the client still thinks it passes once its card is gone") end

		Card(citizen, 1)

		-- units only
		Use(bot)

		if (field:GetMode() != 3) then return fail("a unit's card did not set the field to units only (" .. tostring(field:GetMode()) .. ")") end
		if (!Blocks(citizen)) then fail("a units-only field let a citizen's card through") end
		if (Blocks(bot)) then fail("a units-only field stopped a unit's card") end
		if (citizen:GetLocalVar("dnetPass", {})[field:EntIndex()] != nil) then fail("the citizen's client still thinks it passes a units-only field") end

		-- and round to off
		Use(bot)

		if (field:GetMode() != 1) then fail("a unit's card did not turn the field off again (" .. tostring(field:GetMode()) .. ")") end

		-- a field nothing answers for keeps its log lines for the first hub it meets
		local logged = 0

		for _, waiting in ipairs(field.dnet.outbox or {}) do
			logged = logged + (waiting.row.action == "FIELD SET" and 1 or 0)
		end

		if (logged != 3) then fail("setting the field three times left " .. logged .. " FIELD SET lines in its outbox") end
	end)
end)

GWH.Check("datanet authority: staff claim a segment, seal a key and hand out a regime card", function(fail)
	local missing = Missing()
	if (missing) then return {skipped = missing} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end
	if (!ix.command.list.datanetclaim) then return fail("/DatanetClaim is not registered") end

	Scoped(function(defer)
		Kept(defer)
		Tidy(defer)

		local yaw = Ready(defer, bot)
		local group = bot:GetUserGroup()

		defer(function() bot:SetUserGroup(group) end)

		local terminal = Place(defer, bot, yaw, "ix_dnet_terminal", 50, -30)
		local junction = Place(defer, bot, yaw, "ix_dnet_junction", 90, 40)
		local aimed = terminal

		datanet.Connect(terminal, junction, 2)
		datanet.RecomputeTopology()

		-- what the bot looks at, whatever stands where its eyes point
		local trace = FindMetaTable("Player").GetEyeTrace

		Replace(defer, FindMetaTable("Player"), "GetEyeTrace", function(client, ...)
			if (client == bot) then
				return {Entity = aimed or game.GetWorld(), HitPos = IsValid(aimed) and aimed:GetPos() or client:GetPos(), Hit = true}
			end

			return trace(client, ...)
		end)

		local function Run(text)
			return S.Notices(bot, function() S.Command(bot, text) end)
		end

		bot:SetUserGroup("superadmin")

		local notices = Run("/DatanetClaim")

		if (datanet.DeviceRealm(terminal) != datanet.regime.root) then fail("/DatanetClaim did not claim the device looked at") end
		if (datanet.DeviceRealm(junction) != datanet.regime.root) then fail("/DatanetClaim did not claim the rest of the segment") end
		if (!HasNotice(notices, "2 device(s) now belong to CIVIL AUTHORITY")) then fail("/DatanetClaim said: " .. table.concat(notices, " | ")) end

		notices = Run("/DatanetSealKey CIVIL REGISTRY")

		if (!table.HasValue(datanet.DeviceKeys(terminal), Registry().id)) then fail("/DatanetSealKey did not seal the registry") end
		if (!HasNotice(notices, "sealed into")) then fail("/DatanetSealKey said: " .. table.concat(notices, " | ")) end

		notices = Run("/DatanetCard \"" .. bot:Name() .. "\" 2")

		local card = Inventory(bot):GetItemsByUniqueID("dnet_card")[1]

		if (!card or !datanet.CardOf(card)) then
			fail("/DatanetCard gave no card: " .. table.concat(notices, " | "))
		elseif (datanet.CardOf(card).cert.tierName != "UNIT" or datanet.CardOf(card).cert.iss != Registry().id) then
			fail("/DatanetCard 2 gave " .. tostring(datanet.CardOf(card).cert.tierName))
		end

		aimed = nil
		notices = Run("/DatanetClaim")

		if (!HasNotice(notices, "Look at a device")) then fail("/DatanetClaim at nothing said: " .. table.concat(notices, " | ")) end

		-- a player who isn't staff gets none of it
		bot:SetUserGroup("user")
		Fresh(bot)
		Run("/DatanetCard \"" .. bot:Name() .. "\" 4")

		if (#Inventory(bot):GetItemsByUniqueID("dnet_card") > 0) then fail("a player who isn't staff gave themselves a card") end
	end)
end)
