
PLUGIN.name = "Save Items"
PLUGIN.author = "Chessnut"
PLUGIN.description = "Saves items that were dropped."

--[[
	function PLUGIN:OnSavedItemLoaded(items)
		for k, v in ipairs(items) do
			-- do something
		end
	end

	function PLUGIN:ShouldDeleteSavedItems()
		return true
	end
]]--

-- as title says.

if (CLIENT) then return end

-- An item lies in the world when its row in ix_items says inventory 0. ix_world_items only says where, so the place of
-- one that has been picked up can stay: it brings nothing back, and dropping the item again replaces it.

local entered = {} -- item entities spawned this tick

-- Writes where these item entities lie, in one statement, leaving out any the table already has right.
local function SavePlaces(entities)
	local map, rows = mysql:Escape(game.GetMap()), {}

	for _, v in ipairs(entities) do
		if (IsValid(v) and v.ixItemID and !v.bTemporary and !v:IsMarkedForDeletion()) then
			local physicsObject = v:GetPhysicsObject()
			local bMovable = !IsValid(physicsObject) or physicsObject:IsMoveable()
			local row = string.format("(%d, '%s', '%s', '%s', %d)", v.ixItemID, map,
				tostring(v:GetPos()), tostring(v:GetAngles()), bMovable and 1 or 0)

			if (v.ixPlaceRow != row) then
				v.ixPlaceRow = row
				rows[#rows + 1] = row
			end
		end
	end

	if (#rows > 0) then
		mysql:RawQuery("REPLACE INTO ix_world_items (item_id, map, position, angles, movable) VALUES " ..
			table.concat(rows, ", "))
	end
end

function PLUGIN:OnItemSpawned(entity)
	entered[#entered + 1] = entity

	ix.data.SaveSoon("items in the world", function()
		local entities = entered
		entered = {}
		SavePlaces(entities)
	end)
end

-- A map cleanup removes every item from the map, and LoadData puts them back after it.
function PLUGIN:PreCleanupMap()
	for _, v in ipairs(ents.FindByClass("ix_item")) do
		if (!v.bTemporary and !v:IsMarkedForDeletion()) then
			v.ixIsSafe = true
		end
	end
end

-- Every 600 seconds and on a clean stop: the places physics has changed since.
function PLUGIN:SaveData()
	SavePlaces(ents.FindByClass("ix_item"))
end

function PLUGIN:LoadData()
	-- Until 2026-12 the places were a list in a file, {item ID, position, angles, movable} each: moved to the table once.
	for _, v in ipairs(self:GetData()) do
		local query = mysql:InsertIgnore("ix_world_items")
			query:Insert("item_id", v[1])
			query:Insert("map", game.GetMap())
			query:Insert("position", v[2])
			query:Insert("angles", v[3])
			query:Insert("movable", v[4] == false and 0 or 1)
		query:Execute()
	end

	mysql:RawQuery("DELETE FROM ix_world_items WHERE item_id NOT IN (SELECT item_id FROM ix_items WHERE inventory_id = 0)")
	mysql:RawQuery(string.format("SELECT ix_items.item_id, unique_id, data, position, angles, movable " ..
		"FROM ix_world_items JOIN ix_items ON ix_items.item_id = ix_world_items.item_id " ..
		"WHERE map = '%s' AND inventory_id = 0", mysql:Escape(game.GetMap())), function(result)
		ix.data.Delete(self.uniqueID)

		if (!istable(result) or #result == 0) then
			return
		end

		if (hook.Run("ShouldDeleteSavedItems") == true) then
			-- don't spawn saved item and just delete them.
			local idRange = {}

			for _, v in ipairs(result) do
				idRange[#idRange + 1] = v.item_id
			end

			for _, name in ipairs({"ix_items", "ix_world_items"}) do
				local query = mysql:Delete(name)
					query:WhereIn("item_id", idRange)
				query:Execute()
			end

			print("Server Deleted Server Items (does not includes Logical Items)")
			return
		end

		local loadedItems = {}
		local bagInventories = {}

		for _, v in ipairs(result) do
			local itemID = tonumber(v.item_id)
			local uniqueID = v.unique_id

			if (ix.item.list[uniqueID]) then
				local item = ix.item.New(uniqueID, itemID)
				item.data = util.JSONToTable(v.data or "[]") or {}
				item.invID = 0

				local physicsObject = item:Spawn(Vector(v.position), Angle(v.angles)):GetPhysicsObject()

				if (IsValid(physicsObject)) then
					physicsObject:EnableMotion(tobool(v.movable))
				end

				loadedItems[#loadedItems + 1] = item

				if (item.isBag) then
					local invType = ix.item.inventoryTypes[uniqueID]
					bagInventories[item:GetData("id")] = {invType.w, invType.h}
				end
			end
		end

		-- we need to manually restore bag inventories in the world since they don't have a current owner
		-- that it can automatically restore along with the character when it's loaded
		if (!table.IsEmpty(bagInventories)) then
			ix.inventory.Restore(bagInventories)
		end

		hook.Run("OnSavedItemLoaded", loadedItems) -- when you have something in the dropped item.
	end)
end
