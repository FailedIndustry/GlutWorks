local PLUGIN = PLUGIN
local datanet = ix.datanet

-- Data: datasets, the replicas that hold them (on hubs, on modules fitted to devices, on sticks), where a device
-- reads from, how a write reaches every replica that is online, and how replicas merge when links join them.
-- The rows and the merge are in libs/sh_replica.lua; this file is where they live and move.

datanet.datasets = datanet.datasets or {}
datanet.replicas = datanet.replicas or {}
datanet.dirtyReplicas = datanet.dirtyReplicas or {}

-- What a device asks when it needs data (its `source` setting).
datanet.SOURCE_HUB = "hub"
datanet.SOURCE_LOCAL = "local"
datanet.SOURCE_EITHER = "either"

datanet.sourceNames = {hub = "HUB", ["local"] = "LOCAL", either = "HUB, ELSE LOCAL"}
datanet.sourceOrder = {"either", "hub", "local"}

--- Registers a dataset: {title, columns = {"col", ...}, limit = rows kept (oldest dropped first),
--- read = scope, write = scope (layer 3; nil: anyone on the realm), browse = false to keep it out of DATA}.
function datanet.RegisterDataset(name, spec)
	spec.name = name
	spec.title = spec.title or string.upper(name)
	spec.columns = spec.columns or {}
	datanet.datasets[name] = spec
end

-- ------------------------------------------------------------------ stamps and replicas

local lastStamp = 0

-- Stamps count milliseconds from here rather than from 1970, so they stay small enough for every figure to survive
-- being written as JSON.
datanet.STAMP_EPOCH = 1764000000

--- The next stamp: higher than any before it, on this server and across restarts (it follows the clock, in
--- milliseconds, and never repeats within one).
function datanet.NextStamp()
	lastStamp = math.max(lastStamp + 1, (os.time() - datanet.STAMP_EPOCH) * 1000)

	return lastStamp
end

local ID_LETTERS = "0123456789ACEFHJKLMNPRTWXY"

-- A realm by what it's called now (a rotated root names its successor, sv_rotation.lua): replicas of the two are
-- one realm's.
local function Same(a, b)
	if (a == b) then
		return true
	end

	return datanet.CurrentRealm != nil and datanet.CurrentRealm(a) == datanet.CurrentRealm(b)
end

datanet.SameRealm = Same

