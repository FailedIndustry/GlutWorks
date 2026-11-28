return {
	setup = function(client)
		local character = client:GetCharacter()
		local before = table.Copy(character:GetData("wounds", {}))
		ix.body.SetWound(client, "arms", "cut", 85)
		ix.body.SetWound(client, "legs", "gunshot", 50)
		ix.body.SetWound(client, "chest", "cut", 65)
		ix.body.TreatWound(client, "chest")
		return function()
			character:SetData("wounds", before)
			if IsValid(client) then ix.body.SyncWounds(client) end
		end
	end,
	steps = {
		"Tap Tab to raise the datapad, press B for Body, and select the arms. Watch the open cut bead.",
		"Select the legs to see a pulsing gunshot, then inspect the chest to compare a dressed cut. Press Tab to lower the datapad, then /Tour next to finish and restore the wounds."
	}
}
