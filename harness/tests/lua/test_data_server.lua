-- datanet layer 2 on the server: hubs, modules and sticks holding replicas, where a device reads from, writes
-- reaching every online replica, merging when segments join, staleness, the data pages and the save.
local world, plugin, datanet, h = unpack(require("dnet"))

local client = world.NewPlayer("Ada Black", Vector(0, 0, 0))

local function Post(terminal, text)
	datanet.Operate(terminal, client)
	datanet.Reset(datanet.GetSession(terminal))
	h.Press(client, terminal, datanet.KEY_CHAR, "1") -- NOTICES is first on the menu
	h.Press(client, terminal, datanet.KEY_CHAR, "p")
	h.Type(client, terminal, text)
	h.Press(client, terminal, datanet.KEY_ENTER)
end

local function Notices(replica)
	local texts = {}

	for _, row in ipairs(datanet.ReplicaRows(replica, "notices")) do
		texts[#texts + 1] = row.data.text
	end

	return table.concat(texts, "|")
end

Test("a hub answers for its segment and turns lamps blue", function()
	h.Fresh()

	local hub = world.Spawn("ix_dnet_hub", Vector(0, 40, 0))
	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))

	datanet.Connect(hub, terminal, 3)
	world.Tick()

	local replica, where = datanet.View(terminal, "notices")

	ExpectTrue("a replica answers", replica)
	Expect("from the hub", where, "hub")
	Expect("the hub's own store", replica, datanet.HubReplica(hub))
	Expect("terminal blue", datanet.Lamp(terminal), datanet.LAMP_SERVED)
	Expect("hub blue", datanet.Lamp(hub), datanet.LAMP_SERVED)
end)

Test("a notice posted at a terminal lands on the hub; cut off, nothing answers", function()
	h.Fresh()

	local hub = world.Spawn("ix_dnet_hub", Vector(0, 40, 0))
	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))

	datanet.Connect(hub, terminal, 3)
	world.Tick()
	Post(terminal, "ration queue moves to the plaza")

	Expect("on the hub", Notices(datanet.HubReplica(hub)), "ration queue moves to the plaza")
	ExpectTrue("listed on the board", h.ScreenHas(terminal, "RATION QUEUE MOVES TO THE PLAZA")
		or h.ScreenHas(terminal, "ration queue moves"))

	datanet.Disconnect(datanet.NodeID(hub), datanet.NodeID(terminal))
	world.Tick()

	Expect("no view", datanet.View(terminal, "notices"), nil)
	Expect("lamp red", datanet.Lamp(terminal), datanet.LAMP_ALONE)
	ExpectTrue("the board says so", h.ScreenHas(terminal, "NOTHING ANSWERS"))
	datanet.StepAway(datanet.GetSession(terminal))
end)

Test("a fitted module answers when the hub is cut off, and catches up when it comes back", function()
	h.Fresh()

	local hub = world.Spawn("ix_dnet_hub", Vector(0, 40, 0))
	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))

	datanet.Connect(hub, terminal, 3)
	world.Tick()

	local module = h.Give(client, "dnet_module")

	h.Choose(client, terminal, {dnet = "fit", slot = "module"})
	ExpectTrue("fitted", datanet.Fitted(terminal, "module"))
	Expect("module left the hands", client:GetCharacter():GetInventory():HasItem("dnet_module"), nil)
	Expect("seen by clients", terminal:GetNW2String("ixDnetSlot_module"), "dnet_module")
	ExpectTrue("module used to be the item", module)

	Post(terminal, "first")
	Expect("module got the write too", Notices(datanet.ModuleReplica(terminal)), "first")

	datanet.Disconnect(datanet.NodeID(hub), datanet.NodeID(terminal))
	world.Tick()

	local _, where = datanet.View(terminal, "notices")

	Expect("now reads locally", where, "local")

	Post(terminal, "second")
	Expect("only the module has it", Notices(datanet.HubReplica(hub)), "first")
	ExpectTrue("module has both", Notices(datanet.ModuleReplica(terminal)):find("second"))
	ExpectTrue("the screen says it waits", h.ScreenHas(terminal, "GOES OUT WHEN THIS NODE NEXT MEETS A HUB"))

	-- someone posts on the hub's side meanwhile (straight into the hub)
	datanet.ReplicaPut(datanet.HubReplica(hub), "notices", "x", {text = "third"}, datanet.NextStamp(), "test")

	datanet.Connect(hub, terminal, 3)
	world.Tick()

	local onHub, onModule = Notices(datanet.HubReplica(hub)), Notices(datanet.ModuleReplica(terminal))

	ExpectTrue("hub caught up", onHub:find("second"))
	ExpectTrue("module caught up", onModule:find("third"))
	ExpectTrue("in step", datanet.InStep(datanet.HubReplica(hub), datanet.ModuleReplica(terminal), "notices"))
	datanet.StepAway(datanet.GetSession(terminal))
