-- datanet layer 5: devices broken by damage and mended with parts, jammers silencing relays, taps hearing a
-- segment's traffic and read like sticks, the city's machines reading cards, and a root rotated: cards under it die
-- where the update is heard, and live on where it isn't.
local world, plugin, datanet, h = unpack(require("dnet"))

world.classes.ix_combinelock = {Initialize = function(self) self.locked = false end,
	SetLocked = function(self, v) self.locked = v end, GetLocked = function(self) return self.locked end}
world.classes.ix_city_safe = {GetInventory = function() return nil end}
world.DefineItem("electronics", {stackLimit = 10})

local regime = datanet.regime

local function Person(name, position)
	return world.NewPlayer(name, position or Vector(10, 0, 0))
end

local function Card(client, tier)
	client:GetCharacter():GetInventory().items = {}

	local item = h.Give(client, "dnet_card")
	local character = client:GetCharacter()

	datanet.IssueCard(datanet.GetKey(regime.registry), item, {char = character:GetID(), name = character:GetName(),
		number = ""}, tier, "TEST")

	return item
end

local function Claimed(class, position)
	local entity = world.Spawn(class, position)

	datanet.Adopt(entity)
	datanet.Claim(entity, regime.root)

	return entity
end

local function Damage(amount)
	return {GetDamage = function() return amount end}
end

Test("a device shot to pieces goes dark and links nothing until it is repaired with tools and parts", function()
	h.Fresh()

	local a = world.Spawn("ix_dnet_junction", Vector(0, 0, 0))
	local b = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))

	datanet.Connect(a, b, 2)
	world.Tick()
	ExpectTrue("linked", datanet.SameSegment(a, b))

	plugin:EntityTakeDamage(a, Damage(50))
	ExpectTrue("still up", not datanet.IsBroken(a))
	plugin:EntityTakeDamage(a, Damage(50))
	world.Tick()
	ExpectTrue("broken", datanet.IsBroken(a))
	Expect("dark", datanet.Lamp(a), datanet.LAMP_OFF)
	ExpectTrue("cut off", not datanet.SameSegment(a, b))

	local fixer = Person("Fixer", Vector(10, 0, 0))

	fixer:GetCharacter():GetInventory().items = {}
	h.Choose(fixer, a, {dnet = "repair"})
	ExpectTrue("needs tools", fixer:LastNotice():find("tools"))
	h.Give(fixer, "dnet_toolkit")
	h.Choose(fixer, a, {dnet = "repair"})
	ExpectTrue("needs parts", fixer:LastNotice():find("electronic"))
	ix.stack.Give(fixer:GetCharacter():GetInventory(), "electronics", 3)
	h.Choose(fixer, a, {dnet = "repair"})
	world.Tick()
	ExpectTrue("mended", not datanet.IsBroken(a))
	ExpectTrue("linked again", datanet.SameSegment(a, b))
	Expect("parts used", ix.stack.Count(fixer:GetCharacter():GetInventory(), "electronics"), 1)
end)

Test("a jammer switched on silences the relays near it", function()
	h.Fresh()

	local a = world.Spawn("ix_dnet_relay", Vector(0, 0, 0))
	local b = world.Spawn("ix_dnet_relay", Vector(2000, 0, 0))

	datanet.ScanRadio()
	world.Tick()
	ExpectTrue("on air", datanet.SameSegment(a, b))

	local jammer = world.Spawn("ix_dnet_jammer", Vector(100, 300, 0))

	datanet.ToggleJammer(jammer)
	world.Tick()
	ExpectTrue("jammed", not datanet.SameSegment(a, b))
	Expect("its lamp blinks", datanet.Lamp(jammer), datanet.LAMP_ALONE)

	datanet.ToggleJammer(jammer)
	world.Tick()
	ExpectTrue("clear again", datanet.SameSegment(a, b))
	Expect("dark when off", datanet.Lamp(jammer), datanet.LAMP_OFF)
end)

