
ITEM.name = "Bandage"
ITEM.model = Model("models/props_wasteland/prison_toiletchunk01f.mdl")
ITEM.description = "A small roll of hand-made gauze."
ITEM.category = "Medical"
ITEM.price = 18

ITEM.functions.Apply = {
	sound = "items/medshot4.wav",
	OnRun = function(itemTable, data)
		local client = itemTable.player

		if (gr.body and gr.config.Get("bodyWoundsEnabled", true) and gr.body.HasOpenWound(client)) then
			local region = istable(data) and isstring(data.region) and gr.body.IsRegion(data.region) and data.region or nil

			gr.body.StartTreatWound(client, itemTable, region)
			return false
		end

		client:SetHealth(math.min(client:Health() + 20, client:GetMaxHealth()))
	end
}
