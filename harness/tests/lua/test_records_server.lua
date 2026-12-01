-- civilrecords on the datanet: the registry opens records, a unit finds and files on one through a terminal's
-- keys, a citizen reads their own without authors, records are read only where the network answers, entries filed
-- on both sides of a cut cable all count, the access log filters, and the datafile's rows are taken over once.
local world, _, datanet, h = unpack(require("dnet"))

-- the records plugin, loaded as Helix would after the datanet
local savedPlugin = PLUGIN

PLUGIN = world.NewPlugin("civilrecords")

for _, file in ipairs({"sv_records.lua", "sv_pages.lua", "sv_migrate.lua"}) do
	Load("ixhl2rp/plugins/civilrecords/" .. file)
end

local recordsPlugin = PLUGIN

PLUGIN = savedPlugin
recordsPlugin:InitializedPlugins()

local records = ix.civilrecords
local regime = datanet.regime
local registry = datanet.GetKey(regime.registry)

world.classes.ix_combinelock = {Initialize = function(self) self.locked = false end,
	SetLocked = function(self, v) self.locked = v end, GetLocked = function(self) return self.locked end}

local function Person(name, position)
	local client = world.NewPlayer(name, position or Vector(10, 0, 0))

	client:GetCharacter().data.cid = tostring(20000 + client.index)

	return client
end

local function Card(client, tier)
	client:GetCharacter():GetInventory().items = {}

	local item = h.Give(client, "dnet_card")
	local character = client:GetCharacter()

	datanet.IssueCard(registry, item, {char = character:GetID(), name = character:GetName(),
		number = character:GetData("cid")}, tier, "TEST")

	return item
end

local function Claimed(class, position)
	local entity = world.Spawn(class, position)

	datanet.Adopt(entity)
	datanet.Claim(entity, regime.root)

	return entity
end

local function Login(client, terminal, pin)
	datanet.Operate(terminal, client)
	datanet.Reset(datanet.GetSession(terminal))
	h.Press(client, terminal, datanet.KEY_CHAR, "1")
	h.Press(client, terminal, datanet.KEY_CHAR, "1")
	h.Type(client, terminal, pin)
	h.Press(client, terminal, datanet.KEY_ENTER)

	if (datanet.Page(datanet.GetSession(terminal)).state.first) then
		h.Type(client, terminal, pin)
		h.Press(client, terminal, datanet.KEY_ENTER)
	end
end

local function Open(client, terminal, name)
	datanet.GetSession(terminal).stack = {{page = "main", state = {}}}
	ExpectTrue("app " .. name, h.SelectRow(client, terminal, name))
	h.Press(client, terminal, datanet.KEY_ENTER)
end

local function Network()
	local hub = Claimed("ix_dnet_hub", Vector(0, 60, 0))
	local terminal = Claimed("ix_dnet_terminal", Vector(40, 0, 0))

	datanet.Connect(hub, terminal, 2)
	world.Tick()

	return hub, terminal
end

Test("the registry opens a record at the intake desk, and a hub placed later already knows it", function()
	h.Fresh()

	local ada = Person("Ada Black")

	recordsPlugin:CharacterRegistered(ada, ada:GetCharacter(), "Ada Black", "48213")

	local archive = datanet.Archive(regime.root)

	Expect("archived", datanet.ReplicaGet(archive, "records", tostring(ada:GetCharacter():GetID())).number, "48213")

	local hub = Claimed("ix_dnet_hub", Vector(0, 60, 0))

	Expect("a new hub is seeded", datanet.ReplicaGet(datanet.HubReplica(hub), "records",
		tostring(ada:GetCharacter():GetID())).name, "Ada Black")
end)

Test("a unit finds a record, files an infraction and marks them wanted; the citizen reads it without authors", function()
	h.Fresh()

	local hub, terminal = Network()
	local kerr = Person("Tomas Kerr")

	records.OpenRecord(kerr:GetCharacter(), "31907")
	datanet.MergeInto(datanet.HubReplica(hub), datanet.Archive(regime.root))

	local unit = Person("Unit 3")

	Card(unit, 2)
	Login(unit, terminal, "1234")
	Open(unit, terminal, "CITIZEN RECORDS")
	h.Type(unit, terminal, "kerr")
	ExpectTrue("found", h.ScreenHas(terminal, "TOMAS KERR"))
	h.Press(unit, terminal, datanet.KEY_ENTER)
	ExpectTrue("opened", h.ScreenHas(terminal, "#31907  TOMAS KERR"))
	ExpectTrue("not wanted", h.ScreenHas(terminal, "NOT WANTED"))

	h.Press(unit, terminal, datanet.KEY_CHAR, "f")
	h.Press(unit, terminal, datanet.KEY_CHAR, "1") -- INFRACTION
	h.Type(unit, terminal, "15")
	h.Press(unit, terminal, datanet.KEY_ENTER)
	h.Type(unit, terminal, "loitering at the checkpoint")
	h.Press(unit, terminal, datanet.KEY_ENTER)
	ExpectTrue("asks to sign", h.ScreenHas(terminal, "SIGNED AS UNIT 3"))
	h.Press(unit, terminal, datanet.KEY_ENTER)
	ExpectTrue("filed", h.ScreenHas(terminal, "FILED."))
	ExpectTrue("standing", h.ScreenHas(terminal, "STANDING -15"))
	ExpectTrue("signed", h.ScreenHas(terminal, "UNIT 3       loitering"))

	-- the entry opens whole, with who filed it
	h.Press(unit, terminal, datanet.KEY_ENTER)
	ExpectTrue("the entry read", h.ScreenHas(terminal, "FILED BY UNIT 3"))
	ExpectTrue("its whole text", h.ScreenHas(terminal, "loitering at the checkpoint"))
	h.Press(unit, terminal, datanet.KEY_BACK)

	h.Press(unit, terminal, datanet.KEY_CHAR, "w")
	h.Type(unit, terminal, "fled a search")
	h.Press(unit, terminal, datanet.KEY_ENTER)
	ExpectTrue("wanted bar", h.ScreenHas(terminal, "WANTED: FLED A SEARCH"))
	datanet.StepAway(datanet.GetSession(terminal))

	-- Kerr reads his own: the entry, not who filed it
	Card(kerr, 1)
	Login(kerr, terminal, "9999")
	Open(kerr, terminal, "MY RECORD")
	ExpectTrue("his record", h.ScreenHas(terminal, "TOMAS KERR"))
	ExpectTrue("the infraction", h.ScreenHas(terminal, "loitering"))
	ExpectTrue("no author", not h.ScreenHas(terminal, "UNIT 3"))
	ExpectTrue("no CITIZEN RECORDS for him", (function()
		datanet.GetSession(terminal).stack = {{page = "main", state = {}}}
		return not h.ScreenHas(terminal, "CITIZEN RECORDS")
	end)())
	datanet.StepAway(datanet.GetSession(terminal))
end)

