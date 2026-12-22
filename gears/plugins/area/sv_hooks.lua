
function PLUGIN:LoadData()
	hook.Run("SetupAreaProperties")
	gr.area.stored = self:GetData() or {}

	timer.Create("grAreaThink", gr.config.Get("areaTickTime"), 0, function()
		self:AreaThink()
	end)
end

function PLUGIN:SaveData()
	self:SetData(gr.area.stored)
end

function PLUGIN:PlayerInitialSpawn(client)
	timer.Simple(1, function()
		if (IsValid(client)) then
			local json = util.TableToJSON(gr.area.stored)
			local compressed = util.Compress(json)
			local length = compressed:len()

			net.Start("grAreaSync")
				net.WriteUInt(length, 32)
				net.WriteData(compressed, length)
			net.Send(client)
		end
	end)
end

function PLUGIN:PlayerLoadedCharacter(client)
	client.grArea = ""
	client.grInArea = nil
end

function PLUGIN:PlayerSpawn(client)
	client.grArea = ""
	client.grInArea = nil
end

function PLUGIN:AreaThink()
	for _, client in player.Iterator() do
		local character = client:GetCharacter()

		if (!client:Alive() or !character) then
			continue
		end

		local overlappingBoxes = {}
		local position = client:GetPos() + client:OBBCenter()

		for id, info in pairs(gr.area.stored) do
			if (position:WithinAABox(info.startPosition, info.endPosition)) then
				overlappingBoxes[#overlappingBoxes + 1] = id
			end
		end

		if (#overlappingBoxes > 0) then
			local oldID = client:GetArea()
			local id = overlappingBoxes[1]

			if (oldID != id) then
				hook.Run("OnPlayerAreaChanged", client, client.grArea, id)
				client.grArea = id
			end

			client.grInArea = true
		else
			client.grInArea = false
		end
	end
end

function PLUGIN:OnPlayerAreaChanged(client, oldID, newID)
	net.Start("grAreaChanged")
		net.WriteString(oldID)
		net.WriteString(newID)
	net.Send(client)
end

net.Receive("grAreaAdd", function(length, client)
	if (!client:Alive() or !CAMI.PlayerHasAccess(client, "Helix - AreaEdit", nil)) then
		return
	end

	local id = net.ReadString()
	local type = net.ReadString()
	local startPosition, endPosition = net.ReadVector(), net.ReadVector()
	local properties = net.ReadTable()

	if (!gr.area.types[type]) then
		client:NotifyLocalized("areaInvalidType")
		return
	end

	if (gr.area.stored[id]) then
		client:NotifyLocalized("areaAlreadyExists")
		return
	end

	for k, v in pairs(properties) do
		if (!isstring(k) or !gr.area.properties[k]) then
			continue
		end

		properties[k] = gr.util.SanitizeType(gr.area.properties[k].type, v)
	end

	gr.area.Create(id, type, startPosition, endPosition, nil, properties)
	gr.log.Add(client, "areaAdd", id)
end)

net.Receive("grAreaRemove", function(length, client)
	if (!client:Alive() or !CAMI.PlayerHasAccess(client, "Helix - AreaEdit", nil)) then
		return
	end

	local id = net.ReadString()

	if (!gr.area.stored[id]) then
		client:NotifyLocalized("areaDoesntExist")
		return
	end

	gr.area.Remove(id)
	gr.log.Add(client, "areaRemove", id)
end)
