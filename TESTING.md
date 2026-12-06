# Prototype checks (v0.0.1)

**Back up your campaign save first.** A wrong connection can flood the outpost. Saves are in
`%LOCALAPPDATA%/Daedalic Entertainment GmbH/Barotrauma/`; copy the `.save` file somewhere safe. If your save
already has side hallways from an earlier build of the mod, start from a backup made before that build.

The prototype builds at most **two** new side hallways per load and does nothing in multiplayer. Report each check
as `# pass/fail note`. Console lines start with `[OutpostMultiConnect]`; the logs land in `ConsoleLogs/`. Pairs
are named by module (`FarmingModule_01 (module 7, gap N)`); the gap IDs in game differ from the IDs in the save.

Numbering changed from the previous list: old 3 → 4, 4 → 6, 5/5b → 7/7b, 6 → 8, 7 → 9, 8 → 13, 9 → 15,
10 → 16, 11 → 17, 12 → 18; 3, 5, 10, 11, 12 and 14 are new.

0. Load the campaign (LuaCs runs Lua only once a game session starts, not at the main menu): the console shows
   `[OutpostMultiConnect] loaded (prototype)`.
1. Dock at the Research player outpost. The console shows `1 candidate pair(s)` and, for the pair,
   `hallway built (N entities)` or `FAILED, left sealed: ...` (copy the whole line), then
   `reopened (hallway already there)` for it once the outpost is in place.
1b. On the map (sonar or the outpost map) the new hallway sits between the Farming and Crew doors, and standing in
   it gives no pressure damage and no water.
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
13. Remove the Farming or Crew module (on a backup save). Expected prototype gap: the side hallway stays behind.
    Note what happens: flooding, a floating hallway piece, or nothing. `omc_pairs` lists it as a
    `side hallway hull`, and the console logs `orphan hallway at gap N` if the remaining doorway faces another.
14. Multiplayer: host a multiplayer campaign with the mod enabled. The mod logs `loaded (prototype)` but builds
    nothing and logs no candidate pairs.
15. Anything odd in the console (errors, `FAILED`, `RESTORE FAILED`, `failed:` lines, red text): paste the lines.

## Modded modules (after the prototype passes)

16. A modded module with a different size or gap layout (a Workshop Home & Harbor module pack, or a local
    test copy of a vanilla module that is never published), placed next to another module with facing
    doorways: `omc_pairs` lists the pair and the hallway fits it.
17. The same module with `nomulticonnect` added to its module flags: `omc_pairs` no longer lists it, and no
    side hallway is built.
18. A pair with no suitable hallway module (for example a local test copy of the outpost module set with the
    hallway modules removed): the console says `FAILED, left sealed: no hallway was built ...` for that pair.
    Both doorways stay locked, a door there cannot be opened, there is no hole in the wall, and in the builder the
    doorway still shows as a doorway. A third facing pair, if your outpost has one, still connects: a failure
    does not use one of the two slots.
