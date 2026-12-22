# PIXEL ROYALE — Original Pixel-Art Asset Manifest

Scope: every original pixel-art and audio asset an artist or audio producer must deliver to replace or extend
the procedural placeholders described in `ARCHITECTURE.md` (section 5, sprite system). **Status (Phase 10, 2026-12-21): the game runs without a single uploaded picture or sound of its own.** All art is pixel art
made in code, and all sounds come from libraries that Roblox gives every experience. The column **Shipped as** says for every
row what players get today: *code art* or *code motion/particles* (drawn by the game), *library sound* (section 7.0) or *not
shipped*. Uploading original files is optional; no id was invented.

Conventions used throughout:

- **Priority**: `P0` = prototype replace (needed to replace a procedural placeholder now), `P1` = launch,
  `P2` = post-launch.
- **Outline**: 1 px dark outline `#1A1020` (`Palettes.Outline` = RGB 26,16,32), baked into the exported PNG
  inside the 1 px transparent margin. The outline never overlaps the art grid, so a 24x32 hero is 22x30 of art plus outline.
- **Palette limits**: max colours counted per file, including outline. Pixels outside the limit are rejected.
- **Scale**: 1 sprite pixel = 0.2 studs (`GameConfig.PixelSize`). Export at 1x only.
- Items marked **(proposed)** are sizes or names this manifest proposes because `ARCHITECTURE.md` does not fix them yet.
  Confirm before production.

---

## 0. Import instructions

1. **Export**: PNG, 1x, no upscaling, no anti-aliasing, no colour profile conversion, no dithering, no
   semi-transparent pixels except fully transparent (alpha 0) or opaque (alpha 255).
2. **Grid**: sprite sheets are a fixed grid of identical frames, left to right, top to bottom, with **no padding and
   no gutters**. Sheet size = `frameW * columns` by `frameH * rows`. Frame order is the playback order.
3. **Naming**: lowercase, underscores, file name = key used in the config table (section 0.5). Pattern:
   `<category>_<subject>_<anim>_<frameW>x<frameH>_x<frames>.png`, for example `chr_default_walk_24x32_x6.png`.
4. **Upload**: Studio Asset Manager → Bulk Import (preferred for batches), or Open Cloud asset upload for scripted
   batches. Upload each PNG once; never re-upload a changed file under the same key, so ids stay stable.
5. **Display**: every `ImageLabel` / `ImageButton` showing pixel art sets `ResampleMode = Enum.ResamplerMode.Pixelated`.
   Sprite sheets use `ImageRectOffset` (frame x*frameW, y*frameH) and `ImageRectSize` (frameW, frameH). Never
   scale a sheet with a non-integer factor; use `UDim2` sizes that are whole multiples of the source pixel size when possible.
6. **Id registry**: record every resulting id in ONE module, `ReplicatedStorage.PixelRoyale.Config.AssetIds`
   (ModuleScript), as a single table keyed by the file name convention:

   ```lua
   return {
     ["chr_default_walk_24x32_x6.png"] = 0, -- TBD (fill after upload): replace 0 with the uploaded id
     ["wall_wood_default_face_intact_40x32.png"] = 0,
     -- ...one entry per file in this manifest
   }
   ```

   Placeholders swap in this one place. Sprite code reads `AssetIds[fileName]`; a missing or `0` entry falls back to
   the procedural EditableImage path (ARCHITECTURE section 5).
7. **EditableImage requirement**: the procedural path uses `AssetService:CreateEditableImage`, which requires the
   experience setting **"Allow Mesh / Image APIs"** to be enabled for the game. It is on since 2026-12-22;
   if it is turned off, the slow fallback mosaic path runs for every player.
8. **Verification after upload**: open each sheet in Studio with `ImageRectOffset` set to its last frame, confirm
   no bleed from neighbouring frames, and record the id in `AssetIds`. Mark the Asset ID column in this file.

### 0.5 Audio import

Audio is `.ogg` (mono, 44.1 kHz, Vorbis quality 6). Loops must be seamless at the sample level. Name files
`sfx_<name>.ogg` and `mus_<name>_loop.ogg`, and register them in the same `AssetIds` table. The game does not need them today
(section 7.0).

---

## 1. Characters (player skins)

Base body = the hero template (24x32 px, chibi 3/4 front view). The five launch skins are the five existing
character palettes in `Palettes.Characters`: Default, Crimson, Forest, Shadow, Gold. Each is delivered as a full set.
Palette slots: `S` skin, `H` hair, `P` outfit primary, `Q` outfit secondary, `B` boots, `E` eyes (no shading),
`W` white (no shading), `A` accent/belt.

| Skin key | Name | Priority | Notes |
|---|---|---|---|
| `default` | Default (base body) | P0 | Replaces the procedural `Templates.Character.Default`; the base hero |
| `crimson` | Crimson | P1 | Existing palette name in `Palettes.Characters` |
| `forest` | Forest | P1 | Existing palette name |
| `shadow` | Shadow | P1 | Existing palette name |
| `gold` | Gold | P1 | Existing palette name |

Palette limit for every character file: **25 colours max** (8 slots × base/shade/light, + outline).
Use only palette slots; no free-colour pixels.

### 1.1 Per-skin animation sheets (apply to every skin key above)

Frame size for all character sheets: **24 x 32 px**. Layout: horizontal strip, 1 row.
File pattern: `chr_<skinkey>_<anim>_24x32_x<frames>.png`. The example row shows the `default` skin.