Test("a tap on a junction hears what's written across the segment, and reads like a stick", function()
	h.Fresh()

	local hub = world.Spawn("ix_dnet_hub", Vector(0, 60, 0))
	local junction = world.Spawn("ix_dnet_junction", Vector(0, 0, 0))
	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))

	datanet.Connect(hub, junction, 2)
	datanet.Connect(junction, terminal, 2)
	world.Tick()

	local spy = Person("Spy", Vector(10, 0, 0))

	spy:GetCharacter():GetInventory().items = {}
	h.Give(spy, "dnet_tap")
	h.Choose(spy, junction, {dnet = "fit", slot = "tap"})
	ExpectTrue("clipped on", datanet.Fitted(junction, "tap"))

	datanet.Write(terminal, "notices", "n1", {author = "X", text = "meet at the canal", node = "", time = 0})

	h.Choose(spy, junction, {dnet = "unfit", slot = "tap"})

	local den = world.Spawn("ix_dnet_terminal", Vector(-400, 0, 0))

	spy:SetPos(Vector(-390, 0, 0))
	h.Choose(spy, den, {dnet = "fit", slot = "stick"})
	ExpectTrue("plugged in", datanet.Fitted(den, "stick"))
	Expect("as a tap", datanet.Fitted(den, "stick").uniqueID, "dnet_tap")

	datanet.Operate(den, spy)
	datanet.Push(datanet.GetSession(den), "stick")
	ExpectTrue("notices on it", h.SelectRow(spy, den, "NOTICES"))
	h.Press(spy, den, datanet.KEY_CHAR, "r")
	ExpectTrue("heard", h.ScreenHas(den, "meet at the"))
	datanet.StepAway(datanet.GetSession(den))
end)

Test("the city safe reads a card for econ.safe, not a uniform", function()
	h.Fresh()

	local safe = Claimed("ix_city_safe", Vector(40, 0, 0))
	local unit, citizen = Person("Unit"), Person("Citizen")

	Card(unit, 2)
	Card(citizen, 1)
	citizen.combine = true

	ExpectTrue("unit opens", datanet.ReaderCheck(safe, unit, "econ.safe"))
	ExpectTrue("citizen in uniform doesn't", not datanet.ReaderCheck(safe, citizen, "econ.safe"))
	Expect("kind", datanet.KindOf(safe).kind, "safe")
end)

Test("a rotated root: old cards die where the update is heard, live on where it isn't, until a stick brings it", function()
	h.Fresh()

	local hub = Claimed("ix_dnet_hub", Vector(0, 60, 0))
	local office = Claimed("ix_dnet_terminal", Vector(40, 0, 0))
	local near = Claimed("ix_combinelock", Vector(40, 40, 0))
	local far = Claimed("ix_combinelock", Vector(-400, 0, 0))

	datanet.Connect(hub, office, 2)
	datanet.Connect(hub, near, 2)
	world.Tick()

	local oldRoot = datanet.GetKey(regime.root)

	datanet.SealKey(office, oldRoot.id)

	local thief = Person("Thief", Vector(30, 30, 0))
	local stolen = Card(thief, 2)

	ExpectTrue("opens before", datanet.UseLock(near, thief))

	local admin = Person("Admin")

	Card(admin, 4)
	datanet.Operate(office, admin)
	datanet.Reset(datanet.GetSession(office))
	h.Press(admin, office, datanet.KEY_CHAR, "1")
	h.Press(admin, office, datanet.KEY_CHAR, "1")
	h.Type(admin, office, "1234")
	h.Press(admin, office, datanet.KEY_ENTER)
	h.Type(admin, office, "1234")
	h.Press(admin, office, datanet.KEY_ENTER)
	datanet.GetSession(office).stack = {{page = "main", state = {}}}
	ExpectTrue("keys app", h.SelectRow(admin, office, "KEYS"))
	h.Press(admin, office, datanet.KEY_ENTER)
	ExpectTrue("the root listed", h.SelectRow(admin, office, "CIVIL AUTHORITY"))
	h.Press(admin, office, datanet.KEY_CHAR, "o")
	ExpectTrue("asks again", h.ScreenHas(office, "[O] AGAIN"))
	h.Press(admin, office, datanet.KEY_CHAR, "o")
	world.Tick()

	ExpectTrue("a new root", regime.root ~= oldRoot.id)
	ExpectTrue("the old retired", oldRoot.retired)
	ExpectTrue("the near lock trusts the new", datanet.Trust(near)[regime.root])
	ExpectTrue("and not the old", not datanet.Trust(near)[oldRoot.id])

	ExpectTrue("old card dead near", not datanet.UseLock(near, thief))

	-- the far lock heard nothing: the old card still opens it, a new one doesn't
	thief:SetPos(Vector(-390, 0, 0))
	ExpectTrue("old card lives far away", datanet.UseLock(far, thief))

	local unit = Person("New unit", Vector(-390, 0, 0))

	Card(unit, 2)
	ExpectTrue("a new card is nothing there", not datanet.UseLock(far, unit))

	-- a stick with the update, pushed into it
	local stickItem = h.Give(unit, "dnet_stick")
	local stick = datanet.DataReplica(stickItem.data, regime.root)

	datanet.MergeInto(stick, datanet.HubReplica(hub), {trust = true})
	h.Choose(unit, far, {dnet = "fit", slot = "stick"})
	ExpectTrue("now trusts the new", datanet.Trust(far)[regime.root])
	ExpectTrue("new card opens", datanet.UseLock(far, unit))
	ExpectTrue("old card refused", not datanet.UseLock(far, thief))
	ExpectTrue("stolen card still names the old", datanet.CardOf(stolen).cert.realm == oldRoot.id)
	datanet.StepAway(datanet.GetSession(office))
end)

