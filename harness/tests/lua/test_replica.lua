-- datanet layer 2: replicas, rows, tombstones and merging.
Load("ixhl2rp/plugins/datanet/libs/sh_datanet.lua")
Load("ixhl2rp/plugins/datanet/libs/sh_replica.lua")

local datanet = ix.datanet

Test("a put row is read back; a newer write wins and an older one doesn't", function()
	local r = datanet.NewReplica("R-1", "")

	datanet.ReplicaPut(r, "notes", "a", {text = "one"}, 10)
	Expect("read", datanet.ReplicaGet(r, "notes", "a").text, "one")
	datanet.ReplicaPut(r, "notes", "a", {text = "two"}, 12)
	Expect("newer wins", datanet.ReplicaGet(r, "notes", "a").text, "two")
	datanet.ReplicaPut(r, "notes", "a", {text = "stale"}, 11)
	Expect("older loses", datanet.ReplicaGet(r, "notes", "a").text, "two")
	Expect("count", datanet.ReplicaCount(r, "notes"), 1)
end)

Test("a deletion is a tombstone that travels and beats older rows", function()
	local a, b = datanet.NewReplica("R-A"), datanet.NewReplica("R-B")

	datanet.ReplicaPut(a, "notes", "k", {text = "x"}, 1)
	datanet.MergeInto(b, a)
	Expect("copied", datanet.ReplicaGet(b, "notes", "k").text, "x")

	datanet.ReplicaPut(a, "notes", "k", nil, 2)
	Expect("gone here", datanet.ReplicaGet(a, "notes", "k"), nil)
	Expect("count drops", datanet.ReplicaCount(a, "notes"), 0)

	datanet.MergeInto(b, a)
	Expect("gone there too", datanet.ReplicaGet(b, "notes", "k"), nil)
	Expect("count there", datanet.ReplicaCount(b, "notes"), 0)
end)

Test("two replicas written apart merge to the newest of each row", function()
	local a, b = datanet.NewReplica("R-A"), datanet.NewReplica("R-B")

	datanet.ReplicaPut(a, "records", "1", {status = "CITIZEN"}, 5)
	datanet.MergeInto(b, a)

	-- the cable is cut: each side changes something
	datanet.ReplicaPut(a, "records", "1", {status = "ANTI-CITIZEN"}, 8)
	datanet.ReplicaPut(b, "records", "2", {status = "LOYALIST"}, 7)
	datanet.ReplicaPut(b, "records", "1", {status = "MALCOMPLIANT"}, 6)

	ExpectTrue("apart", not datanet.InStep(a, b, "records"))
	Expect("b is behind a by one", datanet.Behind(b, a, "records"), 1)

	datanet.MergeAll({a, b})

	Expect("a: newest status", datanet.ReplicaGet(a, "records", "1").status, "ANTI-CITIZEN")
	Expect("b: newest status", datanet.ReplicaGet(b, "records", "1").status, "ANTI-CITIZEN")
	Expect("a got b's new row", datanet.ReplicaGet(a, "records", "2").status, "LOYALIST")
	ExpectTrue("in step", datanet.InStep(a, b, "records"))
	Expect("nothing left to bring", datanet.Behind(a, b, "records"), 0)
end)

Test("merging three at once leaves them all in step", function()
	local list = {datanet.NewReplica("R-1"), datanet.NewReplica("R-2"), datanet.NewReplica("R-3")}

	datanet.ReplicaPut(list[1], "d", "x", {v = 1}, 1)
	datanet.ReplicaPut(list[2], "d", "y", {v = 2}, 2)
	datanet.ReplicaPut(list[3], "d", "x", {v = 3}, 3)

	datanet.MergeAll(list)

	for i, r in ipairs(list) do
		Expect("x in " .. i, datanet.ReplicaGet(r, "d", "x").v, 3)
		Expect("y in " .. i, datanet.ReplicaGet(r, "d", "y").v, 2)
	end
end)

Test("a merge copies only the datasets asked for", function()
	local a, b = datanet.NewReplica("R-A"), datanet.NewReplica("R-B")

	datanet.ReplicaPut(a, "revocations", "C-1", {why = "lost"}, 1)
	datanet.ReplicaPut(a, "records", "1", {name = "x"}, 2)
	datanet.MergeInto(b, a, {revocations = true})

	ExpectTrue("revocations came", datanet.ReplicaGet(b, "revocations", "C-1"))
	Expect("records didn't", datanet.ReplicaGet(b, "records", "1"), nil)
end)

Test("merged rows are copies, not shared tables", function()
	local a, b = datanet.NewReplica("R-A"), datanet.NewReplica("R-B")

	datanet.ReplicaPut(a, "d", "k", {v = 1}, 1)
	datanet.MergeInto(b, a)
	datanet.ReplicaPut(a, "d", "k", {v = 2}, 2)
	Expect("b keeps its own", datanet.ReplicaGet(b, "d", "k").v, 1)
end)

Test("a tie on stamp is settled the same way everywhere", function()
	local a, b = datanet.NewReplica("R-A"), datanet.NewReplica("R-B")

	datanet.ReplicaPut(a, "d", "k", {v = "a"}, 5, "R-A")
	datanet.ReplicaPut(b, "d", "k", {v = "b"}, 5, "R-B")
	datanet.MergeAll({a, b})
	Expect("a", datanet.ReplicaGet(a, "d", "k").v, "b")
	Expect("b", datanet.ReplicaGet(b, "d", "k").v, "b")
end)

Test("rows are listed newest first, and trimming drops tombstones then the oldest", function()
	local r = datanet.NewReplica("R-1")

	for i = 1, 6 do
		datanet.ReplicaPut(r, "audit", "e" .. i, {n = i}, i)
	end

	datanet.ReplicaPut(r, "audit", "e2", nil, 7)

	local rows = datanet.ReplicaRows(r, "audit")

	Expect("live rows", #rows, 5)
	Expect("newest first", rows[1].data.n, 6)

	local dropped = datanet.ReplicaTrim(r, "audit", 4)

	Expect("two dropped", dropped, 2)
	Expect("tombstone went", r.sets.audit.rows.e2, nil)
	Expect("oldest went", r.sets.audit.rows.e1, nil)
	Expect("count", datanet.ReplicaCount(r, "audit"), 4)
	Expect("nothing to trim", datanet.ReplicaTrim(r, "audit", 10), 0)
end)

Test("trimming with equal stamps does not break the sort", function()
	local r = datanet.NewReplica("R-1")

	for i = 1, 40 do
		datanet.ReplicaPut(r, "audit", "e" .. i, {n = i}, 1, "R-1")
	end

	Expect("dropped", datanet.ReplicaTrim(r, "audit", 10), 30)
	Expect("left", datanet.ReplicaCount(r, "audit"), 10)
end)
