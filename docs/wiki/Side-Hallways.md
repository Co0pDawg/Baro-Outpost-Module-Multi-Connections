# Side hallways

A side hallway is a hallway the mod builds between two modules that are not parent and child. It is the same
hallway piece the game uses for its own links. The game picks the piece from the available hallway modules,
modded ones included.

## When hallways are built

All the work happens when your player outpost loads. The mod changes nothing while you play, and nothing in the
builder (the optional C# part only adjusts where a placed, pending or dragged module ends up; see
[Builder map](Builder-Map.md)).

On each load, right after finished module additions and queued removals are applied (before the outpost's physics
body is built), the mod:

1. Removes side hallways that no longer fit, because a module moved or was removed.
2. Closes small seams at the ends of the side hallways that stay.
3. Finds every pair of doorways that pass the rules below (including modules that just finished building on this
   load) and builds new hallways, up to ten per load.
4. Once the outpost is in place, keeps a second remove-only stale check as a safety net, reopens every side
   hallway, and lists the near misses.

A newly built module connects to every lined-up neighbour on that first load (no extra reload and no move
afterwards). Pairs left over after ten builds connect on later loads, up to ten at a time.

## Which doorways connect

Two sealed doorways connect when all of these hold:

- They are on different modules, and each is on its module's outer edge (not a doorway between two rooms of
  the same module).
- They face each other: side doors left-right, or stacked hatches up-down. A doorway that points away from its
  neighbour never counts.
- The two modules' hulls are more than 32 px apart and at most 600 px apart. Closer than that, the game's
  hallway code stretches the modules' own rooms instead of placing a hallway.
- The doorway centres line up within 4 px across the passage.
- Along the passage, the doorway centres are at most 728 px apart.
- No other room or hallway sits in the corridor between them.

Some doorways are never used:

- the doorways a module uses for its parent link;
- a doorway at a docking port;
- a door the module marks as not for use between outpost modules;
- every doorway on a module whose author added the `nomulticonnect` flag (see
  [Commands and settings](Commands-and-Settings.md)).

### When pairs compete

Each doorway joins at most one pair. When two pairs share a doorway, the mod keeps, in this order:

1. a pair that already has a side hallway;
2. a pair with a hallway at one of its doorways only;
3. the pair whose distance plus offset is smallest.

A pair whose corridor crosses the corridor of a pair already kept becomes a near miss with the reason
`corridor blocked`.

## Near misses

A pair that faces, is 600 px or less apart and is 64 px or less off, but breaks a rule above, is a near miss.
It stays sealed. When the outpost loads, the console lists each near miss with its reason and what to move:

- `offset 17 px: move MedicalModule_02 17 px left`. The doorways are more than 4 px off across the passage. For
  a left-right pair the advice says up or down; for an up-down pair, left or right.
- `too close (20 px, needs > 32): move CrewModule_02 13 px right`. The hulls are 32 px apart or less. The move
  brings the gap to 33 px. It always says right (for a left-right pair) or up (for an up-down pair).
- `corridor blocked`. Another room or hallway is in the way.

A near miss can have more than one reason, joined by `; `.

Some pairs are not listed at all:

- a pair more than 600 px apart, or more than 64 px off (so "too far" is never printed);
- a pair whose doorways do not face each other;
- a near miss on a doorway that is already in a pair that connects (its advice would be stale).

A pair that passes every rule but whose doorway centres are more than 728 px apart along the passage is dropped
without a log line.

## How a hallway is built

The mod builds the hallway with the game's own hallway code, while the outpost is still being put together, as
the game does for its own hallways. It then opens both doorways the way the game opens a doorway in use: the
doors are unstuck and usable, the walls that plug a doorless opening are switched off, and the doorway's
waypoints are switched on, so bots and outpost dwellers can path through. Once the outpost is in place, the mod
finishes the new hallway's items, links its oxygen, and lines up ladders in an up-down hallway.

