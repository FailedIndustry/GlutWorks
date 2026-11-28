local PLUGIN = PLUGIN

PLUGIN.name = "Number Patch"
PLUGIN.author = "GlutWorks"
PLUGIN.description = "A citizen's number, printed on the white patches of the blue suit: the chest and the back."
PLUGIN.readme = [[
The suit's own texture carries the number, so it bends, shades and hides under a coat like the cloth.
Each client paints a copy of the suit texture per number into a render target (cl_plugin.lua) and
swaps it in for that player's suit while the player is drawn.
]]

ix.util.Include("sv_plugin.lua")
ix.util.Include("cl_plugin.lua")
