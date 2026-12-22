
local PLUGIN = PLUGIN

PLUGIN.name = "Item Spawner System"
PLUGIN.author = "Gary Tate"
PLUGIN.description = "Allows staff to select item spawn points with great configuration."

CAMI.RegisterPrivilege({
	Name = "Helix - Item Spawner",
	MinAccess = "admin"
})

gr.util.Include("sh_config.lua")
gr.util.Include("sh_commands.lua")
gr.util.Include("sv_hooks.lua")
gr.util.Include("cl_hooks.lua")
