# Outpost Module Multi-Connections

A Barotrauma mod for the Home & Harbor outpost builder. Every module joins only its parent, so an outpost
becomes a maze. This mod connects modules that sit side by side with facing doorways as well, using the
game's own hallway code.

**Status: early release (v0.2.0).** It builds up to ten new side hallways per load and is single player only. See
`TESTING.md`.

Needs LuaCs and the Home & Harbor DLC. The mod contains no DLC code. It hooks two public game methods the DLC
runs while loading a player outpost, and builds the hallway with the public `OutpostGenerator.GenerateHallway`:

- before the `Barotrauma.SubmarineBody` constructor (`SubmarineBody(Submarine, bool)`), which runs inside the
  `Submarine` constructor after `PlacedModule.InitializeLoadedModules`, finished module additions and queued module
  removals, while the outpost is still at the map origin with no physics body yet. New hallways are built here (the
  game's hallway code places a piece correctly only there, and the physics body needs them before it is built), so
  a module that just finished building connects on that first load. Side hallways whose modules moved or were
  removed are removed here first.
- before `OutpostGenerator.SetDevicesPlayerTeamInteractable`, once the outpost is in place. This keeps a second
  stale check, finishes the new hallways, reopens every side hallway the game sealed again, and logs near misses.

## Documentation

The player wiki starts at [docs/wiki/Home.md](docs/wiki/Home.md): how side hallways are chosen and built, the
builder map colours and snap, the console commands, the limits, and a comparison with vanilla.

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
does not use one of the ten slots, so later pairs still connect.

## When a module moves or is removed

Moving or removing a side-linked module moves or removes its side hallway the next time the outpost loads. On
each load the mod checks every side hallway (rooms and fixtures no module owns). A hallway stays when the doorways
at both of its ends still form a pair that passes the connect rules above, and it still fits that pair: it overlaps
no module's room by more than 2 px, neither end stops more than 2 px short of its module's room, and its centre
across the passage is within 1 px of the centre between the two doorways. Otherwise the mod removes it and logs
`removed stale side hallway (<reason>) between <module> and <module or "nothing">`, for example
`(no doorway at the other end) between FarmingModule_01 and nothing` after the Crew module was removed, or
`(offset 20 px: move MedicalModule_02 20 px left) between AdminModule_02L and MedicalModule_02`. A pair that
still connects then gets a new hallway where it is now, as any new pair does, so a pair snapped from 3 px to 0 px
gets a lined-up hallway unless the old one is already within 1 px. Because the first check now runs after queued
module removals are applied, a removed module's hallway goes in the same load (and a second remove-only check once
the outpost is in place stays as a safety net). A doorway left without a partner is closed and sealed: on a load that
removed a hallway the mod closes its door and runs the game's own lock pass (`OutpostGenerator.LockUnusedDoors`)
before it reopens the side hallways that stay, since the game runs that pass only when the outpost changed.

Items a player can move in a removed hallway (anything that can be picked up, including things a player attached
to its walls, which are detached first) are moved into the neighbouring module, so nothing is lost; items inside
containers stay in their container. The hallway's own fixtures (lights, vents, walls, doors: items that cannot be
picked up) are removed with it. A doorway with no door that lost its partner gets back the wall pieces that plug
it. If a removal fails part way, the mod logs
`STALE REMOVAL FAILED for side hallway hull <ID>` and leaves the rest of that hallway in place. A hallway fixture
that holds items (a stocked cabinet or bracket) stops the removal before anything changes, so those items are not
dropped where the hallway was. A room no module
owns that lies wholly inside a module is not a side hallway: it is left alone and logged as `skipped`. Only a
cluster the size of a hallway is ever removed (at most 3 rooms and 40 entities, at most 664 px long and 400 px
wide); anything bigger, such as a module whose mod is no longer enabled, is left alone and logged as
`unowned cluster at hull <ID> left alone (not shaped like a side hallway)`. The check
runs only when every module loaded, so a load that brings in the entrance alone removes nothing.

Dev tool: `python -I tools/outpost_pairs.py <campaign>.save` lists candidate pairs and near misses in a save, read
only. It cannot see doors' "between modules" setting, module flags or docking ports, so it may list a pair the
mod skips.

Tests: `lua tests/run_tests.lua` runs the pair rules and the restore path against stub game objects.
`dotnet run --project tests/csharp` runs the same pair-rule cases, and the snap cases, against the C# port.

