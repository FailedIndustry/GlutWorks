
--- Helper library for creating/setting config options.
-- @module gr.config

gr.config = gr.config or {}
gr.config.stored = gr.config.stored or {}

if (SERVER) then
	util.AddNetworkString("grConfigList")
	util.AddNetworkString("grConfigSet")
	util.AddNetworkString("grConfigRequestUnloadedList")
	util.AddNetworkString("grConfigUnloadedList")
	util.AddNetworkString("grConfigPluginToggle")

	-- A server set up while the engine was called Helix keeps its settings in gamemodes/helix/helix.yml, which git
	-- leaves behind when the folder is renamed, being ignored. It is read until it is moved.
	gr.config.server = gr.yaml.Read("gamemodes/gears/gears.yml")

	if (!gr.config.server) then
		gr.config.server = gr.yaml.Read("gamemodes/helix/helix.yml")

		if (gr.config.server) then
			MsgC(Color(255, 200, 0), "[Gears] reading the settings from gamemodes/helix/helix.yml: " ..
				"move it to gamemodes/gears/gears.yml\n")
		end
	end

	gr.config.server = gr.config.server or {}
end

CAMI.RegisterPrivilege({
	Name = "Helix - Manage Config",
	MinAccess = "superadmin"
})

--- Creates a config option with the given information.
-- @realm shared
-- @string key Unique ID of the config
-- @param value Default value that this config will have
-- @string description Description of the config
-- @func[opt=nil] callback Function to call when config is changed
-- @tab[opt=nil] data Additional settings for this config option
-- @bool[opt=false] bNoNetworking Whether or not to prevent networking the config
-- @bool[opt=false] bSchemaOnly Whether or not the config is for the schema only
function gr.config.Add(key, value, description, callback, data, bNoNetworking, bSchemaOnly)
	data = istable(data) and data or {}

	local oldConfig = gr.config.stored[key]
	local type = data.type or gr.util.GetTypeFromValue(value)

	if (!type) then
		ErrorNoHalt("attempted to add config with invalid type\n")
		return
	end

	local default = value
	data.type = nil

	-- using explicit nil comparisons so we don't get caught by a config's value being `false`
	if (oldConfig != nil) then
		if (oldConfig.value != nil) then
			value = oldConfig.value
		end

		if (oldConfig.default != nil) then
			default = oldConfig.default
		end
	end

	gr.config.stored[key] = {
		type = type,
		data = data,
		value = value,
		default = default,
		description = description,
		bNoNetworking = bNoNetworking,
		global = !bSchemaOnly,
		callback = callback,
		hidden = data.hidden or nil
	}
end

--- Sets the default value for a config option.
-- @realm shared
-- @string key Unique ID of the config
-- @param value Default value for the config option
function gr.config.SetDefault(key, value)
	local config = gr.config.stored[key]

	if (config) then
		config.default = value
	else
		-- set up dummy config if we're setting default of config that doesn't exist yet (i.e schema setting framework default)
		gr.config.stored[key] = {
			value = value,
			default = value
		}
	end
end

function gr.config.ForceSet(key, value, noSave)
	local config = gr.config.stored[key]

	if (config) then
		config.value = value
	end

	if (noSave) then
		gr.config.Save()
	end
end

--- Sets the value of a config option.
-- @realm shared
-- @string key Unique ID of the config
-- @param value New value to assign to the config
function gr.config.Set(key, value)
	local config = gr.config.stored[key]

	if (config) then
		local oldValue = value
		config.value = value

		if (SERVER) then
			if (!config.bNoNetworking) then
				net.Start("grConfigSet")
					net.WriteString(key)
					net.WriteType(value)
				net.Broadcast()
			end

			if (config.callback) then
				config.callback(oldValue, value)
			end

			gr.config.Save()
		end
	end
end

--- Retrieves a value of a config option. If it is not set, it'll return the default that you've specified.
-- @realm shared
-- @string key Unique ID of the config
-- @param default Default value to return if the config is not set
-- @return Value associated with the key, or the default that was given if it doesn't exist
function gr.config.Get(key, default)
	local config = gr.config.stored[key]

	-- ensure we aren't accessing a dummy value
	if (config and config.type) then
		if (config.value != nil) then
			return config.value
		elseif (config.default != nil) then
			return config.default
		end
	end

	return default
end

--- Loads all saved config options from disk.
-- @realm shared
-- @internal
function gr.config.Load()
	if (SERVER) then
		local globals = gr.data.Get("config", nil, true, true)
		local data = gr.data.Get("config", nil, false, true)

		if (globals) then
			for k, v in pairs(globals) do
				gr.config.stored[k] = gr.config.stored[k] or {}
				gr.config.stored[k].value = v
			end
		end

		if (data) then
			for k, v in pairs(data) do
				gr.config.stored[k] = gr.config.stored[k] or {}
				gr.config.stored[k].value = v
			end
		end
	end

	gr.util.Include("gears/gamemode/config/sh_config.lua")

	if (SERVER or !GR_RELOADED) then
		hook.Run("InitializedConfig")
	end
end

