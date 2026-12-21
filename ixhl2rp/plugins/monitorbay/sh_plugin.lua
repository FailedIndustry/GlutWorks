local PLUGIN = PLUGIN

PLUGIN.name = "Monitor Bay"
PLUGIN.author = "GlutWorks"
PLUGIN.description = "Overwatch's watch post: a bay of white tubes showing the city's cameras live and what its machines do."
PLUGIN.readme = [[
Overwatch's watch post (`ix_monitor_bay`, the Combine monitor bay; staff place it from the spawn menu and it
stays where they put it, saved by this plugin). Its tubes are Overwatch's white phosphor, drawn through
`displays`: someone standing at the bay sees who walks past the regime's cameras, which is how a trail
in the world gets seen.

- **The big tube** shows the four Combine cameras nearest the bay, live: each camera's picture rendered
  ten times a second while someone faces the glass, greyed into the tube's white, captioned with the
  camera's place (its Helix area) and a blinking REC.
- **The small tubes** on its arms each show one count, large enough to read past the arms that cover
  their edges and from 45 degrees to either side, with what it counts above it: the time, the units on
  duty, the citizens, the feeds live, the log, the forcefields up, the cameras' area, the locks shut
  (ALERT when one refused a card), the rations handed out and the camera signals.
- **The strip** under the roof (a white fluorescent readout) crawls what the counts leave out: the newest
  changes the post logged, each lock, field and dispenser by place and state, and the units on duty by
  name.

What it costs, measured on the integrated GPU from in front: 1.4 ms a frame while the glass is faced (the
feeds, forty camera views a second in all, spread one every few frames), nothing otherwise. The big tube
lights only the bay's own model (`DrawLit`), not the world or whoever stands at it.
]]

ix.util.Include("sv_plugin.lua")
ix.util.Include("cl_plugin.lua")