## For outpost module authors

The mod reads only geometry and the game's own data: gap positions and orientation, hull bounds, and each
module's doors. It has no list of module names or sizes, so modded modules work without changes. The
hallway piece comes from the game's own `GenerateHallway`, which picks from the available hallway modules,
modded ones included. If no hallway fits a pair, the mod leaves that pair sealed and logs one line.

To keep a module from ever being side-connected (an airlock, a reactor room, a decorative module), add
`nomulticonnect` to its module flags in the outpost module info. Its parent link is not affected.

## Optional C# part: the builder screen

`OutpostMultiConnect/CSharp/Client` adds help in the Home & Harbor outpost builder. It needs **CsForBarotrauma**
(LuaCs with C# scripting on). The first time a mod with C# loads, LuaCs asks whether to run its C# code. That code
runs with full access to your computer, so allow it only if you trust the mod. It is client only. It builds
nothing: the hallways are still built by the Lua part when the outpost loads. The one thing it changes is where a
placed, pending or dragged module ends up (the snap below).

- **Snap on release and placement.** When you let go of a dragged placed module, a side doorway on it that faces a
  doorway on another module (placed or pending), and is up to 24 px off along the drag direction, lines up at 0 px,
  as a parent link does. When you place a new module or drag a pending (waiting-to-be-built) module, the snap range
  is 64 px (any near miss that is off only along the drag axis) and downward snaps are allowed, checked against the
  builder's own overlap, airlock and restricted-module checks. While hovering a new module, the preview shows the
  snapped spot so clicking keeps what you see.
  The console logs `snapped <module> N px <direction> to line up with <other module>`, or why it did not snap.
  A drag moves a module only along its attach axis, so an offset across that axis cannot be snapped. A pair that
  already has a side hallway snaps too, and the log adds `(its side hallway is rebuilt when the outpost next
  loads)`: the hallway is checked on the next load as above. A doorway whose side hallway reaches it alone snaps
  too; that hallway is removed on the next load. Parent-link doorways and doorways a queued module will attach to
  are never snapped. The snap keeps the module's hallway within the builder's 0 to 2500 px, and is cancelled if it
  would overlap another module, fail the builder's placement rules (or move a placed module down), or break more
  connecting pairs than it makes.
- **Doorway colours (live while placing or dragging).** A doorway square on a placed, pending or previewed module
  (other than an attached parent-link doorway or a target doorway a pending/previewed module will attach to) turns
  green when its pair passes the connect rules above (the mod builds up to ten new hallways per load), and red for
  a near miss, with the reason as its tooltip (`near miss: offset 17 px: move MedicalModule_02 17 px left`).
  Squares update live while placing a new module or dragging a pending module, and return to their resting colours
  when the drag ends or the preview detaches.
- **Side hallways and planned hallways.** A doorway that already opens onto a side hallway gets a blue hatched box,
  like the game's own doorway squares, with the tooltip `side hallway`. Between the two boxes of a side-linked
  pair, a blue hatched strip marks the existing hallway; between the two squares of a connecting pair with a
  pending or newly placed module, a green hatched strip previews the side hallway that will be built when it
  finishes. Strips follow a module while you drag it. Blue keeps existing side links apart from the builder's green
  module outlines and the green and red doorway squares.

The rules are the Lua rules, ported to `PairRules.cs`; the two must change together. The C# part finds the
DLC's builder screen by name. If a DLC update renames something, it logs one `not found in Home & Harbor: <name>`
line per missing name and turns off only the features that need it. Without CsForBarotrauma, or with C# turned
off, everything above is missing and the Lua part works as before.

## Installing a test build

Download the zip from the [latest release](https://github.com/Co0pDawg/Baro-Outpost-Module-Multi-Connections/releases),
back up your campaign save, copy the `OutpostMultiConnect` folder into `<Barotrauma>/LocalMods/`, and enable it with
LuaCs in the Mods menu. `TESTER-README.txt` in the zip has the full usage notes.

The Steam Workshop page text and the publishing steps are in [docs/workshop/](docs/workshop/PUBLISHING.md).

## License

The code is MIT licensed (see `LICENSE`). Home & Harbor is a paid Barotrauma DLC; this mod contains
none of its code and needs it to run.
