-- A key pulled from an issuing terminal's hardware is the authority: with a toolkit the casing opens, the key store
-- reads onto a stick, and any terminal prints cards with it that pass a regime lock, until a lock checks the record
-- of issue.
return {
	setup = function(client)
		local scene = include("gw_harness/scenes/datanet.lua")
		local datanet = ix.datanet

		return scene.Start(client, function(ctx)
			scene.Authority(ctx)

			local office = scene.Terminal(ctx, 70, -110)

			datanet.SealKey(office, datanet.regime.registry)
			scene.Terminal(ctx, 70, 110, true)

			local hub = scene.Hub(ctx, 230, 0)
			local first = scene.Door(ctx, 170, -120, true)
			local second = scene.Door(ctx, 170, 30, true)

			datanet.SetSetting(second, "ledger", true)
			scene.Cable(ctx, first, hub)
			scene.Cable(ctx, second, hub)
			scene.Give(ctx, "dnet_toolkit")
			scene.Give(ctx, "dnet_stick")
		end, 260)
	end,
	steps = {
		"To your left stands the city's issuing terminal: the CIVIL REGISTRY key is sealed in it, and it has no cable, so nothing hears what happens to it. To your right stands a terminal nobody claimed. Further on, two doors with Combine locks, both locked (blue), are cabled to a grey hub; the right-hand lock checks the record of cards issued (LEDGER). You carry an electronics toolkit and a blank data stick, and no card.",
		"Hold E on the left-hand terminal and choose Open the casing, and keep looking at it for about twenty seconds while it scrapes. Then hold E and choose Insert data stick, then hold E and choose Read the key store onto the stick and keep looking at it for about thirty seconds: a line says 1 key copied onto the stick. Hold E and choose Take out data stick.",
		"Hold E on the right-hand terminal and choose Insert data stick, then tap E to step up to it: it asks for no card and shows its main menu, which lists KEYS. Press the figure beside KEYS: its list has a K- row for CIVIL REGISTRY, of CIVIL AUTHORITY, on the stick. Press P: WHO IS IT FOR? lists you; press Enter. AT WHICH TIER? press Down to UNIT and press Enter. ON WHICH CARD? PRINT A NEW CARD: press Enter. It says CARD C-... ISSUED TO you AS UNIT., and a new keycard is in your pockets. Press Escape to step away.",
		"Tap E on the left-hand lock: green, with an unlock sound. The card is signed with the registry's own key, and the lock only asks whether it has been revoked. Tap E on the right-hand lock: it flashes red and stays blue. It checks the regime's record of cards issued, and this one is on no record. /Tour next to finish."
	}
}
