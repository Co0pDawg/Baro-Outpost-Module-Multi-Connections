# Release checks (v0.3.0)

**Back up your campaign save first.** A wrong connection can flood the outpost. Saves are in
`%LOCALAPPDATA%/Daedalic Entertainment GmbH/Barotrauma/`; copy the `.save` file somewhere safe. If your save
already has side hallways from an earlier build of the mod, start from a backup made before that build.

The mod builds up to **ten** new side hallways per load; multiplayer is a trial (checks 36 to 44). Report each check
as `# pass/fail note`. Console lines start with `[OutpostMultiConnect]`; the logs land in `ConsoleLogs/`. Pairs
are named by module (`FarmingModule_01 (module 7, gap N)`); the gap IDs in game differ from the IDs in the save.

Numbering changed from the previous list: old 3 → 4, 4 → 6, 5/5b → 7/7b, 6 → 8, 7 → 9, 8 → 13, 9 → 15,
10 → 16, 11 → 17, 12 → 18; 3, 5, 10, 11, 12 and 14 are new; 26 to 35 cover initial placement and pending modules.
Checks 28 to 30 test the Lua part and work without C# too.

0. Load the campaign (LuaCs runs Lua only once a game session starts, not at the main menu): the console shows
   `[OutpostMultiConnect] loaded (v0.3.0)`.
1. Dock at the Research player outpost. The console shows `1 candidate pair(s)` and, for the pair,
   `hallway built (N entities)` or `FAILED, left sealed: ...` (copy the whole line), then
   `reopened (hallway already there)` for it once the outpost is in place.
1b. On the map (sonar or the outpost map) the new hallway sits between the Farming and Crew doors, and standing in
   it gives no pressure damage and no water.
1c. Seam: walk slowly through both doors of the Farming/Crew side hallway, both ways, stopping in each doorway. The
   player never gets wet (no wet overlay or dripping, no water sound) at any point. On the first load after updating
   the mod the console shows `closed a 1 px seam at FarmingModule_01` (once per hallway end that was short); the
   fitted hallway is saved, so later loads log no seam line, and that is a pass.
2. Expected pair in your save: the left-right door between the Farming module and the Crew module (160 px apart).
   Walk through it both ways. Note whether it looks like a normal vanilla connection: both doors open, no wall
   left in either doorway.
3. Expected near miss: the up-down hatch between the Admin module and the Medical module. The console shows
   `near miss: up-down AdminModule_02L ...: offset 17 px: move MedicalModule_02 17 px left`, and both hatches
   stay sealed.
4. Open the console and run `omc_pairs`: the Farming/Crew pair shows `[hallway present]`, the Admin/Medical near
   miss is listed with its reason, and one or more `side hallway hull` lines follow.
5. Hallway items: open and close both doors of the new hallway; switch its lights (if it has any) and check they
   are powered. Everything works as in a parent-link hallway.
6. Water and air: watch the new hallway for a minute. No flooding, no leak warnings, and the oxygen in the
   hallway stays normal (no low-oxygen overlay).
7. Bots: order a bot to a spot whose shortest path uses the new connection (e.g. Crew to Farming). It walks
   through it.
7b. Outpost NPCs (dwellers) also walk through the new connection when their route uses it.
8. Save and quit, then load again (no builder changes). The connection is still open, `omc_pairs` shows the
   hallway once (not two hallways stacked), and the console says `reopened (hallway already there)` or builds
   nothing new.
9. Add a module elsewhere with the builder and let it build. After the next load, the side connection is still
   open and still single, and the console says `reopened (hallway already there)`.
10. Move the Medical module 17 px left in the builder (as the near-miss line says). After the next load the
    Admin/Medical pair is listed as a candidate and gets a hallway; climb it both ways, and order a bot up and
    down it.
11. Too close: move a module so its doorway sits 32 px or less from a facing doorway (on a backup save). The
    console lists the pair as `near miss ... too close (N px, needs > 32): move <module> M px right` (or `up`),
    where M brings the gap to 33 px, and both doorways stay sealed.
12. Not facing or not lined up: a doorway that faces away from its neighbour is not listed at all; a facing pair
    more than 4 px off is listed as `near miss ... offset N px: move ...`. Both stay sealed.
