-- The third-party datafile and the schema's /ViewData note are gone; their saved rows moved into the
-- network's records once, on the server's first start (the headless check covers that move).
return {
	steps = {
		"Type /ViewData in chat, then /Datafile, then /ManageDatafile: none of them exists any more, and the game says so for each. The rows they kept were moved into the network's records on the server's first start. /Tour next to finish."
	}
}
