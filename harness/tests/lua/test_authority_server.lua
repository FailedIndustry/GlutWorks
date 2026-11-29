-- datanet layer 3 on the server: the regime's keys, cards signed onto papers, logging in with a PIN, apps gated by
-- scopes, locks and fields reading cards with each fallback, revocations reaching (or not reaching) a reader,
-- sticks carrying them, keys exported, stolen and dumped, forged cards caught by the record of issue, a new realm
-- founded, pairing, and planting a root.
local world, plugin, datanet, h = unpack(require("dnet"))

-- stand-ins for the schema's lock and field: what the readers touch of them
world.classes.ix_combinelock = {
	Initialize = function(self) self.locked = false end,
	SetLocked = function(self, v) self.locked = v end,
	GetLocked = function(self) return self.locked end,
}

world.classes.ix_forcefield = {
	Initialize = function(self) self.mode = 1 end,
	SetMode = function(self, v) self.mode = v end,
	GetMode = function(self) return self.mode end,
	CollisionRulesChanged = function() end,
}

local regime = datanet.regime
local registry = datanet.GetKey(regime.registry)

local function Person(name, position)
	local client = world.NewPlayer(name, position or Vector(0, 0, 0))

	client:GetCharacter().data.cid = tostring(10000 + client.index)

	return client
end

-- a regime card at a tier in someone's hands
local function Card(client, tier, key)
	local item = h.Give(client, "dnet_card")
	local character = client:GetCharacter()

	datanet.IssueCard(key or registry, item, {char = character:GetID(), name = character:GetName(),
		number = character:GetData("cid")}, tier, "TEST")

	return item
end

local function OnlyCard(client, tier, key)
	client:GetCharacter():GetInventory().items = {}

	return Card(client, tier, key)
end

local function RegimeHub(position)
	local hub = world.Spawn("ix_dnet_hub", position or Vector(0, 60, 0))

	datanet.Claim(hub, regime.root)

	return hub
end

-- a device spawned elsewhere is adopted half a second after it appears; staff spawning one adopt it at once
local function Spawned(class, position)
	local entity = world.Spawn(class, position)

	datanet.Adopt(entity)

	return entity
end

local function Claimed(class, position)
	local entity = Spawned(class, position)

	datanet.Claim(entity, regime.root)

	return entity
end

local function Login(client, terminal, pin)
	datanet.Operate(terminal, client)
	datanet.Reset(datanet.GetSession(terminal))
	h.Press(client, terminal, datanet.KEY_CHAR, "1") -- PRESENT A CARD
	h.Press(client, terminal, datanet.KEY_CHAR, "1") -- the first card carried
	h.Type(client, terminal, pin)
	h.Press(client, terminal, datanet.KEY_ENTER)

	if (datanet.Page(datanet.GetSession(terminal)).state.first) then
		h.Type(client, terminal, pin)
		h.Press(client, terminal, datanet.KEY_ENTER)
	end
end

local function Open(client, terminal, appName)
	datanet.GetSession(terminal).stack = {{page = "main", state = {}}}
	ExpectTrue("app " .. appName .. " on the menu", h.SelectRow(client, terminal, appName))
	h.Press(client, terminal, datanet.KEY_ENTER)
end

