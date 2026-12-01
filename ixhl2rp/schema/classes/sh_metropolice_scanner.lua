CLASS.name = "Metropolice Scanner"
CLASS.description = "A metropolice scanner, it utilises Combine technology."
CLASS.faction = FACTION_MPF

function CLASS:CanSwitchTo(client)
	return Schema:IsCombineRank(client:Name(), "SCN") or Schema:IsCombineRank(client:Name(), "SHIELD")
end

function CLASS:OnSpawn(client)
	if (IsValid(client.grScanner) and !client.grScanner.bPendingRemove) then
		client.grScanner.position = client:GetPos()
		client.grScanner.bPendingRemove = true
		client.grScanner:Remove()
	else
		Schema:CreateScanner(client, Schema:IsCombineRank(client:Name(), "SHIELD") and "npc_clawscanner" or nil)
	end
end

function CLASS:OnLeave(client)
	if (IsValid(client.grScanner)) then
		local data = {}
			data.start = client.grScanner:GetPos()
			data.endpos = data.start - Vector(0, 0, 1024)
			data.filter = {client, client.grScanner}
		local position = util.TraceLine(data).HitPos

		client.grScanner.position = position
		client.grScanner:Remove()
	end
end

CLASS_MPS = CLASS.index
