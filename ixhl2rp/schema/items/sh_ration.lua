
ITEM.name = "Ration"
ITEM.model = Model("models/weapons/w_package.mdl")
ITEM.description = "A shrink-wrapped packet containing some food."
ITEM.items = {"supplements", "water"}

ITEM.functions.Open = {
	OnRun = function(itemTable)
		local client = itemTable.player
		local character = client:GetCharacter()

		for k, v in ipairs(itemTable.items) do
			if (!character:GetInventory():Add(v)) then
				ix.item.Spawn(v, client)
			end
		end

		-- No tokens are minted here any more (cityeconomy): a ration is only its food. The
		-- rationTokens config stays in schema/sh_configs.lua, unused for now; the ration
		-- station will hand out physical tokens from a stocked float instead.
		client:EmitSound("ambient/fire/mtov_flame2.wav", 75, math.random(160, 180), 0.35)
	end
}