Test("cut off from its hub, a terminal can't read the records; its module can, and two sides' entries all count", function()
	h.Fresh()

	local hub, terminal = Network()
	local kerr = Person("Tomas Kerr")
	local id = tostring(kerr:GetCharacter():GetID())

	records.OpenRecord(kerr:GetCharacter(), "31907")
	datanet.MergeInto(datanet.HubReplica(hub), datanet.Archive(regime.root))

	datanet.Disconnect(datanet.NodeID(hub), datanet.NodeID(terminal))
	world.Tick()
	Expect("nothing answers", records.Get(terminal, id), nil)

	-- a module, synced, then cut off: entries on both sides
	local unit = Person("Unit 4")

	h.Give(unit, "dnet_module")
	h.Choose(unit, terminal, {dnet = "fit", slot = "module"})
	datanet.Connect(hub, terminal, 2)
	world.Tick()
	datanet.Disconnect(datanet.NodeID(hub), datanet.NodeID(terminal))
	world.Tick()

	ExpectTrue("module reads it", records.Get(terminal, id))
	records.File(terminal, id, "infraction", -5, "here", {name = "A"})

	local other = Claimed("ix_dnet_terminal", Vector(-40, 0, 0))

	datanet.Connect(hub, other, 2)
	world.Tick()
	records.File(other, id, "infraction", -7, "there", {name = "B"})

	Expect("this side", records.Standing(records.Entries(terminal, id)), -5)
	Expect("that side", records.Standing(records.Entries(other, id)), -7)

	datanet.Connect(hub, terminal, 2)
	world.Tick()
	Expect("both count", records.Standing(records.Entries(terminal, id)), -12)
end)

Test("the access log lists what happened, filtered by node", function()
	h.Fresh()

	local hub, terminal = Network()
	local lock = Claimed("ix_combinelock", Vector(40, 40, 0))

	datanet.Connect(hub, lock, 2)
	world.Tick()

	local unit = Person("Unit 5", Vector(30, 30, 0))

	Card(unit, 2)
	datanet.UseLock(lock, unit)

	local commander = Person("Commander")

	Card(commander, 3)
	Login(commander, terminal, "7777")
	Open(commander, terminal, "ACCESS LOG")
	ExpectTrue("the door", h.ScreenHas(terminal, "DOOR LOCKED"))
	ExpectTrue("the login", h.ScreenHas(terminal, "LOGIN"))
	h.Type(commander, terminal, datanet.NodeID(lock))
	ExpectTrue("filtered: door", h.ScreenHas(terminal, "DOOR LOCKED"))
	ExpectTrue("filtered: no login", not h.ScreenHas(terminal, "LOGIN "))
	h.Press(commander, terminal, datanet.KEY_ENTER)
	ExpectTrue("a line read", h.ScreenHas(terminal, "LOG LINE"))
	datanet.StepAway(datanet.GetSession(terminal))
end)

Test("the old datafile's rows are moved in once", function()
	h.Fresh()

	sql = {TableExists = function(name) return world.db[name] ~= nil end}
	Schema.folder = "ixhl2rp"
	world.db.ix_datafile = {{
		CharacterID = "777", CharacterName = "Old Timer", Schema = "ixhl2rp",
		GenericData = util.TableToJSON({civilStatus = "Black", points = -20, sc = 5, bol = {true, "arson"}}),
		Datafile = util.TableToJSON({{category = "civil", text = "caught out after curfew", points = -10,
			poster = {"Unit 1"}}}),
	}}
	world.db.ix_characters = {}

	local query = mysql:Select("ix_characters")

	function query.WhereLike(self) return self end

	local select = mysql.Select

	mysql.Select = function(this, name)
		local q = select(this, name)

		q.WhereLike = function(self) return self end

		return q
	end

	records.Migrate()

	local archive = datanet.Archive(regime.root)
	local row = datanet.ReplicaGet(archive, "records", "777")

	ExpectTrue("record", row)
	Expect("status", row.status, "MALCOMPLIANT")
	Expect("wanted", row.wanted, "arson")

	local standing = 0

	for _, entry in ipairs(datanet.ReplicaRows(archive, "entries")) do
		if (entry.data.record == "777") then
			standing = standing + entry.data.points
		end
	end

	Expect("standing carried", standing, -25)

	-- once
	records.Migrate()

	local count = 0

	for _, entry in ipairs(datanet.ReplicaRows(archive, "entries")) do
		if (entry.data.record == "777") then
			count = count + 1
		end
	end

	Expect("not twice", count, 3)
	mysql.Select = select
end)
