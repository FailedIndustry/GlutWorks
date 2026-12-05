local PLUGIN = PLUGIN

PLUGIN.name = "Monitor Bay"
PLUGIN.author = "GlutWorks"
PLUGIN.description = "Overwatch's watch post: a bay of white tubes showing the city's cameras live and what its machines do."
PLUGIN.readme = [[
Overwatch's watch post (`ix_monitor_bay`, the Combine monitor bay; staff place it from the spawn menu and it
stays where they put it, saved by this plugin). Its tubes are Overwatch's white phosphor, drawn through
`displays`: someone standing at the bay sees who walks past the regime's cameras, which is how a trail
in the world gets seen.

- **The big tube** shows the four Combine cameras nearest the bay, live: each camera's picture rendered a
  frame in turn while someone faces the glass, greyed into the tube's white, captioned with the camera's
  place (its Helix area) and a blinking REC.
- **The small tubes** on its arms show what the watch post can see of the city: the time, the units on
  duty by name, the citizens in the city, the camera signals, the cameras' place, every Combine lock
  (shut, open or refusing) and forcefield (off, cards, units) and ration dispenser by place, and a log of
  each change it saw.

What it costs: the feeds are one more pass of the scene each frame while the glass is faced (nothing
otherwise), and the big tube lights whoever stands at it.
]]

ix.util.Include("sv_plugin.lua")
ix.util.Include("cl_plugin.lua")
