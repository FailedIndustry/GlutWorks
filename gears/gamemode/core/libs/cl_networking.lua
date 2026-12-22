
local entityMeta = FindMetaTable("Entity")
local playerMeta = FindMetaTable("Player")

gr.net = gr.net or {}
gr.net.globals = gr.net.globals or {}

net.Receive("grGlobalVarSet", function()
	gr.net.globals[net.ReadString()] = net.ReadType()
end)

net.Receive("grNetVarSet", function()
	local index = net.ReadUInt(16)

	gr.net[index] = gr.net[index] or {}
	gr.net[index][net.ReadString()] = net.ReadType()
end)

net.Receive("grNetVarDelete", function()
	gr.net[net.ReadUInt(16)] = nil
end)

net.Receive("grLocalVarSet", function()
	local key = net.ReadString()
	local var = net.ReadType()

	gr.net[LocalPlayer():EntIndex()] = gr.net[LocalPlayer():EntIndex()] or {}
	gr.net[LocalPlayer():EntIndex()][key] = var

	hook.Run("OnLocalVarSet", key, var)
end)

function GetNetVar(key, default) -- luacheck: globals GetNetVar
	local value = gr.net.globals[key]

	return value != nil and value or default
end

function entityMeta:GetNetVar(key, default)
	local index = self:EntIndex()

	if (gr.net[index] and gr.net[index][key] != nil) then
		return gr.net[index][key]
	end

	return default
end

playerMeta.GetLocalVar = entityMeta.GetNetVar
