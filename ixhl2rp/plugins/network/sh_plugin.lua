local PLUGIN = PLUGIN

PLUGIN.name = "Network"
PLUGIN.author = "GlutWorks"
PLUGIN.description = "The regime's records, the cards that open them, and the terminals you read them on."
PLUGIN.readme = [[
The regime's network (the owner, 2026-11-28): one mechanism that every Combine system sits on. It is
secured by the world, never by a minigame: access comes from a card and its PIN, which anyone can get
the way people do (steal the card, talk the PIN out of its owner, bribe whoever issues them), and the
risk is the trail it leaves.

- **The record** (`sv_store.lua`): one per character, keyed by character ID, holding the number, name,
  clearance, civil status, the wanted flag and standing (the sum of its entries' points). Entries are
  infractions, commendations, notes and medical notes, each signed by whoever filed it, with the card
  and the node it came through. Tables `ix_net_records` and `ix_net_entries`.
- **Cards** (`ix_net_cards`): the `cid` item is the card. Its data `serial` names a card row tied to a
  record; the clearance is the record's, never the card's, so a promotion changes the record and a
  stolen card is dead everywhere once it's revoked. A card needs a four-figure PIN at a terminal, set
  the first time it's used; three wrong tries hold it until someone with clearance over its holder
  resets it at a terminal (staff can, with /NetworkResetPIN). Papers from
  before the network (no `serial`) are registered the first time they're read, if their number is on
  a record. A posting from unit clearance up comes with a card, once, for a record that has never had
  one (units, soldiers and the administrator are given no papers).
- **Clearance**: none, citizen, unit, command, administration. Posting (faction, and a Civil
  Protection rank in the name) sets it when the posting changes; from unit clearance anyone may change
  it at a terminal for a record below their own (Personnel, below), and staff can set it
  (/NetworkSetClearance). You can read and write records below your own clearance,
  and read your own.
- **Personnel** (`sv_personnel.lua`): from unit clearance, on any record below your own: set its
  clearance (any level below yours), print it a new card at the terminal, clear a card's PIN (freeing a
  held one) or revoke a card. So whoever issues cards can be talked into issuing one on someone else's
  record; the audit log and the record keep that it happened, and who did it.
- **The audit log** (`ix_net_audit`): every login, failed PIN, record opened, entry filed, card issued,
  with the node and its place, read on a terminal's ACCESS LOG from command clearance (only what
  records below yours did). A revoked or held card presented
  anywhere, or a third wrong PIN on a unit's card, tells every Combine visor.
- **Terminals** (`ix_network_terminal`, persisted with Helix's Persistence): the screen is drawn on the
  terminal in the world. The server composes it as 64 by 16 characters and sends it to everyone close
  enough to read it, so whoever stands behind you reads it too (and sees which keys light on the PIN
  pad). Tap Use to step up to it; Escape steps away, leaving the session logged in for 60 seconds. A
  record that changes is drawn again on every screen logged in; a clearance lowered sends its screen
  back to the main menu, and a record raised out of its viewer's reach closes.
- **Readers** (`sv_readers.lua`): Combine locks and forcefields read the cards you carry, with no PIN,
  never your uniform. A lock opens and shuts to a live card from unit clearance up (its own reader, or
  its door with sprint held); a forcefield's mode is set the same way, at its post (`ix_forcefield_post`,
  solid for everyone, while the shield lets through whoever it passes), and it lets through a live card
  on any record, or only one from unit clearance up. So a stolen unit's card opens their doors until
  it's revoked. Each opening, shutting and setting goes in the audit log (nodes `L-` and `F-`), and a
  dead card that would have opened one raises the alarm.
- **Taken over** (`sv_migrate.lua`): the third-party `datafile` plugin's rows (`ix_datafile`) and the
  schema's `/ViewData` notes (character data `combineData`) are moved into the record once, on the
  first start with this plugin.
]]

ix.network = ix.network or {}

ix.network.NONE = 0
ix.network.CITIZEN = 1
ix.network.UNIT = 2
ix.network.COMMAND = 3
ix.network.ADMINISTRATION = 4

ix.network.clearanceNames = {
	[0] = "NONE", "CITIZEN", "UNIT", "COMMAND", "ADMINISTRATION"
}

