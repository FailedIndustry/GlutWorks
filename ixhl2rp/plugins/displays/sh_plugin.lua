local PLUGIN = PLUGIN

PLUGIN.name = "Displays"
PLUGIN.author = "GlutWorks"
PLUGIN.description = "The regime's screens: one way of drawing every machine's display, each the hardware of its era."
PLUGIN.readme = [[
Every screen is believable hardware (the owner, 2026-11-29): the terminal's tube (phosphor, scanlines,
a rolling bar, a grid of text) is the reference, and each device shows what a machine of that era would
really have, not identical, but as if made in the same factories. A screen a player reads constantly or
at length gets crisp hardware (a lit panel); tubes, glow and scanlines go on machines seen in passing.
This plugin draws them all.

- **A grid** (`libs/sh_grid.lua`, `ix.display.Grid`): characters in rows, each with a style (normal,
  bright, dim, inverse, alert, alert inverse) and a scale (`GRID:Big`: a word up to eight cells tall,
  for a count read from across a room). The server composes one and sends it encoded; a device
  that knows its content on the client takes its runs directly.
- **A display** (`libs/cl_display.lua`, `ix.display.New`): a kind (how it makes light: `crt` a tube,
  `panel` a backlit colour liquid-crystal panel, `vfd` a fluorescent readout, `matrix` a board of lamps,
  `lcd` a panel that only reflects), a tint (whose machine: `cyan` for the civil authority, `amber` for
  civil supply and transit, `white` for Overwatch, `fluorescent` for a readout's own blue-green, `red` for
  a counter's lamps, `reflective` for a panel that makes no light), a grid and its glass. The tube and
  the panel draw DejaVu Sans Mono on the grid, the tube with bloom and scanlines; the rest draw the 5 by 7
  character ROM (`libs/cl_dotfont.lua`) through a mask of their dots.
- **A screen** (`DISPLAY:Surface`): one display's texture for one machine, painted when what it shows
  changes (`Changed`, `Stale`, `Paint`) and drawn onto the model's glass (`ix.display.Corners`, `Draw`),
  with the glass's light on whoever stands at it (`Light`), or, where a machine's screens would light too
  much of the world, on the machine's own model only (`DrawLit`). A device can show a picture it renders itself
  (`ix.display.Picture`: a camera's feed) under the same glass.
]]