Test("the regime's root and registry are made on first start, and stored", function()
	ExpectTrue("root", datanet.GetKey(regime.root))
	Expect("root name", datanet.GetKey(regime.root).name, "CIVIL AUTHORITY")
	Expect("registry under the root", registry.parent, regime.root)
	ExpectTrue("stored", #world.db.ix_dnet_keys >= 2)
end)

Test("papers from the intake desk carry the regime's certificate", function()
	h.Fresh()

	local ada = Person("Ada Black")
	local papers = h.Give(ada, "cid", {id = "48213", name = "Ada Black"})

	plugin:CharacterRegistered(ada, ada:GetCharacter(), "Ada Black", "48213")
	world.Tick()

	local card = datanet.CardOf(papers)

	ExpectTrue("signed", card)
	Expect("citizen", card.cert.tierName, "CITIZEN")
	Expect("named", card.cert.sub.name, "Ada Black")
	Expect("realm", card.cert.realm, regime.root)
end)

Test("a lock opens for a card granting what it asks, not for a uniform", function()
	h.Fresh()

	local hub = RegimeHub()
	local lock = Claimed("ix_combinelock", Vector(40, 0, 0))

	datanet.Connect(hub, lock, 2)
	world.Tick()

	local citizen = Person("Tomas Kerr", Vector(30, 0, 0))

	OnlyCard(citizen, 1)
	citizen.combine = true -- a uniform counts for nothing

	local ok, how = datanet.UseLock(lock, citizen)

	ExpectTrue("refused", not ok)
	Expect("too low", how, "low")

	local unit = Person("Unit 5", Vector(30, 0, 0))

	OnlyCard(unit, 2)
	ok, how = datanet.UseLock(lock, unit)
	ExpectTrue("opens", ok)
	Expect("checked against the hub", how, "card")
	ExpectTrue("locked now", lock:GetLocked())

	-- the access log has it, on the hub
	local found = false

	for _, row in ipairs(datanet.ReplicaRows(datanet.HubReplica(hub), "audit")) do
		found = found or row.data.action == "DOOR LOCKED"
	end

	ExpectTrue("logged on the hub", found)
end)

Test("each fallback decides a lock that can ask nothing", function()
	h.Fresh()

	local lock = Claimed("ix_combinelock", Vector(40, 0, 0))
	local unit = Person("Unit 6", Vector(30, 0, 0))
	local nobody = Person("Nobody", Vector(30, 0, 0))

	OnlyCard(unit, 2)
	nobody:GetCharacter():GetInventory().items = {}

	datanet.SetSetting(lock, "fallback", "signature")
	Expect("signature lets a good card through", select(2, datanet.UseLock(lock, unit)), "signature")
	ExpectTrue("but not no card", not datanet.UseLock(lock, nobody))

	datanet.SetSetting(lock, "fallback", "closed")
	Expect("closed keeps everyone out", select(2, datanet.UseLock(lock, unit)), "nosource")

	datanet.SetSetting(lock, "fallback", "open")
	Expect("open lets anyone", select(2, datanet.UseLock(lock, nobody)), "open")
end)

Test("a revoked card dies where the revocation is heard, and lives where it isn't", function()
	h.Fresh()

	local hub = RegimeHub()
	local near = Claimed("ix_combinelock", Vector(40, 0, 0))
	local far = Claimed("ix_combinelock", Vector(-40, 0, 0))
	local unit = Person("Unit 7", Vector(0, 0, 0))
	local card = OnlyCard(unit, 2)

	-- the far door runs on a module that met the hub once, then lost its cable
	h.Give(unit, "dnet_module")
	h.Choose(unit, far, {dnet = "fit", slot = "module"})
	datanet.Connect(hub, near, 2)
	datanet.Connect(hub, far, 2)
	world.Tick()
	datanet.Disconnect(datanet.NodeID(hub), datanet.NodeID(far))
	world.Tick()

	datanet.Revoke(near, datanet.CardOf(card).cert.serial, "card", "Unit 7", "lost", "TEST")
	Schema.displayed = {}

	local ok, how = datanet.UseLock(near, unit)

	ExpectTrue("near refuses", not ok)
	Expect("dead", how, "dead")
	ExpectTrue("the visors heard", #Schema.displayed > 0 and Schema.displayed[1]:find("REVOKED"))

	ok, how = datanet.UseLock(far, unit)
	ExpectTrue("far still opens", ok)
	Expect("on its stale module", how, "card")

	-- a stick from the hub's side brings the news
	local stickItem = h.Give(unit, "dnet_stick")
	local stick = datanet.DataReplica(stickItem.data, regime.root)

	datanet.MergeInto(stick, datanet.HubReplica(hub), {revocations = true})
	h.Choose(unit, far, {dnet = "fit", slot = "stick"})
	ok, how = datanet.UseLock(far, unit)
	ExpectTrue("far refuses now", not ok)
	Expect("dead there too", how, "dead")
	ExpectTrue("its alarm waits (nothing to tell)", far.dnet.alarms and #far.dnet.alarms > 0)
	ExpectTrue("the log line is on its module", #datanet.ReplicaRows(datanet.ModuleReplica(far), "audit") > 0)

	-- mended, the outbox reaches the hub and the visors hear it late
	Schema.displayed = {}
	datanet.Connect(hub, far, 2)
	world.Tick()
	Expect("alarms raised", far.dnet.alarms, nil)
	ExpectTrue("late alarm", #Schema.displayed > 0 and Schema.displayed[1]:find("EARLIER"))
end)

Test("logging in: a PIN is chosen at first use, wrong ones hold the card, and apps follow scopes", function()
	h.Fresh()

	local hub = RegimeHub()
	local terminal = Claimed("ix_dnet_terminal", Vector(40, 0, 0))

	datanet.Connect(hub, terminal, 2)
	world.Tick()

	local citizen = Person("Ada Black", Vector(10, 0, 0))
	local card = OnlyCard(citizen, 1)

	datanet.Operate(terminal, citizen)
	ExpectTrue("asks for a card", h.ScreenHas(terminal, "PRESENT A CARD"))
	ExpectTrue("names the realm", h.ScreenHas(terminal, "CIVIL AUTHORITY"))

	Login(citizen, terminal, "4821")
	Expect("pin kept as a hash", card:GetData("pin"), datanet.PinHash(datanet.CardOf(card).cert.serial, "4821"))
	ExpectTrue("logged in", datanet.GetSession(terminal).cert)
	ExpectTrue("NOTICES for a citizen", h.ScreenHas(terminal, "NOTICES"))
	ExpectTrue("no PERSONNEL for a citizen", not h.ScreenHas(terminal, "PERSONNEL"))
	ExpectTrue("no NETWORK for a citizen", not h.ScreenHas(terminal, "NETWORK"))

	h.Press(citizen, terminal, datanet.KEY_BACK)
	ExpectTrue("logged off", not datanet.GetSession(terminal).cert)

	-- three wrong PINs hold it
	for _ = 1, 3 do
		datanet.Reset(datanet.GetSession(terminal))
		h.Press(citizen, terminal, datanet.KEY_CHAR, "1")
		h.Press(citizen, terminal, datanet.KEY_CHAR, "1")
		h.Type(citizen, terminal, "0000")
		h.Press(citizen, terminal, datanet.KEY_ENTER)
	end

	ExpectTrue("held", card:GetData("held"))

	datanet.Reset(datanet.GetSession(terminal))
	h.Press(citizen, terminal, datanet.KEY_CHAR, "1")
	h.Press(citizen, terminal, datanet.KEY_CHAR, "1")
	ExpectTrue("refused while held", h.ScreenHas(terminal, "CARD HELD"))

	-- a unit sees more
	local unit = Person("Unit 8", Vector(10, 0, 0))

	OnlyCard(unit, 2)
	datanet.StepAway(datanet.GetSession(terminal))
	Login(unit, terminal, "1111")
	ExpectTrue("PERSONNEL for a unit", h.ScreenHas(terminal, "PERSONNEL"))
	ExpectTrue("NETWORK for a unit", h.ScreenHas(terminal, "NETWORK"))
	datanet.StepAway(datanet.GetSession(terminal))
end)

Test("a card revoked while logged in ends the session at the next key", function()
	h.Fresh()

	local hub = RegimeHub()
	local terminal = Claimed("ix_dnet_terminal", Vector(40, 0, 0))

	datanet.Connect(hub, terminal, 2)
	world.Tick()

	local unit = Person("Unit 9", Vector(10, 0, 0))
	local card = OnlyCard(unit, 2)

	Login(unit, terminal, "2222")
	ExpectTrue("in", datanet.GetSession(terminal).cert)
	datanet.Revoke(terminal, datanet.CardOf(card).cert.serial, "card", "", "", "")
	h.Press(unit, terminal, datanet.KEY_DOWN)
	ExpectTrue("out", not datanet.GetSession(terminal).cert)
	ExpectTrue("says why", h.ScreenHas(terminal, "NO LONGER GOOD HERE"))
	datanet.StepAway(datanet.GetSession(terminal))
end)

Test("an issuing terminal issues a card to someone standing there, and revokes one below its operator", function()
	h.Fresh()

	local hub = RegimeHub()
	local terminal = Claimed("ix_dnet_terminal", Vector(40, 0, 0))

	datanet.SealKey(terminal, registry.id)
	datanet.Connect(hub, terminal, 2)
	world.Tick()

	local officer = Person("Officer", Vector(10, 0, 0))
	local applicant = Person("Applicant", Vector(20, 10, 0))

	OnlyCard(officer, 3)
	applicant:GetCharacter():GetInventory().items = {}
	Login(officer, terminal, "3333")
	Open(officer, terminal, "PERSONNEL")
	h.Press(officer, terminal, datanet.KEY_CHAR, "1") -- ISSUE A CARD
	ExpectTrue("asks who for", h.ScreenHas(terminal, "WHO IS IT FOR"))
	ExpectTrue("the applicant stands there", h.SelectRow(officer, terminal, "APPLICANT"))
	h.Press(officer, terminal, datanet.KEY_ENTER)
	ExpectTrue("tiers below command", h.ScreenHas(terminal, "UNIT") and not h.ScreenHas(terminal, "ADMINISTRATION"))
	ExpectTrue("citizen chosen", h.SelectRow(officer, terminal, "CITIZEN"))
	h.Press(officer, terminal, datanet.KEY_ENTER)
	ExpectTrue("print a new one", h.SelectRow(officer, terminal, "PRINT A NEW CARD"))
	h.Press(officer, terminal, datanet.KEY_ENTER)
	ExpectTrue("issued", h.ScreenHas(terminal, "ISSUED TO APPLICANT AS CITIZEN"))

	local printed = officer:GetCharacter():GetInventory():GetItemsByUniqueID("dnet_card")

	Expect("a card in the officer's hand to give", #printed, 2)

	local serial = datanet.CardOf(printed[2]).cert.serial

	ExpectTrue("on record at the hub", datanet.ReplicaGet(datanet.HubReplica(hub), "issued", serial))

	-- and revoke it (issuing went back to PERSONNEL)
	ExpectTrue("revoke page", h.SelectRow(officer, terminal, "REVOKE A CARD"))
	h.Press(officer, terminal, datanet.KEY_ENTER)
	ExpectTrue("lists it", h.SelectRow(officer, terminal, serial))
	h.Press(officer, terminal, datanet.KEY_ENTER)
	ExpectTrue("revoked", datanet.ReplicaGet(datanet.HubReplica(hub), "revocations", serial))
	datanet.StepAway(datanet.GetSession(terminal))
end)

Test("a key exported to a stick prints cards that pass, until a door checks the record of issue", function()
	h.Fresh()

	local hub = RegimeHub()
	local office = Claimed("ix_dnet_terminal", Vector(40, 0, 0))
	local door = Claimed("ix_combinelock", Vector(40, 40, 0))

	datanet.SealKey(office, registry.id)
	datanet.Connect(hub, office, 2)
	datanet.Connect(hub, door, 2)
	world.Tick()

	-- an administrator, talked into it, copies the registry onto a stick
	local admin = Person("Administrator", Vector(10, 0, 0))

	OnlyCard(admin, 4)
	h.Give(admin, "dnet_stick")
	h.Choose(admin, office, {dnet = "fit", slot = "stick"})
	Login(admin, office, "4444")
	Open(admin, office, "KEYS")
	ExpectTrue("lists the registry", h.ScreenHas(office, "CIVIL REGISTRY"))
	h.Press(admin, office, datanet.KEY_CHAR, "c")
	ExpectTrue("copied", h.ScreenHas(office, "COPIED TO THE STICK"))
	h.Choose(admin, office, {dnet = "unfit", slot = "stick"})
	datanet.StepAway(datanet.GetSession(office))

	-- the stick goes to a terminal nobody claimed, far from the regime's network
	local forger = Person("Forger", Vector(-400, 0, 0))
	local stickItem = admin:GetCharacter():GetInventory():GetItemsByUniqueID("dnet_stick")[1]

	forger:GetCharacter():GetInventory().items = {}
	forger:GetCharacter():GetInventory():Add("dnet_stick", 1, stickItem.data)

	local den = world.Spawn("ix_dnet_terminal", Vector(-440, 0, 0))

	h.Choose(forger, den, {dnet = "fit", slot = "stick"})
	datanet.Operate(den, forger)
	Open(forger, den, "KEYS")
	h.Press(forger, den, datanet.KEY_CHAR, "p")
	ExpectTrue("forger stands there", h.SelectRow(forger, den, "FORGER"))
	h.Press(forger, den, datanet.KEY_ENTER)
	ExpectTrue("any tier", h.SelectRow(forger, den, "UNIT"))
	h.Press(forger, den, datanet.KEY_ENTER)
	ExpectTrue("print", h.SelectRow(forger, den, "PRINT A NEW CARD"))
	h.Press(forger, den, datanet.KEY_ENTER)

	local forged = forger:GetCharacter():GetInventory():GetItemsByUniqueID("dnet_card")[1]

	ExpectTrue("a card", forged and datanet.CardOf(forged))
	Expect("not on the regime's record", datanet.ReplicaGet(datanet.HubReplica(hub), "issued",
		datanet.CardOf(forged).cert.serial), nil)

	-- it opens the regime's door...
	forger:SetPos(Vector(30, 40, 0))
	ExpectTrue("passes", datanet.UseLock(door, forger))

	-- ...until the door checks the record of issue
	datanet.SetSetting(door, "ledger", true)

	local ok, how = datanet.UseLock(door, forger)

	ExpectTrue("caught", not ok)
	Expect("dead card", how, "dead")
	datanet.StepAway(datanet.GetSession(den))
end)

Test("an issuing terminal stolen and opened with tools gives up its key, quietly when cut off", function()
	h.Fresh()

	local office = Claimed("ix_dnet_terminal", Vector(40, 0, 0))
	local thief = Person("Thief", Vector(10, 0, 0))

	datanet.SealKey(office, registry.id)
	thief:GetCharacter():GetInventory().items = {}
	h.Give(thief, "dnet_toolkit")
	h.Give(thief, "dnet_stick")

	Schema.displayed = {}
	h.Choose(thief, office, {dnet = "opencasing"})
	ExpectTrue("open", datanet.CasingOpen(office))
	Expect("cut off: nobody told", #Schema.displayed, 0)

	h.Choose(thief, office, {dnet = "fit", slot = "stick"})
	h.Choose(thief, office, {dnet = "dumpkeys"})
	ExpectTrue("the key is on the stick", table.HasValue(datanet.Fitted(office, "stick").data.keys, registry.id))
	ExpectTrue("the outbox kept the log", office.dnet.outbox and #office.dnet.outbox >= 2)
	ExpectTrue("and the alarms", office.dnet.alarms and #office.dnet.alarms >= 2)
end)

Test("opening a networked device's casing is reported at once", function()
	h.Fresh()

	local hub = RegimeHub()
	local office = Claimed("ix_dnet_terminal", Vector(40, 0, 0))
	local thief = Person("Thief", Vector(10, 0, 0))

	datanet.Connect(hub, office, 2)
	world.Tick()
	h.Give(thief, "dnet_toolkit")
	Schema.displayed = {}
	h.Choose(thief, office, {dnet = "opencasing"})
	ExpectTrue("the visors heard", #Schema.displayed > 0 and Schema.displayed[1]:find("CASING"))
end)

Test("a realm of your own: founded at an unclaimed terminal, its cards pair a new lock and pass nowhere else", function()
	h.Fresh()

	local founder = Person("Cell Leader", Vector(10, 0, 0))

	founder:GetCharacter():GetInventory().items = {}

	local den = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))

	datanet.Operate(den, founder)
	Open(founder, den, "FOUND AN AUTHORITY")
	h.Type(founder, den, "LAMBDA")
	h.Press(founder, den, datanet.KEY_ENTER)

	local card = founder:GetCharacter():GetInventory():GetItemsByUniqueID("dnet_card")[1]

	ExpectTrue("a founder's card", card and datanet.CardOf(card))
	Expect("the realm", datanet.RealmName(datanet.DeviceRealm(den)), "LAMBDA")
	Expect("sealed root", #datanet.DeviceKeys(den), 1)
	ExpectTrue("now asks for a card", h.ScreenHas(den, "PRESENT A CARD"))

	-- a lock nobody claimed pairs with the first good card
	local hideout = Spawned("ix_combinelock", Vector(30, 30, 0))

	ExpectTrue("opens", datanet.UseLock(hideout, founder))
	Expect("paired", datanet.DeviceRealm(hideout), datanet.DeviceRealm(den))

	-- a regime unit's card is nothing here
	local unit = Person("Unit 10", Vector(30, 30, 0))

	OnlyCard(unit, 2)
	ExpectTrue("refused", not datanet.UseLock(hideout, unit))

	-- and theirs is nothing at the regime's door, until someone opens it and plants their root
	local regimeDoor = Claimed("ix_combinelock", Vector(30, -30, 0))

	ExpectTrue("refused at the regime's door", not datanet.UseLock(regimeDoor, founder))

	local stickItem = h.Give(founder, "dnet_stick")

	stickItem.data.roots = {datanet.DeviceRealm(den)}
	h.Give(founder, "dnet_toolkit")
	founder:SetPos(Vector(20, -30, 0))
	h.Choose(founder, regimeDoor, {dnet = "opencasing"})
	h.Choose(founder, regimeDoor, {dnet = "fit", slot = "stick"})
	ExpectTrue("now trusts LAMBDA", datanet.Trust(regimeDoor)[datanet.DeviceRealm(den)])
	ExpectTrue("opens for them", datanet.UseLock(regimeDoor, founder))
	datanet.StepAway(datanet.GetSession(den))
end)

Test("a forcefield passes the cards its mode names, and a unit's card cycles it", function()
	h.Fresh()

	local field = Claimed("ix_forcefield", Vector(40, 0, 0))
	local citizen, unit = Person("Ada", Vector(20, 0, 0)), Person("Unit 11", Vector(20, 0, 0))

	OnlyCard(citizen, 1)
	OnlyCard(unit, 2)

	ExpectTrue("citizen can't set it", not datanet.UseField(field, citizen))

	local ok, _, mode = datanet.UseField(field, unit)

	ExpectTrue("unit sets it", ok)
	Expect("live card mode", mode, 2)
	ExpectTrue("citizen passes", datanet.FieldPasses(field, citizen))
	Expect("told to the client", citizen:GetLocalVar("dnetPass")[field:EntIndex()], true)

	datanet.UseField(field, unit)
	citizen.ixDnetPass = nil
	ExpectTrue("units only: citizen stopped", not datanet.FieldPasses(field, citizen))
	ExpectTrue("unit passes", datanet.FieldPasses(field, unit))
end)

Test("remote configuration from a terminal: fallback and the record of issue, by a card that may", function()
	h.Fresh()

	local hub = RegimeHub()
	local terminal = Claimed("ix_dnet_terminal", Vector(40, 0, 0))
	local lock = Claimed("ix_combinelock", Vector(40, 40, 0))

	datanet.Connect(hub, terminal, 2)
	datanet.Connect(hub, lock, 2)
	world.Tick()

	local commander = Person("Commander", Vector(10, 0, 0))

	OnlyCard(commander, 3)
	Login(commander, terminal, "5555")
	datanet.Push(datanet.GetSession(terminal), "node", {id = datanet.NodeID(lock)})
	ExpectTrue("says its fallback", h.ScreenHas(terminal, "IF NOTHING ANSWERS: SIGNATURE"))
	h.Press(commander, terminal, datanet.KEY_CHAR, "f")
	Expect("now closed", datanet.Fallback(lock), "closed")
	h.Press(commander, terminal, datanet.KEY_CHAR, "l")
	Expect("ledger on", datanet.Setting(lock, "ledger"), true)
	h.Press(commander, terminal, datanet.KEY_CHAR, "n")
	Expect("asks for public", datanet.LockNeed(lock), "door.public")

	local unit = Person("Unit 12", Vector(10, 0, 0))

	OnlyCard(unit, 2)
	datanet.StepAway(datanet.GetSession(terminal))
	Login(unit, terminal, "6666")
	datanet.Push(datanet.GetSession(terminal), "node", {id = datanet.NodeID(lock)})
	h.Press(unit, terminal, datanet.KEY_CHAR, "f")
	Expect("a unit may not", datanet.Fallback(lock), "closed")
	ExpectTrue("told so", h.ScreenHas(terminal, "MAY NOT CONFIGURE"))
	datanet.StepAway(datanet.GetSession(terminal))
end)

Test("postings come with a card, once", function()
	h.Fresh()

	local unit = Person("Unit 13", Vector(0, 0, 0))

	unit.combine = true
	unit:GetCharacter():GetInventory().items = {}
	hook.Run("PlayerLoadedCharacter", unit, unit:GetCharacter())
	world.Tick()

	local cards = unit:GetCharacter():GetInventory():GetItemsByUniqueID("dnet_card")

	Expect("one card", #cards, 1)
	Expect("unit tier", datanet.CardOf(cards[1]).cert.tierName, "UNIT")

	hook.Run("PlayerLoadedCharacter", unit, unit:GetCharacter())
	world.Tick()
	Expect("still one", #unit:GetCharacter():GetInventory():GetItemsByUniqueID("dnet_card"), 1)
end)
