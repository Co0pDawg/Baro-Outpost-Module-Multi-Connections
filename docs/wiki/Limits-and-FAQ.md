# Limits and FAQ

Version 0.2.1 is an early release. These are its limits, and answers to the questions players ask most.

## Limits

### Single player only

In multiplayer the mod builds no side hallways. It loads and logs `loaded (v0.2.1)`, and when the outpost loads it
lists no candidate pairs and no near misses. Each client would build its own hallway with its own entity IDs,
and multiplayer is not designed yet. If the C# part is on, the builder map may still show green and red squares
and green planned strips in multiplayer; nothing is built from them.

### Ten new hallways per load

The mod builds up to ten new side hallways each time the outpost loads. Further pairs are logged as
`skipped (limit 10): ...` and connect on later loads, up to ten at a time. A pair that fails to build
does not use one of the ten. Reopening an existing side hallway does not count either.

### Doorways must line up within 4 px

The builder lines up a parent link exactly, but leaves side doorways wherever you place or drag them. Without the
C# part there is no snap, so move the module by hand until the near-miss line goes away.

### One drag axis

Placing or dragging a module moves it only along its attach axis, and the snap follows the same rule. An offset
across that axis cannot be snapped.

### No power link

A side hallway is not a power connection between its two modules. The mod adds no wiring of its own. The game's
hallway code joins two modules' junction boxes only when each doorway has a junction box linked to it, and in
testing a side hallway did not join the two modules' power. Each module keeps its power through its parent
link, as before.

### A stocked cabinet blocks a removal

A cabinet or bracket in a side hallway that still holds items stops that hallway's removal, so its items are not
dropped where the hallway was. Empty it, then load again.

### Home & Harbor updates

A DLC update may switch off parts of the C# builder help. The console names what is missing, and the side
hallways still connect. See [Builder map](Builder-Map.md).

### Other mods

Another mod that changes how player outposts load, or the Home & Harbor builder screen, may conflict with this
one. The mod overrides no items or outpost modules and has no XML content, so its load order does not matter.

## FAQ

**Will it flood my outpost?**
A wrong connection could. Back up your campaign save before you try the mod. If a build fails, the mod puts both
doorways back exactly as they were.

**Two doorways face each other but nothing happened.**
Run `omc_pairs`. If the pair is listed as a near miss, do what its reason says. If it is not listed at all,
check that the doorways face each other, the modules are at most 600 px apart, the offset is at most 64 px, and
neither doorway is in a parent link, at a docking port, or on a module with the `nomulticonnect` flag. If the
pair is listed with no `[hallway present]` note, it may be waiting for a later load (up to ten per load).

**The console says to move a module 17 px. How do I move it exactly?**
With the C# part, drag it a little and let go near the right spot; a placed module snaps within 24 px along the
drag axis, and a new or pending module snaps within 64 px. Without it, drag by hand and load again until the
near-miss line goes away.

**I moved a module. Where did my hallway go?**
On the next load the mod checks every side hallway. If it no longer fits its pair, it is removed and, if the pair
still passes the rules, rebuilt where the pair is now. Moving a module 2 px or less along the passage keeps the
old hallway.

**I removed a module. Did I lose the items in its side hallway?**
No. Loose items, including things attached to the hallway's walls, are moved into the neighbouring module. Items
in containers stay in them. Only the hallway's own fixtures are removed.

**The builder shows green squares, but no hallway was built.**
Green means the pair passes the rules. The hallway is built on the load in which the module finishes (or the next
load for already-placed modules), up to ten per load. If the load logged `FAILED, left sealed: ...`, the build
failed; copy the line into a bug report.

**I got wet walking through a side hallway door.**
A hallway end a little short of its module leaves a sliver outside the rooms. The mod closes these seams on load
and logs `closed a N px seam at <module>`. If it keeps happening, report it.

**How do I see my side hallways?**
With the C# part, the builder map shows existing side hallways as blue boxes and a blue strip, and planned side
hallways for pending or previewed modules as green strips. With or without it, `omc_pairs` lists
`side hallway hull <ID>` for each built side hallway room.

**How do I turn the mod off?**
Disable it in the Mods menu. Side hallways it already built are part of the saved outpost, and disabling the mod
does not remove them. For an outpost without them, load a backup made before you used the mod.

## Troubleshooting

1. No `loaded (v0.2.1)` line: check that LuaCs is installed and enabled. LuaCs runs Lua only once a game session
   starts, so the line does not show at the main menu.
2. `patch FAILED`: the mod could not hook a game method. Report it with your game version.
3. No `builder screen part loaded (C#)` line: check that CsForBarotrauma is installed, that C# scripting is on,
   and that you allowed the mod's C# code when LuaCs asked.
4. `not found in Home & Harbor: <name>`: a DLC update renamed something. Only the C# help that needs it is off.
5. For any `FAILED`, `RESTORE FAILED`, `failed:` line or red text, copy the lines, your game version and your
   mod list into a bug report.

## Source

Written from: `OutpostMultiConnect/Lua/Autorun/init.lua`, `OutpostMultiConnect/CSharp/Client/BuilderPatches.cs`,
`OutpostMultiConnect/CSharp/Client/PairRules.cs`, `OutpostMultiConnect/filelist.xml`, `docs/reference.md`,
`TESTING.md`, `CHANGELOG.md`. Junction box wiring: Barotrauma game files. Drag behaviour: Home & Harbor DLC
behaviour.
