local PLUGIN = PLUGIN

PLUGIN.name = "Number Patch"
PLUGIN.author = "GlutWorks"
PLUGIN.description = "A citizen's number, printed on patches on the blue suit's chest and back."
PLUGIN.readme = [[
The suit's own texture carries the number, so it bends, shades and hides under a coat like the cloth.
Each client paints a copy of the suit texture per number into a render target (cl_plugin.lua): the
suit, then a patch on the chest and one across the back with the digits on them, drawn through maps
from body inches to texels fitted to the torso meshes. It swaps the copy in for that player's suit
while the player is drawn. The digits are Roboto Condensed Black, carried as triangles
(cl_glyphs.lua, OFL.txt) so clients need no font file. tools/ regenerates the maps and the glyphs.
]]

ix.util.Include("sv_plugin.lua")
ix.util.Include("cl_glyphs.lua")
ix.util.Include("cl_plugin.lua")
