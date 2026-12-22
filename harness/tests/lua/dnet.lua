-- Boots the datanet plugin's server side into the stand-in engine: its libraries, every server file its
-- sh_plugin.lua includes, its entities and the items it uses. Returns the world, the plugin and ix.datanet.
local world = require("world")

local ROOT = "ixhl2rp/plugins/datanet/"

local function Exists(path)
	local handle = io.open(path, "r")

	if (handle) then
		handle:close()
		return true
	end
end

PLUGIN = world.NewPlugin("datanet")

for _, lib in ipairs({"sh_datanet", "sh_graph", "sh_grid", "sh_replica", "sh_crypto", "sh_certs"}) do
	if (Exists(ROOT .. "libs/" .. lib .. ".lua")) then
		Load(ROOT .. "libs/" .. lib .. ".lua")
	end
end

-- the files sh_plugin.lua includes, in its order, the server and shared ones only
local plugin = io.open(ROOT .. "sh_plugin.lua"):read("*a")

for name in plugin:gmatch('ix%.util%.Include%("([^"]+)"%)') do
	if (not name:find("^cl_")) then
		Load(ROOT .. name)
	end
end

-- entities: the base first, then the rest
world.LoadEntity(ROOT .. "entities/entities/ix_dnet_device.lua", "ix_dnet_device")

for file in io.popen("ls " .. ROOT .. "entities/entities"):lines() do
	local class = file:match("^(ix_dnet_[%w_]+)%.lua$")

	if (class and class ~= "ix_dnet_device") then
		world.LoadEntity(ROOT .. "entities/entities/" .. file, class)
	end
end

world.DefineItem("cable_spool", {stackLimit = 10})

for _, id in ipairs({"dnet_terminal", "dnet_junction", "dnet_relay", "dnet_hub", "dnet_module", "dnet_stick",
	"dnet_card", "cid", "dnet_toolkit", "dnet_tap", "dnet_jammer"}) do
	world.DefineItem(id, {})
end

hook.Run("DatabaseConnected")

PLUGIN:LoadData()
world.Tick()

local helpers = {}

--- Removes every entity but the players, as a fresh map would have none.
function helpers.Fresh()
	local list = {}

	for i, entity in ipairs(world.entities) do
		list[i] = entity
	end

	for _, entity in ipairs(list) do
		if (not entity:IsPlayer()) then
			entity:Remove()
		end
	end

	world.Tick()
end

--- Presses a key at a console as its operator.
function helpers.Press(client, device, key, value)
	client.ixDatanetKeyWindow = nil
	world.Receive("ixDatanetKey", client, device, key, value or 1)
	world.Tick()
end

--- Types letters at a console, one message per letter.
function helpers.Type(client, device, text)
	for i = 1, #text do
		helpers.Press(client, device, ix.datanet.KEY_CHAR, text:sub(i, i))
	end
end

--- Whether any row of a device's screen holds the text.
function helpers.ScreenHas(device, text)
	ix.datanet.Render(ix.datanet.GetSession(device))

	for _, row in ipairs(ix.datanet.ScreenRows(device)) do
		if (row:find(text, 1, true)) then
			return true
		end
	end

	return false
end

function helpers.Screen(device)
	ix.datanet.Render(ix.datanet.GetSession(device))

	return table.concat(ix.datanet.ScreenRows(device), "\n")
end

--- Moves a list's choice down until the chosen row (the one marked "> ") holds the text. Returns whether it found it.
function helpers.SelectRow(client, device, text)
	for _ = 1, 30 do
		ix.datanet.Render(ix.datanet.GetSession(device))

		for _, row in ipairs(ix.datanet.ScreenRows(device)) do
			if (row:find("> ", 1, true) and row:find(text, 1, true)) then
				return true
			end
		end

		helpers.Press(client, device, ix.datanet.KEY_DOWN)
	end

	return false
end

--- Chooses an option on a device, as the hold-Use menu sends it.
function helpers.Choose(client, entity, data)
	hook.Run("PlayerInteractEntity", client, entity, "option", data)
	world.Tick()
end

--- Gives a player an item and returns it.
function helpers.Give(client, uniqueID, data)
	local inventory = client:GetCharacter():GetInventory()

	inventory:Add(uniqueID, 1, data)

	local list = inventory:GetItemsByUniqueID(uniqueID)

	return list[#list]
end

return {world, PLUGIN, ix.datanet, helpers}
