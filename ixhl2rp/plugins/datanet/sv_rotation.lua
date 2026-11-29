local datanet = ix.datanet

-- Rotating a root: the answer to a stolen root key. A new root takes the old one's place; the realm's data carries
-- over under it (the server keeps that the two are one realm), and an update signed by the old root says so. A
-- device switches its trust when it hears that update, through its hub or on a stick: from then on, every card
-- under the old root is dead there, and only cards issued again pass. A device that never hears keeps trusting the
-- old root, the thief's cards included, and won't know the new cards.

datanet.RegisterDataset("trust", {
	title = "TRUST UPDATES",
	columns = {"old", "new", "time"},
	read = "net.read", write = "keys.admin",
})

--- What a realm is called now: an old root that was rotated names its successor.
function datanet.CurrentRealm(realm)
	local aliases = ix.data.Get("datanetRealmAliases", {}, false, true)
	local guard = 0

	while (realm and aliases[realm] and guard < 16) do
		realm, guard = aliases[realm], guard + 1
	end

	return realm
end

local function UpdateClaims(row)
	return {old = row.old, new = row.new, time = row.time}
end

--- Rotates a root key sealed at a device. Returns the new root.
function datanet.RotateRoot(entity, old, by)
	if (!old or old.parent or old.retired) then
		return
	end

	local new = datanet.CreateKey(old.name, nil, nil, old.role)

	old.retired, old.role = os.time(), nil
	datanet.SaveKey(old)

	local aliases = ix.data.Get("datanetRealmAliases", {}, false, true)

	aliases[old.id] = new.id
	ix.data.Set("datanetRealmAliases", aliases, false, true)

	-- the archive goes with the realm
	local archives = ix.data.Get("datanetArchives", {}, false, true)

	if (archives[old.id]) then
		archives[new.id] = archives[old.id]
		ix.data.Set("datanetArchives", archives, false, true)

		local archive = datanet.GetReplica(archives[new.id])

		if (archive) then
			archive.realm = new.id
			datanet.MarkReplica(archive)
		end
	end

	-- the regime's registry is made again under the new root: the old one's cards die with the old root
	if (datanet.regime.root == old.id) then
		local registry = datanet.GetKey(datanet.regime.registry)

		if (registry) then
			registry.retired, registry.role = os.time(), nil
			datanet.SaveKey(registry)
		end

		datanet.regime.root = new.id
		datanet.regime.registry = datanet.CreateKey("CIVIL REGISTRY", new, {"*"}, "regime-registry").id
	end

	-- this device holds the new root in place of the old
	for i, kid in ipairs(entity.dnet.keys or {}) do
		if (kid == old.id) then
			entity.dnet.keys[i] = new.id
		end
	end

	local row = {old = old.id, new = new.id, time = os.time()}

	row.sig = datanet.Sign(old.secret, UpdateClaims(row))

	datanet.Write(entity, "trust", old.id, row)
	datanet.WriteRealm(new.id, "trust", old.id, row)
	datanet.Audit(entity, by, "root rotated", old.name .. " ROTATED: " .. old.id .. " IS NOW " .. new.id, true)

	for _, id in ipairs(datanet.SegmentMembers(entity)) do
		local device = datanet.GetDevice(id)

		if (device) then
			datanet.ApplyTrustUpdates(device)
		end
	end

	datanet.QueueSave()

	return new
end

--- Applies whatever signed trust updates a device can read: a root it trusts that was rotated is replaced by its
--- successor, in its trust, its realm, and the realm of the stores it holds. Returns whether anything changed.
function datanet.ApplyTrustUpdates(entity)
	local state = entity.dnet
	local view = state and datanet.View(entity, "trust")

	if (!view) then
		-- a device that reads nothing still hears an update on a stick fitted to it
		local stick = datanet.Fitted(entity, "stick")

		view = stick and datanet.DataReplica(stick.data, "")
	end

	if (!view) then
		return false
	end

	local bChanged = false

	for _, row in ipairs(datanet.ReplicaRows(view, "trust")) do
		local data = row.data
		local old = datanet.GetKey(data.old)

		if (old and datanet.Trust(entity)[data.old] and datanet.GetKey(data.new)
			and data.sig == datanet.Sign(old.secret, UpdateClaims(data))) then
			state.trust[data.old] = nil
			state.trust[data.new] = true

			if (state.realm == data.old) then
				state.realm = data.new
			end

			-- a device may hold a hub's store, a module, both or neither: each is looked at on its own
			for _, replica in pairs({hub = datanet.HubReplica(entity), module = datanet.ModuleReplica(entity)}) do
				if (replica.realm == data.old) then
					replica.realm = data.new
					datanet.MarkReplica(replica)
				end
			end

			bChanged = true
		end
	end

	if (bChanged) then
		datanet.QueueSave()
		datanet.UpdateLamps()
		datanet.RenderAll()
	end

	return bChanged
end

-- A device hears an update when its network brings it (after the merge, at the end of the tick) or a stick does.
hook.Add("DatanetTopologyChanged", "ixDatanetRotation", function(changed)
	timer.Simple(0, function()
		for id in pairs(changed) do
			local entity = datanet.GetDevice(id)

			if (entity) then
				datanet.ApplyTrustUpdates(entity)
			end
		end
	end)
end)

hook.Add("DatanetSlotChanged", "ixDatanetRotation", function(entity, slot, fitted)
	if (fitted and slot == "stick") then
		datanet.ApplyTrustUpdates(entity)
	end
end)
