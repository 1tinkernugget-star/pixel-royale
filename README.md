# Pixel Royale

A top-down pixel-art battle royale for Roblox: loot, build walls, outlast the storm.

## What is here

| Path | Contents |
|---|---|
| `src/ReplicatedStorage` | Shared code: configs, utilities, sprites |
| `src/ServerScriptService` | Server code: services and saved data |
| `src/StarterPlayer` | Client code: controllers and UI, plus the custom character |
| `src/ReplicatedFirst` | Loading screen |
| `src/Lighting` | Sky and lighting effects |
| `tests` | Scripts for speed, junk-request and movement tests, run by hand in Studio |
| `product-icons` | Pictures for the shop items |
| `ARCHITECTURE.md` | How everything fits together |
| `ROADMAP.md` | The 10 build phases and their tests |
| `ASSET_MANIFEST.md` | Art, sounds and Roblox item ids |

The map, loot, remotes and UI are created by the scripts when the game runs, so there is no place file here.

## Status

All 10 phases are built and tested in Studio. Not yet tested: real phones and controllers, matches with several players, real
purchases and real saving. The test results are at the end of `ROADMAP.md`.

**Mesh / Image APIs** is on for the Roblox game since 2026-12-22. Keep it on: without it sprites are drawn the slow way. It is in the
Creator Dashboard under Game details > API services, or in Studio under Experience Settings > Security.

## Opening it in Roblox Studio

The folders follow the [Rojo](https://rojo.space) layout described by `default.project.json`.

1. Install Rojo and its Studio plugin.
2. Run `rojo serve` in this folder.
3. Connect from the Rojo plugin in Studio.

The live version is the Roblox place. These files are an export of it, so changes made in Studio must be exported again.