ix.network.statuses = {"CITIZEN", "LOYALIST", "MALCOMPLIANT", "ANTI-CITIZEN"}

-- What can be filed on a record, in the order a terminal offers them, and whether it carries points.
ix.network.kinds = {
	{id = "infraction", name = "INFRACTION", sign = -1},
	{id = "commendation", name = "COMMENDATION", sign = 1},
	{id = "note", name = "NOTE"},
	{id = "medical", name = "MEDICAL"},
}

ix.network.kindNames = {system = "SYSTEM"}

for _, kind in ipairs(ix.network.kinds) do
	ix.network.kindNames[kind.id] = kind.name
end

ix.network.maxPoints = 50
ix.network.maxEntryLength = 160
ix.network.pinLength = 4
ix.network.pinTries = 3

-- The screen: a grid of characters, and the styles a span of it can take. A row is sent as text with a
-- style byte (1 + style) wherever the style changes.
ix.network.COLS = 64
ix.network.ROWS = 16

ix.network.STYLE_NORMAL = 0
ix.network.STYLE_BRIGHT = 1
ix.network.STYLE_DIM = 2
ix.network.STYLE_INVERSE = 3
ix.network.STYLE_ALERT = 4
ix.network.STYLE_ALERT_INVERSE = 5

-- Keys the operator's client sends.
ix.network.KEY_UP = 1
ix.network.KEY_DOWN = 2
ix.network.KEY_ENTER = 3
ix.network.KEY_BACK = 4
ix.network.KEY_PAGEUP = 5
ix.network.KEY_PAGEDOWN = 6
ix.network.KEY_CHAR = 7
ix.network.KEY_LEAVE = 8
ix.network.KEY_DELETE = 9
-- Backspace held down: erases letters but never backs out of a page, so clearing a field by holding it
-- stops at the field.
ix.network.KEY_ERASE = 10

-- The server takes `keyRate` key messages a second from a player and drops the rest; the client sends at
-- most `keySend`, and letters typed in between go together in one message of up to `keyLetters`; one
-- key struck again in between (held, or struck fast) goes as one message pressing it up to `keyRun` times.
ix.network.keyRate = 30
ix.network.keySend = 20
ix.network.keyLetters = 32
ix.network.keyRun = 31

-- How near a player must be to read a screen, and to work one.
ix.network.readRange = 360
ix.network.workRange = 96

ix.network.screenModels = {
	-- The four corners of each model's display, in model space: top left, top right, bottom right, bottom
	-- left as seen from the front (from util.GetModelMeshes, material combine_interface_disp, whose
	-- texture's u runs along +y and v down the slope).
	["models/props_combine/combine_interface001.mdl"] = {
		Vector(-2.27, -9.77, 47.87), Vector(-2.27, 5.69, 47.87), Vector(3.40, 5.69, 42.79), Vector(3.40, -9.77, 42.79)
	},
}

--- Text made fit for the screen: printable ASCII only (anything else becomes "?"), no longer than `length`.
function ix.network.Clean(text, length)
	text = tostring(text or "")

	local out = {}
	local iterate, state, start

	if (utf8.len(text)) then
		iterate, state, start = utf8.codes(text)
	else
		-- utf8.codes stops with an error on a broken sequence: read those byte by byte
		iterate, state, start = function(s, i)
			if (i < #s) then
				return i + 1, s:byte(i + 1)
			end
		end, text, 0
	end

	for _, code in iterate, state, start do
		if (code >= 32 and code <= 126) then
			out[#out + 1] = string.char(code)
		elseif (code == 9 or code == 10) then
			out[#out + 1] = " "
		else
			out[#out + 1] = "?"
		end

		if (length and #out >= length) then
			break
		end
	end

	return table.concat(out)
end

ix.util.Include("sv_store.lua")
ix.util.Include("sv_migrate.lua")
ix.util.Include("sv_terminal.lua")
ix.util.Include("sv_pages.lua")
ix.util.Include("sv_personnel.lua")
ix.util.Include("sv_readers.lua")
ix.util.Include("cl_screen.lua")
ix.util.Include("sh_commands.lua")
