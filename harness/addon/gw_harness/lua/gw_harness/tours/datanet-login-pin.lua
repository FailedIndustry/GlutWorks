-- A terminal that belongs to the regime asks for a card and its PIN, chosen at first use on a keypad that lights the
-- key pressed; three wrong PINs hold the card.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")

		return scene.Start(client, function(ctx)
			scene.Authority(ctx)

			local hub = scene.Hub(ctx, 150, 60)
			local terminal = scene.Terminal(ctx, 80, -40)

			scene.Cable(ctx, terminal, hub)
			scene.Card(ctx, 1)
		end)
	end,
	steps = {
		"A terminal stands ahead, cabled to a grey hub. You carry one keycard, printed with your name as CITIZEN and never used. Tap E on the terminal: its screen names CIVIL AUTHORITY, says AUTHORISED ACCESS ONLY. EVERY USE IS RECORDED. and offers 1 PRESENT A CARD.",
		"Press 1: PRESENT WHICH CARD? lists your keycard by its serial, your name and CITIZEN. Press 1: it says THIS CARD HAS NO PIN and asks for four figures. Type four figures and watch the keypad drawn on the right of the glass: each key you press lights up for a moment. Press Enter: THE SAME PIN AGAIN: Type them again and press Enter: PIN SET. LOGGED IN. The main menu lists NOTICES, and neither NETWORK nor PERSONNEL: a citizen's card grants neither.",
		"Press Backspace: LOGGED OFF. Press 1, then 1: it asks PIN: now. Type four wrong figures and press Enter: WRONG PIN. and 2 TRIES LEFT. Do it twice more: the third time it says WRONG PIN. CARD HELD.",
		"Press 1 to present the card again: CARD HELD AFTER WRONG PINS. AN ISSUING OFFICE CAN FREE IT. Press Escape to step away, then /Tour next to finish."
	}
}