The game's lock pass seals unused doorways on some loads. The mod reopens every side hallway after it, on every
load.

### Seams

A hallway end that stops just short of its module (0.5 to 2 px) leaves a sliver outside every room in the
doorway, and a player crossing it gets wet. The mod grows the hallway room to meet the module and logs
`closed a N px seam at <module>`. The fitted hallway is saved, so later loads log no seam line.

### When a build fails

A pair can still fail when its hallway is built:

- no hallway module fits the pair;
- the game's hallway code stops early because a doorway's gap is linked to no room (the game prints its own
  error);
- the new hallway does not link to one of the doorways.

Before every attempt the mod records both doorways. If the attempt fails, it removes everything the attempt
added, puts both doorways back exactly as they were, and logs `FAILED, left sealed: <reason>`. A failed pair
does not use one of the ten builds per load, so later pairs still connect. If even the restore fails, the log
line says `RESTORE FAILED` and names both doorway IDs.

## When a module moves or is removed

Moving or removing a side-linked module in the builder moves or removes its side hallway the next time the
outpost loads.

On each load the mod checks every side hallway. A hallway stays when the doorways at both ends still form a pair
that passes the rules, and it still fits that pair:

- it overlaps no module's room by more than 2 px;
- neither end stops more than 2 px short of its module's room;
- its centre across the passage is within 1 px of the centre between the two doorways.

Otherwise the mod removes it and logs `removed stale side hallway (<reason>) between <module> and <module>`.
The reason is one of:

- `no doorway at the other end` or `no doorway at either end` (a module was removed; the missing end is named
  `nothing`);
- a near-miss reason, such as `offset 20 px: move MedicalModule_02 20 px left`;
- `its doorways no longer pass the pair rules`;
- `overlaps <module> by N px` (a module moved closer);
- `N px away from <module>` (a module moved away);
- `off the doorways' centre by N px`, with one decimal, such as `by 1.5 px` (the pair was snapped or shifted).

A pair that still passes the rules then gets a new hallway where it is now, as any new pair does. So moving a
module 2 px or less along the passage keeps the old hallway, and moving it 3 px rebuilds it.

Because the mod's first check runs after queued module removals are applied, a removed module's hallway goes in
the same load (while the outpost is still loading). A second remove-only check once the outpost is in place stays
as a safety net; it never builds.

A doorway left without a partner is closed and sealed: its door is shut, and the mod runs the game's own lock
pass, which the game runs only on loads where the outpost changed. A doorless opening gets back the wall pieces
that plug it.

The check runs only when every module has loaded. A load that brings in the entrance alone removes nothing.

### Loose items

Nothing a player can move is deleted with a hallway. Items in a removed hallway that can be picked up, including
things attached to its walls (they are detached first), are moved into the neighbouring module. Each move logs
`moved loose item N into hull M`. Items inside containers stay in their container.

The hallway's own fixtures (lights, vents, walls, doors: items that cannot be picked up) are removed with it.

A fixture that still holds items, such as a stocked cabinet or bracket, stops the removal before anything
changes, so those items are not dropped where the hallway was. Empty it, then load again. The log line is
`STALE REMOVAL FAILED for side hallway hull <ID>`; the rest of that hallway stays in place.

### What is never removed

- A room no module owns that lies wholly inside a module is not a side hallway. It is left alone and logged as
  `skipped unowned hull <ID>: inside <module>'s hull bounds, not a side hallway`.
- Only a cluster the size of a hallway is ever removed: at most 3 rooms and 40 entities, at most 664 px long and
  400 px wide. Anything bigger, such as a module whose mod is no longer enabled, is left alone and logged as
  `unowned cluster at hull <ID> left alone (not shaped like a side hallway)`.

## Source

Written from: `OutpostMultiConnect/Lua/Autorun/init.lua`, `docs/reference.md`, `TESTING.md`, `CHANGELOG.md`.
