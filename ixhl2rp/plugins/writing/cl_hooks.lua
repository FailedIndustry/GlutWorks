
netstream.Hook("grViewPaper", function(itemID, text, bEditable)
	bEditable = tobool(bEditable)

	local panel = vgui.Create("grPaper")
	panel:SetText(text)
	panel:SetEditable(bEditable)
	panel:SetItemID(itemID)
end)
