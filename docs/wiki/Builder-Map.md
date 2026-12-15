# Builder map

The mod has an optional C# part that helps in the Home & Harbor outpost builder. It snaps a module you let go of
so its doorways line up, colours doorway squares by whether they will connect, and draws the side hallways on
the builder map.

It builds nothing. The hallways are still built by the Lua part when the outpost loads. The one thing it changes
is where a dragged module ends up.

## What you need

- CsForBarotrauma: LuaCs with C# scripting turned on.
- The first time a mod with C# loads, LuaCs asks whether to run its C# code. That code runs with full access to
  your computer, so allow it only if you trust the mod.
- It runs on your own game only (client side).

When it loads, the console shows `[OutpostMultiConnect] builder screen part loaded (C#)`.

Without CsForBarotrauma, or with C# turned off, the builder shows none of the help below, and the side hallways
still connect when the outpost loads.

## Colours

| On the map | Means |
|---|---|
| Green doorway square | The pair passes the connect rules. The mod still builds at most two new hallways per load. |
| Red doorway square | A near miss. Hover over it for the reason, such as `near miss: offset 17 px: move MedicalModule_02 17 px left`. |
| Blue hatched box at a doorway | The doorway already opens onto a side hallway. Its tooltip is `side hallway`. |
| Blue hatched strip between two blue boxes | The side hallway itself. |
| Green module outlines | The builder's own outlines, not the mod's. |
| Other doorway squares | Keep the builder's usual colours. |

Side links are blue (RGB 80, 160, 255). Blue keeps them apart from the builder's green module outlines and from
the green and red doorway squares.

A few details:

- A doorway that a queued (pending) module will attach to is never coloured.
- The blue boxes are drawn like the game's own doorway squares, but they take no clicks. You cannot place a new
  module on them; placing still works on the usual squares.
- The blue strip runs the full doorway width across the passage. It follows a module while you drag it, and it
  stays clipped to the map when you pan or zoom.
- A pair with a hallway at only one of its doorways is green too: that hallway is removed on the next load and
  the pair gets a new one.

## Snap on release

When you let go of a dragged module, the mod looks for a side doorway on it that faces a doorway on another
module and is up to 24 px off. If it finds one, it moves the module so the two doorways line up at 0 px, as the
builder does for a parent link. The console logs:

`snapped <module> N px <direction> to line up with <other module>`

If several doorways qualify, the one with the smallest offset wins. An offset of 0.5 px or less is left as it is.
The other module must stay put: when you drag a module, the modules attached beyond it move with it, and a pair
between two modules that both move does not snap.

The snap works on pairs that will connect (up to 4 px off) and on near misses whose only problem is the offset.
A near miss that is also too close, or blocked, does not snap.

A drag moves a module only along its attach axis, and so does the snap. An offset across that axis cannot be
snapped. For a module attached left-right, the snap can fix an up-down pair that is off sideways; for a module
attached up-down, it can fix a left-right pair that is off up or down.

A pair that already has a side hallway snaps too. The log adds `(its side hallway is rebuilt when the outpost
next loads)`. On that load the mod checks the hallway as described in [Side hallways](Side-Hallways.md) and
rebuilds it if it no longer fits.

### When it does not snap

The console says why, as `no snap for <module>: <reason>`:

| Reason | What it means |
|---|---|
| `no facing side doorway within 24 px along the drag axis` | Nothing to line up, or the offset is across the drag axis. |
| `would move down` | The snap would move the module down. The builder's own checks below a module are not run again, so the mod does not do this. |
| `lining up with <module> would leave fewer connecting pairs (A -> B)` | The snap would break a pair that already lines up. |
| `its hallway would be N px long (allowed 0 to 2500)` | The module's parent-link hallway would leave the builder's own limit. |
| `lining up with <module> would overlap another module` | The snap would push the module into another one. |
| `builder screen or parent link not found` | The module has no parent link, or the builder screen could not be read. |
| `the builder's list of moved modules is not ready` | The mod could not read which modules the drag moved. |

Never snapped:

- the doorways of a parent link;
- doorways a queued module will attach to;
- newly placed (pending) modules.

## After a Home & Harbor update

The C# part finds the builder screen by name. If a DLC update renames something, it logs one
`not found in Home & Harbor: <name>` line for each missing name, and turns off only the features that need it:

- `snap on release: off (a Home & Harbor name above is missing)`
- `doorway colours and side-link markers: off (a Home & Harbor name above is missing)`
- `side hallway strips: off (a Home & Harbor name above is missing)`, or
  `side hallway strips: off (they need the side-link markers)`

If every feature is off, the load line is
`builder screen part loaded, all features off (Home & Harbor names not found)`. The builder still works as in
vanilla, and the side hallways still connect.

An error inside the builder turns off that one feature for the rest of the session and logs one line:
`snap error, snapping off for this session: ...`, `doorway marker error, doorway colours off for this session: ...`
or `side hallway strip error, strips off for this session: ...`.

## Source

Written from: `OutpostMultiConnect/CSharp/Client/BuilderPatches.cs`,
`OutpostMultiConnect/CSharp/Client/PairRules.cs`, `OutpostMultiConnect/CSharp/Client/GameView.cs`,
`OutpostMultiConnect/CSharp/Client/Plugin.cs`, `docs/reference.md`, `TESTING.md`, `CHANGELOG.md`. Drag behaviour:
Home & Harbor DLC behaviour.
