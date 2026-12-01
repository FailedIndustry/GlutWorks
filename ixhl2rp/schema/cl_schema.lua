
function Schema:AddCombineDisplayMessage(text, color, ...)
	if (LocalPlayer():IsCombine() and IsValid(gr.gui.combine)) then
		gr.gui.combine:AddLine(text, color, nil, ...)
	end
end
