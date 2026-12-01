-- Replicas: one copy of some datasets of one realm. Each row has a key, a stamp (one counter for the whole server,
-- so the newest write is always known) and the replica it was first written in; a deleted row keeps a tombstone so
-- that the deletion travels too. Two replicas merge row by row, the newest stamp winning. Pure functions of tables,
-- so they can be checked away from the game.
ix.datanet = ix.datanet or {}

local datanet = ix.datanet

--- A new, empty replica.
function datanet.NewReplica(id, realm)
	return {id = id, realm = realm or "", sets = {}}
end

--- A replica's copy of a dataset, made empty the first time it's asked for.
function datanet.ReplicaSet(replica, dataset)
	local set = replica.sets[dataset]

	if (!set) then
		set = {rows = {}, count = 0, syncedAt = 0}
		replica.sets[dataset] = set
	end

	return set
end

-- Whether row `a` is newer than row `b` (nil is oldest). Stamps are unique on one server, but rows written on
-- another (a replica restored from an old save) may share one: the origin's name settles it, the same everywhere.
local function Newer(a, b)
	if (!b) then
		return a != nil
	elseif (!a) then
		return false
	elseif (a.s != b.s) then
		return a.s > b.s
	end

	return (a.o or "") > (b.o or "")
end

datanet.NewerRow = Newer

--- Writes a row into a replica: `data` is a table of column values, or nil to delete it. Returns the row kept.
function datanet.ReplicaPut(replica, dataset, key, data, stamp, origin)
	local set = datanet.ReplicaSet(replica, dataset)
	local old = set.rows[key]
	local row = {s = stamp, o = origin or replica.id, d = data}

	if (old and !Newer(row, old)) then
		return old
	end

	if (old and old.d != nil) then
		set.count = set.count - 1
	end

	if (data != nil) then
		set.count = set.count + 1
	end

	set.rows[key] = row

	return row
end

--- A row's data, or nil if it isn't there (or was deleted).
function datanet.ReplicaGet(replica, dataset, key)
	local set = replica.sets[dataset]
	local row = set and set.rows[key]

	return row and row.d or nil
end

--- A dataset's live rows as a list of {key, data, stamp}, newest first.
function datanet.ReplicaRows(replica, dataset)
	local list = {}
	local set = replica.sets[dataset]

	for key, row in pairs(set and set.rows or {}) do
		if (row.d != nil) then
			list[#list + 1] = {key = key, data = row.d, stamp = row.s}
		end
	end

	table.sort(list, function(a, b)
		return a.stamp > b.stamp or (a.stamp == b.stamp and tostring(a.key) < tostring(b.key))
	end)

	return list
end

--- How many live rows a replica holds of a dataset.
function datanet.ReplicaCount(replica, dataset)
	local set = replica.sets[dataset]

	return set and set.count or 0
end

--- Drops a dataset's oldest rows (tombstones first) until it holds at most `limit` rows. Returns how many went.
function datanet.ReplicaTrim(replica, dataset, limit)
	local set = replica.sets[dataset]

	if (!set or !limit) then
		return 0
	end

	local all = {}

	for key, row in pairs(set.rows) do
		all[#all + 1] = {key = key, row = row}
	end

	if (#all <= limit) then
		return 0
	end

	-- tombstones go before live rows; among each, the oldest first
	table.sort(all, function(a, b)
		local deadA, deadB = a.row.d == nil, b.row.d == nil

		if (deadA != deadB) then
			return deadA
		end

		if (a.row.s != b.row.s) then
			return a.row.s < b.row.s
		elseif ((a.row.o or "") != (b.row.o or "")) then
			return (a.row.o or "") < (b.row.o or "")
		end

		return tostring(a.key) < tostring(b.key)
	end)

	local dropped = 0

	for i = 1, #all - limit do
		local entry = all[i]

		if (entry.row.d != nil) then
			set.count = set.count - 1
		end

		set.rows[entry.key] = nil
		dropped = dropped + 1
	end

	return dropped
end

--- Copies into `target` every row of `source` that is newer than the target's, for the datasets named in `only`
--- (a set; nil: every dataset the source holds). Returns the rows that changed in the target, as a list of
--- {dataset, key, row}.
function datanet.MergeInto(target, source, only)
	local changed = {}

	for dataset, set in pairs(source.sets) do
		if (!only or only[dataset]) then
			local into = datanet.ReplicaSet(target, dataset)

			for key, row in pairs(set.rows) do
				local old = into.rows[key]

				if (Newer(row, old)) then
					if (old and old.d != nil) then
						into.count = into.count - 1
					end

					if (row.d != nil) then
						into.count = into.count + 1
					end

					into.rows[key] = {s = row.s, o = row.o, d = row.d}
					changed[#changed + 1] = {dataset = dataset, key = key, row = into.rows[key]}
				end
			end
		end
	end

	return changed
end

--- Merges every replica in a list with every other, so all of them end up holding the newest of each row
--- (of the datasets in `only`, or all). Returns how many rows changed across them.
function datanet.MergeAll(replicas, only)
	if (#replicas < 2) then
		return 0
	end

	-- everything gathered into the first, then the first back into the rest
	local total = 0

	for i = 2, #replicas do
		total = total + #datanet.MergeInto(replicas[1], replicas[i], only)
	end

	for i = 2, #replicas do
		total = total + #datanet.MergeInto(replicas[i], replicas[1], only)
	end

	return total
end

--- Whether two replicas hold the same rows of a dataset (the same stamps): they are in step.
function datanet.InStep(a, b, dataset)
	local setA, setB = a.sets[dataset], b.sets[dataset]
	local rowsA, rowsB = setA and setA.rows or {}, setB and setB.rows or {}

	for key, row in pairs(rowsA) do
		local other = rowsB[key]

		if (!other or other.s != row.s) then
			return false
		end
	end

	for key in pairs(rowsB) do
		if (!rowsA[key]) then
			return false
		end
	end

	return true
end

--- How many of `source`'s rows of a dataset `target` lacks or holds an older copy of: what a merge would bring.
function datanet.Behind(target, source, dataset)
	local setT, setS = target.sets[dataset], source.sets[dataset]
	local behind = 0

	for key, row in pairs(setS and setS.rows or {}) do
		if (Newer(row, setT and setT.rows[key])) then
			behind = behind + 1
		end
	end

	return behind
end
