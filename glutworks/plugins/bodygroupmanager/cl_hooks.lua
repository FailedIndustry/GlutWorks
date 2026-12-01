
net.Receive("grBodygroupView", function()
	local target = net.ReadEntity()

	if (IsValid(target)) then
		vgui.Create("grBodygroupView"):Display(target)
	end
end)