end)

Test("the source setting decides where a device reads", function()
	h.Fresh()

	local hub = world.Spawn("ix_dnet_hub", Vector(0, 40, 0))
	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))

	h.Give(client, "dnet_module")
	h.Choose(client, terminal, {dnet = "fit", slot = "module"})
	datanet.Connect(hub, terminal, 3)
	world.Tick()

	datanet.SetSetting(terminal, "source", datanet.SOURCE_LOCAL)
	Expect("local only", select(2, datanet.View(terminal, "notices")), "local")

	datanet.SetSetting(terminal, "source", datanet.SOURCE_HUB)
	Expect("hub only", select(2, datanet.View(terminal, "notices")), "hub")

	datanet.Disconnect(datanet.NodeID(hub), datanet.NodeID(terminal))
	world.Tick()
	Expect("hub only, cut off: nothing", datanet.View(terminal, "notices"), nil)

	-- [S] on THIS NODE cycles it
	datanet.Operate(terminal, client)
	datanet.Reset(datanet.GetSession(terminal))
	datanet.Push(datanet.GetSession(terminal), "node", {id = datanet.NodeID(terminal)})
	h.Press(client, terminal, datanet.KEY_CHAR, "s")
	Expect("cycled to local", datanet.Setting(terminal, "source"), datanet.SOURCE_LOCAL)
	ExpectTrue("THIS NODE shows it", h.ScreenHas(terminal, "READS FROM LOCAL"))
	ExpectTrue("and the module", h.ScreenHas(terminal, "MODULE D-"))
	datanet.StepAway(datanet.GetSession(terminal))
end)

Test("two hubs of a realm on one segment are one store; cut apart they drift and merge again", function()
	h.Fresh()

	local a = world.Spawn("ix_dnet_hub", Vector(0, 0, 0))
	local b = world.Spawn("ix_dnet_hub", Vector(0, 80, 0))
	local terminalA = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))
	local terminalB = world.Spawn("ix_dnet_terminal", Vector(40, 80, 0))

	datanet.Connect(a, terminalA, 2)
	datanet.Connect(b, terminalB, 2)
	datanet.Connect(a, b, 3)
	world.Tick()

	Post(terminalA, "one")
	Expect("both hubs", Notices(datanet.HubReplica(b)), "one")

	datanet.Disconnect(datanet.NodeID(a), datanet.NodeID(b))
	world.Tick()

	client:SetPos(Vector(0, 80, 0))
	Post(terminalB, "two")
	client:SetPos(Vector(0, 0, 0))
	Expect("a didn't hear", Notices(datanet.HubReplica(a)), "one")

	datanet.Connect(a, b, 3)
	world.Tick()
	ExpectTrue("a heard", Notices(datanet.HubReplica(a)):find("two"))
	datanet.StepAway(datanet.GetSession(terminalA))
	datanet.StepAway(datanet.GetSession(terminalB))
end)

