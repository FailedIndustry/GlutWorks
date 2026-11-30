
ITEM.name = "Ration"
ITEM.model = Model("models/weapons/w_package.mdl")
ITEM.description = "A shrink-wrapped packet containing some food."
ITEM.items = {"supplements", "water"}

-- A ration dispensed by a stocked station (cityeconomy) carries what was taken out of that
-- station's stock in its data: `contents`, a list of {uniqueID, amount}, and `tokens`, how many
-- physical token items from the station's float are wrapped in it. Opening grants exactly that,
-- and mints nothing. A ration without that data (spawned by staff, or from before stocked
-- stations) gives the food below and no tokens.
ITEM.functions.Open = {
	OnRun = function(itemTable)
		local client = itemTable.player
		local character = client:GetCharacter()
		local inventory = character:GetInventory()

		local contents = itemTable:GetData("contents")
		local tokens = itemTable:GetData("tokens")

		if (istable(contents)) then
			for _, entry in ipairs(contents) do
				local uniqueID = istable(entry) and (entry.uniqueID or entry[1])
				local amount = math.floor(tonumber(istable(entry) and (entry.amount or entry[2])) or 0)

				if (!isstring(uniqueID) or !ix.item.list[uniqueID] or amount <= 0) then
					continue
				end

				if (gr.stack and gr.stack.IsStackable(uniqueID)) then
					gr.stack.GiveOrDrop(client, uniqueID, amount)
				else
					for _ = 1, amount do
						if (!inventory:Add(uniqueID)) then
							ix.item.Spawn(uniqueID, client)
						end
					end
				end
			end

			tokens = math.max(math.floor(tonumber(tokens) or 0), 0)

			if (tokens > 0 and gr.stack) then
				gr.stack.GiveOrDrop(client, "token", tokens)
			end
		else
			for _, v in ipairs(itemTable.items) do
				if (!inventory:Add(v)) then
					ix.item.Spawn(v, client)
				end
			end
		end

		client:EmitSound("ambient/fire/mtov_flame2.wav", 75, math.random(160, 180), 0.35)
	end
}
