local PLUGIN = PLUGIN

PLUGIN.name = "Marks"
PLUGIN.author = "GlutWorks"
PLUGIN.description = "What the world leaves on the suit: dust from the ground and grime from wearing it, washed off in water."
PLUGIN.readme = [[
Marks are kept per character (character data "marks": kind, then zone, 0 to 1) and grow from what the
character does: dust on the hems and seat from walking, more outdoors; on the knees from kneeling; on the
back or front from lying on the ground, knocked out or asleep; grime at the collar and cuffs from wearing
the suit at all. Water washes them: wading takes the hems, deeper water the legs, under it everything.

Everyone sees them. The server publishes them, in steps, as the net var "marks" on the player and on every
body made from them; each client paints them into the suit numberpatch paints, through the mesh's own
bones, height and facing (where each zone gathers), broken up by noise read from a different place for
every character, so no two dirty suits look alike.
]]

-- The zones of each kind, as the server stores and sends them; cl_plugin.lua says where each lies on the suit.
PLUGIN.zones = {
	dust = {"hems", "seat", "knees", "body", "back", "front"},
	grime = {"collar"}
}

-- Marks reach clients in steps of 1/STEPS: a suit is repainted only when one crosses a step.
PLUGIN.STEPS = 32

ix.util.Include("sv_plugin.lua")
ix.util.Include("cl_plugin.lua")