| Animation | Frames | Sheet (cols x rows) | Sheet px | FPS | Priority | Example file | Shipped as |
|---|---|---|---|---|---|---|---|
| idle | 4 | 4 x 1 | 96 x 32 | 4 | P0 | `chr_default_idle_24x32_x4.png` | Code art, 2 frames (4 on designed skins) |
| walk | 6 | 6 x 1 | 144 x 32 | 10 | P0 | `chr_default_walk_24x32_x6.png` | Code art, 4 frames, plus a 6-frame run and slide poses |
| harvest | 4 | 4 x 1 | 96 x 32 | 8 | P1 | `chr_default_harvest_24x32_x4.png` | Code motion: the held tool swings in an arc and the body lunges. No body sheet |
| shoot | 3 | 3 x 1 | 72 x 32 | 14 | P1 | `chr_default_shoot_24x32_x3.png` | Code motion: the held blaster is raised and aimed, with a muzzle flash. No body sheet |
| build | 3 | 3 x 1 | 72 x 32 | 8 | P1 | `chr_default_build_24x32_x3.png` | Not shipped: the wall rises instead, the body has no build pose |
| hit | 2 | 2 x 1 | 48 x 32 | 12 | P1 | `chr_default_hit_24x32_x2.png` | Not shipped as body frames: hit particles, damage number and sound instead |
| death | 6 | 6 x 1 | 144 x 32 | 8 | P1 | `chr_default_death_24x32_x6.png` | Code motion: the sprite shrinks away with the elimination effect. No body sheet |
| victory | 8 | 8 x 1 | 192 x 32 | 6 | P1 | `chr_default_victory_24x32_x8.png` | Code effect: the equipped Victory FX. No body sheet |

Totals per skin: 36 frames for the eight base animations. Mirrored `_flip` variants are generated in code
(`SpriteAnimator:SetFlipped`); artists do not draw flipped frames.

Note on the prototype: the current code path uses idle 2 frames and walk 4 frames (ARCHITECTURE section 5). Delivering
the 4 and 6 frame sets above replaces those and extends them.

### 1.2 Emotes

| Asset | Frame size | Frames | Sheet | FPS | Priority | File | Shipped as |
|---|---|---|---|---|---|---|---|
| Emote 1 | 24 x 32 | 6 | 6 x 1 (144 x 32) | 6 | P2 | `chr_default_emote01_24x32_x6.png` | Code motion: the emotes in `CosmeticConfig` (`PixelFx.PlayEmote`) |
| Emote 2 | 24 x 32 | 6 | 6 x 1 (144 x 32) | 6 | P2 | `chr_default_emote02_24x32_x6.png` | Code motion: the emotes in `CosmeticConfig` (`PixelFx.PlayEmote`) |
| Emote 3 | 24 x 32 | 6 | 6 x 1 (144 x 32) | 6 | P2 | `chr_default_emote03_24x32_x6.png` | Code motion: the emotes in `CosmeticConfig` (`PixelFx.PlayEmote`) |
| Emote 4 | 24 x 32 | 6 | 6 x 1 (144 x 32) | 6 | P2 | `chr_default_emote04_24x32_x6.png` | Code motion: the emotes in `CosmeticConfig` (`PixelFx.PlayEmote`) |

Emote sheets are drawn per skin only if the outfit changes the silhouette. Otherwise the `default` sheet is reused
through the palette system. (proposed)

---

## 2. Blasters and equipment

### 2.1 Blasters (5 fictional types)

Working names, all original. Rarity tints are applied in code as palette-slot swaps, so art is drawn in a neutral
palette and the tint is not baked. Priority P0 for held sprite and icon of the first blaster; P1 for the rest.

| # | Working name | Default rarity tint | Held sprite | Icon | Priority | Shipped as |
|---|---|---|---|---|---|---|
| 1 | Pop Pistol | Common | 16 x 8 px, 1 frame | 24 x 24 px | P0 | Code art, shipped as Pixel Pistol |
| 2 | Bolt Carbine | Uncommon | 16 x 8 px, 1 frame | 24 x 24 px | P1 | Code art, shipped as Rapid Repeater |
| 3 | Sprout Scatter | Rare | 16 x 8 px, 1 frame | 24 x 24 px | P1 | Code art, shipped as Scatter Cannon |
| 4 | Quill Rifle | Epic | 16 x 8 px, 1 frame | 24 x 24 px | P1 | Code art, shipped as Burst Blaster |
| 5 | Comet Cannon | Legendary | 16 x 8 px, 1 frame | 24 x 24 px | P1 | Code art, shipped as Long Laser |

File pattern: `wpn_<name>_held_16x8.png`, `wpn_<name>_icon_24x24.png`. Palette limit: 12 colours each, plus outline.
Rarity tint is a palette slot swap; artists do not draw five tints.

### 2.2 Pickaxe

| Asset | Size | Frames | Sheet | Priority | File | Shipped as |
|---|---|---|---|---|---|---|
| Pickaxe held | 16 x 16 px | 1 | 1 x 1 | P0 | `tool_pickaxe_held_16x16.png` | Code art |
| Pickaxe icon | 16 x 16 px | 1 | 1 x 1 | P0 | `tool_pickaxe_icon_16x16.png` | Code art |

Palette limit: 10 colours.

### 2.3 Consumables

