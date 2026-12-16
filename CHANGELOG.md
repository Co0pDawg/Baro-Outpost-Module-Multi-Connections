# Changelog

## 0.2.1 (2026-12-15)

- Fixed the builder map part (optional C#) crashing the first time the outpost builder opened in 0.2.0. Existing side
  hallways were not drawn in blue, and the green and red doorway squares, placement preview and placement snaps
  were off for the rest of the session. The side hallways themselves were not affected.
- The builder map no longer marks a hatch with a submarine docked to it as a blue side hallway.

## 0.2.0 (2026-12-15)

- Newly built modules now connect to every lined-up neighbour on the same load in which they finish building (no
  extra reload or move afterwards).
- Raised the per-load build cap from 2 to 10 new side hallways, so a module with several facing neighbours connects
  to all of them in one load.
- Builder map (optional C# part):
  - Pending (waiting-to-be-built) modules and the placement preview now colour their doorway squares and facing
    neighbours green (will connect) or red (near miss), updating live as you place or drag a pending module.
  - Planned side hallways involving a pending or newly placed module are drawn as green hatched strips (existing
    side hallways stay blue).
  - Placing a new module or dragging a pending module snaps its hallway length up to 64 px along the drag axis
    (including downwards), checked against the builder's own overlap, airlock and restricted-module checks. The
    placement preview shows the snapped spot while hovering so clicking keeps what you see.
  - Dragging a placed module can now snap to a pending neighbour, and pending modules attached to a dragged module
    move with it during snap checks.
  - Modules queued for removal no longer count: nothing turns green for them, and nothing snaps to them.

## 0.1.1 (2026-12-09)

- Side hallways are now drawn on the outpost builder map: a blue hatched box at each side-linked doorway and a
  blue hatched strip across the hallway, like the builder's own parent-link hallways. Blue keeps them apart from
  the builder's green module outlines; green and red doorway squares still mean "will connect" and "near miss".
- Marked compatible with Barotrauma 1.15.38.1 (the hotfix); the hooked game methods are unchanged.
- New Workshop preview image in the same blue.

## 0.1.0 (2026-12-06)

First release: side hallways between facing Home & Harbor outpost modules, built when the player outpost
loads; hallways follow moved or removed modules; near-miss advice in the console; optional C# builder help
(snap, green and red doorways, side hallway boxes); the 1 px door seam closed. Single player only.