local function NewReplicaID()
	for _ = 1, 200 do
		local letters = {}

		for i = 1, 5 do
			local index = math.random(1, #ID_LETTERS)

			letters[i] = ID_LETTERS:sub(index, index)
		end

		local id = "D-" .. table.concat(letters)

		if (!datanet.replicas[id]) then
			return id
		end
	end

	error("no free replica ID")
end

--- Makes a new, empty replica of a realm and keeps it.
function datanet.CreateReplica(realm)
	local replica = datanet.NewReplica(NewReplicaID(), realm or "")

	datanet.replicas[replica.id] = replica
	datanet.MarkReplica(replica)

	return replica
end

function datanet.GetReplica(id)
	return isstring(id) and datanet.replicas[id] or nil
end

--- Remembers that a replica changed, to be written to the database soon.
function datanet.MarkReplica(replica)
	datanet.dirtyReplicas[replica.id] = true

	if (!timer.Exists("ixDatanetReplicaSave")) then
		timer.Create("ixDatanetReplicaSave", 5, 1, datanet.SaveReplicas)
	end
end

--- Writes every changed replica to the database.
function datanet.SaveReplicas()
	for id in pairs(datanet.dirtyReplicas) do
		local replica = datanet.replicas[id]

		if (replica) then
			local data = util.TableToJSON({sets = replica.sets, metHub = replica.metHub})
			local query

			-- Helix's builder keeps what an insert and an update set apart: each has its own call
			if (replica.bStored) then
				query = mysql:Update("ix_dnet_replicas")
				query:Where("id", id)
				query:Update("realm", replica.realm or "")
				query:Update("data", data)
				query:Update("updated", os.time())
			else
				query = mysql:Insert("ix_dnet_replicas")
				query:Insert("id", id)
				query:Insert("realm", replica.realm or "")
				query:Insert("data", data)
				query:Insert("updated", os.time())
				replica.bStored = true
			end

			query:Execute()
		end
	end

	datanet.dirtyReplicas = {}
end

function PLUGIN:DatabaseConnected()
	local query = mysql:Create("ix_dnet_replicas")
		query:Create("id", "VARCHAR(16) NOT NULL")
		query:Create("realm", "VARCHAR(32) NOT NULL")
		query:Create("data", "LONGTEXT NOT NULL")
		query:Create("updated", "INT(11) UNSIGNED NOT NULL")
		query:PrimaryKey("id")
	query:Execute()

	query = mysql:Select("ix_dnet_replicas")
		query:Callback(function(result)
			for _, row in ipairs(istable(result) and result or {}) do
				-- row keys are strings, some of them all figures (a notice is keyed by its stamp): kept as they are
				local stored = util.JSONToTable(row.data or "", false, true) or {}
				local replica = datanet.NewReplica(row.id, row.realm)

				replica.sets = stored.sets or {}
				replica.metHub = tonumber(stored.metHub)
				replica.bStored = true

				-- what was saved is newer than any stamp the clock would give if it went back
				for _, set in pairs(replica.sets) do
					for _, kept in pairs(set.rows or {}) do
						lastStamp = math.max(lastStamp, tonumber(kept.s) or 0)
					end
				end

				datanet.replicas[replica.id] = replica
			end

			datanet.bReplicasLoaded = true
		end)
	query:Execute()
end

function PLUGIN:OnWipeTables()
	local query = mysql:Drop("ix_dnet_replicas")
	query:Execute()
end

function PLUGIN:ShutDown()
	datanet.SaveReplicas()
end

-- ------------------------------------------------------------------ who holds what

--- A device's realm: the network it answers to ("" until layer 3 gives devices realms).
function datanet.DeviceRealm(entity)
	return entity.dnet and entity.dnet.realm or ""
end

--- The replica a hub holds, made the first time it's asked for.
function datanet.HubReplica(entity)
	local spec = datanet.KindOf(entity)
	local state = entity.dnet

	if (!spec or spec.kind != "hub" or !state) then
		return
	end

	local replica = datanet.GetReplica(state.replica)

	if (!replica) then
		replica = datanet.CreateReplica(datanet.DeviceRealm(entity))
		state.replica = replica.id
		datanet.QueueSave()
	end

	return replica
end

--- The replica an item (a module or a stick) holds, made the first time it's asked for. `data` is the item's
--- data table (an item fitted to a device keeps only its data).
function datanet.DataReplica(data, realm)
	local replica = datanet.GetReplica(data.replica)

	if (!replica) then
		replica = datanet.CreateReplica(realm or "")
		data.replica = replica.id
	end

	return replica
end

--- The replica of the module fitted to a device, if one is.
function datanet.ModuleReplica(entity)
	local slot = entity.dnet and entity.dnet.slots.module

	return slot and datanet.DataReplica(slot.data, datanet.DeviceRealm(entity)) or nil
end

--- Every replica held on a segment that is online now: its hubs' and its fitted modules', with who holds each.
--- A broken device holds nothing online.
function datanet.OnlineReplicas(members)
	local list = {}

	for _, id in ipairs(members) do
		local entity = datanet.GetDevice(id)

		if (entity and !datanet.IsBroken(entity)) then
			local hub = datanet.HubReplica(entity)

			if (hub) then
				list[#list + 1] = {replica = hub, holder = entity, kind = "hub"}
			end

			local module = datanet.ModuleReplica(entity)

			if (module) then
				list[#list + 1] = {replica = module, holder = entity, kind = "module"}
			end

			hook.Run("DatanetCollectReplicas", entity, list)
		end
	end

	return list
end

--- The hubs of a realm on a device's segment, as replicas (nearest member first is not promised).
function datanet.HubsFor(entity, realm)
	local hubs = {}

	realm = realm or datanet.DeviceRealm(entity)

	if (datanet.IsBroken(entity)) then
		return hubs
	end

	for _, held in ipairs(datanet.OnlineReplicas(datanet.SegmentMembers(entity))) do
		if (held.kind == "hub" and Same(held.replica.realm, realm)) then
			hubs[#hubs + 1] = held
		end
	end

	return hubs
end

--- Where a device reads a dataset from now: the replica, and "hub" or "local" (nil when nothing answers). It
--- follows the device's source setting.
function datanet.View(entity, dataset)
	local source = datanet.Setting(entity, "source", datanet.SOURCE_EITHER)

	if (source != datanet.SOURCE_LOCAL) then
		local hub = datanet.HubsFor(entity)[1]

		if (hub) then
			return hub.replica, "hub", hub.holder
		end
	end

	if (source != datanet.SOURCE_HUB) then
		local module = datanet.ModuleReplica(entity)

		-- a module of another realm (fitted by someone else's hand) answers nothing here
		if (module and Same(module.realm, datanet.DeviceRealm(entity))) then
			return module, "local", entity
		end
	end
end

--- Writes a row through a device. Through a hub, it reaches every replica of the realm online on the segment;
--- on a module alone, only that module (it travels when the module next meets a hub). Returns where it went
--- ("hub" or "local"), or nil when nothing answered.
function datanet.Write(entity, dataset, key, data)
	local replica, where = datanet.View(entity, dataset)

	if (!replica) then
		return
	end

	local stamp = datanet.NextStamp()
	local spec = datanet.datasets[dataset]
	local targets = {replica}

	if (where == "hub") then
		targets = {}

		for _, held in ipairs(datanet.OnlineReplicas(datanet.SegmentMembers(entity))) do
			if (Same(held.replica.realm, replica.realm)) then
				targets[#targets + 1] = held.replica
			end
		end
	end

	for _, target in ipairs(targets) do
		datanet.ReplicaPut(target, dataset, key, data, stamp, replica.id)

		if (spec and spec.limit) then
			datanet.ReplicaTrim(target, dataset, spec.limit)
		end

		if (where == "hub") then
			datanet.ReplicaSet(target, dataset).syncedAt = os.time()
			target.metHub = os.time()
		end

		datanet.MarkReplica(target)
	end

	hook.Run("DatanetRowWritten", entity, dataset, key, data, where)
	datanet.RenderAll()

	return where
end

--- Reads one row through a device: its data, and where it came from (nil, nil when nothing answered).
function datanet.Read(entity, dataset, key)
	local replica, where = datanet.View(entity, dataset)

	if (!replica) then
		return
	end

	return datanet.ReplicaGet(replica, dataset, key), where
end

-- ------------------------------------------------------------------ syncing

--- Merges, per realm, every replica online on a segment, so they all hold the newest of every row. Replicas that
--- met a hub of their realm count as synced now.
function datanet.SyncSegment(members)
	local byRealm = {}

	for _, held in ipairs(datanet.OnlineReplicas(members)) do
		local realm = held.replica.realm or ""

		realm = datanet.CurrentRealm and datanet.CurrentRealm(realm) or realm

		local group = byRealm[realm] or {replicas = {}, seen = {}}

		byRealm[realm] = group

		if (!group.seen[held.replica]) then
			group.seen[held.replica] = true
			group.replicas[#group.replicas + 1] = held.replica
			group.bHub = group.bHub or held.kind == "hub"
		end
	end

	local now = os.time()

	for _, group in pairs(byRealm) do
		local changed = datanet.MergeAll(group.replicas)

		for _, replica in ipairs(group.replicas) do
			if (group.bHub) then
				replica.metHub = now
			end

			for name, set in pairs(replica.sets) do
				local spec = datanet.datasets[name]

				if (spec and spec.limit) then
					datanet.ReplicaTrim(replica, name, spec.limit)
				end

				if (group.bHub) then
					set.syncedAt = now
				end
			end

			if (changed > 0 or group.bHub) then
				datanet.MarkReplica(replica)
			end
		end
	end
end

hook.Add("DatanetTopologyChanged", "ixDatanetSync", function(changed)
	local done = {}

	for id in pairs(changed) do
		local segment = datanet.segmentOf[id]

		if (segment and !done[segment]) then
			done[segment] = true
			datanet.SyncSegment(datanet.members[segment] or {id})
		end
	end
end)

--- How long ago a replica's copy of a dataset last met a hub, in seconds (nil: never).
function datanet.SyncAge(replica, dataset)
	local set = replica.sets[dataset]

	if (!set or (set.syncedAt or 0) <= 0) then
		return
	end

	return os.time() - set.syncedAt
end

--- An age as a screen says it: "NOW", "4 MIN AGO", "3 H AGO", "2 DAYS AGO", "NEVER".
function datanet.FormatAge(seconds)
	if (!seconds) then
		return "NEVER"
	elseif (seconds < 60) then
		return "NOW"
	elseif (seconds < 3600) then
		return math.floor(seconds / 60) .. " MIN AGO"
	elseif (seconds < 86400 * 2) then
		return math.floor(seconds / 3600) .. " H AGO"
	end

	return math.floor(seconds / 86400) .. " DAYS AGO"
end

--- The oldest sync among the datasets a replica holds (what a module's lamp and screen go by), in seconds. One that
--- holds nothing yet goes by when it last met a hub at all.
function datanet.OldestSync(replica)
	local oldest

	if (table.IsEmpty(replica.sets)) then
		if (!replica.metHub) then
			return nil, true
		end

		return os.time() - replica.metHub
	end

	for name in pairs(replica.sets) do
		local age = datanet.SyncAge(replica, name)

		if (!age) then
			return nil, true
		end

		oldest = math.max(oldest or 0, age)
	end

	return oldest
end

-- ------------------------------------------------------------------ the notice board

-- One dataset any network has: notices anyone at a terminal can post and read. It is what shows a network's data
-- living somewhere: post on one side of a cut cable, and the other side doesn't see it until they meet again.
datanet.RegisterDataset("notices", {
	title = "NOTICES",
	columns = {"author", "text", "node", "time"},
	limit = 200,
})

-- A hub staff removed for good takes its store with it: nothing will ever hold it again.
hook.Add("DatanetDeviceRemoved", "ixDatanetData", function(entity, state, bPacked)
	local replica = !bPacked and datanet.GetReplica(state.replica)

	if (!replica) then
		return
	end

	datanet.replicas[replica.id] = nil
	datanet.dirtyReplicas[replica.id] = nil

	local query = mysql:Delete("ix_dnet_replicas")
		query:Where("id", replica.id)
	query:Execute()
end)
