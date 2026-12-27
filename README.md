# Outpost Module Multi-Connections

Connects Home & Harbor outpost modules that sit side by side with facing doorways, so your player outpost is no longer a maze where every module joins only its parent. The mod builds the game's own hallway between them when the outpost loads.

![The outpost builder map with three side hallways drawn in blue](docs/images/outpost-module-multi-connections.png)

## Get it

[Outpost Module Multi-Connections on the Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=3852987100).

To install a test build instead, download the zip from the [latest release](https://github.com/Co0pDawg/Baro-Outpost-Module-Multi-Connections/releases),
back up your campaign save, copy the `OutpostMultiConnect` folder into `<Barotrauma>/LocalMods/`, and enable it with
LuaCs in the Mods menu. `TESTER-README.txt` in the zip has the full usage notes.

Requirements:

- Barotrauma **1.15.38.1** with the **Home & Harbor** DLC. The mod contains no DLC code and does nothing without it.
- **LuaCs (Lua For Barotrauma)**, installed and enabled.
- Optional: **CsForBarotrauma** (LuaCs with C# scripting on), for the outpost builder help only. Without it the side hallways still connect. The first time a mod with C# loads, LuaCs asks whether to run its C# code. That code runs with full access to your computer, so allow it only if you trust the mod.

**Back up your campaign save first.** A wrong connection can flood the outpost.

## What it does

- **Side hallways.** When your player outpost loads, two sealed doorways on different modules that face each other (and are lined up, close enough, with a clear corridor between them) are joined with a hallway piece. The mod builds up to ten new side hallways per load, and a module that just finished building connects on that same load.
- **Near-miss advice.** A facing pair that misses a rule is listed in the console with what to move, for example `offset 17 px: move MedicalModule_02 17 px left`.
- **Hallways follow your modules.** Move or remove a side-linked module and its side hallway moves or goes the next time the outpost loads. Items in a removed hallway are moved into the neighbouring module, so nothing is lost.
- **Builder help (optional, needs CsForBarotrauma).** In the Home & Harbor outpost builder, a placed, new or pending module snaps so its side doorways line up with a facing doorway (up to 24 px for a placed module, 64 px for a new or pending one), doorway squares turn green when a pair will connect and red for a near miss, updating live while you place or drag, existing side hallways are drawn in blue and planned ones in green.
- **Opt a module out.** Module authors can add `nomulticonnect` to a module's flags to stop it from ever being side-connected (an airlock, a reactor room, a decorative module). Modded modules work without changes.

## Testing status

- **Status: early release (v0.2.1).** It builds up to ten new side hallways per load and is single player only. See [TESTING.md](TESTING.md) for the in-game checks.
- Multiplayer: the mod does nothing in multiplayer.
- The Lua pair rules and the restore path have offline tests against stub game objects (`lua tests/run_tests.lua`), and the pair-rule and snap cases run against the C# port (`dotnet run --project tests/csharp`).

## Known issues

- Single player only, and up to ten new side hallways per load.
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
