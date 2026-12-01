
local PLUGIN = PLUGIN

PLUGIN.name = "Areas"
PLUGIN.author = "`impulse"
PLUGIN.description = "Provides customizable area definitions."

gr.area = gr.area or {}
gr.area.types = gr.area.types or {}
gr.area.properties = gr.area.properties or {}
gr.area.stored = gr.area.stored or {}

gr.config.Add("areaTickTime", 1, "How many seconds between each time a character's current area is calculated.",
	function(oldValue, newValue)
		if (SERVER) then
			timer.Adjust("grAreaThink", newValue)
		end
	end,
	{
		data = {min = 0.1, max = 4},
		category = "areas"
	}
)

function gr.area.AddProperty(name, type, default, data)
	gr.area.properties[name] = {
		type = type,
		default = default,
		data = data or {}
	}
end

function gr.area.AddType(type, name)
	name = name or type

	-- only store localized strings on the client
	gr.area.types[type] = CLIENT and name or true
end

function PLUGIN:SetupAreaProperties()
	gr.area.AddType("area")

	gr.area.AddProperty("color", gr.type.color, gr.config.Get("color"))
	gr.area.AddProperty("display", gr.type.bool, true)
end

gr.util.Include("sv_plugin.lua")
gr.util.Include("cl_plugin.lua")
gr.util.Include("sv_hooks.lua")
gr.util.Include("cl_hooks.lua")

-- return world center, local min, and local max from world start/end positions
function PLUGIN:GetLocalAreaPosition(startPosition, endPosition)
	local center = LerpVector(0.5, startPosition, endPosition)
	local min = WorldToLocal(startPosition, angle_zero, center, angle_zero)
	local max = WorldToLocal(endPosition, angle_zero, center, angle_zero)

	return center, min, max
end

do
	local COMMAND = {}
	COMMAND.description = "@cmdAreaEdit"
	COMMAND.adminOnly = true

	function COMMAND:OnRun(client)
		client:SetWepRaised(false)

		net.Start("grAreaEditStart")
		net.Send(client)
	end

	gr.command.Add("AreaEdit", COMMAND)
end

do
	local PLAYER = FindMetaTable("Player")

	-- returns the current area the player is in, or the last valid one if the player is not in an area
	function PLAYER:GetArea()
		return self.grArea
	end

	-- returns true if the player is in any area, this does not use the last valid area like GetArea does
	function PLAYER:IsInArea()
		return self.grInArea
	end
end
