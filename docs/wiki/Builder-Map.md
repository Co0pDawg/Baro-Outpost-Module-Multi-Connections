# Builder map

The mod has an optional C# part that helps in the Home & Harbor outpost builder. It snaps modules you place or
drag so their doorways line up, colours doorway squares by whether they will connect (live while placing or
dragging a pending module), previews planned side hallways in green, and draws existing side hallways in blue.

It builds nothing. The hallways are still built by the Lua part when the outpost loads. The one thing it changes
is where a placed, pending or dragged module ends up.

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
| Green doorway square | The pair passes the connect rules (up to ten new hallways are built per load). |
| Red doorway square | A near miss. Hover over it for the reason, such as `near miss: offset 17 px: move MedicalModule_02 17 px left`. |
| Green hatched strip between two green squares | A planned side hallway involving a pending or newly placed module, which will be built when it finishes. |
| Blue hatched box at a doorway | The doorway already opens onto a side hallway. Its tooltip is `side hallway`. |
| Blue hatched strip between two blue boxes | The existing side hallway itself. |
| Green module outlines | The builder's own outlines, not the mod's. |
| Other doorway squares | Keep the builder's usual colours. |

Existing side links are blue (RGB 80, 160, 255), keeping them apart from the builder's green module outlines, the
green planned hallways and the green and red doorway squares.

A few details:

- The attached doorway of a pending or previewed module, and the parent doorway it attaches to, keep their usual
  colours.
- Pending modules and the placement preview colour their own doorway squares and facing neighbours green or red,
  updating live as you hover a new module or drag a pending module. When the drag ends or the preview detaches, the
  resting colours return.
- The blue boxes are drawn like the game's own doorway squares, but they take no clicks. You cannot place a new
  module on them; placing still works on the usual squares.
- The blue and green strips run the full doorway width across the passage. They follow a module while you place or
  drag it, and stay clipped to the map when you pan or zoom.
- A pair with a hallway at only one of its doorways is green too: that hallway is removed on the next load and
  the pair gets a new one.
- A module queued for removal is treated as already gone: its doorways get no mod colours or strips, and nothing
  snaps to it.

## Snap on placement and release

When you let go of a dragged placed module, the mod looks for a side doorway on it that faces a doorway on another
module (placed or pending) and is up to 24 px off. When you place a new module or drag a pending (waiting-to-be-built)
module, the snap range is 64 px (any red near-miss square that is off only along the drag axis), and downward snaps
are allowed because the mod re-runs the builder's own placement checks on the snapped spot. While hovering a new
module, the preview itself shifts to the snapped spot so clicking keeps what you see. If the preview shows no snap,
the click does not snap either.

When a snap applies, it moves the module so the two doorways line up at 0 px, as the builder does for a parent
link. The console logs once per click or release (never per frame):

`snapped <module> N px <direction> to line up with <other module>`

If several doorways qualify, the one with the smallest offset wins. An offset of 0.5 px or less is left as it is.
The other module must stay put: when you drag a placed module, the placed and pending modules attached beyond it
move with it, and a pair between two modules that both move does not snap.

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
| `no facing side doorway within 24 px along the drag axis` (or `64 px` for a new/pending module) | Nothing to line up, or the offset is across the drag axis. |
| `would move down` | A placed-module snap would move the module down. The builder's own checks below a placed module are not run again, so placed drags do not snap downwards (new and pending modules do, checked below). |
| `lining up with <module> would leave fewer connecting pairs (A -> B)` | The snap would break a pair that already lines up. |
| `its hallway would be N px long (allowed 0 to 2500)` | The module's parent-link hallway would leave the builder's own limit. |
| `lining up with <module> would overlap another module` | The snap would push the module into another one. |
| `lining up with <module> would place it below the airlock` | A new/pending module snap failed the builder's airlock check. |
| `lining up with <module> is blocked by a restricted module` | A new/pending module snap failed the builder's restricted-module check (such as above the rocket bay). |
| `the builder did not allow the spot in the preview` | The preview was red when you clicked. |
| `the placement preview is not working` | The live preview is off (see below), so the click leaves the module where the builder put it. |
| `its doorways could not be read` | The new module was left out of the colours and snaps. An earlier line says why. |
| `the map's scale could not be read` | The builder screen could not be read. |
| `builder screen or parent link not found` | The module has no parent link, or the builder screen could not be read. |
| `the builder's list of moved modules is not ready` | The mod could not read which modules the drag moved. |

Never snapped:

- the doorways of a parent link;
- doorways a pending module will attach to.

## After a Home & Harbor update

The C# part finds the builder screen by name. If a DLC update renames something, it logs one
`not found in Home & Harbor: <name>` line for each missing name, and turns off only the features that need it:

- `snap on release: off (a Home & Harbor name above is missing)`
- `doorway colours and side-link markers: off (a Home & Harbor name above is missing)`
- `side hallway strips: off (a Home & Harbor name above is missing)`, or
  `side hallway strips: off (they need the side-link markers)`
- `pending module colours and strips: off (a Home & Harbor name above is missing)`
- `live placement colours: off (a Home & Harbor name above is missing)`, or
  `live placement colours: off (they need doorway colours and pending module geometry)`
- `leaving out modules queued for removal: off (a Home & Harbor name above is missing)`
- `snap on placement: off (a Home & Harbor name above is missing)`
- `snap for pending modules: off (a Home & Harbor name above is missing)`

If every feature is off, the load line is
`builder screen part loaded, all features off (Home & Harbor names not found)`. Existing placed-module snap,
colours and blue strips keep working even if a newer name is missing. The builder still works as in vanilla, and
the side hallways still connect.

An error inside the builder turns off that one feature for the rest of the session and logs one line:
`snap error, snapping off for this session: ...`, `doorway marker error, doorway colours off for this session: ...`,
`side hallway strip error, strips off for this session: ...`, `live placement error, live placement colours off for
this session: ...`, `placement snap error, placement snap off for this session: ...` or `pending snap error,
pending snap off for this session: ...`. If new or pending modules caused the error, only their colours and snaps go
off (`new module error, new module colours and snaps off for this session: ...`). A single new module that cannot be
read is left out on its own (`new module left out of the colours and snaps: <module>: ...`); everything else keeps
working.

## Source

Written from: `OutpostMultiConnect/CSharp/Client/BuilderPatches.cs`,
`OutpostMultiConnect/CSharp/Client/PrefabGeometry.cs`,
`OutpostMultiConnect/CSharp/Client/PairRules.cs`, `OutpostMultiConnect/CSharp/Client/GameView.cs`,
`OutpostMultiConnect/CSharp/Client/Plugin.cs`, `docs/reference.md`, `TESTING.md`, `CHANGELOG.md`. Drag behaviour:
Home & Harbor DLC behaviour.
