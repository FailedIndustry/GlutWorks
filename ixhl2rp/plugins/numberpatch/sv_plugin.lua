local PLUGIN = PLUGIN

-- The number is character data ("cid", five digits), which Helix sends only to its owner. Everyone
-- else learns it from the net var "patchNumber" on the player and on every body made from them.
function PLUGIN:PlayerLoadedCharacter(client, character)
	local number = character:GetData("cid")

	client:SetNetVar("patchNumber", number and tostring(number) or nil)
end

-- A new arrival is numbered at the intake desk (arriving), after their character has loaded.
function PLUGIN:CharacterRegistered(client, character, name, number)
	client:SetNetVar("patchNumber", tostring(number))
end

-- Every body made from a player keeps the number they wore: knocked out, a corpse, asleep.
function PLUGIN:OnPlayerRagdollCreated(client, ragdoll)
	local number = client:GetNetVar("patchNumber")

	if (number) then
		ragdoll:SetNetVar("patchNumber", number)
	end
end
