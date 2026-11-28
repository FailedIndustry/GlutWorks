local PLUGIN = PLUGIN

PLUGIN.name = "Marks"
PLUGIN.author = "GlutWorks"
PLUGIN.description = "What the world leaves on the suit: dust from the ground, grime from wearing it and working, washed off in water."
PLUGIN.readme = [[
Marks are kept per character (character data "marks": kind, then zone, 0 to 1) and grow from what the
character does, each from where it touches the suit: dust kicked up from the ground creeps up the legs
from the hems, faster on dirt and sand than on concrete or tile; kneeling dusts the knees, sitting on the
ground the seat, lying there the back or the front; wearing the suit at all grimes the collar and cuffs,
and working rock with the hands grimes them, creeping up the sleeves. Water washes dust: wading takes the
legs, under it everything. It barely shifts grime.

Everyone sees them. The server publishes them, in steps, as the net var "marks" on the player and on every
body made from them; each client paints them into the suit numberpatch paints, each mark creeping over the
cloth from where it starts as far as its amount takes it, its edge broken up by noise read from a
different place for every character, so no two dirty suits look alike.
]]

-- The zones of each kind, as the server stores and sends them; cl_plugin.lua says where each starts on
-- the suit and how far it creeps.
PLUGIN.zones = {
	dust = {"feet", "knees", "seat", "back", "front"},
	grime = {"collar", "hands"}
}

-- Marks reach clients in steps of 1/STEPS: a suit is repainted only when one crosses a step.
PLUGIN.STEPS = 32

ix.util.Include("sv_plugin.lua")
ix.util.Include("cl_plugin.lua")
