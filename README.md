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
| `product-icons` | Pictures for the shop items |
| `ARCHITECTURE.md` | How everything fits together |
| `ROADMAP.md` | The 10 build phases and their tests |
| `ASSET_MANIFEST.md` | Art and Roblox item ids |

The map, loot, remotes and UI are created by the scripts when the game runs, so there is no place file here.

## Status

Phases 1 to 8 are built. Next: phase 9 (settings and cross-platform support), then phase 10 (optimisation, security, polish).

## Opening it in Roblox Studio

The folders follow the [Rojo](https://rojo.space) layout described by `default.project.json`.

1. Install Rojo and its Studio plugin.
2. Run `rojo serve` in this folder.
3. Connect from the Rojo plugin in Studio.

The live version is the Roblox place. These files are an export of it, so changes made in Studio must be exported again.
