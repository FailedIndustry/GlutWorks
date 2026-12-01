local PLUGIN = PLUGIN

-- The records: two datasets of the regime's realm, and what reads and writes them through a device. Everything goes
-- through ix.datanet, so where a record can be read is where the network says it can.

ix.civilrecords = ix.civilrecords or {}

local records = ix.civilrecords

records.statuses = {"CITIZEN", "LOYALIST", "MALCOMPLIANT", "ANTI-CITIZEN"}

-- What can be filed, in the order a terminal offers them, and whether it carries points.
records.kinds = {
	{id = "infraction", name = "INFRACTION", sign = -1},
	{id = "commendation", name = "COMMENDATION", sign = 1},
	{id = "note", name = "NOTE"},
	{id = "medical", name = "MEDICAL"},
}

records.kindNames = {system = "SYSTEM"}

for _, kind in ipairs(records.kinds) do
	records.kindNames[kind.id] = kind.name
end

records.maxPoints = 50
records.maxText = 160

function PLUGIN:InitializedPlugins()
	local datanet = ix.datanet

	if (!datanet or !datanet.RegisterDataset) then
		return
	end

	datanet.RegisterDataset("records", {
		title = "RECORDS",
		columns = {"number", "name", "status", "wanted"},
		read = "records.read", write = "records.write",
	})

	datanet.RegisterDataset("entries", {
		title = "RECORD ENTRIES",
		columns = {"record", "kind", "points", "text", "author"},
		read = "records.read", write = "records.write",
		limit = 20000,
		browse = false,
	})

	self:RegisterPages()
end

--- A record through a device: its row, and where it came from (nil when nothing answers or there is none).
function records.Get(device, id)
	return ix.datanet.Read(device, "records", tostring(id))
end

--- A record's entries through a device, newest first.
function records.Entries(device, id)
	local replica = ix.datanet.View(device, "entries")
	local list = {}

	id = tostring(id)

	for _, row in ipairs(replica and ix.datanet.ReplicaRows(replica, "entries") or {}) do
		if (tostring(row.data.record) == id) then
			list[#list + 1] = row
		end
	end

	return list
end

--- A record's standing: the sum of its entries' points.
function records.Standing(entries)
	local total = 0

	for _, row in ipairs(entries) do
		total = total + (tonumber(row.data.points) or 0)
	end

	return total
end

--- Records whose name or number holds the text, through a device: {{id, data}}, by name.
function records.Find(device, text)
	local replica = ix.datanet.View(device, "records")
	local found = {}

	text = string.lower(text or "")

	for _, row in ipairs(replica and ix.datanet.ReplicaRows(replica, "records") or {}) do
		local name, number = string.lower(row.data.name or ""), tostring(row.data.number or "")

		if (text == "" or name:find(text, 1, true) or number:find(text, 1, true)) then
			found[#found + 1] = {id = row.key, data = row.data}
		end
	end

	table.sort(found, function(a, b) return (a.data.name or "") < (b.data.name or "") end)

	return found
end

--- Writes a record through a device. Returns where it went.
function records.Put(device, id, data)
	return ix.datanet.Write(device, "records", tostring(id), data)
end

--- Files an entry on a record through a device. `by` = {name, card}. Returns where it went.
function records.File(device, id, kind, points, text, by)
	return ix.datanet.Write(device, "entries", tostring(ix.datanet.NextStamp()), {
		record = tostring(id), kind = kind, points = math.Clamp(math.floor(tonumber(points) or 0), -records.maxPoints,
			records.maxPoints), text = ix.datanet.Clean(text, records.maxText), author = by and by.name or "",
		card = by and by.card or "", node = ix.datanet.NodeID(device), time = os.time(),
	})
end

-- ------------------------------------------------------------------ the registry opens records

local function Open(character, number)
	local datanet = ix.datanet
	local realm = datanet and datanet.regime and datanet.regime.root

	if (!realm) then
		return
	end

	datanet.WriteRealm(realm, "records", tostring(character:GetID()), {
		number = tostring(number or character:GetData("cid", "")), name = character:GetName(), status = "CITIZEN",
		wanted = "",
	})
end

records.OpenRecord = Open

function PLUGIN:CharacterRegistered(client, character, name, number)
	Open(character, number)
end

-- A character with no record anywhere the registry keeps gets one (units and staff too: everyone has a file).
function PLUGIN:PlayerLoadedCharacter(client, character)
	timer.Simple(2, function()
		local datanet = ix.datanet

		if (!IsValid(client) or client:GetCharacter() != character or !datanet or !datanet.regime.root) then
			return
		end

		local archive = datanet.Archive(datanet.regime.root)

		if (archive and !datanet.ReplicaGet(archive, "records", tostring(character:GetID()))) then
			Open(character)
		end
	end)
end