| Item | Icon size | Frames | Priority | File | Shipped as |
|---|---|---|---|---|---|
| Shield Potion | 16 x 16 px | 1 | P0 | `item_shield_potion_icon_16x16.png` | Code art |
| Med Kit | 16 x 16 px | 1 | P0 | `item_med_kit_icon_16x16.png` | Code art |
| Bandage | 16 x 16 px | 1 | P0 | `item_bandage_icon_16x16.png` | Code art |
| Shield Potion (world pickup) | 12 x 12 px | 1 | P1 | `item_shield_potion_world_12x12.png` | Code art, the same sprite as the icon |
| Med Kit (world pickup) | 12 x 12 px | 1 | P1 | `item_med_kit_world_12x12.png` | Code art, the same sprite as the icon |
| Bandage (world pickup) | 12 x 12 px | 1 | P1 | `item_bandage_world_12x12.png` | Code art, the same sprite as the icon |

Palette limit: 10 colours per item.

---

## 3. Wall skins

### 3.1 Grid and size

Wall = one edge on the build grid. `BuildConfig.GridSize = 8` studs, which reuses `MapConfig.TileSize` (8 studs).
At 0.2 studs per sprite pixel, one grid cell is 40 px. A wall is 8 studs long, about 1.2 studs thick and 6.4 studs tall.
The camera is near top-down (pitch -78°), so players see the wall's **front face** plus a thin **top cap**.

| Part | Size | Meaning |
|---|---|---|
| Front face | 40 x 32 px (8 x 6.4 studs) | Vertical face, drawn per state |
| Top cap | 40 x 6 px (8 x 1.2 studs) | Thin top strip, drawn per state |

### 3.2 Per skin deliverables

Each skin has three face states, three cap states, a 6-frame build sheet and a 6-frame destroy sheet (8 files per skin).

| File | Size | Frames | Sheet | FPS | Notes |
|---|---|---|---|---|---|
| `wall_<mat>_<skin>_face_intact_40x32.png` | 40 x 32 | 1 | 1 x 1 | - | Front face, full health |
| `wall_<mat>_<skin>_face_dmg1_40x32.png` | 40 x 32 | 1 | 1 x 1 | - | Front face, damaged stage 1 (cracks, light chips) |
| `wall_<mat>_<skin>_face_dmg2_40x32.png` | 40 x 32 | 1 | 1 x 1 | - | Front face, damaged stage 2 (heavy damage, near break) |
| `wall_<mat>_<skin>_cap_intact_40x6.png` | 40 x 6 | 1 | 1 x 1 | - | Top cap, full health |
| `wall_<mat>_<skin>_cap_dmg1_40x6.png` | 40 x 6 | 1 | 1 x 1 | - | Top cap, damaged stage 1 |
| `wall_<mat>_<skin>_cap_dmg2_40x6.png` | 40 x 6 | 1 | 1 x 1 | - | Top cap, damaged stage 2 |
| `wall_<mat>_<skin>_build_40x32_x6.png` | 40 x 32 | 6 | 6 x 1 (240 x 32) | 12 | Front face construction, 6 frames |
| `wall_<mat>_<skin>_destroy_40x32_x6.png` | 40 x 32 | 6 | 6 x 1 (240 x 32) | 14 | Front face break, 6 frames |

Palette limit: 16 colours per wall file (including outline, baked on the outer edge of the face or cap).

### 3.3 Skin list

| Material | Skin key | Skin name | Priority |
|---|---|---|---|
| Wood | `default` | Default Wood | P0 |
| Wood | `cherryblossom` | Cherry Blossom | P1 |
| Wood | `darkoak` | Dark Oak | P1 |
| Wood | `hauntedtimber` | Haunted Timber | P1 |
| Wood | `goldenbamboo` | Golden Bamboo | P1 |
| Brick | `default` | Default Brick | P0 |
| Brick | `ancienttemple` | Ancient Temple | P1 |
| Brick | `neoncity` | Neon City | P1 |
| Brick | `frozenstone` | Frozen Stone | P1 |
| Brick | `royalmarble` | Royal Marble | P1 |
| Metal | `default` | Default Metal | P0 |
| Metal | `cyberpunk` | Cyberpunk | P1 |
| Metal | `galaxysteel` | Galaxy Steel | P1 |
| Metal | `moltenalloy` | Molten Alloy | P1 |
| Metal | `diamondchrome` | Diamond Chrome | P1 |

Each row = 8 image files (3 face states + 3 cap states + build + destroy) = 120 files total. **Shipped as:** code art for all 15 skins above and 6 more, with all three damage states on face and cap. Building and breaking are done in code (the face rises behind a scaffold, then breaks into particles), so there are no build or destroy sheets.

Example names: `wall_wood_default_face_intact_40x32.png`, `wall_wood_default_cap_intact_40x6.png`,
`wall_brick_neoncity_build_40x32_x6.png`.

---

## 4. Environment

### 4.1 Trees, rocks, bushes, crates

| Asset | Size | Frames | Sheet | Priority | Palette | File | Shipped as |
|---|---|---|---|---|---|---|---|
| Tree (broadleaf) | 32 x 40 px | 1 | 1 x 1 | P0 | `Tree`, max 14 colours | `prop_tree_32x40.png` | Code art |
| Pine tree | 28 x 40 px | 1 | 1 x 1 | P0 | `PineTree`, max 14 colours | `prop_pine_28x40.png` | Code art |
| Rock | 24 x 16 px | 1 | 1 x 1 | P0 | `Rock`, max 10 colours | `prop_rock_24x16.png` | Code art |
| Bush | 24 x 18 px | 1 | 1 x 1 | P0 | `Bush`, max 10 colours | `prop_bush_24x18.png` | Code art |
| Crate | 18 x 18 px | 1 | 1 x 1 | P0 | `Crate`, max 10 colours | `prop_crate_18x18.png` | Code art |
| Tree stump (harvested) | 32 x 12 px | 1 | 1 x 1 | P1 | `Tree` | `prop_tree_stump_32x12.png` | Not shipped: a harvested prop breaks into chips and disappears for the rest of the match |
| Rock chip (harvested) | 24 x 10 px | 1 | 1 x 1 | P1 | `Rock` | `prop_rock_chip_24x10.png` | Not shipped: a harvested prop breaks into chips and disappears for the rest of the match |

