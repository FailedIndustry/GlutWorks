local PLUGIN = PLUGIN

-- The number is character data ("cid", five digits), which Helix sends only to its owner. Everyone
-- else learns it from this player's net var.
-- TODO: send it only to clients near enough to read the patch.
function PLUGIN:PlayerLoadedCharacter(client, character)
	local number = character:GetData("cid")

	client:SetNetVar("patchNumber", number and tostring(number) or nil)
end

-- A new arrival is numbered at the intake desk (arriving), after their character has loaded.
function PLUGIN:CharacterRegistered(client, character, name, number)
	client:SetNetVar("patchNumber", tostring(number))
end

-- A body keeps the number it wore: a knocked-out player's ragdoll, and the corpse (which may be that
-- same ragdoll), even after the player has gone.
function PLUGIN:OnCharacterFallover(client, entity, bFallenOver)
	if (bFallenOver and IsValid(entity)) then
		entity:SetNetVar("patchNumber", client:GetNetVar("patchNumber"))
	end
end

function PLUGIN:OnPlayerCorpseCreated(client, entity)
	if (IsValid(entity)) then
		entity:SetNetVar("patchNumber", client:GetNetVar("patchNumber"))
	end
end