Test("after a rotation, a posting gets a new card on its next load", function()
	h.Fresh()

	local unit = Person("Posted")

	unit.combine = true
	unit:GetCharacter():GetInventory().items = {}
	unit:GetCharacter().data.dnetPosted = "K-OLD"
	hook.Run("PlayerLoadedCharacter", unit, unit:GetCharacter())
	world.Tick()

	local cards = unit:GetCharacter():GetInventory():GetItemsByUniqueID("dnet_card")

	Expect("a new card", #cards, 1)
	Expect("under today's root", datanet.CardOf(cards[1]).cert.realm, regime.root)
end)

Test("the economy's own checks: a ration station and the depot read cards for their scopes, the safe for its", function()
	h.Fresh()

	local saved = PLUGIN
	local economy = world.NewPlugin("cityeconomy")

	PLUGIN = economy
	economy.reach = 128
	Load("ixhl2rp/plugins/cityeconomy/sv_ration.lua")

	local hooksSource = io.open("ixhl2rp/plugins/cityeconomy/sv_hooks.lua"):read("*a")
	local start = hooksSource:find("%-%-%- Whether this player may open a city safe")
	local stop = hooksSource:find("%-%-%- Every city safe on the map")
	local chunk = assert(loadstring(require("glua").Translate(hooksSource:sub(start, stop - 1)), "sv_hooks.lua"))

	chunk()
	PLUGIN = saved

	local station = Claimed("ix_combinelock", Vector(40, 0, 0))

	station.class = "ix_rationdispenser"

	local safe = Claimed("ix_city_safe", Vector(40, 40, 0))
	local unit, citizen = Person("Unit"), Person("Citizen")

	Card(unit, 2)
	Card(citizen, 1)
	citizen.combine = true

	ExpectTrue("a unit runs the station", economy:IsOperator(unit, station))
	ExpectTrue("a uniform alone doesn't", not economy:IsOperator(citizen, station))
	ExpectTrue("a unit opens the safe", economy:CanOpenSafe(unit, safe))
	ExpectTrue("a uniform alone doesn't open it", not economy:CanOpenSafe(citizen, safe))

	-- without the datanet the old rule stands
	ix.datanet = nil
	ExpectTrue("old rule: uniform", economy:IsOperator(citizen, station))
	ix.datanet = datanet
end)
