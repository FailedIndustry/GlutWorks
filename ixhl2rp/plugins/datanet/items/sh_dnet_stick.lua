-- A data stick: a copy of some data in someone's pocket. Its data `replica` names the replica it holds.
ITEM.name = "Data Stick"
ITEM.description = "A thumb-sized stick of memory with a worn connector."
ITEM.model = Model("models/gibs/shield_scanner_gib1.mdl")
ITEM.width = 1
ITEM.height = 1
ITEM.price = 40
ITEM.category = "Devices"
ITEM.noBusiness = true

function ITEM:GetDescription()
	local id = self:GetData("replica")

	return self.description .. (id and (" Someone has scratched " .. id .. " into it.") or "")
end
