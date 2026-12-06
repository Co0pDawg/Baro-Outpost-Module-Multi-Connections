# Prototype checks (v0.0.1)

**Back up your campaign save first.** A wrong connection can flood the outpost. Saves are in
`%LOCALAPPDATA%/Daedalic Entertainment GmbH/Barotrauma/`; copy the `.save` file somewhere safe.

The prototype connects at most **two** side pairs per player outpost and does nothing in multiplayer. Report each check as `# pass/fail note`.
Console lines start with `[OutpostMultiConnect]`; the logs land in `ConsoleLogs/`.

0. Load the campaign (LuaCs runs Lua only once a game session starts, not at the main menu): the console shows `[OutpostMultiConnect] loaded (prototype)`.
1. Load the campaign and dock at the Research player outpost. The console shows `1 candidate pair(s)` or
   more and, for the first, `hallway built (N entities)` or `FAILED: ...` (copy the whole line).
2. Expected pair in your save: the up-down hatch between the Admin module and the Medical module (gaps 3124
   and 3418). Walk through it both ways. Note whether it looks like a normal vanilla connection.
3. Open the console and run `omc_pairs`: the pair shows `[hallway present]` and one or more
   `side hallway hull` lines.
4. Water: watch the new hallway for a minute. No flooding, no leak warnings, oxygen normal.
5. Bots: order a bot to a spot whose shortest path uses the new connection (e.g. Medical to Admin). It walks
   through it.
5b. Outpost NPCs (dwellers) also walk through the new connection when their route uses it.
6. Save and quit, then load again (no builder changes). The connection is still open, `omc_pairs` shows the
   hallway once (not two hallways stacked), and the console says `reopened (hallway already there)`.
7. Add a module elsewhere with the builder and let it build. After the next load, the side connection is still
   open and still single.
8. Remove the Admin or Medical module (on a backup save). Expected prototype gap: the side hallway may stay
   behind. Note what happens: flooding, a floating hallway piece, or nothing. `omc_pairs` lists any orphan
   `side hallway hull`.
9. Anything odd in the console (errors, `FAILED`, red text): paste the lines.

## Modded modules (after the prototype passes)

10. A modded module with a different size or gap layout (a Workshop Home & Harbor module pack, or a local
    test copy of a vanilla module that is never published), placed next to another module with facing
    doorways: `omc_pairs` lists the pair and the hallway fits it.
11. The same module with `nomulticonnect` added to its module flags: `omc_pairs` no longer lists it, and no
    side hallway is built.
12. A pair with no suitable hallway module: the console says `FAILED, left sealed`, both doorways stay locked,
    and other pairs still connect.
