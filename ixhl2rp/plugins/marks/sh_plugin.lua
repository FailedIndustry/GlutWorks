local PLUGIN = PLUGIN

PLUGIN.name = "Marks"
PLUGIN.author = "GlutWorks"
PLUGIN.description = "What the world leaves on the suit: dust from the ground, grime from wearing it and working, blood from wounds and hits nearby; water washes off the dust and fresh blood."
PLUGIN.readme = [[
Marks are kept per character (character data "marks": kind, then zone, 0 to 1) and grow from what the
character does, each from where it touches the suit: dust kicked up from the ground creeps up the legs
from the hems, faster on dirt and sand than on concrete or tile; kneeling dusts the knees, sitting on the
ground the seat, lying there the back or the front; wearing the suit at all grimes the collar and cuffs,
and working rock with the hands grimes them, creeping up the sleeves. Water washes dust: wading takes the
legs, under it everything. Grime takes soap.

Blood comes from wounds (`body`'s): a wound bleeds at once where it was struck, on the side the hit came
from, and goes on bleeding while it's open, running down the cloth; lying down, it soaks the side on the
ground too. A hit that draws blood spatters whoever stands close, on the side facing it, and the cuff of
the hand that cut it. Xen creatures' ichor is a kind of its own. Fresh blood dries over a quarter of an hour,
from its edges in, into a stain (`oldblood`, `oldxen`) that only soap takes; water takes it while it's wet.

Everyone sees them. The server publishes them, in steps, as the net var "marks" on the player and on every
body made from them; each client paints them into the suit numberpatch paints, each mark creeping over the
cloth from where it starts as far as its amount takes it, its edge broken up by noise read from a
different place for every character, so no two dirty suits look alike.
]]

-- Where blood lands: a wound's place (the head bleeds onto the collar; the body and its limbs on the side
-- they were hit), the cuff of the hand that cut (the right, which holds the blade), the spatter of a hit
-- close by, and the side a bleeding body lies on.
local BLOOD = {"head", "chest", "chestBack", "waist", "waistBack", "armL", "armR", "legL", "legR", "footL", "footR",
	"cuffR", "spatter", "back", "front"}

-- The zones of each kind, as the server stores and sends them; cl_plugin.lua says where each starts on
-- the suit and how far it creeps.
PLUGIN.zones = {
	dust = {"feet", "knees", "seat", "back", "front"},
	grime = {"collar", "hands"},
	blood = BLOOD, oldblood = BLOOD, -- fresh and dried
	xen = BLOOD, oldxen = BLOOD
}

-- Marks reach clients in steps of 1/STEPS: a suit is repainted only when one crosses a step.
PLUGIN.STEPS = 32

ix.util.Include("sv_plugin.lua")
ix.util.Include("cl_plugin.lua")
