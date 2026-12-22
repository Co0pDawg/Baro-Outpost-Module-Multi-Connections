# Publishing to the Steam Workshop

The in-game steps for Barotrauma 1.15.38.1 (first written for 1.15.34.1). One package, `OutpostMultiConnect`, no add-ons. UI names in quotes
are the game's English texts, cited as `EnglishVanilla.xml:<line>` (in
`<Barotrauma>/Content/Texts/English/`). Names marked *(Steam)* are Steam's own web pages, not game texts.
Steps that name no line number name a UI element only.

## Before you start

- [ ] The in-game checks in [TESTING.md](../../TESTING.md) pass. Don't upload before they do.
- [ ] The preview image is `docs/workshop/previews/outpost-multi-connect.png`: 512x512, under 1 MB (the game
  refuses a larger file: `EnglishVanilla.xml:230`). It is made from an in-game screenshot; `tools/make_preview.ps1` draws the older diagram and would overwrite it.
- [ ] The source link in the description works: `https://github.com/Co0pDawg/Baro-Outpost-Module-Multi-Connections`.
- [ ] Copy `OutpostMultiConnect/` to `<Barotrauma>/LocalMods/OutpostMultiConnect`. Replace any old copy completely,
  so the upload is exactly the repo's package.

### Two things the publish button does to the filelist

- **The Title becomes the package name.** The Title box starts with the package name, and the published
  copy's filelist gets `name` = the Title. Leave the Title exactly as it is: `Outpost Module Multi-Connections`.
- **The LocalMods filelist is rewritten.** After a publish the game saves the LocalMods filelist again
  with the new `steamworkshopid`. The rewrite can drop XML comments and set `gameversion` to the running
  game. So copy back only the `steamworkshopid` attribute, never the whole file.

## 1. Publish as Hidden

1. Main menu: "Mods" (`settingstab.mods`, `EnglishVanilla.xml:177`).
2. The "Publish" tab (`workshopmenutab.publish`, `EnglishVanilla.xml:277`).
3. Under "Not published" (`EnglishVanilla.xml:285`), select **Outpost Module Multi-Connections**.

## 2. Fill in the form

| Field | Text key | Value |
|---|---|---|
| "Preview Image", "Browse..." | `EnglishVanilla.xml:205-206` | `docs/workshop/previews/outpost-multi-connect.png` |
| "Title" | `EnglishVanilla.xml:201` | Leave it: `Outpost Module Multi-Connections` |
| "Description" | `EnglishVanilla.xml:202` | Paste all of `docs/workshop/outpost-multi-connect.bbcode` |
| "Mod version" | `EnglishVanilla.xml:283` | Check it matches the filelist's `modversion` |
| "Change note" | `EnglishVanilla.xml:211` | The text below |
| "Tags" | `EnglishVanilla.xml:203`, `9467`, `9475` | "Outpost" and "QOL" |
| "Visibility" | `EnglishVanilla.xml:259`, `263` | "Hidden" |

Change note for 0.1.0 (CHANGELOG.md has every version's notes):

> First Workshop release. Side hallways between facing Home & Harbor outpost modules, built when the player
> outpost loads; hallways follow moved or removed modules; near-miss advice in the console; optional C# builder
> help (snap, green and red doorways, side hallway boxes). Single player only.

Tags must come from the game's list: "Submarine", "Item", "Art", "Environment", "Monster", "Mission",
"Event set", "Total conversion", "Item assembly", "Language" (`EnglishVanilla.xml:239-248`), and
"Outpost", "Beacon station", "Wreck", "Ruin", "Weapons", "Equipment", "Medical", "Gameplay mechanics",
"QOL", "Client-side", "Server-side", "Outdated", "Game mode", "Library" (`EnglishVanilla.xml:9467-9480`).
"Outpost" names what the mod changes and "QOL" what it is for. Leave "Client-side" and "Server-side" off: in
multiplayer the server and every client run the mod (a trial since 0.3.0), so it is neither.

Then press "Publish item" (`EnglishVanilla.xml:215`). On success the game says "... is now available in
the Steam Workshop!" (`EnglishVanilla.xml:227`). If the item needs the Workshop legal agreement, the game
opens it in the Steam overlay; accept it.

## 3. Copy the Workshop id back to the repo

Open `<Barotrauma>/LocalMods/OutpostMultiConnect/filelist.xml` and copy its `steamworkshopid="..."` attribute
into `OutpostMultiConnect/filelist.xml` in the repo, on the `<contentpackage>` element. Change nothing else in
the repo copy.

## 4. Add the required item

On the item's Steam page *(Steam)*, use "Add/Remove Required Items" to add **Lua For Barotrauma**
(Workshop id 2559634234) as a required item. The Lua part needs it.

Do not add **Cs For Barotrauma** (Workshop id 2795927223): it is optional and only adds the builder screen help.
The description links it.

The Home & Harbor DLC is not a Workshop item. If the Steam page offers a way to mark a DLC as required
*(Steam; not checked)*, add Home & Harbor there; otherwise the first line of the description says it.

## 5. Subscribe test

1. "Mods", then "Installed mods" (`EnglishVanilla.xml:275`). Disable the LocalMods copy of Outpost Module
   Multi-Connections.
2. The game downloads and installs the Workshop copy right after the publish, so it should already be
   listed. Subscribe to the Hidden item on Steam only if it is missing (the owner can see Hidden items).
   Enable the Workshop copy.
3. Load the campaign (LuaCs runs Lua only once a game session starts) and open the console (F3). Check the load
   line `[OutpostMultiConnect] loaded (v0.1.0)`, then dock at the player outpost and check that `omc_pairs` lists
   its pairs and side hallways. With C# on, also check `[OutpostMultiConnect] builder screen part loaded (C#)`.
4. Disable the Workshop copy and enable the LocalMods copy again for development.

## 6. Switch to Public

Set the item's visibility to Public on its Steam page *(Steam)*, or in the game: "Publish" tab, select the
item under "Published" (`EnglishVanilla.xml:284`), "Visibility" "Public" (`EnglishVanilla.xml:261`), then
"Update" (`EnglishVanilla.xml:314`).

## 7. Mod Support Bot

Give Mod Support Bot the Workshop link.

## 8. Updating later

1. Bump `modversion` in `OutpostMultiConnect/filelist.xml` and the version in the load line
   `log("loaded (v<version>)")` near the end of `OutpostMultiConnect/Lua/Autorun/init.lua` to the same number.
   Update the version in TESTING.md's load-line checks too.
2. Copy `OutpostMultiConnect/` to `LocalMods/OutpostMultiConnect` as before. Check that the LocalMods filelist
   still has the `steamworkshopid` from step 3. Without it the game publishes a new Workshop item instead of
   updating this one.
3. "Mods", "Publish" tab, select the item under "Published". Check "Mod version". Write the change note for the
   new version (its CHANGELOG.md entry, shortened) and press "Update" (`EnglishVanilla.xml:314`).
4. If the update changes what ships (a new requirement, multiplayer support, a fixed known issue), update
   `docs/workshop/outpost-multi-connect.bbcode` and paste it as the "Description" too.
