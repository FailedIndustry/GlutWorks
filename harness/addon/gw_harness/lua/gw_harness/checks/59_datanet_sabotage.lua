-- Datanet (datanet), layer 5: sabotage and the city. A junction box taking real damage events until it breaks (dark,
-- linking nothing) and mended through its Repair it option with a toolkit and electronics; a jammer switched on with
-- its Use silencing two relays and blinking, and only within its reach; a tap clipped to a junction box hearing a
-- notice posted key by key at a terminal on its segment, then plugged into another terminal's stick port and read on
-- DATA STICK [R]; the city safe, a ration station and a depot pad reading the cards carried (econ.safe, econ.ration,
-- econ.depot) rather than the uniform; a hub-cabled safe reporting its tokens to `stores`, read on CITY STORES; and
-- the regime's root rotated on the real KEYS page ([O] twice, as ADMINISTRATION, the root sealed in the terminal):
-- the old cards dead on the segment that heard it and alive at a lock that didn't, until a stick carrying TRUST
-- UPDATES is pushed into it, and a posting issued again on its next load.
--
-- Every check runs in one tick (Lib.Datanet's header says what that means). Each puts the regime back as it found
-- it (Lib.Datanet.KeepRegime: keys made and retired, the realm's aliases and archive, the rows it wrote), takes away
-- the replicas it made and the machines' inventories, and empties its devices' slots before they go. Timed actions
-- (repairs, clipping a tap) are taken as held to the end, and the stores timer's minute is run at once.

local Lib = GWH.Lib
local Scoped, Replace, Inventory, GiveItem, HasNotice = Lib.Scoped, Lib.Replace, Lib.Inventory, Lib.GiveItem,
	Lib.HasNotice

local S = Lib.NewS()

local Dnet = Lib.Datanet
local Tidy, Ready, Blocker = Dnet.Tidy, Dnet.Ready, Dnet.Blocker
local Choose, Key, Screen, RowWith, Open = Dnet.Choose, Dnet.Key, Dnet.Screen, Dnet.RowWith, Dnet.Open
local Device, Forget, KeepRegime, Claimed, Card, Login = Dnet.Device, Dnet.Forget, Dnet.KeepRegime, Dnet.Claimed,
	Dnet.Card, Dnet.Login

local function Missing()
	return !ix.datanet or !ix.datanet.RotateRoot or !ix.datanet.ToggleJammer or !ix.datanet.kinds.ix_dnet_jammer
		or !ix.datanet.regime or !ix.datanet.regime.root or !Login
end

local function Reachable(fail, bot, ...)
	for _, device in ipairs({...}) do
		if (!ix.datanet.CanReach(bot, device)) then
			fail("the bot cannot reach a " .. device:GetClass() .. " placed in front of it: " .. Blocker(bot, device))
			return false
		end
	end

	return true
end

-- Moves a freshly drawn list's choice to the row holding `text`, the list drawn from screen row `first`, with the
-- Down presses a player would make. Returns whether the row was there.
local function Pick(terminal, client, text, first)
	Screen(terminal)

	local rows = ix.datanet.ScreenRows(terminal)

	for y = first, #rows - 2 do
		if (rows[y]:find(text, 1, true)) then
			if (y > first) then
				Key(terminal, client, ix.datanet.KEY_DOWN, y - first)
			end

			return true
		end
	end

	return false
end

-- Timed actions (a repair, a tap clipped on) taken as held to the end; returns a function giving the seconds the
-- last one asked for.
local function Hold(defer, bot)
	local stared

	Replace(defer, FindMetaTable("Player"), "DoStaredAction", function(client, entity, callback, time)
		stared = time
		callback()
	end)

	defer(function() bot:SetAction() end)

	return function() return stared end
end

local nextInventoryID = 2100400000

-- One of the city's machines (ix_city_safe, ix_rationdispenser, ix_depot_pad) placed and claimed as Claimed does.
-- One that needs an inventory and has none yet (it is made through the database) is given one at once, as
-- 61_cityeconomy.lua does; whatever the inventory holds is taken out before the machine goes (a safe's own OnRemove
-- then drops the inventory from the database), and the inventory is forgotten after.
local function Machine(defer, bot, yaw, class, forward, right)
	local inventory

	defer(function()
		if (inventory) then
			ix.item.inventories[inventory:GetID()] = nil
		end
	end)

	local entity = Claimed(defer, bot, yaw, class, forward, right)

	inventory = entity.GetInventory and entity:GetInventory()

	if (!inventory and class == "ix_city_safe") then
		nextInventoryID = nextInventoryID + 1
		inventory = ix.inventory.Create(6, 4, nextInventoryID)
		inventory.vars.isBag = true
		inventory.vars.isContainer = true
		inventory.vars.isCitySafe = true
		entity:SetInventory(inventory)
	end

	if (class == "ix_depot_pad") then
		entity.ixNextDeparture = os.time() + 100000
	end

	if (inventory) then
		defer(function()
			for _, item in pairs(inventory:GetItems()) do
				item:Remove()
			end
		end)
	end

	return entity, inventory
end

GWH.Check("datanet sabotage: a junction box shot to pieces goes dark and links nothing; a toolkit and electronics mend it", function(fail)
	if (Missing()) then return {skipped = "datanet layer 5 is not loaded"} end

	local datanet = ix.datanet
	local plugin = ix.plugin.list.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end
	if (!ix.item.list.electronics) then return {skipped = "no electronics item"} end

	Scoped(function(defer)
		Tidy(defer)
		Forget(defer)

		local Stared = Hold(defer, bot)
		local yaw = Ready(defer, bot)
		local inventory = Inventory(bot)
		local junction = Device(defer, bot, yaw, "ix_dnet_junction", 60, 0)
		local terminal = Device(defer, bot, yaw, "ix_dnet_terminal", 50, -50)
		local relay = Device(defer, bot, yaw, "ix_dnet_relay", 50, 50)
		local most = datanet.deviceHealth.junction

		if (!Reachable(fail, bot, junction)) then return end

		datanet.Connect(junction, terminal, 3)
		datanet.Connect(junction, relay, 3)
		datanet.RecomputeTopology()

		if (!datanet.SameSegment(terminal, relay)) then return fail("a terminal and a relay cabled to one junction box are not on one segment") end

		-- the engine's damage events, as a gun deals them
		local function Shoot(amount)
			local damage = DamageInfo()

			damage:SetDamage(amount)
			damage:SetDamageType(DMG_BULLET)
			damage:SetAttacker(bot)
			damage:SetInflictor(bot)
			plugin:EntityTakeDamage(junction, damage)
		end

		Shoot(most - 1)

		if (datanet.IsBroken(junction)) then return fail("a junction box broke on " .. (most - 1) .. " damage of " .. most) end
		if (junction.dnet.health != 1) then fail("a junction box hit for " .. (most - 1) .. " of " .. most .. " has " .. tostring(junction.dnet.health) .. " health left, not 1") end

		Shoot(5)
		datanet.RecomputeTopology()

		if (!datanet.IsBroken(junction)) then return fail("a junction box past its health is not broken") end
		if (!junction:GetNW2Bool("ixDnetBroken", false)) then fail("clients are not told the junction box is broken (ixDnetBroken)") end
		if (datanet.Lamp(junction) != datanet.LAMP_OFF) then fail("a broken junction box's lamp is " .. datanet.Lamp(junction) .. ", not dark") end
		if (datanet.SameSegment(terminal, relay)) then fail("a broken junction box still links what is cabled to it") end
		if (datanet.Lamp(terminal) != datanet.LAMP_ALONE or datanet.Lamp(relay) != datanet.LAMP_ALONE) then fail("what was cabled through the broken box does not blink alone") end

		Shoot(50)

		-- mending it: tools, then parts, then the stare
		local notices = Choose(bot, junction, "Repair it", {dnet = "repair"})

		if (!HasNotice(notices, "tools")) then fail("repairing with no toolkit said " .. table.concat(notices, " | ")) end

		GiveItem(inventory, "dnet_toolkit")
		notices = Choose(bot, junction, "Repair it", {dnet = "repair"})

		if (!HasNotice(notices, "electronic components")) then fail("repairing with no parts said " .. table.concat(notices, " | ")) end
		if (!datanet.IsBroken(junction)) then return fail("a junction box mended itself without parts") end

		ix.stack.Give(inventory, "electronics", 3)
		Choose(bot, junction, "Repair it", {dnet = "repair"})
		datanet.RecomputeTopology()

		if (Stared() != datanet.repairSeconds) then fail("the repair was not a " .. datanet.repairSeconds .. "-second stared action (" .. tostring(Stared()) .. ")") end
		if (datanet.IsBroken(junction)) then return fail("a toolkit and three lots of electronics did not mend the junction box") end
		if (junction:GetNW2Bool("ixDnetBroken", true)) then fail("clients are still told the junction box is broken") end
		if (junction.dnet.health != most) then fail("a mended junction box has " .. tostring(junction.dnet.health) .. " health, not " .. most) end
		if (!datanet.SameSegment(terminal, relay)) then fail("a mended junction box does not link again") end
		if (datanet.Lamp(junction) != datanet.LAMP_LINKED) then fail("a mended junction box's lamp is " .. datanet.Lamp(junction) .. ", not amber") end
		if (math.abs(ix.stack.Count(inventory, "electronics") - (3 - datanet.repairParts)) > 0.05) then
			fail("the repair left " .. ix.stack.Count(inventory, "electronics") .. " electronics of 3, not " .. (3 - datanet.repairParts))
		end

		if (!inventory:HasItem("dnet_toolkit")) then fail("the repair used up the toolkit") end
	end)
end)

GWH.Check("datanet sabotage: a jammer switched on silences two relays and blinks; off, or out of reach, they link", function(fail)
	if (Missing()) then return {skipped = "datanet layer 5 is not loaded"} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	Scoped(function(defer)
		Tidy(defer)

		local yaw = Ready(defer, bot)
		local a = Device(defer, bot, yaw, "ix_dnet_relay", 100, -40)
		local b = Device(defer, bot, yaw, "ix_dnet_relay", 100, 40)
		local jammer = Device(defer, bot, yaw, "ix_dnet_jammer", 50, 0)
		local key = datanet.LinkKey(datanet.NodeID(a), datanet.NodeID(b))

		-- switched off before it goes: a removed entity stays findable until the tick ends, and would jam the rest
		defer(function()
			if (IsValid(jammer) and jammer.dnet) then
				jammer.dnet.settings.on = nil
			end
		end)

		datanet.ScanRadio()
		datanet.RecomputeTopology()

		if (!datanet.radio[key]) then return fail("two relays 80 units apart in plain sight did not link by radio") end
		if (datanet.Lamp(a) != datanet.LAMP_LINKED) then fail("a relay linked by radio has lamp " .. datanet.Lamp(a) .. ", not amber") end
		if (datanet.Lamp(jammer) != datanet.LAMP_OFF) then fail("a jammer switched off has lamp " .. datanet.Lamp(jammer) .. ", not dark") end

		-- a tap of Use, as interactionTap sends it
		jammer:Use(bot)
		datanet.RecomputeTopology()

		if (!datanet.Setting(jammer, "on", false)) then return fail("Use did not switch the jammer on") end
		if (!jammer:GetNW2Bool("ixDnetJamming", false)) then fail("clients are not told the jammer is on (ixDnetJamming)") end
		if (datanet.Jammed(a:GetPos()) != jammer) then fail("a relay a few paces from a working jammer is not in its reach") end
		if (datanet.radio[key]) then fail("the relays stayed linked by radio with a jammer on beside them") end
		if (datanet.SameSegment(a, b)) then fail("jammed relays are still one segment") end
		if (datanet.Lamp(a) != datanet.LAMP_ALONE or datanet.Lamp(b) != datanet.LAMP_ALONE) then fail("jammed relays do not blink alone (" .. datanet.Lamp(a) .. ", " .. datanet.Lamp(b) .. ")") end
		if (datanet.Lamp(jammer) != datanet.LAMP_ALONE) then fail("a jamming jammer's lamp is " .. datanet.Lamp(jammer) .. ", not blinking") end

		-- out of its reach, they link again
		Scoped(function(inner)
			Replace(inner, datanet, "jamRange", 20)
			datanet.ScanRadio()

			if (!datanet.radio[key]) then fail("relays beyond a jammer's reach did not link") end
		end)

		datanet.ScanRadio()

		if (datanet.radio[key]) then fail("the relays linked again in the jammer's reach") end

		-- off again
		jammer.ixNextToggle = nil
		jammer:Use(bot)
		datanet.RecomputeTopology()

		if (datanet.Setting(jammer, "on", false)) then return fail("a second Use did not switch the jammer off") end
		if (!datanet.radio[key] or !datanet.SameSegment(a, b)) then fail("the relays did not link again once the jammer was off") end
		if (datanet.Lamp(a) != datanet.LAMP_LINKED) then fail("a relay linked again has lamp " .. datanet.Lamp(a)) end
		if (datanet.Lamp(jammer) != datanet.LAMP_OFF) then fail("a jammer switched off has lamp " .. datanet.Lamp(jammer) .. ", not dark") end
	end)
end)

GWH.Check("datanet sabotage: a tap on a junction box hears a notice posted on its segment; plugged into another terminal it reads on DATA STICK", function(fail)
	if (Missing()) then return {skipped = "datanet layer 5 is not loaded"} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end
	if (!datanet.slotItems.tap) then return fail("no tap slot") end

	local text = "gwh canal"

	Scoped(function(defer)
		Tidy(defer)
		Forget(defer)

		local Stared = Hold(defer, bot)
		local yaw = Ready(defer, bot)
		local inventory = Inventory(bot)
		local hub = Device(defer, bot, yaw, "ix_dnet_hub", 115, 0)
		local junction = Device(defer, bot, yaw, "ix_dnet_junction", 65, 0)
		local terminal = Device(defer, bot, yaw, "ix_dnet_terminal", 50, -50)
		local den = Device(defer, bot, yaw, "ix_dnet_terminal", 50, 55)

		if (!Reachable(fail, bot, junction, den)) then return end

		datanet.Connect(hub, junction, 3)
		datanet.Connect(junction, terminal, 3)
		datanet.RecomputeTopology()

		GiveItem(inventory, "dnet_tap")
		Choose(bot, junction, "Clip a tap onto its cable port", {dnet = "fit", slot = "tap"})

		local tap = datanet.Fitted(junction, "tap")

		if (!tap or tap.uniqueID != "dnet_tap") then return fail("Clip a tap onto its cable port fitted nothing to the junction box") end
		if (Stared() != datanet.slotItems.tap.seconds) then fail("clipping the tap on was not a " .. datanet.slotItems.tap.seconds .. "-second stared action") end
		if (inventory:HasItem("dnet_tap")) then fail("the tap clipped on is still in the bot's hands") end
		if (junction:GetNW2String("ixDnetSlot_tap", "") != "dnet_tap") then fail("Examine is not told a tap is fitted (ixDnetSlot_tap)") end

		-- a notice posted at the terminal, key by key: it goes through the hub, and the tap hears it
		datanet.Operate(terminal, bot)
		datanet.Reset(datanet.sessions[terminal])

		if (!Open(terminal, bot, "NOTICES")) then return fail("no NOTICES on the main menu:\n" .. Screen(terminal)) end

		Key(terminal, bot, datanet.KEY_CHAR, "p")
		Key(terminal, bot, datanet.KEY_CHAR, text)
		Key(terminal, bot, datanet.KEY_ENTER)

		if (tostring(datanet.sessions[terminal].message) != "POSTED.") then return fail("posting at the terminal said '" .. tostring(datanet.sessions[terminal].message) .. "'") end

		local heard

		for _, row in ipairs(datanet.ReplicaRows(datanet.DataReplica(tap.data, ""), "notices")) do
			heard = heard or row.data.text == text
		end

		if (!heard) then return fail("the tap did not hear a notice written across its segment") end

		-- unclipped, and plugged into a terminal no cable reaches
		Choose(bot, junction, "Unclip the tap", {dnet = "unfit", slot = "tap"})

		local carried = inventory:GetItemsByUniqueID("dnet_tap")[1]

		if (datanet.Fitted(junction, "tap") or !carried) then return fail("Unclip the tap did not put it in the bot's hands") end
		if (carried:GetData("replica") != tap.data.replica) then fail("the tap taken off names another replica") end

		Choose(bot, den, "Plug the tap into its port", {dnet = "fit", slot = "stick"})

		local plugged = datanet.Fitted(den, "stick")

		if (!plugged or plugged.uniqueID != "dnet_tap") then return fail("Plug the tap into its port did not fit the tap into the stick port") end

		datanet.Operate(den, bot)
		datanet.Reset(datanet.sessions[den])

		if (!Open(den, bot, "DATA STICK")) then return fail("no DATA STICK on the menu with a tap plugged in:\n" .. Screen(den)) end
		if (!Pick(den, bot, "NOTICES", datanet.TOP + 2)) then return fail("DATA STICK does not list what the tap heard:\n" .. Screen(den)) end

		Key(den, bot, datanet.KEY_CHAR, "r")

		if (datanet.Page(datanet.sessions[den]).page != "stickrows") then return fail("[R] on DATA STICK opened " .. tostring(datanet.Page(datanet.sessions[den]).page)) end
		if (!RowWith(den, "NOTICES ON THE STICK")) then fail("[R] does not say it reads the stick:\n" .. Screen(den)) end
		if (!RowWith(den, text)) then fail("[R] does not show the notice the tap heard:\n" .. Screen(den)) end
	end)
end)

GWH.Check("datanet sabotage: the city safe, a ration station and a depot pad read the cards carried, not the uniform", function(fail)
	if (Missing()) then return {skipped = "datanet layer 5 is not loaded"} end

	local datanet = ix.datanet
	local economy = ix.plugin.list.cityeconomy
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end
	if (!economy or !economy.operatorScopes) then return {skipped = "cityeconomy is not loaded"} end

	for _, class in ipairs({"ix_city_safe", "ix_rationdispenser", "ix_depot_pad"}) do
		if (!scripted_ents.GetStored(class)) then return {skipped = "no " .. class .. " entity"} end
	end

	Scoped(function(defer)
		Tidy(defer)
		Forget(defer)
		KeepRegime(defer)

		local yaw = Ready(defer, bot)
		local state = S.Snapshot(bot)

		defer(function() S.Restore(bot, state) end)

		local hub = Claimed(defer, bot, yaw, "ix_dnet_hub", 130, 0)
		local safe = Machine(defer, bot, yaw, "ix_city_safe", 70, -60)
		local station = Machine(defer, bot, yaw, "ix_rationdispenser", 70, 0)
		local pad = Machine(defer, bot, yaw, "ix_depot_pad", 70, 70)

		for _, machine in ipairs({safe, station, pad}) do
			datanet.Connect(hub, machine, 3)
		end

		datanet.RecomputeTopology()

		local kinds = {[safe] = "safe", [station] = "ration", [pad] = "depot"}

		for machine, kind in pairs(kinds) do
			if ((datanet.KindOf(machine) or {}).kind != kind) then fail(machine:GetClass() .. " is not a " .. kind .. " reader") end
			if (#datanet.HubsFor(machine) == 0) then fail("the " .. kind .. " cabled to the regime's hub reaches no hub") end
		end

		-- a citizen's card, in uniform
		S.Become(bot, FACTION_MPF)

		local papers = Card(bot, 1)

		if (!bot:IsCombine()) then return fail("the bot in the MPF faction is not Combine") end
		if (datanet.ReaderCheck(safe, bot, "econ.safe")) then fail("a CITIZEN card passes the safe's econ.safe") end
		if (economy:CanOpenSafe(bot, safe)) then fail("a citizen's card in uniform opens the city safe") end
		if (economy:IsOperator(bot, station)) then fail("a citizen's card in uniform operates the ration station") end
		if (economy:IsOperator(bot, pad)) then fail("a citizen's card in uniform operates the depot pad") end

		-- a unit's card, uniform or not
		papers:Remove()
		Card(bot, 2)

		local ok, how = datanet.ReaderCheck(safe, bot, "econ.safe")

		if (!ok or how != "card") then fail("a UNIT card at a hub-cabled safe reads '" .. tostring(how) .. "', not passing by card") end
		if (!economy:CanOpenSafe(bot, safe)) then fail("a UNIT card does not open the city safe") end
		if (!economy:IsOperator(bot, station)) then fail("a UNIT card does not operate the ration station") end
		if (!economy:IsOperator(bot, pad)) then fail("a UNIT card does not operate the depot pad") end

		local logged = false

		for _, row in ipairs(datanet.ReplicaRows(datanet.HubReplica(hub), "audit")) do
			logged = logged or (row.data.node == datanet.NodeID(safe) and row.data.action == "SAFE OPENED")
		end

		if (!logged) then fail("opening the safe is not in the access log") end

		S.Become(bot, FACTION_CITIZEN)

		if (!economy:CanOpenSafe(bot, safe) or !economy:IsOperator(bot, station) or !economy:IsOperator(bot, pad)) then
			fail("a UNIT card out of uniform is refused: the machines read the uniform")
		end
	end)
end)

GWH.Check("datanet sabotage: a hub-cabled city safe reports its tokens to stores, read on CITY STORES; one cut off reports nothing", function(fail)
	if (Missing()) then return {skipped = "datanet layer 5 is not loaded"} end

	local datanet = ix.datanet
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end
	if (!datanet.datasets.stores or !ix.plugin.list.cityeconomy or !scripted_ents.GetStored("ix_city_safe")) then
		return {skipped = "cityeconomy's stores are not loaded"}
	end

	Scoped(function(defer)
		Tidy(defer)
		Forget(defer)
		KeepRegime(defer)

		local yaw = Ready(defer, bot)
		local hub = Claimed(defer, bot, yaw, "ix_dnet_hub", 130, 0)
		local terminal = Claimed(defer, bot, yaw, "ix_dnet_terminal", 50, -40)
		local safe, tokens = Machine(defer, bot, yaw, "ix_city_safe", 70, 40)
		local lonely, more = Machine(defer, bot, yaw, "ix_city_safe", 90, 100)
		local id = datanet.NodeID(safe)

		ix.stack.Give(tokens, "token", 250)
		ix.stack.Give(more, "token", 40)
		datanet.Connect(hub, terminal, 3)
		datanet.Connect(hub, safe, 3)
		datanet.RecomputeTopology()

		-- the stores timer's minute, now
		Dnet.Scene().ReportStores()

		local row = datanet.ReplicaGet(datanet.HubReplica(hub), "stores", id)

		if (!row) then return fail("a hub-cabled city safe did not report to stores") end
		if (row.kind != "SAFE" or row.holds != "250 TOKENS") then fail("the safe reported " .. tostring(row.kind) .. " holding " .. tostring(row.holds) .. ", not SAFE holding 250 TOKENS") end
		if (datanet.ReplicaGet(datanet.HubReplica(hub), "stores", datanet.NodeID(lonely))) then fail("a safe no cable reaches reported to the hub") end

		local unit = Card(bot, 2)
		local ok, why = Login(terminal, bot, unit, "3141")

		if (!ok) then return fail("the unit could not log in: " .. why) end
		if (!Open(terminal, bot, "CITY STORES")) then return fail("a UNIT card's menu has no CITY STORES:\n" .. Screen(terminal)) end
		if (!RowWith(terminal, "CITY STORES", "HUB " .. datanet.NodeID(hub))) then fail("CITY STORES does not say it reads from the hub:\n" .. Screen(terminal)) end
		if (!RowWith(terminal, id, "SAFE", "250 TOKENS", "NOW")) then fail("CITY STORES does not list the safe's 250 tokens, heard now:\n" .. Screen(terminal)) end
		if (RowWith(terminal, datanet.NodeID(lonely))) then fail("CITY STORES lists the safe no cable reaches:\n" .. Screen(terminal)) end
	end)
end)

GWH.Check("datanet sabotage: CIVIL AUTHORITY rotated on KEYS kills old cards where it's heard, not at a lock that didn't hear until a stick brings it; a posting is issued again", function(fail)
	if (Missing()) then return {skipped = "datanet layer 5 is not loaded"} end
	if (!scripted_ents.GetStored("ix_combinelock")) then return {skipped = "no ix_combinelock entity"} end

	local datanet = ix.datanet
	local regime = datanet.regime
	local bot = GWH.Bot()
	if (!bot) then return fail("no bot") end

	local papers = hook.GetTable().PlayerLoadedCharacter and hook.GetTable().PlayerLoadedCharacter.ixDatanetPapers

	if (!papers) then return fail("no ixDatanetPapers PlayerLoadedCharacter hook") end

	Scoped(function(defer)
		Tidy(defer)
		Forget(defer)
		KeepRegime(defer)

		local yaw = Ready(defer, bot)
		local inventory = Inventory(bot)
		local character = bot:GetCharacter()
		local state, posted = S.Snapshot(bot), character:GetData("dnetPosted")

		defer(function()
			S.Restore(bot, state)
			character:SetData("dnetPosted", posted)
		end)

		local hub = Claimed(defer, bot, yaw, "ix_dnet_hub", 130, 0)
		local office = Claimed(defer, bot, yaw, "ix_dnet_terminal", 50, -40)
		local near = Claimed(defer, bot, yaw, "ix_combinelock", 50, 10)
		local far = Claimed(defer, bot, yaw, "ix_combinelock", 45, 55)

		if (!Reachable(fail, bot, office, far)) then return end

		datanet.Connect(hub, office, 3)
		datanet.Connect(hub, near, 3)
		datanet.RecomputeTopology()

		local old, oldRegistry = datanet.GetKey(regime.root), regime.registry

		datanet.SealKey(office, old.id)
		character:SetData("dnetPosted", old.id)

		local thief = Card(bot, 2)
		local admin = Card(bot, 4)

		if (!datanet.UseLock(near, bot)) then return fail("a regime card did not work the lock on the hub's segment") end
		if (!datanet.UseLock(far, bot)) then return fail("a regime card did not work the lock no cable reaches") end

		local ok, why = Login(office, bot, admin, "2024")

		if (!ok) then return fail("the administrator could not log in: " .. why) end
		if (!Open(office, bot, "KEYS")) then return fail("an ADMINISTRATION card's menu has no KEYS:\n" .. Screen(office)) end

		local session = datanet.sessions[office]

		if (!Pick(office, bot, "CIVIL AUTHORITY", datanet.TOP + 2) or !RowWith(office, old.id, "SEALED")) then
			return fail("KEYS does not list CIVIL AUTHORITY sealed here:\n" .. Screen(office))
		end

		Key(office, bot, datanet.KEY_CHAR, "o")

		if (!tostring(session.message):find("[O] AGAIN", 1, true)) then fail("the first [O] said '" .. tostring(session.message) .. "', not asking again") end
		if (regime.root != old.id) then return fail("one [O] rotated the root") end

		Key(office, bot, datanet.KEY_CHAR, "o")

		local new = regime.root

		if (new == old.id) then return fail("[O] twice did not rotate the root: '" .. tostring(session.message) .. "'") end
		if (tostring(session.message) != "CIVIL AUTHORITY ROTATED: NOW " .. new .. ". ISSUE CARDS AGAIN.") then fail("rotating said '" .. tostring(session.message) .. "'") end
		if (!old.retired or old.role != nil) then fail("the old root is not retired") end
		if ((datanet.GetKey(new) or {}).role != "regime-root" or datanet.GetKey(new).parent) then fail("the new root is not the regime's root") end
		if (regime.registry == oldRegistry or (datanet.GetKey(regime.registry) or {}).parent != new) then fail("the registry was not made again under the new root") end
		if (!datanet.GetKey(oldRegistry).retired) then fail("the old registry is not retired") end
		if (datanet.CurrentRealm(old.id) != new) then fail("the old root does not name its successor") end
		if (!table.HasValue(datanet.DeviceKeys(office), new) or table.HasValue(datanet.DeviceKeys(office), old.id)) then fail("the office does not hold the new root in place of the old") end

		local update = datanet.ReplicaGet(datanet.HubReplica(hub), "trust", old.id)

		if (!update or update.new != new) then fail("the hub holds no trust update naming the new root") end

		for _, device in ipairs({office, near}) do
			if (!datanet.Trust(device)[new] or datanet.Trust(device)[old.id]) then fail("the " .. device:GetClass() .. " on the segment did not switch its trust") end
			if (datanet.DeviceRealm(device) != new) then fail("the " .. device:GetClass() .. " on the segment is not of the new realm") end
		end

		if (datanet.HubReplica(hub).realm != new) then fail("the hub's store is not of the new realm") end

		-- the administrator's own card is dead at the next key
		Key(office, bot, datanet.KEY_DOWN)

		if (session.cert) then fail("the old card stayed logged in after the rotation") end
		if (!tostring(session.message):find("CARD NO GOOD HERE", 1, true)) then fail("the old card's session ended saying '" .. tostring(session.message) .. "'") end

		-- old cards: dead where it was heard, alive where it wasn't
		if (datanet.UseLock(near, bot)) then fail("an old card still works the lock that heard the rotation") end
		if (!datanet.UseLock(far, bot)) then fail("an old card no longer works the lock that never heard the rotation") end
		if (!datanet.Trust(far)[old.id] or datanet.Trust(far)[new]) then fail("the lock no cable reaches changed its trust") end

		local fresh = Card(bot, 2)
		local freshOk, reason = datanet.CheckAt(far, datanet.CardOf(fresh), datanet.LockNeed(far))

		if (fresh:GetData("cert").realm != new) then fail("a card issued after the rotation is not under the new root") end
		if (freshOk or reason != "untrusted") then fail("the lock that never heard takes a new card (" .. tostring(reason) .. ")") end
		if (!datanet.UseLock(near, bot)) then fail("a new card does not work the lock that heard the rotation") end

		-- TRUST UPDATES copied to a stick at the office, with the new card
		GiveItem(inventory, "dnet_stick")
		Choose(bot, office, "Insert data stick", {dnet = "fit", slot = "stick"})

		if (!datanet.Fitted(office, "stick")) then return fail("Insert data stick fitted nothing to the office") end

		ok, why = Login(office, bot, fresh, "1999")

		if (!ok) then return fail("the new card could not log in at the office: " .. why) end
		if (!Open(office, bot, "DATA STICK")) then return fail("no DATA STICK on the menu with a stick in:\n" .. Screen(office)) end
		if (!Pick(office, bot, "TRUST UPDATES", datanet.TOP + 2)) then return fail("DATA STICK does not list TRUST UPDATES:\n" .. Screen(office)) end

		Key(office, bot, datanet.KEY_CHAR, "c")

		if (!tostring(session.message):find("ROWS COPIED TO THE STICK", 1, true)) then fail("[C] said '" .. tostring(session.message) .. "'") end

		Choose(bot, office, "Take out data stick", {dnet = "unfit", slot = "stick"})

		if (!inventory:HasItem("dnet_stick")) then return fail("Take out data stick did not put it in the bot's hands") end

		-- pushed into the lock that never heard
		Choose(bot, far, "Insert data stick", {dnet = "fit", slot = "stick"})

		if (!datanet.Fitted(far, "stick")) then return fail("Insert data stick fitted nothing to the far lock") end
		if (!datanet.Trust(far)[new] or datanet.Trust(far)[old.id]) then return fail("the far lock did not take the update on the stick") end
		if (datanet.DeviceRealm(far) != new) then fail("the far lock is not of the new realm once it heard") end
		if (!datanet.CheckAt(far, datanet.CardOf(fresh), datanet.LockNeed(far))) then fail("the far lock does not take the new card once it heard") end
		if (datanet.CheckAt(far, datanet.CardOf(thief), datanet.LockNeed(far))) then fail("the far lock still takes the stolen card once it heard") end

		fresh:Remove()

		if (datanet.UseLock(far, bot)) then fail("the far lock still opens for the old cards once it heard") end

		-- a posting's card comes again at its next load (a second on: at once here)
		S.Become(bot, FACTION_MPF)

		local before = #inventory:GetItemsByUniqueID("dnet_card")

		Scoped(function(inner)
			Replace(inner, timer, "Simple", function(_, callback) callback() end)
			papers(bot, character)
		end)

		local cards, current = inventory:GetItemsByUniqueID("dnet_card"), 0

		for _, item in ipairs(cards) do
			if (istable(item:GetData("cert")) and item:GetData("cert").realm == new) then
				current = current + 1
			end
		end

		if (#cards != before + 1) then fail("the posting's load gave " .. (#cards - before) .. " cards, not one") end
		if (current != 1) then fail(current .. " cards under the new root after the posting's load, not one") end
		if (character:GetData("dnetPosted") != new) then fail("the posting does not record the root it was issued under") end
	end)
end)
