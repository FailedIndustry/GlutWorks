local PLUGIN = PLUGIN

PLUGIN.name = "Number Patch"
PLUGIN.author = "GlutWorks"
PLUGIN.description = "A citizen's number, printed on the white patches of the blue suit: the chest and the back."
PLUGIN.readme = [[
The suit's own texture carries the number, so it bends, shades and hides under a coat like the cloth.
Each client paints a copy of the suit texture per number into a render target (cl_plugin.lua), for those
near enough to read it, and puts it on the player, or on their body when they are knocked out, die or
sleep, as a sub-material. The number goes into the suit's own patches, chest and back, in ink that
multiplies into the cloth. The digits are Roboto Condensed Black, carried as triangles (cl_glyphs.lua,
OFL.txt) so clients need no font file; tools/glyphs.py regenerates them.
]]

ix.util.Include("sv_plugin.lua")
ix.util.Include("cl_glyphs.lua")
ix.util.Include("cl_plugin.lua")
