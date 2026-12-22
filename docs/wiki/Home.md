# Outpost Module Multi-Connections wiki

In the Home & Harbor outpost builder, every module joins only its parent. A growing outpost becomes a maze: two
rooms can sit side by side with doorways facing each other and still be sealed off from each other. This mod
connects those doorways too. When your player outpost loads, it builds the game's own hallway between them, so
the new link looks and works like the links the builder makes.

This wiki is for players. It covers version 0.3.0.

## Pages

- [Side hallways](Side-Hallways.md): which doorways connect, how a hallway is built, near misses, and what
  happens when you move or remove a module.
- [Builder map](Builder-Map.md): the optional C# help in the outpost builder: snap on placement and release,
  live green and red doorway squares, green planned hallways, and blue existing side hallways.
- [Commands and settings](Commands-and-Settings.md): the console commands, what each log line means, and the
  `nomulticonnect` flag for module authors.
- [Limits and FAQ](Limits-and-FAQ.md): multiplayer (an early trial), ten new hallways per load, what cannot snap,
  and troubleshooting.
- [Balance](Balance.md): every rule compared with the vanilla game, with the reason where one is given.

## What you need

- Barotrauma 1.15.38.1 with the Home & Harbor DLC. The mod contains none of the DLC's code and does nothing
  without it.
- LuaCs (Lua For Barotrauma), installed and enabled. The side hallways are built by the mod's Lua part.
- Multiplayer (an early trial): the server and every player need LuaCs and the same version of this mod, enabled.
  For the trial, every player copies the same package into `LocalMods`. See [Limits and FAQ](Limits-and-FAQ.md).
- Optional: CsForBarotrauma (C# scripting in LuaCs), for the builder screen help only. Without it the side
  hallways still connect. See [Builder map](Builder-Map.md).

## Quick start

1. Back up your campaign save. A wrong connection can flood the outpost.
2. Enable the mod and LuaCs in the Mods menu, then load your campaign. The console (F3) shows
   `[OutpostMultiConnect] loaded (v0.3.0)`.
3. Dock at your player outpost. The console lists how many pairs it found, and for each new pair either
   `hallway built (N entities)` or why it failed.
4. Run `omc_pairs` in the console to see every pair, every near miss and what to move.
5. If a pair is a near miss, move the module the console names in the builder, then load the outpost again.

## Source

Written from: `docs/reference.md`, `CHANGELOG.md`, `TESTING.md`, `OutpostMultiConnect/Lua/Autorun/init.lua`,
`OutpostMultiConnect/CSharp/Client/Plugin.cs`, `OutpostMultiConnect/filelist.xml`.
