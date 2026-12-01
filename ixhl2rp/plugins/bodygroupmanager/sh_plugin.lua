
local PLUGIN = PLUGIN

PLUGIN.name = "Bodygroup Manager"
PLUGIN.author = "Gary Tate"
PLUGIN.description = "Allows players and administration to have an easier time customising bodygroups."

gr.lang.AddTable("english", {
	cmdEditBodygroup = "Customise the bodygroups of a target."
})

gr.command.Add("CharEditBodygroup", {
	description = "@cmdEditBodygroup",
	adminOnly = true,
	arguments = {
		bit.bor(gr.type.player, gr.type.optional)
	},
	OnRun = function(self, client, target)
		net.Start("grBodygroupView")
			net.WriteEntity(target or client)
		net.Send(client)
	end
})

properties.Add("grEditBodygroups", {
	MenuLabel = "#Edit Bodygroups",
	Order = 10,
	MenuIcon = "icon16/user_edit.png",

	Filter = function(self, entity, client)
		return (entity:IsPlayer() and #entity:GetBodyGroups() > 1 and gr.command.HasAccess(client, "CharEditBodygroup"))
	end,

	Action = function(self, entity)
		local panel = vgui.Create("grBodygroupView")
		panel:Display(entity)
	end
})

gr.util.Include("sv_hooks.lua")
gr.util.Include("cl_hooks.lua")
