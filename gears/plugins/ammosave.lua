
local PLUGIN = PLUGIN

PLUGIN.name = "Ammo Saver"
PLUGIN.author = "Black Tea"
PLUGIN.description = "Saves the ammo of a character."
PLUGIN.ammoList = {}

gr.ammo = gr.ammo or {}

function gr.ammo.Register(name)
	name = name:lower()

	if (!table.HasValue(PLUGIN.ammoList, name)) then
		PLUGIN.ammoList[#PLUGIN.ammoList + 1] = name
	end
end

-- Register Default HL2 Ammunition.
gr.ammo.Register("ar2")
gr.ammo.Register("pistol")
gr.ammo.Register("357")
gr.ammo.Register("smg1")
gr.ammo.Register("xbowbolt")
gr.ammo.Register("buckshot")
gr.ammo.Register("rpg_round")
gr.ammo.Register("smg1_grenade")
gr.ammo.Register("grenade")
gr.ammo.Register("ar2altfire")
gr.ammo.Register("slam")

-- Register Cut HL2 Ammunition.
gr.ammo.Register("alyxgun")
gr.ammo.Register("sniperround")
gr.ammo.Register("sniperpenetratedround")
gr.ammo.Register("thumper")
gr.ammo.Register("gravity")
gr.ammo.Register("battery")
gr.ammo.Register("gaussenergy")
gr.ammo.Register("combinecannon")
gr.ammo.Register("airboatgun")
gr.ammo.Register("striderminigun")
gr.ammo.Register("helicoptergun")

-- Called right before the character has its information save.
function PLUGIN:CharacterPreSave(character)
	-- Get the player from the character.
	local client = character:GetPlayer()

	-- Check to see if we can get the player's ammo.
	if (IsValid(client)) then
		local ammoTable = {}

		for _, v in ipairs(self.ammoList) do
			local ammo = client:GetAmmoCount(v)

			if (ammo > 0) then
				ammoTable[v] = ammo
			end
		end

		character:SetData("ammo", ammoTable)
	end
end

-- Called after the player's loadout has been set.
function PLUGIN:PlayerLoadedCharacter(client)
	timer.Simple(0.25, function()
		if (!IsValid(client)) then
			return
		end

		-- Get the saved ammo table from the character data.
		local character = client:GetCharacter()

		if (!character) then
			return
		end

		local ammoTable = character:GetData("ammo")

		-- Check if the ammotable is exists.
		if (ammoTable) then
			for k, v in pairs(ammoTable) do
				client:SetAmmo(v, tostring(k))
			end
		end
	end)
end
