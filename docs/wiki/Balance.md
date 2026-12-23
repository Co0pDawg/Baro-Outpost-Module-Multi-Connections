# Balance

How the mod compares with the vanilla game and the Home & Harbor DLC. Distances are in game pixels (px). The
"why" column gives the reason the mod's code, docs/reference.md, CHANGELOG or test plan states; "not stated" means none of
them gives one.

Two different distances appear below. The mod's 32 px and 600 px are measured between the two modules' hull
edges. The builder's 0 to 2500 px limit is measured between the two doorways of a parent link, along the
attach axis.

## Pair rules

| Setting | Vanilla | This mod | Why |
|---|---|---|---|
| Links per module | 1 parent link: every module joins only its parent | The parent link, plus a side link at each doorway that passes the rules | Without it an outpost "becomes a maze" (docs/reference.md). |
| Which doorways | The doorways of the parent link | Sealed doorways on a module's outer edge that face a doorway on another module | Not stated. |
| Alignment across the passage | 0 px: the builder lines up a parent link exactly | Within 4 px | Not stated. |
| Snap range (C# part) | No snap for side doorways | Up to 24 px for placed modules, up to 64 px for new/pending modules along the drag axis, snapped to 0 px | 64 px matches `NEAR_MISALIGN`, so any near-miss red square off only along the drag axis snaps when placing or adjusting a pending module. |
| Near-miss report | None | Facing pairs up to 64 px off and up to 600 px apart are listed with what to move | Not stated. |
| Corridor | n/a | No other room or hallway may sit between the doorways | Not stated. |
| Doors at a docking port | The game's lock pass leaves them alone | Never used | It mirrors the game's lock pass, which leaves a door at a docking port alone (code comment). |
| Doors marked not for use between modules | Not used for module links | Never used | Not stated. |
| Opting a module out | n/a | Add `nomulticonnect` to its module flags | For "an airlock, a reactor room, a decorative module" (docs/reference.md). |
| Which pair wins a shared doorway | n/a | An existing hallway, then a hallway at one end, then the smallest distance plus offset | Not stated. |

## Hallways

| Setting | Vanilla | This mod | Why |
|---|---|---|---|
| Minimum gap between hulls | A hallway of 32 px or less gets no hallway piece, and one of its two doors is removed | More than 32 px | At 32 px or less "the game's hallway code stretches the modules' own rooms instead of placing a hallway" (docs/reference.md). |
| Maximum gap | The builder keeps a parent-link hallway between 0 and 2500 px (between the doorways) | At most 600 px between the hulls | Not stated. |
| Doorway centres along the passage | n/a | At most 728 px apart (600 + 128) | Not stated. |
| Minimum hallway length setting | 0 for player outposts; 200 for the generated outposts in the game files | Not used | n/a |
| Hallway piece | Picked by the game from the available hallway modules, modded ones included | The same: built with the game's own hallway code | Not stated. |
| Kept on reload when a module moved | n/a | Kept if it overlaps no module by more than 2 px, stops no more than 2 px short, and is within 1 px of the doorways' centre; otherwise rebuilt | "Hallways follow moved or removed modules" (CHANGELOG). |
| Seam at a hallway end | n/a | An end 0.5 to 2 px short is grown to meet the module | A sliver outside every room in the doorway gets a player wet (code comment). |
| Largest cluster the mod removes | n/a | 3 rooms, 40 entities, 664 px long, 400 px wide | Anything bigger, "such as a module whose mod is no longer enabled, is left alone" (docs/reference.md). |
| Loose items in a removed hallway | n/a | Moved into the neighbouring module | "So nothing is lost" (docs/reference.md). |
| Stocked cabinet or bracket | n/a | Stops the removal | So its items are not dropped where the hallway was (docs/reference.md). |
| Power between the two modules | The game's hallway code wires the two modules' junction boxes when each doorway has one linked to it | The mod adds no wiring of its own; in testing a side hallway did not join the two modules' power | Not stated. |

## Builder help (C# part)

| Setting | Vanilla | This mod | Why |
|---|---|---|---|
| Doorway colours | The builder's usual doorway squares; green module outlines | Green: will connect. Red: near miss, with the reason as a tooltip (placed, pending and placement preview, live while moving) | Not stated. |
| Side hallways on the map | n/a | Blue (RGB 80, 160, 255) hatched boxes and strips for existing side hallways; green hatched strips for planned side hallways involving pending or previewed modules | Blue keeps existing side links apart from the builder's green module outlines (CHANGELOG); green previews hallways that will be built when a new module finishes. |
| Drag axis | Placing or dragging moves a module only along its attach axis | The snap follows the same axis | Not stated. |
| Smallest snap | n/a | More than 0.5 px | Not stated. |
| Snap and the parent-link hallway | 0 to 2500 px | The snap keeps the same limit | "The builder keeps a parent-link hallway between 0 and 2500 px long; so does the snap" (code comment). |
| Snap downwards | n/a | Never for placed modules; allowed for new/pending modules (with the builder's own checks re-run) | Placed-module drags do not re-run the builder's checks below a module; new/pending module snaps re-run the builder's overlap, airlock and restricted-module checks. |
| Snap that breaks a pair | n/a | Cancelled when it would leave fewer connecting pairs | It "breaks an aligned pair" (code comment). |
| Snap into another module | The builder refuses overlapping moves | Cancelled | Not stated. |

## Limits

| Setting | Vanilla | This mod | Why |
|---|---|---|---|
| New side hallways per load | n/a | 10 | Enough for a module with several facing neighbours to connect to all of them in one load. |
| A failed build | n/a | Does not use one of the 10 | So later pairs still connect (docs/reference.md). |
| Multiplayer | The builder works in multiplayer | Early trial: the server and every client build the same side hallways while the outpost loads | "every machine builds the outpost itself from the same saved XML" (code comment), as the game's own parent-link hallways are built. |
| Queued (pending) modules | n/a | Coloured live, snapped up to 64 px, previewed with green strips, and side-connected on the same load in which they finish building | So a new module connects from its first placement with no extra reload or move afterwards. |

## Source

Written from: `OutpostMultiConnect/Lua/Autorun/init.lua`, `OutpostMultiConnect/CSharp/Client/PairRules.cs`,
`OutpostMultiConnect/CSharp/Client/BuilderPatches.cs`, `docs/reference.md`, `CHANGELOG.md`, `TESTING.md`. Vanilla values:
Barotrauma game files (hallway length settings, the 32 px two-door hallway threshold, junction box wiring, doors
not for use between modules) and
Home & Harbor DLC behaviour (one parent link per module, the 0 px parent-link alignment, the 0 to 2500 px
hallway limit, the drag axis, multiplayer).
