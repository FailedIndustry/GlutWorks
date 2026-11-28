local PLUGIN = PLUGIN

-- The number is character data ("cid", five digits), which Helix sends only to its owner. Everyone
-- else learns it from this player's net var.
-- TODO: send it only to clients near enough to read the patch.
function PLUGIN:PlayerLoadedCharacter(client, character)
	local number = character:GetData("cid")

	client:SetNetVar("patchNumber", number and tostring(number) or nil)
end