### 4.2 Chests (4 rarities, open animation)

Each chest: 2 frames (frame 1 closed, frame 2 open). Sheet 2 x 1 = 40 x 16 px.

| Rarity | Palette | File | Priority | Shipped as |
|---|---|---|---|---|
| Common | `ChestCommon` | `prop_chest_common_20x16_x2.png` | P1 | Code art, 2 frames (closed, open) |
| Rare | `ChestRare` | `prop_chest_rare_20x16_x2.png` | P1 | Code art, 2 frames (closed, open) |
| Epic | `ChestEpic` | `prop_chest_epic_20x16_x2.png` | P1 | Code art, 2 frames (closed, open) |
| Legendary | `ChestLegendary` | `prop_chest_legendary_20x16_x2.png` | P1 | Code art, 2 frames (closed, open) |

Palette limit: 12 colours each. Chests are earned in-match; see the compliance rules in ROADMAP.md (no chest sold for
Robux or purchasable currency; odds shown for any random reward).

### 4.3 Supply drop (proposed)

| Asset | Size | Frames | Sheet | FPS | Priority | File | Shipped as |
|---|---|---|---|---|---|---|---|
| Supply drop (parachute crate, falling) | 32 x 32 px | 4 | 4 x 1 (128 x 32) | 8 | P1 | `prop_supplydrop_32x32_x4.png` | Code art, 1 frame (crate under a parachute) that falls in code |
| Supply drop (landed) | 32 x 32 px | 1 | 1 x 1 | - | P1 | `prop_supplydrop_landed_32x32.png` | Code art, open frame only |

### 4.4 Ground tiles (proposed)

| Tile | Size | Variants | File pattern | Priority | Shipped as |
|---|---|---|---|---|---|
| Grass | 40 x 40 px (one 8-stud grid cell) | 4 | `ground_grass_v1..v4_40x40.png` | P0 | Flat coloured parts, no tile art |
| Dirt | 40 x 40 px | 2 | `ground_dirt_v1..v2_40x40.png` | P1 | Flat coloured parts, no tile art |
| Sand | 40 x 40 px | 2 | `ground_sand_v1..v2_40x40.png` | P1 | Flat coloured parts, no tile art |
| Stone path | 40 x 40 px | 2 | `ground_stone_v1..v2_40x40.png` | P1 | Not shipped |
| Lobby plaza | 40 x 40 px | 2 | `ground_plaza_v1..v2_40x40.png` | P1 | Not shipped |

Ground tiles are 40 x 40 px, matching one 8-stud grid cell, and are seamless on all four edges. Palette limit: 8 colours each.

### 4.5 Biome decor (P2)

| Asset | Size | Count | Priority |
|---|---|---|---|
| Flower cluster | 8 x 8 px | 3 variants | P2 |
| Mushroom | 8 x 8 px | 2 variants | P2 |
| Reed / tall grass | 12 x 16 px | 2 variants | P2 |
| Boulder (large) | 32 x 24 px | 1 | P2 |

Exact decor list is set by the map design and may change. (proposed)

---

## 5. VFX sprite sheets

Frames play in order on a fixed grid. Sheets are horizontal strips unless stated.

| Effect | Frame size | Frames | Sheet px | FPS | Loop | Priority | File | Shipped as |
|---|---|---|---|---|---|---|---|---|
| Construction dust | 16 x 16 | 6 | 96 x 16 | 12 | no | P0 | `vfx_dust_build_16x16_x6.png` | Code particles |
| Wall break debris | 12 x 12 | 6 | 72 x 12 | 14 | no | P0 | `vfx_debris_wall_12x12_x6.png` | Code particles in the colours of the wall skin |
| Hit sparks | 12 x 12 | 4 | 48 x 12 | 16 | no | P0 | `vfx_sparks_hit_12x12_x4.png` | Code particles |
| Muzzle flash | 12 x 12 | 3 | 36 x 12 | 18 | no | P0 | `vfx_muzzle_12x12_x3.png` | Code pixel flash, plus a burst per blaster skin |
| Shield shimmer | 32 x 32 | 6 | 192 x 32 | 8 | yes | P1 | `vfx_shield_shimmer_32x32_x6.png` | Code particles when the shield is hit, breaks or is gained. No lasting shimmer |
| Pickup sparkle | 12 x 12 | 6 | 72 x 12 | 12 | no | P1 | `vfx_pickup_sparkle_12x12_x6.png` | Code particles |
| Chest open burst | 32 x 32 | 6 | 192 x 32 | 14 | no | P1 | `vfx_chest_burst_32x32_x6.png` | Code particles |
| Level-up | 32 x 32 | 8 | 256 x 32 | 12 | no | P2 | `vfx_levelup_32x32_x8.png` | Code particles on the banner |
| Tier-up (battle pass) | 32 x 32 | 8 | 256 x 32 | 12 | no | P2 | `vfx_tierup_32x32_x8.png` | Code particles on the banner |
| Victory confetti | 16 x 16 | 12 | 192 x 16 | 12 | no | P1 | `vfx_confetti_16x16_x12.png` | Code particles (Confetti Victory FX) |
| Storm edge | 32 x 16 | 4 | 128 x 16 | 6 | yes, tileable | P1 | `vfx_storm_edge_32x16_x4.png` | Animated parts (`StormController`) |

