-- A page with a text field says on its bottom line what Backspace does, and Delete clears the field.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/network.lua")

		return scene.Start(client, ix.network.UNIT, function(ctx)
			scene.Kerr()
			scene.Terminal(ctx)
		end)
	end,
	steps = {
		"Tap E on the terminal ahead and Enter to present your card. At the PIN pad the bottom line ends [BKSP] BACK. Type two figures: it says [BKSP] ERASE  [DEL] CLEAR. Press Delete: the field empties in one press and the line says [BKSP] BACK again. Then choose your PIN twice.",
		"Open CITIZEN RECORDS, type kerr, Enter, and Enter to open Tomas Kerr. Backspace back to the search: it still says kerr, and the line says ERASE and CLEAR. Press Delete: the field empties and Tomas Kerr goes from the list under it. Then Backspace: you're back at the main menu. Escape, then /Tour next to finish."
	}
}
