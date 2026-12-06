# Outpost Module Multi-Connections

A Barotrauma mod for the Home & Harbor outpost builder. Every module joins only its parent, so an outpost
becomes a maze. This mod connects modules that sit side by side with facing doorways as well, using the
game's own hallway code.

**Status: prototype.** It builds at most two new side hallways per load and is single player only. See
`TESTING.md`.

Needs LuaCs and the Home & Harbor DLC. The mod contains no DLC code. It hooks two public game methods the DLC
calls while loading a player outpost, and builds the hallway with the public `OutpostGenerator.GenerateHallway`:

- after `PlacedModule.InitializeLoadedModules`, which runs while the outpost is still being put together at the
  map origin. New hallways are built here: the game's hallway code places a piece correctly only there, as it
  does for the DLC's own hallways.
- before `OutpostGenerator.SetDevicesPlayerTeamInteractable`, once the outpost is in place. This finishes the new
  hallways, reopens every side hallway the game sealed again, and logs near misses.

## Which doorways connect

Two sealed doorways connect when all of these hold:

- They are on different modules, on each module's outer edge, and face each other (left-right or up-down).
- The two modules' hulls are more than 32 px apart (closer than that, the game's hallway code stretches the
  modules' own rooms instead of placing a hallway) and at most 600 px apart.
- The doorway centres line up within 4 px across the passage. The builder snaps a parent link to exactly 0 px,
  so move the module until the doorways line up.
- No other room or hallway sits in the corridor between them.

A facing pair that misses one of these is a **near miss**. The console lists each near miss when the outpost
loads, with the reason and what to move: `offset 17 px: move MedicalModule_02 17 px left`,
`too close (20 px, needs > 32): move CrewModule_02 13 px right` or `corridor blocked`. Only facing pairs are
near misses: a doorway that points away from its neighbour is not listed. A near miss on a doorway that is
already connected is not listed either. Doorways at a docking port, doorways the module marks as not for use
between modules, and doorways already in a parent link are never used.

## When a pair fails

A pair can still fail when the hallway is built:

- no hallway module fits the pair (the game picks from the available hallway modules, modded ones included);
- the game's hallway code stops early because a doorway's gap is linked to no room (it prints its own error);
- the new hallway does not link to one of the doorways.

A doorway with no waypoint does not stop the game's hallway code: it logs an error and builds the hallway, so the
pair connects but bots may not path through it.

The mod then removes everything the attempt added, puts both doorways back exactly as they were, and logs
`FAILED, left sealed: <reason>` (for an existing hallway it could not reopen, `reopen FAILED, restored previous
state: <reason>`). If even that fails it logs `RESTORE FAILED` with both doorway IDs. A failed pair
does not use one of the two slots, so later pairs still connect.

Dev tool: `python -I tools/outpost_pairs.py <campaign>.save` lists candidate pairs and near misses in a save, read
only. It cannot see doors' "between modules" setting, module flags or docking ports, so it may list a pair the
mod skips.

Tests: `lua tests/run_tests.lua` runs the pair rules and the restore path against stub game objects.

## For outpost module authors

The mod reads only geometry and the game's own data: gap positions and orientation, hull bounds, and each
module's doors. It has no list of module names or sizes, so modded modules work without changes. The
hallway piece comes from the game's own `GenerateHallway`, which picks from the available hallway modules,
modded ones included. If no hallway fits a pair, the mod leaves that pair sealed and logs one line.

To keep a module from ever being side-connected (an airlock, a reactor room, a decorative module), add
`nomulticonnect` to its module flags in the outpost module info. Its parent link is not affected.

## Installing a test build

Download the zip from the [latest release](https://github.com/Co0pDawg/Baro-Outpost-Module-Multi-Connections/releases),
back up your campaign save, copy the `OutpostMultiConnect` folder into `<Barotrauma>/LocalMods/`, and enable it with
LuaCs in the Mods menu. `TESTER-README.txt` in the zip has the full usage notes.

## License

The code is MIT licensed (see `LICENSE`). Home & Harbor is a paid DLC by FakeFish/Undertow Games; this mod contains
none of its code and needs it to run.
