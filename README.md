# Outpost Module Multi-Connections (working name)

A Barotrauma mod for the Home & Harbor outpost builder. Every module joins only its parent, so an outpost
becomes a maze. This mod connects modules that sit side by side with facing doorways as well, using the
game's own hallway code.

**Status: prototype.** It connects at most two side pairs and is single player only. See `TESTING.md`.

Needs LuaCs and the Home & Harbor DLC. The mod contains no DLC code: it hooks the public
`OutpostGenerator.SetDevicesPlayerTeamInteractable`, which the DLC calls for player outposts, and builds the
hallway with the public `OutpostGenerator.GenerateHallway`.

Dev tool: `python -I tools/outpost_pairs.py <campaign>.save` lists candidate pairs in a save, read only.

## For outpost module authors

The mod reads only geometry and the game's own data: gap positions and orientation, hull bounds, and each
module's doors. It has no list of module names or sizes, so modded modules work without changes. The
hallway piece comes from the game's own `GenerateHallway`, which picks from the available hallway modules,
modded ones included. If no hallway fits a pair, the mod leaves that pair sealed and logs one line.

To keep a module from ever being side-connected (an airlock, a reactor room, a decorative module), add
`nomulticonnect` to its module flags in the outpost module info. Its parent link is not affected.
