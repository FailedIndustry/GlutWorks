-- A terminal's screen redraws a record that changes while it's shown, and takes held keys as they're held.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/network.lua")

		return scene.Start(client, ix.network.CITIZEN, function(ctx)
			scene.Kerr()
			scene.Terminal(ctx)
		end)
	end,
	steps = {
		"Tap E on the terminal ahead, Enter to present your card, choose a PIN twice, and stay at the main menu: MY RECORD and LOG OFF. Press Escape to step back (you stay logged in) and type /NetworkSetClearance Varga 2 in chat (your own name if you came through intake). Walk up beside the terminal and look down at its glass without pressing E: CITIZEN RECORDS has joined the menu, with no key pressed on it.",
		"Tap E to step up again and open CITIZEN RECORDS. Type kerr, then hold Backspace down: the field empties and stops there, still on this page. Type kerr again, Enter, and Enter again to open him.",
		"Press [A], choose INFRACTION and type 99 for the points: the cursor stays on the points' row. Backspace out to his record, press Escape to step back, and type /NetworkSetClearance Varga 1. Tap E to step up: the screen has gone back to the main menu and says CLEARANCE NOW CITIZEN. /Tour next to finish."
	}
}
