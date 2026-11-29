-- The card you carry and its PIN log you in at a terminal; three wrong PINs hold the card.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/network.lua")

		return scene.Start(client, ix.network.CITIZEN, function(ctx)
			scene.Terminal(ctx)
		end)
	end,
	steps = {
		"Tap E on the terminal ahead to step up to it. At PRESENT CARD press Enter: it reads the papers in your pockets. The card is new, so it asks you to choose a four-figure PIN, then to type it again, and you're logged in at the main menu.",
		"Choose LOG OFF (arrow keys, Enter), then press Enter to present your card again: this time it asks for the PIN. Watch the keypad on the glass as you type: each key you press lights on it, for anyone watching to see. Type a wrong PIN: it says how many tries are left.",
		"Type a wrong PIN twice more: the third holds the card, and it won't log you in. Press Escape to step away, then /Tour next to finish (the next tour releases your card)."
	}
}