13. Removal: on a backup save, drop an item (a toolbox, say) in the Farming/Crew side hallway, save, then remove the
    Crew module in the builder. On the load that applies the removal (one load, not two) the console shows
    `removed stale side hallway (no doorway at the other end) between FarmingModule_01 and nothing` and
    `moved loose item N into hull M`. The hallway is gone
    (no floating piece on the map, `omc_pairs` lists no `side hallway hull` for it), Farming's doorway there is
    sealed (the door is closed and cannot be opened, no hole in the wall), nothing floods, and the dropped item lies in the
    Farming module. No `STALE REMOVAL FAILED` line. Admin/Medical still opens. If you attached a lamp or similar to
    the hallway wall before, it now lies loose in the Farming module. A doorway with no door (a plain opening) left
    without a partner shows a wall again.
13b. Move: on a backup save, move the Crew module along the Farming/Crew passage in the builder (closer or further,
    still more than 32 px from Farming and lined up). After the next load the console shows `removed stale side
    hallway (...)` for the old hallway and `hallway built (N entities)` for the pair: the hallway now sits between
    the two doorways where they are, not where they were. Walk through it both ways; no water. Moving a module
    2 px or less along the passage keeps the old hallway (no `removed` line); 3 px closer logs `overlaps ...`,
    3 px further logs `3 px away from ...`.
14. Multiplayer: see the two-player checks 36 to 44 below.
15. Anything odd in the console (errors, `FAILED`, `RESTORE FAILED`, `failed:` lines, red text): paste the lines.

## Modded modules (after the checks above pass)

16. A modded module with a different size or gap layout (a Workshop Home & Harbor module pack, or a local
    test copy of a vanilla module that is never published), placed next to another module with facing
    doorways: `omc_pairs` lists the pair and the hallway fits it.
17. The same module with `nomulticonnect` added to its module flags: `omc_pairs` no longer lists it, and no
    side hallway is built.
18. A pair with no suitable hallway module (for example a local test copy of the outpost module set with the
    hallway modules removed): the console says `FAILED, left sealed: no hallway was built ...` for that pair.
    Both doorways stay locked, a door there cannot be opened, there is no hole in the wall, and in the builder the
    doorway still shows as a doorway. Another facing pair, if your outpost has one, still connects: a failure
    does not use one of the ten slots.

## Builder screen (optional C# part, needs CsForBarotrauma)

Allow the mod's C# code when LuaCs asks. Use a backup save. The console shows
`[OutpostMultiConnect] builder screen part loaded (C#)` once the game has loaded, and no `not found in Home & Harbor`
line.

19. Snap: in the builder, drag the Medical module a little left or right and let go near its Admin doorway (it starts
    17 px off). It lines up, and the console logs `snapped MedicalModule_02 N px left to line up with AdminModule_02L`
    (or `right`). Save, reload: the Admin/Medical pair gets a hallway. This needs Medical's parent link to be
    left-right, so the drag moves it sideways; if the drag moves it up and down, check 20 applies instead.
20. No snap across the drag axis: drag a module whose side doorway is off in the direction the drag cannot move it
    (for example a module attached left-right, with an up-down offset to its neighbour). Nothing snaps, and the console
    logs `no snap for <module>: no facing side doorway within 24 px along the drag axis`.
21. Squares: before the snap, the Admin and Medical doorway squares are red, and hovering shows
    `near miss: offset 17 px: move MedicalModule_02 17 px left`. A pair that passes the connect rules shows two green
    squares (up to ten new hallways are built per load).
    Other doorway squares keep their usual colours.
22. Side-link boxes: the doorways of an existing side hallway (Farming/Crew, Admin/Medical) show a blue hatched box,
    drawn like the game's own doorway squares, and hovering shows `side hallway`. A blue hatched strip fills the
    hallway between the two boxes, the full doorway width across, and stays clipped to the map when you pan or zoom.
    Dragging one of the modules stretches or shortens the strip with it. Clicking a box does nothing. Placing a
    new module still works on the usual orange squares; the blue boxes are not placement targets. Green and red
    squares keep their meaning (will connect, near miss).
