# Outpost Module Multi-Connections

Connects Home & Harbor outpost modules that sit side by side with facing doorways, so your player outpost is no longer a maze where every module joins only its parent. The mod builds the game's own hallway between them when the outpost loads.

![The outpost builder map with three side hallways drawn in blue](docs/images/outpost-module-multi-connections.png)

## Get it

[Outpost Module Multi-Connections on the Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=3852987100).

To install a test build instead, download the zip from the [latest release](https://github.com/Co0pDawg/Baro-Outpost-Module-Multi-Connections/releases),
back up your campaign save, copy the `OutpostMultiConnect` folder into `<Barotrauma>/LocalMods/`, and enable it with
LuaCs in the Mods menu. `TESTER-README.txt` in the zip has the full usage notes.

Requirements:

- Barotrauma **1.15.41.0** with the **Home & Harbor** DLC. The mod contains no DLC code and does nothing without it.
- **LuaCs (Lua For Barotrauma)**, installed and enabled.
- Multiplayer (beta): the server (dedicated or the host) and every player need LuaCs and the same version of this mod, enabled (see below).
- Optional: **CsForBarotrauma** (LuaCs with C# scripting on), for the outpost builder help only. Without it the side hallways still connect. The first time a mod with C# loads, LuaCs asks whether to run its C# code. That code runs with full access to your computer, so allow it only if you trust the mod.

**Back up your campaign save first.** A wrong connection can flood the outpost.

## What it does

- **Side hallways.** When your player outpost loads, two sealed doorways on different modules that face each other (and are lined up, close enough, with a clear corridor between them) are joined with a hallway piece. The mod builds up to ten new side hallways per load, and a module that just finished building connects on that same load.
- **Near-miss advice.** A facing pair that misses a rule is listed in the console with what to move, for example `offset 17 px: move MedicalModule_02 17 px left`.
- **Hallways follow your modules.** Move or remove a side-linked module and its side hallway moves or goes the next time the outpost loads. Items in a removed hallway are moved into the neighbouring module, so nothing is lost.
- **Builder help (optional, needs CsForBarotrauma).** In the Home & Harbor outpost builder, a placed, new or pending module snaps so its side doorways line up with a facing doorway (up to 24 px for a placed module, 64 px for a new or pending one), doorway squares turn green when a pair will connect and red for a near miss, updating live while you place or drag, existing side hallways are drawn in blue and planned ones in green.
- **Opt a module out.** Module authors can add `nomulticonnect` to a module's flags to stop it from ever being side-connected (an airlock, a reactor room, a decorative module). Modded modules work without changes.

## Testing status

- **Status: early release (v0.3.0).** It builds up to ten new side hallways per load. Multiplayer is in beta. See [TESTING.md](TESTING.md) for the in-game checks, including a two-player plan.
- The Lua pair rules and the restore path have offline tests against stub game objects (`lua tests/run_tests.lua`), and the pair-rule and snap cases run against the C# port (`dotnet run --project tests/csharp`).

## Multiplayer (beta)

Multiplayer is in beta and has had very little testing so far. Please report any issues.

Every machine in a multiplayer game builds the outpost itself from the same campaign save; the outpost is not sent
over the network. So the server and every client run the mod's two load steps, doing the same things in the same
order on the same data, and the new hallways get the same entity IDs everywhere, as the game's own parent-link
hallways do.

- **Same mod on every machine.** A Lua-only package has no content files, and the game makes clients match only the
  packages that have a file of a multiplayer-synced type. So `filelist.xml` lists `multiplayer-sync.xml`, an empty
  item file (`<Items>` with no items) that changes nothing in game. `Item` files are synced; `Other` files (and the
  other hashless types) and `Text` files are not, so neither would do. With it, a joining player must have the
  server's exact package. The game offers to download it only when the server can share that version (a published
  Workshop version, or a server that allows mod downloads). The package hash covers the listed files, the mod's name and its
  `modversion`, not the Lua, so every release raises `modversion`.
- **LuaCs on every machine.** The server (dedicated or the host) and every player need LuaCs and this mod enabled. A machine that has the package but not LuaCs builds no side hallways, and the game then fails that player's level check (`Level equality check failed`); the mod cannot detect this.
- **Log lines to check.** After the outpost loads, the server and each client log
  `multiplayer: <N> side hallways, entity IDs <first>-<last>, signature <number>`. Each client sends its signature to
  the server, which logs `multiplayer: <player> matches` or
  `multiplayer: MISMATCH with <player>: server <number>, client <number>`. `omc_pairs` prints the same signature
  line. A client that fails to start the round with `Level equality check failed` is out of step with the server.
- If the outpost becomes yours mid-round, the mod does nothing until the next load
  (`multiplayer: <outpost> was not loaded just now, nothing done`).

## Known issues

- Multiplayer is in beta (see above), and up to ten new side hallways are built per load.
- A pair can still fail when the hallway is built (no hallway module fits, or the game's hallway code stops early). The mod then removes everything the attempt added, puts both doorways back as they were, and logs `FAILED, left sealed: <reason>`; a failed pair does not use up one of the ten slots.
- More in [docs/reference.md](docs/reference.md) and the wiki's [Limits and FAQ](docs/wiki/Limits-and-FAQ.md).

## Documentation

The player wiki starts at [docs/wiki/Home.md](docs/wiki/Home.md): how side hallways are chosen and built, the
builder map colours and snap, the console commands, the limits, and a comparison with vanilla.

The technical reference (which doorways connect, how failures and moved modules are handled, the module-author flag and the builder screen part) is [docs/reference.md](docs/reference.md).

## For developers

The mod hooks two public game methods the Home & Harbor DLC calls while loading a player outpost, and builds the hallway with the game's `OutpostGenerator.GenerateHallway`; the details are in [docs/reference.md](docs/reference.md). Run the Lua tests with `lua tests/run_tests.lua` and the C# port's tests with `dotnet run --project tests/csharp`. `python -I tools/outpost_pairs.py <campaign>.save` lists candidate pairs and near misses in a save, read only. The Steam Workshop page text and the publishing steps are in [docs/workshop/](docs/workshop/PUBLISHING.md).

## License

The code is MIT licensed (see `LICENSE`). Home & Harbor is a paid Barotrauma DLC; this mod contains
none of its code and needs it to run.

<sub>🤖 Generated with [Claude Code](https://claude.com/claude-code), built with [Orc-istration](https://github.com/Co0pDawg/Orc-istration) 🧌 in [Orca ADE](https://github.com/stablyai/orca) 🐋</sub>
