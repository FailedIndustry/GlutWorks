-- From command clearance, ACCESS LOG reads the network's events: who did what to whom, filtered by a
-- record's number, a card's serial or a node.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/network.lua")

		return scene.Start(client, ix.network.COMMAND, function(ctx)
			scene.Give(ctx, scene.Card(scene.Kerr(), "5555"))
			scene.Terminal(ctx)
		end)
	end,
	steps = {
		"You carry your own card and Tomas Kerr's. Tap E on the terminal ahead, Enter, choose Tomas Kerr's card, and type a wrong PIN three times: the third holds it. Then Enter again, choose your own card and a PIN twice. Open PERSONNEL, find kerr, open him, choose his card and press [P] to clear its PIN. Backspace to the main menu.",
		"A commander's menu has ACCESS LOG: open it. Newest first, under WHEN, NODE, BY, ACTION and ON: your PIN cleared on Kerr's card, his record opened, your login, and his wrong PINs, the third as CARD HELD. Rows reported to the visors are red: a held card is reported only when it's a unit's or above, so Kerr's isn't. A unit shows by the end of its designation, a citizen by number and surname.",
		"Type 31907 and Enter: only what Kerr's record did and what was done to it. Enter on a row opens it whole; Backspace back to the list keeps that row chosen. Delete clears the filter in one press, then type the node at the screen's top (T-...) and Enter: only this terminal's rows. Backspace to the menu and open ACCESS LOG again: your reading of it is a row of its own. Escape, then /Tour next to finish."
	}
}
