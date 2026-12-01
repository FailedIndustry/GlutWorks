
local PLUGIN = PLUGIN

function PLUGIN:GetPlayerAreaTrace()
	local client = LocalPlayer()

	return util.TraceLine({
		start = client:GetShootPos(),
		endpos = client:GetShootPos() + client:GetForward() * 96,
		filter = client
	})
end

function PLUGIN:StartEditing()
	gr.area.bEditing = true
	self.editStart = nil
	self.editProperties = nil
end

function PLUGIN:StopEditing()
	gr.area.bEditing = false

	if (IsValid(gr.gui.areaEdit)) then
		gr.gui.areaEdit:Remove()
	end
end
