
local PLUGIN = PLUGIN

PLUGIN.name = "Doors"
PLUGIN.author = "Chessnut"
PLUGIN.description = "A simple door system."

-- luacheck: globals DOOR_OWNER DOOR_TENANT DOOR_GUEST DOOR_NONE
DOOR_OWNER = 3
DOOR_TENANT = 2
DOOR_GUEST = 1
DOOR_NONE = 0

gr.util.Include("sv_plugin.lua")
gr.util.Include("cl_plugin.lua")
gr.util.Include("sh_commands.lua")

do
	local entityMeta = FindMetaTable("Entity")

	function entityMeta:CheckDoorAccess(client, access)
		if (!self:IsDoor()) then
			return false
		end

		access = access or DOOR_GUEST

		local parent = self.grParent

		if (IsValid(parent)) then
			return parent:CheckDoorAccess(client, access)
		end

		if (hook.Run("CanPlayerAccessDoor", client, self, access)) then
			return true
		end

		if (self.grAccess and (self.grAccess[client] or 0) >= access) then
			return true
		end

		return false
	end

	if (SERVER) then
		function entityMeta:RemoveDoorAccessData()
			local receivers = {}

			for k, _ in pairs(self.grAccess or {}) do
				receivers[#receivers + 1] = k
			end

			if (#receivers > 0) then
				net.Start("grDoorMenu")
					net.WriteEntity(self)
					net.WriteTable({})
				net.Send(receivers)
			end

			self.grAccess = {}
			self:SetDTEntity(0, nil)

			-- Remove door information on child doors
			PLUGIN:CallOnDoorChildren(self, function(child)
				child:SetDTEntity(0, nil)
			end)
		end
	end
end

-- Configurations for door prices.
gr.config.Add("doorCost", 10, "The price to purchase a door.", nil, {
	data = {min = 0, max = 500},
	category = "dConfigName"
})
gr.config.Add("doorSellRatio", 0.5, "How much of the door price is returned when selling a door.", nil, {
	data = {min = 0, max = 1.0, decimals = 1},
	category = "dConfigName"
})
gr.config.Add("doorLockTime", 1, "How long it takes to (un)lock a door.", nil, {
	data = {min = 0, max = 10.0, decimals = 1},
	category = "dConfigName"
})
