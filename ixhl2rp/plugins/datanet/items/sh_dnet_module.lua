-- A data module: fitted to a device, it keeps that device's own copy of the data it needs, so the device can answer
-- without a network. Its data `replica` names the replica it holds.
ITEM.name = "Data Module"
ITEM.description = "A sealed cartridge of memory, made to be screwed in behind a device's panel."
ITEM.model = Model("models/items/combine_rifle_cartridge01.mdl")
ITEM.width = 1
ITEM.height = 1
ITEM.price = 90
ITEM.category = "Devices"
ITEM.noBusiness = true

function ITEM:GetDescription()
	local id = self:GetData("replica")

	return self.description .. (id and (" Its label reads " .. id .. ".") or " Its label is blank.")
end