Palette limit: 8 colours per VFX sheet, including the outline only where specified. Hit sparks and muzzle flash use
no outline.

---

## 6. UI

### 6.1 Panels (9-slice)

All panels use a 24 x 24 px source with **slice margins of 8 px on all four sides** (`SliceCenter = Rect(8, 8, 16, 16)`).
Sheet layout: 24 x 24 single image. The 3 px dark outer border and 2 px gold inner border sit in the 8 px margin.

| Asset | Fill | Size | Slice margin (L/R/T/B) | Priority | File | Shipped as |
|---|---|---|---|---|---|---|
| Panel main | `#2B2257` | 24 x 24 | 8 / 8 / 8 / 8 | P0 | `ui_panel_main_24x24_s8.png` | Drawn in code (`UIKit`) |
| Panel inner | `#3A2F78` | 24 x 24 | 8 / 8 / 8 / 8 | P0 | `ui_panel_inner_24x24_s8.png` | Drawn in code (`UIKit`) |

Palette limit: 6 colours. Border colours: dark `#120C24`, gold `#E8B92F`. Shadow (`#000000` at 60 %) is drawn in code.

### 6.2 Buttons (normal / hover / pressed)

Button source: 24 x 24 px, slice margins 6 px on all sides (`SliceCenter = Rect(6, 6, 18, 18)`).

| Colour | Hex | Normal | Hover | Pressed | Priority |
|---|---|---|---|---|---|
| Purple | `#7A4CD9` | `ui_btn_purple_normal_24x24_s6.png` | `ui_btn_purple_hover_24x24_s6.png` | `ui_btn_purple_pressed_24x24_s6.png` | P0 |
| Blue | `#3E8EDE` | `ui_btn_blue_normal_24x24_s6.png` | `ui_btn_blue_hover_24x24_s6.png` | `ui_btn_blue_pressed_24x24_s6.png` | P0 |
| Green | `#3FB84A` | `ui_btn_green_normal_24x24_s6.png` | `ui_btn_green_hover_24x24_s6.png` | `ui_btn_green_pressed_24x24_s6.png` | P0 |
| Red | `#D94848` | `ui_btn_red_normal_24x24_s6.png` | `ui_btn_red_hover_24x24_s6.png` | `ui_btn_red_pressed_24x24_s6.png` | P0 |

**Shipped as:** drawn in code (`UIKit.Button`: normal, hover, pressed, focus and disabled). Pressed state sits 2 px lower in the art (the code also
sinks the button 2 px, so the art shows only the darker bottom edge). Palette limit: 8 colours per button.

### 6.3 Rarity frames

32 x 32 px frame, transparent centre, 3 px border in the rarity colour, dark 1 px outline. Suggested colours (proposed):

| Rarity | Suggested colour | File | Priority | Shipped as |
|---|---|---|---|---|
| Common | `#9AA0A6` | `ui_rarity_common_32x32.png` | P0 | Drawn in code |
| Uncommon | `#4CC36B` | `ui_rarity_uncommon_32x32.png` | P0 | Drawn in code |
| Rare | `#3E8EDE` | `ui_rarity_rare_32x32.png` | P0 | Drawn in code |
| Epic | `#9B4FD9` | `ui_rarity_epic_32x32.png` | P0 | Drawn in code |
| Legendary | `#E8B92F` | `ui_rarity_legendary_32x32.png` | P0 | Drawn in code |
| Mythic | `#FF5CA8` | `ui_rarity_mythic_32x32.png` | P1 | Drawn in code |

### 6.4 Currency icons

| Currency | Size | Frames | Priority | File | Shipped as |
|---|---|---|---|---|---|
| Pixel Coins | 16 x 16 px | 6 (spin) | P0 | `ui_currency_coins_96x16.png` | Code art (`Sprites.ShopArt`) |
| Royale Gems | 16 x 16 px | 4 (glint) | P0 | `ui_currency_gems_64x16.png` | Code art (`Sprites.ShopArt`) |

Palette limit: 6 colours each. Phase 7 draws both in code (`Sprites.ShopArt`, keys `Coin` and `Gem`), so no upload is needed to run the game.

### 6.4b Shop icons (Phase 7)

Drawn in code by `Sprites.ShopArt.BuildIcon(key)`. Uploaded art can replace them later; until then the code art is what players see.

| Key | Size | Frames | Priority | File (optional upload) | Shipped as |
|---|---|---|---|---|---|
| `GemPackS` pouch | 32 x 32 px | 1 | P1 | `ui_shop_gempack_s_32x32.png` | Code art (`Sprites.ShopArt`) |
| `GemPackM` sack | 32 x 32 px | 1 | P1 | `ui_shop_gempack_m_32x32.png` | Code art (`Sprites.ShopArt`) |
| `GemPackL` crate | 32 x 32 px | 1 | P1 | `ui_shop_gempack_l_32x32.png` | Code art (`Sprites.ShopArt`) |
| `GemPackXL` vault | 32 x 32 px | 1 | P1 | `ui_shop_gempack_xl_32x32.png` | Code art (`Sprites.ShopArt`) |
| `GiftDaily`, `GiftWeekly`, `GiftWelcome` | 24 x 24 px | 2 (bow bob) | P1 | `ui_shop_gift_<kind>_48x24.png` | Code art (`Sprites.ShopArt`) |
| `Vip` badge | 32 x 32 px | 4 (shine) | P1 | `ui_shop_vip_128x32.png` | Code art (`Sprites.ShopArt`) |
| `History` scroll | 16 x 16 px | 1 | P2 | `ui_shop_history_16x16.png` | Code art (`Sprites.ShopArt`) |
| `Bundle` boxes | 24 x 24 px | 1 | P2 | `ui_shop_bundle_24x24.png` | Code art (`Sprites.ShopArt`) |

