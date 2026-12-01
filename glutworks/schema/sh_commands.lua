do
	local COMMAND = {}
	COMMAND.arguments = gr.type.text

	function COMMAND:OnRun(client, message)
		if (!client:IsRestricted()) then
			gr.chat.Send(client, "dispatch", message)
		else
			return "@notNow"
		end
	end

	gr.command.Add("Dispatch", COMMAND)
end

do
	local COMMAND = {}
	COMMAND.arguments = gr.type.text

	function COMMAND:OnRun(client, message)
		local character = client:GetCharacter()
		local radios = character:GetInventory():GetItemsByUniqueID("handheld_radio", true)
		local item

		for k, v in ipairs(radios) do
			if (v:GetData("enabled", false)) then
				item = v
				break
			end
		end

		if (item) then
			if (!client:IsRestricted()) then
				gr.chat.Send(client, "radio", message)
				gr.chat.Send(client, "radio_eavesdrop", message)
			else
				return "@notNow"
			end
		elseif (#radios > 0) then
			return "@radioNotOn"
		else
			return "@radioRequired"
		end
	end

	gr.command.Add("Radio", COMMAND)
end

do
	local COMMAND = {}
	-- a string, because a number argument loses the decimal of "100.0"
	COMMAND.arguments = gr.type.string

	function COMMAND:OnRun(client, frequency)
		local value = tonumber(frequency)

		if (value) then
			value = math.Round(value, 1)
		end

		if (!value or value < 100 or value > 999.9) then
			return "@radioInvalidFrequency"
		end

		local character = client:GetCharacter()
		local itemTable = character:GetInventory():HasItem("handheld_radio")

		if (!itemTable) then
			return "@radioRequired"
		end

		frequency = string.format("%.1f", value)

		character:SetData("frequency", frequency)
		itemTable:SetData("frequency", frequency)

		return "@radioFrequencySet", frequency
	end

	gr.command.Add("SetFreq", COMMAND)
end

do
	local COMMAND = {}
	COMMAND.arguments = gr.type.text

	function COMMAND:OnRun(client, message)
		local character = client:GetCharacter()
		local inventory = character:GetInventory()

		if (inventory:HasItem("request_device") or client:IsCombine() or client:Team() == FACTION_ADMIN) then
			if (!client:IsRestricted()) then
				Schema:AddCombineDisplayMessage("@cRequest")
				hook.Run("PlayerCombineRequest", client, message)

				gr.chat.Send(client, "request", message)
				gr.chat.Send(client, "request_eavesdrop", message)
			else
				return "@notNow"
			end
		else
			return "@needRequestDevice"
		end
	end

	gr.command.Add("Request", COMMAND)
end

do
	local COMMAND = {}
	COMMAND.arguments = gr.type.text

	function COMMAND:OnRun(client, message)
		if (!client:IsRestricted()) then
			gr.chat.Send(client, "broadcast", message)
		else
			return "@notNow"
		end
	end

	gr.command.Add("Broadcast", COMMAND)
end

do
	local COMMAND = {}
	COMMAND.adminOnly = true
	COMMAND.arguments = {
		gr.type.character,
		gr.type.text
	}

	function COMMAND:OnRun(client, target, permit)
		local itemTable = gr.item.Get("permit_" .. permit:lower())

		if (itemTable) then
			target:GetInventory():Add(itemTable.uniqueID)
		end
	end

	gr.command.Add("PermitGive", COMMAND)
end

do
	local COMMAND = {}
	COMMAND.adminOnly = true
	COMMAND.arguments = {
		gr.type.character,
		gr.type.text
	}
	COMMAND.syntax = "<string name> <string permit>"

	function COMMAND:OnRun(client, target, permit)
		local inventory = target:GetInventory()
		local itemTable = inventory:HasItem("permit_" .. permit:lower())

		if (itemTable) then
			inventory:Remove(itemTable.id)
		end
	end

	gr.command.Add("PermitTake", COMMAND)
end

do
	local COMMAND = {}
	COMMAND.arguments = gr.type.character

	function COMMAND:OnRun(client, target)
		local targetClient = target:GetPlayer()

		if (!IsValid(targetClient) or !hook.Run("CanPlayerViewData", client, targetClient)) then
			return "@cantViewData"
		end

		netstream.Start(client, "ViewData", targetClient, target:GetData("cid") or false, target:GetData("combineData"))
	end

	gr.command.Add("ViewData", COMMAND)
end

do
	local COMMAND = {}

	function COMMAND:OnRun(client, arguments)
		if (!hook.Run("CanPlayerViewObjectives", client)) then
			return "@noPerm"
		end

		netstream.Start(client, "ViewObjectives", Schema.CombineObjectives)
	end

	gr.command.Add("ViewObjectives", COMMAND)
end

do
	local COMMAND = {}
	COMMAND.arguments = bit.bor(gr.type.string, gr.type.optional)

	function COMMAND:OnRun(client, mode)
		local data = {}
			data.start = client:GetShootPos()
			data.endpos = data.start + client:GetAimVector() * 96
			data.filter = client
		local target = util.TraceLine(data).Entity

		if (IsValid(target) and target:IsPlayer() and target:IsRestricted()) then
			if (!client:IsRestricted()) then
				Schema:SearchPlayer(client, target, mode)
			else
				return "@notNow"
			end
		end
	end

	gr.command.Add("CharSearch", COMMAND)
end
