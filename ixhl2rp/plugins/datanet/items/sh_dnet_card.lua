-- A card anyone can make: blank until an issuing device writes a certificate onto it. Its data holds that
-- certificate (`cert`), the chain of keys above it (`chain`), its PIN's hash, wrong tries and whether it's held.
ITEM.name = "Keycard"
ITEM.description = "A plastic card with a chip in one corner."
ITEM.model = Model("models/gibs/metal_gib4.mdl")
ITEM.width = 1
ITEM.height = 1
ITEM.price = 15
ITEM.category = "Devices"
ITEM.noBusiness = true

function ITEM:GetDescription()
	local cert = self:GetData("cert")

	if (!istable(cert)) then
		return self.description .. " Nothing is written on it."
	end

	local sub = cert.sub or {}

	return string.format("%s It is printed %s%s, %s, and its chip reads %s.", self.description,
		sub.name or "?", (sub.number and sub.number != "") and (" #" .. sub.number) or "", cert.tierName or "", cert.serial or "?")
end
