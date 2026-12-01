-- Segments: what each device reaches through its links. Pure functions of node IDs and links, so they can be
-- checked away from the game.
ix.datanet = ix.datanet or {}

local datanet = ix.datanet

--- Each node's neighbours: {[id] = {[other] = link}} from a list of links {a = id, b = id, ...}. Links naming a
--- node that isn't in `nodes` (a set of IDs) are left out.
function datanet.Adjacency(nodes, links)
	local adjacency = {}

	for id in pairs(nodes) do
		adjacency[id] = {}
	end

	for _, link in ipairs(links) do
		if (adjacency[link.a] and adjacency[link.b] and link.a != link.b) then
			adjacency[link.a][link.b] = link
			adjacency[link.b][link.a] = link
		end
	end

	return adjacency
end

--- The segments of a set of nodes: returns `segmentOf` ({[id] = segment}) and `members` ({[segment] = sorted
--- list of IDs}). A segment is named by its smallest node ID, so it keeps its name while that node stays in it.
function datanet.ComputeSegments(nodes, links)
	local adjacency = datanet.Adjacency(nodes, links)
	local segmentOf, members = {}, {}
	local ordered = {}

	for id in pairs(nodes) do
		ordered[#ordered + 1] = id
	end

	table.sort(ordered)

	for _, start in ipairs(ordered) do
		if (!segmentOf[start]) then
			local list, queue, head = {}, {start}, 1

			segmentOf[start] = start

			while (queue[head]) do
				local id = queue[head]

				head = head + 1
				list[#list + 1] = id

				for other in pairs(adjacency[id]) do
					if (!segmentOf[other]) then
						segmentOf[other] = start
						queue[#queue + 1] = other
					end
				end
			end

			table.sort(list)
			members[start] = list
		end
	end

	return segmentOf, members
end

--- How many links each node in `start`'s segment is from it: {[id] = hops}.
function datanet.Hops(adjacency, start)
	local hops, queue, head = {[start] = 0}, {start}, 1

	while (queue[head]) do
		local id = queue[head]

		head = head + 1

		for other in pairs(adjacency[id] or {}) do
			if (!hops[other]) then
				hops[other] = hops[id] + 1
				queue[#queue + 1] = other
			end
		end
	end

	return hops
end

--- The nodes whose segment changed between two computations: they joined a segment with different members, left
--- one, or appeared or went. Returns a set {[id] = true}.
function datanet.ChangedNodes(oldSegmentOf, oldMembers, newSegmentOf, newMembers)
	local changed = {}

	local function Signature(members, segmentOf, id)
		local segment = segmentOf[id]

		return segment and table.concat(members[segment], ",") or ""
	end

	for id in pairs(newSegmentOf) do
		if (Signature(oldMembers, oldSegmentOf, id) != Signature(newMembers, newSegmentOf, id)) then
			changed[id] = true
		end
	end

	for id in pairs(oldSegmentOf) do
		if (!newSegmentOf[id]) then
			changed[id] = true
		end
	end

	return changed
end