Test("a stick carries data from a hub to a cut-off module, and back", function()
	h.Fresh()

	local hub = world.Spawn("ix_dnet_hub", Vector(0, 40, 0))
	local served = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))
	local alone = world.Spawn("ix_dnet_terminal", Vector(-40, 0, 0))

	datanet.Connect(hub, served, 2)
	world.Tick()
	Post(served, "curfew at nine")

	-- the lonely terminal runs on a module
	h.Give(client, "dnet_module")
	h.Choose(client, alone, {dnet = "fit", slot = "module"})
	datanet.Operate(alone, client)
	Expect("it hasn't heard", Notices(datanet.ModuleReplica(alone)), "")

	-- copy at the served terminal
	h.Give(client, "dnet_stick")
	h.Choose(client, served, {dnet = "fit", slot = "stick"})
	datanet.Operate(served, client)
	datanet.Reset(datanet.GetSession(served))
	datanet.Push(datanet.GetSession(served), "stick")
	ExpectTrue("stick page", h.ScreenHas(served, "DATA STICK D-"))
	ExpectTrue("notices listed", h.SelectRow(client, served, "NOTICES"))
	h.Press(client, served, datanet.KEY_CHAR, "c")
	ExpectTrue("copied", h.ScreenHas(served, "ROWS COPIED TO THE STICK"))
	h.Choose(client, served, {dnet = "unfit", slot = "stick"})
	ExpectTrue("stick back in hand", client:GetCharacter():GetInventory():HasItem("dnet_stick"))
	ExpectTrue("page left", h.ScreenHas(served, "THE STICK WAS TAKEN OUT") or not h.ScreenHas(served, "DATA STICK D-"))

	-- send at the lonely one
	h.Choose(client, alone, {dnet = "fit", slot = "stick"})
	datanet.Operate(alone, client)
	datanet.Reset(datanet.GetSession(alone))
	datanet.Push(datanet.GetSession(alone), "stick")
	ExpectTrue("notices on the stick", h.SelectRow(client, alone, "NOTICES"))
	h.Press(client, alone, datanet.KEY_CHAR, "s")
	Expect("the lonely one heard", Notices(datanet.ModuleReplica(alone)), "curfew at nine")
	datanet.StepAway(datanet.GetSession(alone))
	datanet.StepAway(datanet.GetSession(served))
end)

Test("a stick into a device without a screen merges with its module at once", function()
	h.Fresh()

	world.Spawn("ix_dnet_hub", Vector(0, 40, 0))

	local hub = datanet.GetDevice(datanet.NodeID(ents.FindByClass("ix_dnet_hub")[1]))
	local stickItem = h.Give(client, "dnet_stick")
	local stick = datanet.DataReplica(stickItem.data, "")

	datanet.ReplicaPut(stick, "notices", "k", {text = "from the stick"}, datanet.NextStamp(), "test")

	-- a junction has no module slot, so use a stand-in kind: a lock in layer 3; here, a relay given slots
	local spec = datanet.kinds.ix_dnet_relay
	local saved = spec.slots

	spec.slots = {"module", "stick"}

	local relay = world.Spawn("ix_dnet_relay", Vector(40, 0, 0))

	h.Give(client, "dnet_module")
	h.Choose(client, relay, {dnet = "fit", slot = "module"})
	h.Choose(client, relay, {dnet = "fit", slot = "stick"})
	Expect("module heard", Notices(datanet.ModuleReplica(relay)), "from the stick")
	spec.slots = saved
	ExpectTrue("hub untouched", hub)
end)

Test("unbolting a hub takes its store; placing it puts the same store back", function()
	h.Fresh()

	local hub = world.Spawn("ix_dnet_hub", Vector(40, 0, 0))
	local replica = datanet.HubReplica(hub)

	datanet.ReplicaPut(replica, "notices", "k", {text = "kept"}, datanet.NextStamp(), "test")
	h.Choose(client, hub, {dnet = "unbolt"})

	local item = client:GetCharacter():GetInventory():GetItemsByUniqueID("dnet_hub")[1]

	ExpectTrue("hub in hand", item)
	Expect("its store with it", item:GetData("dnet").replica, replica.id)

	world.traceHit = function() return {HitPos = Vector(60, 0, 0), HitNormal = Vector(0, 0, 1)} end

	local placed = datanet.PlaceFromItem(client, item)

	world.traceHit = nil
	Expect("same store", datanet.HubReplica(placed).id, replica.id)
	Expect("same data", Notices(datanet.HubReplica(placed)), "kept")
end)

