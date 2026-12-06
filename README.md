# Outpost Module Multi-Connections (working name)

A Barotrauma mod for the Home & Harbor outpost builder. Every module joins only its parent, so an outpost
becomes a maze. This mod connects modules that sit side by side with facing doorways as well, using the
game's own hallway code.

**Status: prototype.** It connects at most one side pair and is single player only. See `TESTING.md`.

Needs LuaCs and the Home & Harbor DLC. The mod contains no DLC code: it hooks the public
`OutpostGenerator.SetDevicesPlayerTeamInteractable`, which the DLC calls for player outposts, and builds the
hallway with the public `OutpostGenerator.GenerateHallway`.

Dev tool: `python -I tools/outpost_pairs.py <campaign>.save` lists candidate pairs in a save, read only.