23. C# off: disable C# scripting (or remove CsForBarotrauma) and load. `[OutpostMultiConnect] loaded (v0.3.0)` still
    shows and checks 1 to 4 and 28 still pass (for 28, place the module lined up by eye); the builder shows no mod doorway colours, no blue/green side-hallway strips
    and no snap (the builder's own green module outlines still show).
24. DLC update safety: after a Home & Harbor update, load once with the console open. Each renamed DLC name gives one
    `not found in Home & Harbor: <name>` line and one or more `<feature>: off` lines, the game does not crash, and the builder still
    works as vanilla. A later error inside the builder logs one `... off for this session` line and nothing more.
25. Snap a connected pair: drag the Medical module a little sideways and let go near Admin (their side hallway is
    there, 3 px off). It snaps, and the console logs `snapped MedicalModule_02 3 px left to line up with AdminModule_02L
    (its side hallway is rebuilt when the outpost next loads)` (or `right`). Save and reload: `omc_pairs` shows the
    pair `[hallway present]` at `offset 0 px`, and the hallway opens at both ends. If the old hallway was more than
    1 px off the new centre, the load logs `removed stale side hallway (off the doorways' centre by N px)` and
    `hallway built`; snapping Medical 3 px left leaves the save's Admin/Medical hallway 1 px off, so it stays.
26. Place a new module beside a neighbour: choose a purchasable module and hover it on a free doorway so that it sits
    above, below or beside another module whose doorway faces one of its own (for example on a side door of a module
    that has another module with a bottom hatch above that side). Move the mouse slowly along the attach axis, away
    from the parent and back. When the two facing doorways are nearly lined up (within 64 px, about the width of half
    a hatch), the ghost jumps to the lined-up spot, both facing doorway squares turn green and a green hatched strip
    joins them. A square turns red, with the reason as its tooltip, only where the snap cannot help: the doorways
    are off across the attach axis, or lining up is not allowed there. Move away so the ghost detaches:
    the resting doorway colours return. Click to place while snapped: the console logs one `snapped ...` line, the
    new pending module lands at the snapped spot, its facing doorway square and the neighbour's square stay green,
    the green planned strip stays drawn, and the attached parent doorway keeps its usual colour.
27. Drag a pending module: drag the pending module from check 26 along its attach axis. While dragging, its doorway
    squares and facing neighbour squares recolour live (green when aligned, red with tooltip on near miss, normal
    when moved away) and the green planned strip follows. Let go nearly lined up with a facing doorway: it snaps, the console logs one `snapped ...` line, the pending square
    moves to the snapped spot, and resting colours and green strip refresh. Drag it into an invalid overlapping spot
    and release: it snaps back to its previous position and the resting colours return. Repeat with a module placed on
    a top or bottom hatch, letting go a little above the lined-up spot: it snaps down.
28. First-load build: finish construction of the newly placed module from check 26/27. Hover or click the waiting module on
    the builder map for its construction progress, and play rounds until it is done, then dock at the outpost. On that very first load (no extra reload, no move afterwards), the
    console logs `hallway built (N entities)` and `reopened (hallway already there)` for the new side hallway. Walk
    through both doors both ways: it is walkable, dry (no wet overlay or dripping, no seam wetness), powered and
    oxygenated. Save, quit and reload: the side hallway is still there, single, and open.
29. Multiple neighbours in one load: place a new module so two (or more) of its doorways face neighbouring modules
    (both pairs show green squares and green strips on the builder map). Finish construction: on that first load,
    every facing neighbour connects (all side hallways built in one load, up to 10). Walk through each one.
30. Simultaneous removal and finish: on a backup save, place a new module as in check 26. When it has one
    construction step left, queue the removal of a side-linked module elsewhere, then play the round that finishes
    the new module. On the next load the console shows `removed stale side hallway ...` before
    `N candidate pair(s) in <outpost>`, then `hallway built (N entities)` for the new module. The doorway left behind
    is closed and sealed, nothing floods, and `omc_pairs` lists no `side hallway hull` for the removed module.
31. All four sides: repeat check 26 with the new module on a left, a right, a top and a bottom doorway (cancel each one
    again if you don't want it). Each time the ghost snaps towards the facing doorway, never away from it, and the
    placed module stays where the ghost was. Zoom the map far out and repeat one: the click still keeps the spot the
    ghost showed, and the doorway squares keep the colours they had before the click.
32. No snap shown, no snap made: zoom the map far out and hover a new module just outside the snap range, so the facing
    squares are red or plain and the ghost does not jump. Click. The module is placed where the ghost was, the squares
    keep their colours, and the console logs `no snap for <module>: ...` and no `snapped ...` line. Try it a few times
    right at the edge of the range.
33. Modules queued for removal: queue the removal of a module, then hover a new module so that one of its doorways
    faces it. Its doorways stay uncoloured, no green strip appears and the ghost does not jump to it. Cancel the
    removal, choose the new module again and hover the same spot: it now turns green and snaps.
34. Built module with a waiting one: place a new module on a built module (not the airlock) and leave it waiting. Drag
    the built module: the waiting one moves with it. Then place a new module next to another built module and drag that
    built module until a doorway nearly lines up (within 24 px) with one on the waiting module. It snaps, with one
    `snapped ... to line up with ...` line.
35. Refused snaps: hover a new module so that lining up would push it below the airlock, onto another module or above a
    rocket bay. The ghost does not jump there. If the spot itself is allowed, clicking logs
    `no snap for <module>: lining up with ... would place it below the airlock` (or `would overlap another module`, or
    `is blocked by a restricted module`) and the module stays where the ghost was.

## Multiplayer (trial, two players)

Two players in a multiplayer campaign that has the Research player outpost (a copy of the save). Use a backup.
The server (the host, or the dedicated server) and every player need LuaCs and this mod enabled: a machine with the
package but without LuaCs builds no side hallways and fails the level check, and the mod cannot detect it. This trial
version is not on the Workshop, so the game cannot offer it for download: copy the same trial `OutpostMultiConnect`
folder into `LocalMods` on every machine (the host's game, the dedicated server's folder, each player's game). Open the console (F3) on both; the server's lines are in the host's
console (or the dedicated server's window). Each machine prints `[OutpostMultiConnect] loaded (v0.3.0)`.

36. Load: the host starts a round at the player outpost. Both players get into the round: no
    `Level equality check failed` error and no disconnect. Both consoles show the same `N candidate pair(s)` line and
    the same `hallway built`, `reopened` and `removed stale side hallway` lines.
37. Signatures: both consoles show the same
    `multiplayer: <N> side hallways, entity IDs <first>-<last>, signature <number>` line, and the server logs
    `multiplayer: <client name> matches` for the client (and for the host's own client), with no
    `multiplayer: MISMATCH` line. Run `omc_pairs` on both before anyone moves a loose item in a side hallway: the
    signature line is the same again (it covers loose items, so moving one changes it).
38. Walk: each player walks through every side hallway both ways. No wall, no water, no pressure damage, and each
    player sees the other walk through.
39. Doors, ladders, oxygen: each player opens and closes both doors of a side hallway, and the other sees the
    change; climb a ladder in an up-down side hallway; the oxygen in the hallway stays normal on both. Nobody is
    disconnected.
40. Save and load: end the round at the outpost (the server saves), then start the next round there. Checks 36 and
    37 pass again, and the side hallways are still there, single, and open.
41. Snap: in the builder, the client moves a module with the snap (check 19 or 25) so a new pair lines up, then the
    round ends and the next one starts. Both players see the same new side hallway; check 37 passes.
42. Late join: a player joins mid-round while the outpost is loaded. They load in without an error, the server logs
    `multiplayer: <their name> matches`, and they can walk the side hallways.
43. Without the mod: a player who does not have the trial package (or has an older version) tries to join. The game
    refuses them, or offers a download only if the server can share that version, before the round; nobody joins
    with a different version. Then a player who has the package but LuaCs disabled joins: expect
    `Level equality check failed` for them (the mod cannot prevent it); note what happens.
44. Dedicated server: repeat checks 36, 37 and 42 with a dedicated server and one client.
