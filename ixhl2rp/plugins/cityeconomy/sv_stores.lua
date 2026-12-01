local PLUGIN = PLUGIN

-- The city's stores on the datanet: every safe, ration station and depot pad that reaches a hub writes what it holds
-- to the `stores` dataset once a minute, so a terminal can see the city's reserves, what a station has left and
-- what's waiting to ship, from wherever the network reaches, and a machine cut off from it goes quiet.

function PLUGIN:InitializedPlugins()
	local datanet = ix.datanet

	if (!datanet or !datanet.RegisterDataset) then
		return
	end

	datanet.RegisterDataset("stores", {
		title = "CITY STORES",
		columns = {"kind", "place", "holds", "time"},
		read = "econ.read", write = "econ.report",
	})

	local DIM, ALERT = datanet.STYLE_DIM, datanet.STYLE_ALERT
	local TOP, BOTTOM = datanet.TOP, datanet.BOTTOM

	local function Items(session)
		local replica = datanet.View(session.device, "stores")
		local items = {}

		for _, row in ipairs(replica and datanet.ReplicaRows(replica, "stores") or {}) do
			local age = os.time() - (tonumber(row.data.time) or 0)

			items[#items + 1] = {
				text = datanet.Columns({row.key, 7}, {row.data.kind or "", 7}, {row.data.place or "", 14},
					{row.data.holds or "", 18}, {datanet.FormatAge(age), 8}),
				style = age > 300 and ALERT or nil,
				bInert = true,
			}
		end

		return items
	end

	datanet.RegisterPage("stores", {
		Draw = function(session, state, screen)
			local items = Items(session)

			datanet.Title(screen, "CITY STORES", (datanet.SourceLine(session.device, "stores")))
			screen:Text(4, TOP + 1, datanet.Columns({"NODE", 7}, {"KIND", 7}, {"PLACE", 14}, {"HOLDS", 18}, {"HEARD", 8}), DIM)

			if (#items == 0) then
				screen:Text(4, TOP + 3, "NO MACHINE HAS REPORTED HERE.", DIM)
			end

			state.sel = state.top
			datanet.DrawList(screen, state, items, TOP + 2, BOTTOM - TOP - 1)
			datanet.Hints(screen, "[UP/DOWN] SCROLL  [BKSP] BACK")
		end,
		Key = function(session, state, key)
			if (key == datanet.KEY_BACK) then
				datanet.Pop(session)
			elseif (key == datanet.KEY_DOWN) then
				state.top = (state.top or 1) + 1
			elseif (key == datanet.KEY_UP) then
				state.top = math.max(1, (state.top or 1) - 1)
			end
		end,
	})

	datanet.RegisterApp({
		id = "stores",
		name = "CITY STORES",
		order = 50,
		scope = "econ.read",
		Open = function(session)
			datanet.Push(session, "stores")
		end,
	})
end

--- What a machine holds, in a few words for a screen.
function PLUGIN:DescribeStore(entity)
	local class = entity:GetClass()

	if (class == "ix_city_safe") then
		local inventory = entity:GetInventory()

		return "SAFE", (inventory and math.floor(ix.stack.Count(inventory, "token")) or 0) .. " TOKENS"
	elseif (class == "ix_rationdispenser") then
		local inventory = entity:GetInventory()
		local count = 0

		for _, item in pairs(inventory and inventory:GetItems() or {}) do
			count = count + (ix.stack and ix.stack.GetQuantity and ix.stack.GetQuantity(item) or 1)
		end

		return "RATION", (entity:GetEnabled() and "ON, " or "OFF, ") .. count .. " IN STOCK"
	elseif (class == "ix_depot_pad") then
		return "DEPOT", #(entity.ixImportQueue or {}) .. " IMPORTS WAITING"
	end
end

timer.Create("ixCityStores", 60, 0, function()
	local datanet = ix.datanet

	if (!datanet or !datanet.Write or !datanet.datasets.stores) then
		return
	end

	for _, class in ipairs({"ix_city_safe", "ix_rationdispenser", "ix_depot_pad"}) do
		for _, entity in ipairs(ents.FindByClass(class)) do
			-- only through a hub: a machine on its module alone has no one to report to
			if (entity.dnet and #datanet.HubsFor(entity) > 0) then
				local kind, holds = PLUGIN:DescribeStore(entity)

				datanet.Write(entity, "stores", datanet.NodeID(entity), {kind = kind, place = datanet.Place(entity),
					holds = holds, time = os.time()})
			end
		end
	end
end)
