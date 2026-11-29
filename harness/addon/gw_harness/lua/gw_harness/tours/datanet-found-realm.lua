-- A realm of your own: FOUND AN AUTHORITY at a terminal nobody claimed makes a root sealed in it and your card; a lock
-- nobody claimed pairs with the first good card shown to it, and then a regime card is nothing to it.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")

		return scene.Start(client, function(ctx)
			scene.Authority(ctx)

			local den = scene.Terminal(ctx, 70, -70, true)
			local lock = scene.Door(ctx, 120, 20, true, true)

			scene.Cable(ctx, den, lock)
			scene.FloorCard(ctx, 2, "MPF-RCT.4418", 40, 90)
		end, 260)
	end,
	steps = {
		"To your left stands a terminal nobody claimed, cabled to a door ahead whose Combine lock (locked, blue) nobody has claimed either. A regime UNIT keycard lies on the floor to your right: leave it there for now. You carry no card.",
		"Tap E on the terminal: it asks for no card and shows its main menu. Press the figure beside NETWORK, press Down to the row starting L- (the LOCK) and press Enter: its page says BELONGS TO NO REALM. Press Backspace twice, then the figure beside FOUND AN AUTHORITY. Type a name for your realm (letters, figures and spaces) and press Enter: it says the name, FOUNDED. YOUR CARD IS C-... LOG IN WITH IT. A keycard is in your pockets, and the screen now names your realm and offers 1 PRESENT A CARD.",
		"Press 1, then 1, and choose a PIN (four figures, Enter, the same again, Enter): logged in, the main menu lists PERSONNEL, KEYS, TRUST and CLAIM NODES among the rest. Press Escape to step away.",
		"Tap E on the lock: its light turns green with an unlock sound. It paired with the first good card shown to it, yours, and now belongs to your realm.",
		"Press Tab, choose the keycard printed for your realm and drop it (Actions, Drop): it falls at your feet. Pick up the UNIT keycard from the floor. Wait two seconds and tap E on the lock: it flashes red. A regime unit's card is nothing to a lock of your realm. Pick your own keycard back up, then /Tour next to finish."
	}
}
