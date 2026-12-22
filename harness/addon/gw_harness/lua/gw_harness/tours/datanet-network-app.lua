-- A terminal's NETWORK app lists everything on its segment, cabled and by radio, with how each is reached;
-- Enter on one shows its links, and THIS NODE shows the terminal's own cable and its meters.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")

		return scene.Start(client, function(ctx)
			local terminal = scene.Place(ctx, "ix_dnet_terminal", 80, -90, 0, 180)
			local junction = scene.Place(ctx, "ix_dnet_junction", 80, -10, 0, 180)
			local relay = scene.Place(ctx, "ix_dnet_relay", 90, 60, 0, 180)

			scene.Cable(ctx, terminal, junction)
			scene.Cable(ctx, junction, relay)

			-- the far relay across the open floor, as far off as the first can still see it (the nearest spot is
			-- kept whatever is in the way)
			for _, forward in ipairs({420, 340, 260, 200}) do
				local far = scene.Place(ctx, "ix_dnet_relay", forward, 60, 0, 180)

				if (forward == 200 or scene.InSight(relay, far)) then
					break
				end

				SafeRemoveEntity(far)
			end
		end, 450)
	end,
	steps = {
		"Ahead of you: a terminal on the left, a junction box cabled to it, and a small radio relay cabled to the junction box. A second relay stands on the floor several meters further off, with no cable: it is linked to the first by radio. Every lamp holds a steady amber.",
		"Walk up to the terminal and tap E to step up to its screen. The main menu lists 3 NETWORK and 4 THIS NODE, after NOTICES and DATA. Press 3: NETWORK says 4 NODES and lists each by its node ID (T-, J-, W- and four letters), its kind and how it is reached: the terminal as THIS NODE, the junction box as CABLE, the near relay as 2 HOPS and the far relay as 3 HOPS.",
		"Press the Down arrow twice to choose the near relay and press Enter: its page lists its links, a CABLE to the junction box and a RADIO link to the far relay, each with its length in meters, and gives its radio range. Press Backspace twice to go back to the main menu.",
		"Press 4 for THIS NODE: below what it reads from, it lists the terminal's one CABLE, to the junction box, with its length in meters, and says PORTS 1 OF 2 IN USE. Press Escape to step away, then /Tour next to finish."
	}
}
