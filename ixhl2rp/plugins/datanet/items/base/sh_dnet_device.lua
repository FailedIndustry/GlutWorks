-- A datanet device packed into something you carry. Its data `dnet` is the device's whole state, node ID
-- included, so Place puts back the same node: an unbolted terminal keeps whatever it held.
ITEM.name = "Device"
ITEM.description = "A piece of network hardware."
ITEM.model = Model("models/props_lab/powerbox02d.mdl")
ITEM.width = 2
ITEM.height = 2
ITEM.price = 120
ITEM.category = "Devices"
ITEM.noBusiness = true

function ITEM:GetDescription()
	local state = self:GetData("dnet")
	local description = self.description

	if (istable(state) and state.id) then
		description = description .. " A plate on it reads " .. state.id .. "."
	end

	return description
end

ITEM.functions.place = {
	name = "Place",
	icon = "icon16/arrow_down.png",
	OnRun = function(item)
		local client = item.player
		local entity, message = ix.datanet.PlaceFromItem(client, item)

		if (!IsValid(entity)) then
			client:Notify(message)
			return false
		end

		-- returning nothing lets Helix remove the item: it now stands in the world
	end,
	OnCanRun = function(item)
		return !IsValid(item.entity)
	end
}
