
util.AddNetworkString("grAreaSync")
util.AddNetworkString("grAreaAdd")
util.AddNetworkString("grAreaRemove")
util.AddNetworkString("grAreaChanged")

util.AddNetworkString("grAreaEditStart")
util.AddNetworkString("grAreaEditEnd")

gr.log.AddType("areaAdd", function(client, name)
	return string.format("%s has added area \"%s\".", client:Name(), tostring(name))
end)

gr.log.AddType("areaRemove", function(client, name)
	return string.format("%s has removed area \"%s\".", client:Name(), tostring(name))
end)

local function SortVector(first, second)
	return Vector(math.min(first.x, second.x), math.min(first.y, second.y), math.min(first.z, second.z)),
		Vector(math.max(first.x, second.x), math.max(first.y, second.y), math.max(first.z, second.z))
end

function gr.area.Create(name, type, startPosition, endPosition, bNoReplicate, properties)
	local min, max = SortVector(startPosition, endPosition)

	gr.area.stored[name] = {
		type = type or "area",
		startPosition = min,
		endPosition = max,
		bNoReplicate = bNoReplicate,
		properties = properties
	}

	-- network to clients if needed
	if (!bNoReplicate) then
		net.Start("grAreaAdd")
			net.WriteString(name)
			net.WriteString(type)
			net.WriteVector(startPosition)
			net.WriteVector(endPosition)
			net.WriteTable(properties)
		net.Broadcast()
	end
end

function gr.area.Remove(name, bNoReplicate)
	gr.area.stored[name] = nil

	-- network to clients if needed
	if (!bNoReplicate) then
		net.Start("grAreaRemove")
			net.WriteString(name)
		net.Broadcast()
	end
end
