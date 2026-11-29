-- PERSONNEL shows a record's cards and sets its clearance, below the operator's own.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/network.lua")

		return scene.Start(client, ix.network.COMMAND, function(ctx)
			scene.Card(scene.Kerr(), "5555")
			scene.Commander()
			scene.Terminal(ctx)
		end)
	end,
	steps = {
		"Your record is at command clearance. Tap E on the terminal ahead, Enter to present your card, choose a PIN twice. Open PERSONNEL, type kerr and Enter: the list, under its CLEARANCE column, shows Tomas Kerr. Enter opens him: his clearance, what his posting gives him, and his cards, each with its serial, state, whether a PIN is set, wrong tries, and who issued it.",
		"Press [C]: it offers NONE, CITIZEN and UNIT, and nothing at command or above. Press the number beside UNIT: his clearance reads UNIT at once. Press [C] again and set him back to CITIZEN.",
		"Backspace to the search, clear it, type cmd and Enter: MPF-CmD.20410, a commander like you, won't open. Search varga: your own record opens, without the keys to change it. Escape, then /Tour next to finish."
	}
}
