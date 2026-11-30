local PLUGIN = PLUGIN
local datanet = ix.datanet

-- Authority on the server: keys and the things that hold them, realms, cards and their certificates, checking a
-- card at a device with what that device knows, the audit log (kept on the network, or in a device's outbox until
-- it reaches one) and alarms. The certificate checks themselves are in libs/sh_certs.lua.

datanet.keys = datanet.keys or {}

-- The regime's two keys, found or made on first start: its root, CIVIL AUTHORITY, and the registry that signs the
-- papers given out at the intake desk (held by no device: the city's own records office).
datanet.regime = datanet.regime or {}

-- The tiers a card can be issued at, per kind of realm: a tier is a preset of scopes, and decides whose cards
-- Personnel may touch (only lower tiers).
datanet.regimeTiers = {
	{tier = 1, name = "CITIZEN", scopes = {"login", "records.own", "door.public", "field.citizen", "notices.post"}},
	{tier = 2, name = "UNIT", scopes = {"login", "records.read", "records.write", "door.*", "field.*", "personnel",
		"notices.*", "net.read", "econ.*", "alerts"}},
	{tier = 3, name = "COMMAND", scopes = {"login", "records.*", "door.*", "field.*", "personnel", "notices.*",
		"net.*", "econ.*", "audit.read", "keys.revoke", "alerts"}},
	{tier = 4, name = "ADMINISTRATION", scopes = {"*"}},
}

datanet.realmTiers = {
	{tier = 1, name = "MEMBER", scopes = {"login", "door.*", "field.*", "notices.*", "net.read", "alerts"}},
	{tier = 2, name = "CELL LEADER", scopes = {"login", "door.*", "field.*", "notices.*", "net.*", "personnel",
		"audit.read", "keys.revoke", "alerts"}},
	{tier = 4, name = "FOUNDER", scopes = {"*"}},
}

-- ------------------------------------------------------------------ datasets authority keeps

datanet.RegisterDataset("revocations", {
	title = "REVOCATIONS",
	columns = {"kind", "name", "reason", "by", "time"},
	read = "net.read", write = "keys.revoke",
})

datanet.RegisterDataset("issued", {
	title = "CARDS ISSUED",
	columns = {"name", "number", "tier", "key", "by", "time"},
	read = "personnel", write = "personnel",
	limit = 5000,
})

datanet.RegisterDataset("audit", {
	title = "ACCESS LOG",
	columns = {"time", "node", "who", "action", "detail"},
	read = "audit.read", write = "audit.write",
	limit = 3000,
	browse = false,
})

-- ------------------------------------------------------------------ keys

local ID_LETTERS = "0123456789ACEFHJKLMNPRTWXY"

local function NewID(prefix, length, taken)
	for _ = 1, 500 do
		local letters = {}

		for i = 1, length do
			local index = math.random(1, #ID_LETTERS)

			letters[i] = ID_LETTERS:sub(index, index)
		end

		local id = prefix .. "-" .. table.concat(letters)

		if (!taken(id)) then
			return id
		end
	end

	error("no free ID for " .. prefix)
end

datanet.NewID = NewID

local function SaveKey(key, bNew)
	local query = bNew and mysql:Insert("ix_dnet_keys") or mysql:Update("ix_dnet_keys")
	-- Helix's builder keeps what an insert and an update set apart
	local set = bNew and query.Insert or query.Update

	if (bNew) then
		query:Insert("id", key.id)
	else
		query:Where("id", key.id)
	end

	set(query, "name", key.name)
	set(query, "secret", key.secret)
	set(query, "parent", key.parent or "")
	set(query, "realm", key.realm)
	set(query, "scopes", util.TableToJSON(key.scopes or {}))
	set(query, "role", key.role or "")
	set(query, "created", key.created)
	set(query, "retired", key.retired or 0)
	query:Execute()
end

datanet.SaveKey = SaveKey

--- Makes a key. A key with no parent is a root and founds a realm; one with a parent can grant only what its
--- `scopes` allow (and its parent allows). Returns it.
function datanet.CreateKey(name, parent, scopes, role)
	local key = {
		id = NewID("K", 5, function(id) return datanet.keys[id] != nil end),
		name = string.upper(datanet.Clean(name, 24)),
		secret = datanet.NewSecret(),
		parent = parent and parent.id or nil,
		scopes = parent and (scopes or {}) or {"*"},
		created = os.time(),
		role = role,
	}

	key.realm = parent and parent.realm or key.id
	datanet.keys[key.id] = key
	SaveKey(key, true)

	return key
end

function datanet.GetKey(kid)
	return isstring(kid) and datanet.keys[kid] or nil
end

--- A realm's name: its root key's ("OPEN" for a network no authority has claimed).
function datanet.RealmName(realm)
	local root = datanet.GetKey(realm)

	return root and root.name or "OPEN"
end

--- The chain of key certificates from a key up to its root, as a card carries it.
function datanet.KeyChain(kid)
	local chain, key, guard = {}, datanet.GetKey(kid), 0

	while (key and guard < 16) do
		local parent = datanet.GetKey(key.parent)

		chain[#chain + 1] = parent and datanet.KeyCertificate(key, parent) or datanet.RootCertificate(key)
		key = parent
		guard = guard + 1
	end

	return chain
end

--- Whether a realm is the regime's: its root now, or one it rotated away from (sv_rotation.lua).
function datanet.IsRegime(realm)
	if (realm == nil or datanet.regime.root == nil) then
		return false
	end

	return realm == datanet.regime.root or (datanet.CurrentRealm != nil and datanet.CurrentRealm(realm) == datanet.regime.root)
end

--- The tiers a realm issues at.
function datanet.TiersOf(realm)
	return datanet.IsRegime(realm) and datanet.regimeTiers or datanet.realmTiers
end

function datanet.TierPreset(realm, tier)
	for _, preset in ipairs(datanet.TiersOf(realm)) do
		if (preset.tier == tier) then
			return preset
		end
	end
end

local function LoadKeys(result)
	for _, row in ipairs(istable(result) and result or {}) do
		datanet.keys[row.id] = {
			id = row.id, name = row.name, secret = row.secret, parent = row.parent != "" and row.parent or nil,
			realm = row.realm, scopes = util.JSONToTable(row.scopes or "") or {}, role = row.role != "" and row.role or nil,
			created = tonumber(row.created) or 0, retired = (tonumber(row.retired) or 0) > 0 and tonumber(row.retired) or nil,
		}
	end

	-- the regime's keys: found by their role, made once
	for id, key in pairs(datanet.keys) do
		if (key.role == "regime-root" and !key.retired) then
			datanet.regime.root = id
		elseif (key.role == "regime-registry" and !key.retired) then
			datanet.regime.registry = id
		end
	end

	if (!datanet.regime.root) then
		local root = datanet.CreateKey("CIVIL AUTHORITY", nil, nil, "regime-root")

		datanet.regime.root = root.id
		datanet.regime.registry = nil
	end

	if (!datanet.regime.registry) then
		local registry = datanet.CreateKey("CIVIL REGISTRY", datanet.GetKey(datanet.regime.root), {"*"}, "regime-registry")

		datanet.regime.registry = registry.id
	end

	datanet.bKeysLoaded = true
end

hook.Add("DatabaseConnected", "ixDatanetKeys", function()
	local query = mysql:Create("ix_dnet_keys")
		query:Create("id", "VARCHAR(16) NOT NULL")
		query:Create("name", "VARCHAR(32) NOT NULL")
		query:Create("secret", "VARCHAR(64) NOT NULL")
		query:Create("parent", "VARCHAR(16) NOT NULL")
		query:Create("realm", "VARCHAR(16) NOT NULL")
		query:Create("scopes", "TEXT NOT NULL")
		query:Create("role", "VARCHAR(32) NOT NULL")
		query:Create("created", "INT(11) UNSIGNED NOT NULL")
		query:Create("retired", "INT(11) UNSIGNED NOT NULL")
		query:PrimaryKey("id")
	query:Execute()

	query = mysql:Select("ix_dnet_keys")
		query:Callback(LoadKeys)
	query:Execute()
end)

hook.Add("OnWipeTables", "ixDatanetKeys", function()
	local query = mysql:Drop("ix_dnet_keys")
	query:Execute()

	datanet.keys = {}
	datanet.regime = {}
end)

-- ------------------------------------------------------------------ who holds keys

--- The keys sealed into a device, as a list of key IDs.
function datanet.DeviceKeys(entity)
	return entity.dnet and entity.dnet.keys or {}
end

--- Seals a copy of a key into a device: it becomes an issuing device of the key's realm (and, if it belonged to
--- none, joins that realm).
function datanet.SealKey(entity, kid)
	local key = datanet.GetKey(kid)

	if (!key or !entity.dnet) then
		return false
	end

	entity.dnet.keys = entity.dnet.keys or {}

	for _, held in ipairs(entity.dnet.keys) do
		if (held == kid) then
			return true
		end
	end

	table.insert(entity.dnet.keys, kid)

	if (datanet.DeviceRealm(entity) == "") then
		datanet.Claim(entity, key.realm)
	end

	datanet.QueueSave()

	return true
end

--- The keys a fitted stick carries.
function datanet.StickKeys(entity)
	local stick = datanet.Fitted(entity, "stick")

	return stick and stick.data.keys or {}
end

--- Every key usable at a device now: sealed into it, and on a stick fitted to it. Returns a list of key tables.
function datanet.KeysAt(entity)
	local list, seen = {}, {}

	for _, kid in ipairs(datanet.DeviceKeys(entity)) do
		local key = datanet.GetKey(kid)

		if (key and !seen[kid]) then
			seen[kid] = true
			list[#list + 1] = key
		end
	end

	for _, kid in ipairs(datanet.StickKeys(entity)) do
		local key = datanet.GetKey(kid)

		if (key and !seen[kid]) then
			seen[kid] = true
			list[#list + 1] = key
		end
	end

	return list
end

-- ------------------------------------------------------------------ realms and trust

--- Gives a device a realm: it reads that realm's data and trusts its root. A hub's store joins the realm too (an
--- empty one is taken over; one of another realm is left on the drive and a new one made).
function datanet.Claim(entity, realm)
	local state = entity.dnet

	if (!state) then
		return
	end

	state.realm = realm
	state.trust = state.trust or {}

	if (realm != "") then
		state.trust[realm] = true
	end

	local hub = datanet.HubReplica(entity)

	if (hub and hub.realm != realm) then
		if (hub.realm == "" and table.IsEmpty(hub.sets)) then
			hub.realm = realm
			datanet.MarkReplica(hub)
		else
			state.replica = datanet.CreateReplica(realm).id
		end

		hub = datanet.HubReplica(entity)
	end

	-- a hub new to its realm starts from what the registry keeps
	local archive = hub and realm != "" and table.IsEmpty(hub.sets) and datanet.Archive(realm)

	if (archive) then
		datanet.MergeInto(hub, archive)
		datanet.MarkReplica(hub)
	end

	local module = datanet.ModuleReplica(entity)

	if (module and module.realm == "" and table.IsEmpty(module.sets)) then
		module.realm = realm
		datanet.MarkReplica(module)
	end

	datanet.QueueSave()
	datanet.MarkTopology()
	datanet.RenderAll()
end

--- The roots a device trusts: {[kid] = true}.
function datanet.Trust(entity)
	return entity.dnet and entity.dnet.trust or {}
end

-- ------------------------------------------------------------------ cards

datanet.cardItems = {cid = true, dnet_card = true}

--- A card item's certificate and chain, as CheckCard takes them ({cert, chain}), or nil for a blank card.
function datanet.CardOf(item)
	local cert = item:GetData("cert")

	if (!istable(cert)) then
		return
	end

	return {cert = cert, chain = item:GetData("chain", {})}
end

--- The cards a character carries: {{item, card}}, blank ones included (card nil).
function datanet.CardsCarried(client)
	local character = IsValid(client) and client:GetCharacter()
	local inventory = character and character:GetInventory()
	local list = {}

	if (!inventory) then
		return list
	end

	for _, item in pairs(inventory:GetItems()) do
		if (datanet.cardItems[item.uniqueID]) then
			list[#list + 1] = {item = item, card = datanet.CardOf(item)}
		end
	end

	table.sort(list, function(a, b) return a.item:GetID() < b.item:GetID() end)

	return list
end

--- A card as a screen names it: "C-7Q2M41 ADA BLACK #48213 CITIZEN".
function datanet.DescribeCard(card)
	local cert = card and card.cert

	if (!cert) then
		return "BLANK CARD"
	end

	local sub = cert.sub or {}

	return string.format("%s %s%s %s", cert.serial or "?", string.upper(datanet.Clean(sub.name or "?", 24)),
		sub.number and sub.number != "" and (" #" .. sub.number) or "", cert.tierName or "")
end

--- Makes a card's data: a certificate signed with a key, naming who it's for, at which tier, and the chain above it.
--- Records the issue in the `issued` dataset through `device` when there is one (a stolen key's cards are on no
--- record of the realm's, unless the device it is used at reaches that realm's hubs), else in every hub of the realm.
--- Returns the data a card item holds ({cert, chain, tries}): pass it to inventory:Add for a new card.
function datanet.CardFor(key, subject, tier, by, device)
	local preset = datanet.TierPreset(key.realm, tier) or {tier = tier, name = "TIER " .. tier, scopes = {"login"}}
	local scopes = {}

	-- a card gets its tier's scopes as far as its issuer may grant them
	local allowed = datanet.KeyChain(key.id)[1].scopes

	for _, scope in ipairs(preset.scopes) do
		if (datanet.HasScope(allowed, scope)) then
			scopes[#scopes + 1] = scope
		end
	end

	local serial = NewID("C", 6, function() return false end)
	local cert = datanet.CardCertificate(key, {
		serial = serial,
		sub = {char = subject.char or 0, name = subject.name or "", number = subject.number or ""},
		scopes = scopes,
		tier = preset.tier,
		tierName = preset.name,
		issued = os.time(),
		expires = 0,
	})

	local row = {
		name = subject.name or "", number = subject.number or "", tier = preset.name, key = key.id,
		by = by or "", time = os.time(), char = subject.char or 0,
	}

	if (device) then
		datanet.Write(device, "issued", serial, row)
	else
		datanet.WriteRealm(key.realm, "issued", serial, row)
	end

	return {cert = cert, chain = datanet.KeyChain(key.id), tries = 0}
end

--- Signs a certificate onto a card item already in someone's hands (writing over whatever it held): its PIN and
--- wrong tries go with it. Returns the card ({cert, chain}).
function datanet.IssueCard(key, item, subject, tier, by, device)
	local data = datanet.CardFor(key, subject, tier, by, device)

	item:SetData("cert", data.cert)
	item:SetData("chain", data.chain)
	item:SetData("pin", nil)
	item:SetData("tries", 0)
	item:SetData("held", nil)

	hook.Run("DatanetCardIssued", item, data.cert, by, device)

	return datanet.CardOf(item)
end

--- Prints a new card for someone into a player's hands (at their feet when they have no room): the certificate
--- goes in as the new item's data, so it never lands on another card. Returns the card's data ({cert, chain}).
function datanet.PrintCard(client, key, subject, tier, by, device)
	local data = datanet.CardFor(key, subject, tier, by, device)
	local character = client:GetCharacter()
	local inventory = character and character:GetInventory()

	if (!inventory or !inventory:Add("dnet_card", 1, data)) then
		ix.item.Spawn("dnet_card", client:GetPos() + Vector(0, 0, 16), nil, angle_zero, data)
	end

	hook.Run("DatanetCardIssued", nil, data.cert, by, device)

	return data
end

--- A realm's archive: the replica its registry keeps itself, holding whatever the registry wrote (papers issued at
--- the intake desk, records it opened, what was moved in from before the datanet). It is no device and answers for
--- none; a hub that joins the realm empty is filled from it, so a city's first hub knows its citizens.
function datanet.Archive(realm)
	local archives = ix.data.Get("datanetArchives", {}, false, true)
	local replica = datanet.GetReplica(archives[realm])

	if (!replica and datanet.bReplicasLoaded) then
		replica = datanet.CreateReplica(realm)
		archives[realm] = replica.id
		ix.data.Set("datanetArchives", archives, false, true)
	end

	return replica
end

--- Writes a row into every hub of a realm, wherever it stands, and its archive: for what the city's records office
--- does itself (the papers handed out at the intake desk), which every one of its hubs hears.
function datanet.WriteRealm(realm, dataset, key, data)
	local stamp = datanet.NextStamp()
	local archive = datanet.Archive(realm)

	if (archive) then
		datanet.ReplicaPut(archive, dataset, key, data, stamp, "REGISTRY")
		datanet.MarkReplica(archive)
	end

	for _, entity in pairs(datanet.devices) do
		local hub = IsValid(entity) and datanet.HubReplica(entity)

		if (hub and hub.realm == realm) then
			datanet.ReplicaPut(hub, dataset, key, data, stamp, "REGISTRY")
			datanet.MarkReplica(hub)
		end
	end
end

-- ------------------------------------------------------------------ checking a card at a device

local function SecretOf(kid)
	local key = datanet.GetKey(kid)

	return key and key.secret or nil
end

--- What a device makes of a card: CheckCard with the roots it trusts and what its source says of revocations
--- (and of the record of issue, with its `ledger` setting on). Returns ok, reason, info; info.source is "hub",
--- "local" or nil (nothing answered, so revocations went unchecked).
function datanet.CheckAt(entity, card, required)
	local revocations, source = datanet.View(entity, "revocations")
	local issued = datanet.Setting(entity, "ledger", false) and datanet.View(entity, "issued") or nil

	local ok, reason, info = datanet.CheckCard(card, {
		secretOf = SecretOf,
		trusted = datanet.Trust(entity),
		revoked = revocations and function(id)
			return datanet.ReplicaGet(revocations, "revocations", id) != nil
		end or nil,
		recorded = issued and function(serial)
			return datanet.ReplicaGet(issued, "issued", serial) != nil
		end or nil,
		now = os.time(),
		required = required,
	})

	info.source = revocations and source or nil

	return ok, reason, info
end

--- Revokes a card serial or a key ID through a device (it reaches whatever that device writes to). Returns where
--- it went, or nil when nothing answered.
function datanet.Revoke(entity, id, kind, name, reason, by)
	return datanet.Write(entity, "revocations", id, {kind = kind, name = name or "", reason = reason or "",
		by = by or "", time = os.time()})
end

-- ------------------------------------------------------------------ the audit log and the outbox

datanet.outboxLimit = 60

--- Logs something that happened at a device. It goes into the `audit` dataset through the device (to the hubs it
--- reaches, or its module); a device that reaches neither keeps it in its outbox until it does. `bAlarm` also
--- raises it as an alarm. `by` = {name, card}.
function datanet.Audit(entity, by, action, detail, bAlarm)
	if (!IsValid(entity) or !entity.dnet or datanet.DeviceRealm(entity) == "") then
		return
	end

	local row = {
		time = os.time(), node = datanet.NodeID(entity), place = datanet.Place(entity),
		who = by and by.name or "", card = by and by.card or "", action = string.upper(action),
		detail = detail or "", flagged = bAlarm == true,
	}

	local key = tostring(datanet.NextStamp())
	local where = datanet.Write(entity, "audit", key, row)

	if (!where) then
		local outbox = entity.dnet.outbox or {}

		entity.dnet.outbox = outbox
		outbox[#outbox + 1] = {key = key, row = row}

		while (#outbox > datanet.outboxLimit) do
			table.remove(outbox, 1)
		end

		datanet.QueueSave()
	end

	if (bAlarm) then
		if (where == "hub") then
			datanet.Alarm(entity, detail)
		else
			-- nobody can be told from here: it is raised once the device reaches a hub
			local alarms = entity.dnet.alarms or {}

			entity.dnet.alarms = alarms
			alarms[#alarms + 1] = detail

			while (#alarms > 20) do
				table.remove(alarms, 1)
			end

			datanet.QueueSave()
		end
	end

	hook.Run("DatanetAudited", entity, row, where)

	return where
end

-- A device that reaches a hub again sends what waited in its outbox, and an alarm it couldn't raise is raised late.
local function FlushOutboxes(changed)
	for id in pairs(changed) do
		local entity = datanet.GetDevice(id)
		local state = entity and entity.dnet

		if (state and (state.outbox or state.alarms) and #datanet.HubsFor(entity) > 0) then
			local outbox, alarms = state.outbox or {}, state.alarms or {}

			state.outbox, state.alarms = nil, nil

			for _, waiting in ipairs(outbox) do
				datanet.Write(entity, "audit", waiting.key, waiting.row)
			end

			for _, detail in ipairs(alarms) do
				datanet.Alarm(entity, "EARLIER: " .. detail)
			end

			datanet.QueueSave()
		end
	end
end

hook.Add("DatanetTopologyChanged", "ixDatanetOutbox", FlushOutboxes)

--- Raises an alarm from a device: on the regime's network, every Combine visor hears it; on another realm's, every
--- player carrying a live card of it with `alerts` is told in one line. A device that reaches no hub can't tell
--- anyone (`bQuiet`): its outbox raises it once it does.
function datanet.Alarm(entity, text, bQuiet)
	if (bQuiet) then
		return
	end

	local realm = datanet.DeviceRealm(entity)
	local line = string.format("%s %s: %s", datanet.NodeID(entity), datanet.Place(entity), text)

	-- a device that never heard of a rotation still tells the visors: that is where the old cards still work
	if (datanet.IsRegime(realm) and Schema and Schema.AddCombineDisplayMessage) then
		Schema:AddCombineDisplayMessage(line, Color(255, 80, 60))
	end

	for _, client in ipairs(player.GetAll()) do
		for _, held in ipairs(datanet.CardsCarried(client)) do
			local cert = held.card and held.card.cert

			if (cert and cert.realm == realm and datanet.HasScope(cert.scopes, "alerts")
				and !(datanet.IsRegime(realm) and client:IsCombine())) then
				client:Notify("Your card buzzes: " .. line)
				break
			end
		end
	end

	hook.Run("DatanetAlarm", entity, text)
end

-- ------------------------------------------------------------------ the regime's papers

--- Signs the regime's certificate onto a citizen's papers with the registry, if they have none.
function datanet.SignPapers(item, character, tier)
	local cert = item:GetData("cert")

	-- papers signed under a root since rotated are signed again; current ones are left as they are
	if (!datanet.regime.registry or (istable(cert) and cert.realm == datanet.regime.root)) then
		return
	end

	datanet.IssueCard(datanet.GetKey(datanet.regime.registry), item, {
		char = character:GetID(), name = character:GetName(), number = tostring(item:GetData("id", "")),
	}, tier or 1, "CIVIL REGISTRY")
end

-- Papers handed out at the intake desk are the regime's cards.
function PLUGIN:CharacterRegistered(client, character, name, number)
	timer.Simple(0, function()
		if (!IsValid(client) or client:GetCharacter() != character) then
			return
		end

		for _, held in ipairs(datanet.CardsCarried(client)) do
			if (held.item.uniqueID == "cid" and !held.card and tostring(held.item:GetData("id", "")) == tostring(number)) then
				datanet.SignPapers(held.item, character)
			end
		end
	end)
end

--- The tier a posting gives a character: Combine units, command ranks and the administrator.
function datanet.PostingTier(client)
	if (client:Team() == FACTION_ADMIN) then
		return 4
	elseif (client:IsCombine()) then
		return (Schema.HasCommandRank and Schema:HasCommandRank(client)) and 3 or 2
	end
end

-- A character loading with papers that predate the network gets them signed; a posting that comes with a card
-- (units carry no papers) gets one, once.
hook.Add("PlayerLoadedCharacter", "ixDatanetPapers", function(client, character)
	timer.Simple(1, function()
		if (!IsValid(client) or client:GetCharacter() != character or !datanet.regime.registry) then
			return
		end

		for _, held in ipairs(datanet.CardsCarried(client)) do
			if (held.item.uniqueID == "cid" and (!held.card or held.card.cert.realm != datanet.regime.root)
				and tostring(held.item:GetData("id", "")) == tostring(character:GetData("cid", ""))) then
				datanet.SignPapers(held.item, character)
			end
		end

		local tier = datanet.PostingTier(client)

		-- a posting's card comes once, and again after the regime's root is rotated
		if (tier and character:GetData("dnetPosted") != datanet.regime.root) then
			datanet.PrintCard(client, datanet.GetKey(datanet.regime.registry), {
				char = character:GetID(), name = character:GetName(), number = "",
			}, tier, "CIVIL REGISTRY")
			character:SetData("dnetPosted", datanet.regime.root)
		end
	end)
end)