### 6.4c Robux products and game passes (Phases 7 and 8)

Created on Roblox on 2026-12-21; the ids below are in `Config.ShopConfig`. An id of 0 makes the shop show COMING SOON and refuse the
prompt. No id was invented. The pictures are not uploaded yet (Roblox shows its default picture). The game reads the live price from Roblox and never hard-codes one, so a price can be changed on the dashboard
at any time. Products and passes can never be deleted on Roblox, only taken off sale. Prices below are the ones set on 2026-12-21.

Pictures: `product-icons/*.png` (512 x 512, made from the game's own sprites).

| Kind | Config key | Name on Roblox | Price (Robux) | Gives | Picture | Id |
|---|---|---|---|---|---|---|
| Product | `GemsS` | Gem Pouch - 100 Royale Gems | 79 | 100 gems | gems-100 | 3749656998 |
| Product | `GemsM` | Gem Sack - 550 Royale Gems | 399 | 550 gems | gems-550 | 3749657249 |
| Product | `GemsL` | Gem Crate - 1,200 Royale Gems | 799 | 1,200 gems | gems-1200 | 3749657252 |
| Product | `GemsXL` | Gem Vault - 2,500 Royale Gems | 1,499 | 2,500 gems | gems-2500 | 3749657256 |
| Pass | `Vip` | Royale VIP | 449 | Big Shot skin, VIP banner and icon, +25% match coins, daily gift 100 coins, gold name | pass-vip | 2130786479 |
| Pass | `GemPass` | Gem Pass | 499 | 300 gems now, weekly gift 150 instead of 50 gems | pass-gem | 2130690290 |
| Pass | `DoubleCoins` | Double Coins | 499 | 2x Pixel Coins from matches | pass-double-coins | 2132340225 |
| Pass | `BattleBoost` | Battle Boost | 399 | +50% battle pass XP | pass-battle-boost | 2130768664 |
| Pass | `Builder` | Master Builder | 299 | wall skins (cosmetic only) | pass-master-builder | 2129560549 |
| Product | `BundleDragon` | Dragon Lord Bundle | 999 | 7 items and 700 gems | bundle-dragon-lord | 3749657321 |
| Product | `BundleRonin` | Cyber Ronin Bundle | 799 | 7 items and 500 gems | bundle-cyber-ronin | 3749657325 |
| Product | `BundleKitsune` | Kitsune Spirit Bundle | 799 | 7 items and 500 gems | bundle-kitsune-spirit | 3749657330 |
| Product | `StarterPack` | Starter Pack | 149 | 3 items and 250 gems | starter-pack | 3749657338 |
| Product | `PassS1` | Premium Battle Pass - Season 1 | 499 | premium track | battle-pass-premium | 3749657342 |
| Product | `PassPlusS1` | Premium Pass + 20 Tiers - Season 1 | 899 | premium track and 20 tiers | battle-pass-plus-20 | 3749657344 |
| Product | `TiersS1` | 10 Battle Pass Tiers - Season 1 | 299 | 10 tiers | battle-pass-10-tiers | 3749657345 |

### 6.5 Navigation icons

All 16 x 16 px, 1 frame, palette limit 8 colours.

| Nav item | File | Priority | Shipped as |
|---|---|---|---|
| PLAY | `ui_nav_play_16x16.png` | P0 | Not shipped: the tabs use text |
| LOCKER | `ui_nav_locker_16x16.png` | P0 | Not shipped: the tabs use text |
| SHOP | `ui_nav_shop_16x16.png` | P0 | Not shipped: the tabs use text |
| BATTLE PASS | `ui_nav_battlepass_16x16.png` | P1 | Not shipped: the tabs use text |
| QUESTS | `ui_nav_quests_16x16.png` | P1 | Not shipped: the tabs use text |
| CAREER | `ui_nav_career_16x16.png` | P1 | Not shipped: the tabs use text |

### 6.6 Logo

| Asset | Size | Priority | File | Shipped as |
|---|---|---|---|---|
| PIXEL ROYALE logo | 128 x 48 px (1x, no upscale) | P0 | `ui_logo_pixelroyale_128x48.png` | Drawn in code (`LobbyFX.Logo`) |

Palette limit: 24 colours. The outline is baked in the logo. Title text is drawn at 1x in the art, never typeset in the UI.

### 6.7 Health and shield bar segments (proposed)

Segment = one pixel-block cell of the `Bar` control (UIKit). Used to build segmented bars.

| Asset | Size | Priority | File | Shipped as |
|---|---|---|---|---|
| Health segment (fill `#4BD65A`) | 4 x 8 px | P0 | `ui_bar_health_seg_4x8.png` | Drawn in code (`UIKit` Bar) |
| Shield segment (fill `#47A8FF`) | 4 x 8 px | P0 | `ui_bar_shield_seg_4x8.png` | Drawn in code (`UIKit` Bar) |
| Bar track (dark `#120C24`) | 4 x 8 px | P0 | `ui_bar_track_4x8.png` | Drawn in code (`UIKit` Bar) |

---

## 7. Audio

The game uses library sounds (section 7.0). Original replacements would be 44.1 kHz, mono, `.ogg`.

### 7.0 Sounds in the game now (Phase 9)

No uploads of our own are needed: every sound below is free to use in any Roblox experience. The uploader of every id was read
from Roblox on 2026-12-21: `Roblox` (account 1), `ProSoundEffects` (7462895450) or `APMOfficial` (7462718749). Volume, pitch and
range of each cue are in `Config/AudioConfig`. Sections 7.1 and 7.2 stay as the wish list for original replacements.

| Used for (cue) | Asset id | Title on Roblox | Uploader |
|---|---|---|---|
| UiHover | 10066931761 | RBLX UI Hover 01 | Roblox |
| UiClick | 15675032796 | Roblox_UI_Small_Click | Roblox |
| UiBack | 10066914500 | RBLX UI Back | Roblox |
| UiTab | 10128766965 | RBLX UI Swipe | Roblox |
| UiToggle, DryFire, ReloadStart, ReloadDone, BuildMode | 9119717523 | Switch Click On Or Off Toggle Button 2 | ProSoundEffects |
| UiSlider | 10066936758 | RBLX UI Hover 02 | Roblox |
| UiError, StormHit | 15930295572 | Roblox_RetroSFX_10 | Roblox |
| UiNotify | 9120417141 | Video Game Effects 21 | ProSoundEffects |
| UiPurchase | 10066947742 | RBLX UI Purchase | Roblox |
| UiReward | 16480562390 | Roblox_Pinball_Gameplay_Actions_07 | Roblox |
| UiQuest | 9120413351 | Video Game Effects 9 | ProSoundEffects |
| UiLevelUp | 16480563821 | Roblox_Pinball_Gameplay_Actions_01 | Roblox |
| UiTierUp | 16480561888 | Roblox_Pinball_Gameplay_Actions_09 | Roblox |
| UiAchievement | 16480562576 | Roblox_Pinball_Gameplay_Actions_05 | Roblox |
| UiChestCharge | 16480578169 | Roblox_Pinball_8Bit_Riser_01 | Roblox |
| UiChestReveal | 16480561738 | Roblox_Pinball_Gameplay_Actions_10 | Roblox |
| QueueTick, Shot_RapidRepeater | 15930310141 | Roblox_RetroSFX_16 | Roblox |
| Shot_PixelPistol | 15930291180 | Roblox_RetroSFX_08 | Roblox |
| Shot_BurstBlaster | 15930311763 | Roblox_RetroSFX_17 | Roblox |
| Shot_ScatterCannon | 15930276280 | Roblox_RetroSFX_03 | Roblox |
| Shot_LongLaser | 15930279029 | Roblox_RetroSFX_04 | Roblox |
| Swing | 15675012262 | Roblox_UI_Whoosh_04 | Roblox |
| HitPlayer, MaterialChange, SlotChange, Footstep | 15930308507 | Roblox_RetroSFX_15 | Roblox |
| Hurt | 15930293952 | Roblox_RetroSFX_09 | Roblox |
| Elimination | 16480579230 | Roblox_Pinball_8Bit_Blip_06 | Roblox |
| PlayerOut | 15930283552 | Roblox_RetroSFX_05 | Roblox |
| Harvest_Wood | 9120888980 | Wood Hits Board Impacts On Fence Post 7 | ProSoundEffects |
| Harvest_Wood, Build_Wood | 9120914570 | Wood Impacts 2X4 Planks Hitting Floor 22 | ProSoundEffects |
| Harvest_Brick, Build_Brick | 9118622414 | Rock Impacts 7 | ProSoundEffects |
| Harvest_Metal, Build_Metal | 9119073323 | Shield Impacts 9 | ProSoundEffects |
| Break_Wood | 9120801590 | Wood Break 1 | ProSoundEffects |
| Break_Brick | 9119050283 | Shale Break Low End Crackling Rock 1 | ProSoundEffects |
| Break_Metal | 9116524438 | Metal Box Hits Bumps Second Has Clang 2 | ProSoundEffects |
| PickupItem | 15930306998 | Roblox_RetroSFX_14 | Roblox |
| PickupSupply | 15930266826 | Roblox_RetroSFX_01 | Roblox |
| DropItem | 15675028888 | Roblox_UI_Whoosh_02 | Roblox |
| ChestOpen | 15930298647 | Roblox_RetroSFX_11 | Roblox |
| HealDone | 9119834248 | Synth Sparkle Tone High Pitch Tone Burst 4 | ProSoundEffects |
| ShieldDone | 15930288995 | Roblox_RetroSFX_07 | Roblox |
| SupplyDrop | 16480563559 | Roblox_Pinball_Gameplay_Actions_03 | Roblox |
| Slide | 9120972444 | Wood Whoosh Slicing Air Quick Swings 1 | ProSoundEffects |
| MatchStart | 16480562133 | Roblox_Pinball_Gameplay_Actions_08 | Roblox |
| StormWarning | 16480579685 | Roblox_Pinball_8Bit_Blip_04 | Roblox |
| Thunder | 9126100173 | Thunder With Lion Roar Growl Low Rumble Roar | ProSoundEffects |
| Defeat | 16480578737 | Roblox_Pinball_8Bit_Blip_07 | Roblox |
| Storm wind loop | 9120697823 | Whoosh By Howling Wind Light Rumbling 1 | ProSoundEffects |
| Lobby music | 1837768953 | Jolly Adventure (60) | APMOfficial |
| Lobby music | 1837768352 | Retro Gamer (a) | APMOfficial |
| Match music | 1837768494 | Battle Hero (a) | APMOfficial |
| Final music | 1837768323 | Final Boss (a) | APMOfficial |
| Victory sting | 1837769261 | Time Attack (sting) | APMOfficial |

### 7.1 Sound effects

| Key | File | Length (target) | Priority | Shipped as |
|---|---|---|---|---|
| UI click | `sfx_ui_click.ogg` | 0.1 s | P0 | Library sound: `UiClick` |
| UI hover | `sfx_ui_hover.ogg` | 0.05 s | P1 | Library sound: `UiHover` |
| Countdown tick | `sfx_countdown_tick.ogg` | 0.2 s | P0 | Library sound: `QueueTick` |
| Match start (GO) | `sfx_match_go.ogg` | 0.6 s | P0 | Library sound: `MatchStart` |
| Build place | `sfx_build_place.ogg` | 0.3 s | P0 | Library sounds: `Build_Wood`, `Build_Brick`, `Build_Metal` |
| Build break | `sfx_build_break.ogg` | 0.5 s | P0 | Library sounds: `Break_Wood`, `Break_Brick`, `Break_Metal` |
| Harvest hit | `sfx_harvest_hit.ogg` | 0.25 s | P0 | Library sounds: `Harvest_Wood`, `Harvest_Brick`, `Harvest_Metal` |
| Pickup | `sfx_pickup.ogg` | 0.2 s | P0 | Library sounds: `PickupItem`, `PickupSupply` |
| Shot (Pop Pistol) | `sfx_shot_pop.ogg` | 0.2 s | P0 | Library sound: `Shot_PixelPistol` |
| Shot (Bolt Carbine) | `sfx_shot_bolt.ogg` | 0.2 s | P1 | Library sound: `Shot_RapidRepeater` |
| Shot (Sprout Scatter) | `sfx_shot_sprout.ogg` | 0.25 s | P1 | Library sound: `Shot_ScatterCannon` |
| Shot (Quill Rifle) | `sfx_shot_quill.ogg` | 0.25 s | P1 | Library sound: `Shot_BurstBlaster` |
| Shot (Comet Cannon) | `sfx_shot_comet.ogg` | 0.4 s | P1 | Library sound: `Shot_LongLaser` |
| Hit (player) | `sfx_hit_player.ogg` | 0.2 s | P0 | Library sounds: `HitPlayer`, `Hurt` |
| Hit (wall) | `sfx_hit_wall.ogg` | 0.2 s | P1 | Library sounds: the `Harvest_` cues, softer |
| Shield absorb | `sfx_shield_absorb.ogg` | 0.3 s | P1 | Not shipped: no sound of its own |
| Heal use | `sfx_heal_use.ogg` | 0.5 s | P1 | Library sounds: `HealDone`, `ShieldDone` |
| Eliminated | `sfx_eliminated.ogg` | 0.6 s | P1 | Library sounds: `Elimination`, `PlayerOut` |
| Storm tick | `sfx_storm_tick.ogg` | 0.4 s | P1 | Library sound: `StormHit` |
| Chest open | `sfx_chest_open.ogg` | 0.8 s | P1 | Library sound: `ChestOpen` |
| Level up | `sfx_level_up.ogg` | 0.8 s | P2 | Library sound: `UiLevelUp` |
| Victory | `sfx_victory.ogg` | 2.0 s | P1 | Library music: Victory sting |

### 7.2 Music loops

| Key | File | Loop length (target) | Priority | Shipped as |
|---|---|---|---|---|
| Lobby | `mus_lobby_loop.ogg` | 60 s | P1 | Library music: Lobby, 2 tracks |
| Match | `mus_match_loop.ogg` | 90 s | P1 | Library music: Match |
| Ending / victory | `mus_ending_loop.ogg` | 30 s | P1 | Library music: Final, and the Victory sting |

Music is ambient and must not mask SFX. Use chiptune-style 8-bit instrumentation consistent with the pixel style.

---

## 8. Summary counts

| Category | Files | P0 | P1 | P2 |
|---|---|---|---|---|
| Characters (5 launch skins x 8 anims) | 40 | 2 (default idle, walk) | 38 | 0 |
| Emotes | 4 | 0 | 0 | 4 |
| Blasters (5 held + 5 icons), pickaxe (2), consumable icons (3), world pickups (3) | 18 | 7 | 11 | 0 |
| Wall skins (3 materials x 5 skins x 8 files) | 120 | 24 | 96 | 0 |
| Environment (7 props, 4 chests, 2 supply drop, 12 ground tiles, 8 decor variants) | 33 | 9 | 16 | 8 |
| VFX | 11 | 4 | 5 | 2 |
| UI (2 panels, 12 buttons, 6 rarity, 2 currency, 10 shop, 6 nav, 1 logo, 3 bar) | 42 | 28 | 12 | 2 |
| Audio (22 SFX, 3 music loops) | 25 | 9 | 15 | 1 |

Counts are approximate where noted and are for production planning, not a contract.

### 8.1 Not shipped (priorities P0 and P1)

Everything else in this file with priority P0 or P1 is in the game as code art, code effects or a library sound.

| Not shipped | Priority | What players see instead |
|---|---|---|
| Body animation: build | P1 | The wall rises from the ground with a scaffold and dust |
| Body animation: hit | P1 | Hit particles, a damage number and a sound |
| Tree stump, rock chip | P1 | The prop breaks into chips and disappears for the rest of the match |
| Ground tiles: stone path, lobby plaza | P1 | Flat coloured ground |
| Navigation icons (6) | P0 / P1 | Text tabs |
| Sound: shield absorb | P1 | The particles of the shield hit, no sound of its own |
