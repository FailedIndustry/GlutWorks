return {
	setup = function(client)
		client:SendLua("vgui.Create('ixMenu')")

		return function()
			if IsValid(client) then
				client:SendLua("if IsValid(ix.gui.menu) then ix.gui.menu:Remove() end")
			end
		end
	end,
	steps = {
		"The engine's menu is open, drawn in its own skin as before: dark translucent panels, not plain grey boxes. Choose its Help tab: with no topic chosen it shows a curve with the word gears beneath it. Close the menu with Escape.",
		"Use something in the world with E and say a line in chat: the game plays as it did. Then /Tour next to finish."
	}
}