if (SERVER) then
	function gr.config.GetChangedValues()
		local data = {}

		for k, v in pairs(gr.config.stored) do
			if (v.default != v.value) then
				data[k] = v.value
			end
		end

		return data
	end

	function gr.config.Send(client)
		net.Start("grConfigList")
			net.WriteTable(gr.config.GetChangedValues())
		net.Send(client)
	end

	--- Saves all config options to disk.
	-- @realm server
	-- @internal
	function gr.config.Save()
		local globals = {}
		local data = {}

		for k, v in pairs(gr.config.GetChangedValues()) do
			if (gr.config.stored[k].global) then
				globals[k] = v
			else
				data[k] = v
			end
		end

		-- Global and schema data set respectively.
		gr.data.Set("config", globals, true, true)
		gr.data.Set("config", data, false, true)
	end

	net.Receive("grConfigSet", function(length, client)
		local key = net.ReadString()
		local value = net.ReadType()

		if (CAMI.PlayerHasAccess(client, "Helix - Manage Config", nil) and
			type(gr.config.stored[key].default) == type(value)) then
			gr.config.Set(key, value)

			if (gr.util.IsColor(value)) then
				value = string.format("[%d, %d, %d]", value.r, value.g, value.b)
			elseif (istable(value)) then
				local value2 = "["
				local count = table.Count(value)
				local i = 1

				for _, v in SortedPairs(value) do
					value2 = value2 .. v .. (i == count and "]" or ", ")
					i = i + 1
				end

				value = value2
			elseif (isstring(value)) then
				value = string.format("\"%s\"", tostring(value))
			elseif (isbool(value)) then
				value = string.format("[%s]", tostring(value))
			end

			gr.util.NotifyLocalized("cfgSet", nil, client:Name(), key, tostring(value))
			gr.log.Add(client, "cfgSet", key, value)
		end
	end)

	net.Receive("grConfigRequestUnloadedList", function(length, client)
		if (!CAMI.PlayerHasAccess(client, "Helix - Manage Config", nil)) then
			return
		end

		net.Start("grConfigUnloadedList")
			net.WriteTable(gr.plugin.unloaded)
		net.Send(client)
	end)

	net.Receive("grConfigPluginToggle", function(length, client)
		if (!CAMI.PlayerHasAccess(client, "Helix - Manage Config", nil)) then
			return
		end

		local uniqueID = net.ReadString()
		local bUnloaded = !!gr.plugin.unloaded[uniqueID]
		local bShouldEnable = net.ReadBool()

		if ((bShouldEnable and bUnloaded) or (!bShouldEnable and !bUnloaded)) then
			gr.plugin.SetUnloaded(uniqueID, !bShouldEnable) -- flip bool since we're setting unloaded, not enabled

			gr.util.NotifyLocalized(bShouldEnable and "pluginLoaded" or "pluginUnloaded", nil, client:GetName(), uniqueID)
			gr.log.Add(client, bShouldEnable and "pluginLoaded" or "pluginUnloaded", uniqueID)

			net.Start("grConfigPluginToggle")
				net.WriteString(uniqueID)
				net.WriteBool(bShouldEnable)
			net.Broadcast()
		end
	end)
else
	net.Receive("grConfigList", function()
		local data = net.ReadTable()

		for k, v in pairs(data) do
			if (gr.config.stored[k]) then
				gr.config.stored[k].value = v
			end
		end

		hook.Run("InitializedConfig", data)
	end)

	net.Receive("grConfigSet", function()
		local key = net.ReadString()
		local value = net.ReadType()
		local config = gr.config.stored[key]

		if (config) then
			if (config.callback) then
				config.callback(config.value, value)
			end

			config.value = value

			local properties = gr.gui.properties

			if (IsValid(properties)) then
				local row = properties:GetCategory(L(config.data and config.data.category or "misc")):GetRow(key)

				if (IsValid(row)) then
					if (istable(value) and value.r and value.g and value.b) then
						value = Vector(value.r / 255, value.g / 255, value.b / 255)
					end

					row:SetValue(value)
				end
			end
		end
	end)

	net.Receive("grConfigUnloadedList", function()
		gr.plugin.unloaded = net.ReadTable()
		gr.gui.bReceivedUnloadedPlugins = true

		if (IsValid(gr.gui.pluginManager)) then
			gr.gui.pluginManager:UpdateUnloaded()
		end
	end)

	net.Receive("grConfigPluginToggle", function()
		local uniqueID = net.ReadString()
		local bEnabled = net.ReadBool()

		if (bEnabled) then
			gr.plugin.unloaded[uniqueID] = false
		else
			gr.plugin.unloaded[uniqueID] = true
		end

		if (IsValid(gr.gui.pluginManager)) then
			gr.gui.pluginManager:UpdatePlugin(uniqueID, bEnabled)
		end
	end)

	hook.Add("CreateMenuButtons", "grConfig", function(tabs)
		if (!CAMI.PlayerHasAccess(LocalPlayer(), "Helix - Manage Config", nil)) then
			return
		end

		tabs["config"] = {
			Create = function(info, container)
				container.panel = container:Add("grConfigManager")
			end,

			OnSelected = function(info, container)
				container.panel.searchEntry:RequestFocus()
			end,

			Sections = {
				plugins = {
					Create = function(info, container)
						gr.gui.pluginManager = container:Add("grPluginManager")
					end,

					OnSelected = function(info, container)
						gr.gui.pluginManager.searchEntry:RequestFocus()
					end
				}
			}
		}
	end)
end
