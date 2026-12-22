# Commands and settings

The mod has no settings menu and no config file. It has two console commands, its log lines, and one flag for
module authors.

Open the console with F3. Every line the mod prints starts with `[OutpostMultiConnect]`. The logs are also saved
in the game's `ConsoleLogs/` folder.

## Console commands

### omc_pairs

Lists, for the player outpost that is loaded:

- a summary: `<outpost>: N candidate pair(s), M near miss(es)`;
- each pair that passes the rules, with `[hallway present]` when its side hallway is already there, or
  `[orphan hallway at gap N]` when only one of its doorways opens onto a side hallway;
- each near miss with its reason, as on load;
- each side hallway room: `side hallway hull <ID>`;
- the side hallways' signature: `multiplayer: <N> side hallways, entity IDs <first>-<last>, signature <number>`,
  the same line the outpost load prints in multiplayer (see below). Compare it between players.

It reads only; it changes nothing. If it fails, it prints `omc_pairs error: <error>`.

A pair line looks like this:

`left-right FarmingModule_01 (module 7, gap N) <-> CrewModule_02 (module M, gap N): distance 160 px, offset N px`

- `left-right` or `up-down`: which way the passage runs.
- The module name, its index in the outpost, and the doorway's ID. The doorway IDs in game differ from the IDs
  in the save file.
- `distance`: the gap between the two modules' hulls. `offset`: how far the doorway centres are apart across
  the passage.

### omc_probe

A debug aid. It checks whether LuaCs can reach the Home & Harbor builder screen and prints one
`probe <step>: ok ...` or `probe <step>: FAILED ...` line per step. It reads; it changes nothing. You only need
it if a bug report asks for it.

## Log lines when the outpost loads

| Line | Means |
|---|---|
| `loaded (v0.3.0)` | The Lua part is running. Shown once a game session starts, not at the main menu. |
| `patch FAILED: <error>` | The mod could not hook one of the two game methods it needs. Report it. |
| `N candidate pair(s) in <outpost>` | How many pairs pass the rules on this load. |
| `<pair>: hallway built (N entities)` | A new side hallway was built. |
| `<pair>: reopened (hallway already there)` | An existing side hallway was opened again after the game's lock pass. |
| `skipped (limit 10): <pair>` | Ten hallways were already built this load. This pair connects on a later load. |
| `<pair>: orphan hallway at gap N, left sealed` | Only one doorway of the pair opens onto a side hallway. |
| `near miss: <pair>: <reason>` | A facing pair that breaks a rule, and what to move. See [Side hallways](Side-Hallways.md). |
| `closed a N px seam at <module>` | A hallway end was 0.5 to 2 px short of its module and was grown to meet it. |
| `removed stale side hallway (<reason>) between <module> and <module>` | A side hallway no longer fitted its pair and was removed. |
| `moved loose item N into hull M` | An item from a removed hallway was moved into a module. |
| `skipped unowned hull <ID>: inside <module>'s hull bounds, not a side hallway` | A room no module owns, inside a module. Left alone. |
| `unowned cluster at hull <ID> left alone (not shaped like a side hallway)` | Something bigger than a hallway that no module owns. Left alone. |
| `multiplayer: <N> side hallways, entity IDs <first>-<last>, signature <number>` | Multiplayer only, on the server and each client: the side hallways this machine has. Every player's line should be the same. |
| `multiplayer: <player> matches` | Multiplayer, server only: that player's side hallways are the same as the server's. |
| `multiplayer: <outpost> was not loaded just now, nothing done` | Multiplayer: the outpost became yours mid-round. The mod waits for the next load. |

### Lines to report

These mean something went wrong. Copy the whole line into your bug report.

| Line | Means |
|---|---|
| `FAILED, left sealed: <reason>` | A new hallway could not be built. Both doorways were put back as they were. |
| `FAILED, left sealed (not touched): snapshot failed: <error>` | The mod could not record the doorways, so it did not try. |
| `reopen FAILED, restored previous state: <reason>` | An existing hallway could not be reopened. Its doorways were put back as they were. |
| `FAILED: <reason>; RESTORE FAILED for gaps A and B: <errors>` | A failed attempt could not be fully undone. |
| `STALE REMOVAL FAILED for side hallway hull <ID> (...): <error>` | A hallway removal stopped part way. The rest of that hallway stays. A cabinet or bracket that still holds items causes this on purpose. |
| `loose item N is not in hull M after the move` | A moved item did not land in the room it was moved to. |
| `<step> failed: <error>` | One finishing step failed; the rest still ran. |
| `error: <error>` | A whole load step failed. |
| `could not register <type>: <error>` | LuaCs could not expose a game type the mod uses. |
| `multiplayer: MISMATCH with <player>: server <number>, client <number>` | That player's side hallways differ from the server's. Report it with the console lines of both. |
| `multiplayer: could not read a client's signature: <error>` or `multiplayer: could not listen for client signatures: <error>` | The multiplayer check could not run. The side hallways are not affected. |

The builder screen's own log lines are on the [Builder map](Builder-Map.md) page.

## For outpost module authors

The mod reads only geometry and the game's own data: doorway positions and direction, hull bounds, and each
module's doors. It has no list of module names or sizes, so modded modules work without changes. The hallway
piece comes from the game's own hallway code, which picks from the available hallway modules, modded ones
included. If no hallway fits a pair, the mod leaves that pair sealed and logs one line.

### The nomulticonnect flag

To keep a module from ever being side-connected (an airlock, a reactor room, a decorative module), add
`nomulticonnect` to its module flags in the outpost module info. Upper or lower case both work. The module's
parent link is not affected.

### Doors the mod skips

- A door marked as not for use between outpost modules (the door's `UseBetweenOutpostModules` setting turned
  off) is never used.
- A door at a docking port is never used.
- A doorway between two rooms of the same module is never used: only doorways on the module's outer edge count.

## Source

Written from: `OutpostMultiConnect/Lua/Autorun/init.lua`, `docs/reference.md`, `TESTING.md`. The door setting's name:
Barotrauma game files.