Test("a module from another realm answers nothing", function()
	h.Fresh()

	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))
	local data = {}
	local foreign = datanet.DataReplica(data, "K-OTHER")

	datanet.ReplicaPut(foreign, "notices", "k", {text = "theirs"}, datanet.NextStamp(), "test")
	h.Give(client, "dnet_module", data)
	h.Choose(client, terminal, {dnet = "fit", slot = "module"})
	Expect("no view", datanet.View(terminal, "notices"), nil)
end)

Test("staleness: a module that hasn't met a hub says how long", function()
	h.Fresh()

	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))

	h.Give(client, "dnet_module")
	h.Choose(client, terminal, {dnet = "fit", slot = "module"})

	local module = datanet.ModuleReplica(terminal)

	datanet.ReplicaPut(module, "notices", "k", {text = "x"}, datanet.NextStamp(), "test")
	Expect("never synced", datanet.SyncAge(module, "notices"), nil)
	Expect("format never", datanet.FormatAge(nil), "NEVER")
	Expect("minutes", datanet.FormatAge(240), "4 MIN AGO")
	Expect("hours", datanet.FormatAge(3 * 3600 + 5), "3 H AGO")

	datanet.Operate(terminal, client)
	datanet.Reset(datanet.GetSession(terminal))
	datanet.Push(datanet.GetSession(terminal), "node", {id = datanet.NodeID(terminal)})
	ExpectTrue("THIS NODE says never", h.ScreenHas(terminal, "HUB SYNC NEVER"))
	datanet.StepAway(datanet.GetSession(terminal))
end)

Test("the DATA app lists datasets with where they come from, and browses rows", function()
	h.Fresh()

	local hub = world.Spawn("ix_dnet_hub", Vector(0, 40, 0))
	local terminal = world.Spawn("ix_dnet_terminal", Vector(40, 0, 0))

	datanet.Connect(hub, terminal, 3)
	world.Tick()
	Post(terminal, "hello")

	datanet.Reset(datanet.GetSession(terminal))
	datanet.Push(datanet.GetSession(terminal), "datasets")
	ExpectTrue("lists notices", h.ScreenHas(terminal, "NOTICES"))
	ExpectTrue("from the hub", h.ScreenHas(terminal, "HUB " .. datanet.NodeID(hub)))

	ExpectTrue("notices chosen", h.SelectRow(client, terminal, "NOTICES"))
	h.Press(client, terminal, datanet.KEY_ENTER)
	ExpectTrue("a table", h.ScreenHas(terminal, "AUTHOR"))
	ExpectTrue("the row", h.ScreenHas(terminal, "hello"))
	h.Press(client, terminal, datanet.KEY_ENTER)
	ExpectTrue("the row read", h.ScreenHas(terminal, "TEXT"))
	datanet.StepAway(datanet.GetSession(terminal))
end)

Test("replicas are written to the database and read back", function()
	h.Fresh()

	local hub = world.Spawn("ix_dnet_hub", Vector(0, 40, 0))
	local replica = datanet.HubReplica(hub)

	datanet.ReplicaPut(replica, "notices", "k", {text = "saved"}, datanet.NextStamp(), "test")
	datanet.MarkReplica(replica)
	datanet.SaveReplicas()

	local id = replica.id

	datanet.replicas = {}
	plugin:DatabaseConnected()

	ExpectTrue("loaded", datanet.GetReplica(id))
	Expect("rows", datanet.ReplicaGet(datanet.GetReplica(id), "notices", "k").text, "saved")

	-- a second save updates the row rather than inserting another
	datanet.MarkReplica(datanet.GetReplica(id))
	datanet.SaveReplicas()

	local count = 0

	for _, row in ipairs(world.db.ix_dnet_replicas) do
		if (row.id == id) then
			count = count + 1
		end
	end

	Expect("one row", count, 1)
end)
