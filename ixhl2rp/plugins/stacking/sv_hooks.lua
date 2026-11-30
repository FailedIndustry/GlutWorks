local PLUGIN = PLUGIN

util.AddNetworkString("grStackSplit")

-- The shortest time between two split answers from one player. Each answer names its stack, so two prompts open
-- at once both work; this only stops a client from flooding new instances.
PLUGIN.splitInterval = 0.25

-- Returns nothing unless the player holds too little to sell, so other plugins still decide whether the trade
-- happens.
function PLUGIN:CanPlayerTradeWithVendor(client, vendor, uniqueID, bSelling)
	if (gr.stack.IsStackable(uniqueID)) then
		local result, amount = gr.stack.PrepareVendorTrade(client, vendor, uniqueID, bSelling)

		if (result == false) then
			client:NotifyLocalized("stackVendorTooLittle", gr.stack.Format(uniqueID, amount))

			return false
		end
	end
end

function PLUGIN:CharacterVendorTraded()
	gr.stack.EndVendorTrade()
end

-- The answer to the Split prompt the client opens from the item menu: the stack's instance ID and the typed text.
net.Receive("grStackSplit", function(length, client)
	if ((client.grStackSplitNext or 0) > CurTime()) then
		return
	end

	client.grStackSplitNext = CurTime() + PLUGIN.splitInterval

	local itemID = net.ReadUInt(32)
	local text = net.ReadString()
	local item = ix.item.instances[itemID]

	if (!item or !gr.stack.IsStackable(item)) then
		return client:NotifyLocalized("stackInvalid")
	end

	-- The same gate Helix applies to every item action (tied, ragdolled, dead, and other plugins' rules).
	if (!gr.item.CanInteract(client, "split", itemID, {})) then
		return
	end

	if (#text > 32) then
		return client:NotifyLocalized("stackSplitInvalid")
	end

	local bSuccess, reason, argument = gr.stack.Split(client, item, text)

	if (!bSuccess) then
		client:NotifyLocalized(reason, argument)
	end
end)
