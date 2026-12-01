
if (SERVER) then
	util.AddNetworkString("grBusinessBuy")
	util.AddNetworkString("grBusinessResponse")
	util.AddNetworkString("grShipmentUse")
	util.AddNetworkString("grShipmentOpen")
	util.AddNetworkString("grShipmentClose")

	net.Receive("grBusinessBuy", function(length, client)
		if (client.grNextBusiness and client.grNextBusiness > CurTime()) then
			client:NotifyLocalized("businessTooFast")
			return
		end

		local char = client:GetCharacter()

		if (!char) then
			return
		end

		local indicies = net.ReadUInt(8)
		local items = {}

		for _ = 1, indicies do
			items[net.ReadString()] = net.ReadUInt(8)
		end

		if (table.IsEmpty(items)) then
			return
		end

		local cost = 0

		for k, v in pairs(items) do
			local itemTable = gr.item.list[k]

			if (itemTable and hook.Run("CanPlayerUseBusiness", client, k) != false) then
				local amount = math.Clamp(tonumber(v) or 0, 0, 10)
				items[k] = amount

				if (amount == 0) then
					items[k] = nil
				else
					cost = cost + (amount * (itemTable.price or 0))
				end
			else
				items[k] = nil
			end
		end

		if (table.IsEmpty(items)) then
			return
		end

		if (char:HasMoney(cost)) then
			char:TakeMoney(cost)

			local entity = ents.Create("gr_shipment")
			entity:Spawn()
			entity:SetPos(client:GetItemDropPos(entity))
			entity:SetItems(items)
			entity:SetNetVar("owner", char:GetID())

			local shipments = char:GetVar("charEnts") or {}
			table.insert(shipments, entity)
			char:SetVar("charEnts", shipments, true)

			net.Start("grBusinessResponse")
			net.Send(client)

			hook.Run("CreateShipment", client, entity)

			client.grNextBusiness = CurTime() + 0.5
		end
	end)

	net.Receive("grShipmentUse", function(length, client)
		local uniqueID = net.ReadString()
		local drop = net.ReadBool()

		local entity = client.grShipment
		local itemTable = gr.item.list[uniqueID]

		if (itemTable and IsValid(entity)) then
			if (entity:GetPos():Distance(client:GetPos()) > 128) then
				client.grShipment = nil

				return
			end

			local amount = entity.items[uniqueID]

			if (amount and amount > 0) then
				if (entity.items[uniqueID] <= 0) then
					entity.items[uniqueID] = nil
				end

				if (drop) then
					gr.item.Spawn(uniqueID, entity:GetPos() + Vector(0, 0, 16), function(item, itemEntity)
						if (IsValid(client)) then
							itemEntity.grSteamID = client:SteamID()
							itemEntity.grCharID = client:GetCharacter():GetID()
						end
					end)
				else
					local status, _ = client:GetCharacter():GetInventory():Add(uniqueID)

					if (!status) then
						return client:NotifyLocalized("noFit")
					end
				end

				hook.Run("ShipmentItemTaken", client, uniqueID, amount)

				entity.items[uniqueID] = entity.items[uniqueID] - 1

				if (entity:GetItemCount() < 1) then
					entity:GibBreakServer(Vector(0, 0, 0.5))
					entity:Remove()
				end
			end
		end
	end)

	net.Receive("grShipmentClose", function(length, client)
		local entity = client.grShipment

		if (IsValid(entity)) then
			entity.grInteractionDirty = false
			client.grShipment = nil
		end
	end)
else
	net.Receive("grShipmentOpen", function()
		local entity = net.ReadEntity()
		local items = net.ReadTable()

		gr.gui.shipment = vgui.Create("grShipment")
		gr.gui.shipment:SetItems(entity, items)
	end)
end
