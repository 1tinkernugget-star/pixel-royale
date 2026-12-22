# PIXEL ROYALE — Roadmap

Original top-down pixel-art battle royale for Roblox: wall-only building, cosmetic locker and wall skins, and a
battle pass. Module names, folders and remote names follow `ARCHITECTURE.md`. Names marked **(proposed)** are not
yet in that contract; add them to ARCHITECTURE section 1 or 3 when a phase starts.

## Status

| Phase | Name | Status |
|---|---|---|
| 1 | Core architecture, camera, movement | Prototype built — see QA report |
| 2 | Multiplayer battle royale match system | Prototype built — see QA report |
| 3 | Arcade combat, inventory, loot | Prototype built — solo QA passed; multi-player PvP untested |
| 4 | Wall building and resources | Prototype built — solo QA passed; multi-player wall fights untested |
| 5 | Pixel lobby and gameplay HUD | Prototype built — desktop and emulated iPhone QA passed; Party Simulator, gamepad and real devices untested |
| 6 | Locker and wall skins | Prototype built — solo desktop and emulated iPhone QA passed; real DataStore (needs a published place), 2-player emote/effect visibility, party-row icons, real gamepad and real devices untested |
| 7 | Currency, shop, purchases | Not started |
| 8 | Battle pass, quests, progression | Not started |
| 9 | Settings and cross-platform | Not started |
| 10 | Optimisation, security, polish | Not started |

Nothing beyond "Prototype built — see QA report" is claimed for phases 1 and 2. Acceptance results for those phases
live in the QA report, not here.

## Compliance rules (apply to every phase)

| # | Rule | Enforced by |
|---|---|---|
| C1 | Robux purchases go only through `MarketplaceService` prompts, and every grant is handled server-side in `MarketplaceService.ProcessReceipt`. | `Services/ReceiptService` (proposed, phase 7) |
| C2 | `ProcessReceipt` is idempotent: each `PurchaseId` is recorded in a DataStore receipt log before the function returns `PurchaseGranted`. A repeat receipt returns `PurchaseGranted` without granting again. If the save fails, return `NotProcessedYet`. | `ReceiptService` |
| C3 | No randomised cosmetic chest is sold for Robux or for any purchasable currency (Royale Gems included). Chests are earned in matches or through the battle pass only. | `ShopService` catalog validation |
| C4 | Odds are shown in the UI for any random reward (chest contents, drops, pass rolls) before the player spends or opens. | `ShopScreen`, `ChestOpenScreen` (proposed) |
| C5 | Cosmetics give no gameplay advantage: no change to hitbox, move speed, visibility, sightline, or loot. Skins change art only. | Phase 6 acceptance test T6.4 |
| C6 | No fake discounts: any strike-through or "was" price must be a real price the item was sold at recently. Prices displayed come from `MarketplaceService:GetProductInfo` for Robux items. | `ShopScreen` |
| C7 | Server authority: every client-to-server remote validates types, allowed values and rate limits before acting; bad input is ignored, never errored. | `Net`, `Util/Validate`, `Util/RateLimiter` |

---

## Phase 1 — Core architecture, camera, movement

**Status: Prototype built — see QA report.**

| Field | Detail |
|---|---|
| Goal | Bootstrap, shared config, sprite rendering, a top-down camera and keyboard/touch movement, with the pixel hero visible in play. |
| Services added | None beyond the bootstrap. Server `Main`, `PlayerService` stub (priority 10). |
| Controllers added | `InputController` (10), `CameraController` (20), `CharacterSpriteController` (40). Client `Main`. |
| UI added | None. |
| Modules added | `Config/*` (GameConfig, MatchConfig, StormConfig, CameraConfig, MapConfig, Keybinds), `Util/*` (Signal, Trove, RateLimiter, Validate, Pool), `Net`, `Constants`, `Sprites/*` (Palettes, Templates, SpriteForge, SpriteRenderer, SpriteAnimator), `StarterCharacter`. |
| Remotes added | None used in gameplay. `Net.Setup()` creates the registry; the `Events` list (`RequestQueue`, `RequestModeVote`, `RequestReturnToLobby`, `MatchEvent`, `Notify`) is created but unused until phase 2. |
| Data persisted | None. |

Acceptance tests (Studio playtest, one player):

| ID | Test | Pass when |
|---|---|---|
| T1.1 | Bootstrap | Output shows `[PixelRoyale] server ready` and `[PixelRoyale] client ready`; no errors. |
| T1.2 | Movement | W moves the hero screen-up, S down, A left, D right. `Humanoid.WalkSpeed` is 16. |
| T1.3 | Jump disabled | Space does nothing (`JumpPower` 0). |
| T1.4 | Camera | Pitch is -78°, FOV 28, view height 75 studs at start. |
| T1.5 | Zoom | Mouse wheel changes view height in steps of 10 and clamps at 50 and 110. |
| T1.6 | Sprite animation | Idle plays 2 frames while still; walk plays 4 frames while moving. Moving left uses the `_flip` set. |
| T1.7 | Sprite size | Hero sprite is 24 x 32 px = 4.8 x 6.4 studs. |
| T1.8 | Fallback | With EditableImage unavailable (simulated), hero still renders as a mosaic of Frames. |

Key risks:

| Risk | Mitigation |
|---|---|
| "Allow Mesh / Image APIs" disabled for the published game, so every player gets the mosaic fallback. | Enable the setting before publish; add a publish checklist item. |
| Default control scripts fight the fixed-yaw camera. | Keep camera on `Scriptable`; test W/A/S/D on keyboard, gamepad and touch. |
| BillboardGui sprite jitters at 4.8 studs wide. | Snap sprite to whole sprite pixels in `CharacterSpriteController`. |

---

## Phase 2 — Multiplayer battle royale match system

**Status: Prototype built — see QA report.**

| Field | Detail |
|---|---|
| Goal | Queue, vote mode, countdown, match start with teams, elimination, storm phases, winner and reset, all server authoritative. |
| Services added | `PlayerService` (10), `MapService` (20), `StormService` (30), `MatchmakingService` (40), `MatchService` (50). |
| Controllers added | `StormController` (50). |
| UI added | None yet (lobby and HUD arrive in phase 5). |
| Modules added | `Config/MatchConfig`, `Config/StormConfig`. Map built at runtime in `Workspace.Map` (Ground, GridLines, Props, Lobby). |
| Remotes used | `RequestQueue`, `RequestModeVote`, `RequestReturnToLobby` (C→S); `MatchEvent`, `Notify` (S→C). |
| Data persisted | None. Match state lives in attributes on `ReplicatedStorage.PixelRoyale.State`. |

Acceptance tests:

| ID | Test | Pass when |
|---|---|---|
| T2.1 | Solo start | One player, Play in Studio, `RequestQueue(true)`: countdown starts (5 s Studio override), phase moves to `InProgress`. |
| T2.2 | Mode vote | Two clients vote `Duo` and `Solo`; majority wins; ties resolve to `MatchConfig.DefaultMode`. |
| T2.3 | Team size | Duo puts players in pairs with the same `TeamId`; team-mates spawn within 8 studs. |
| T2.4 | Elimination | Killing a player broadcasts `Eliminated` with `killerName`; storm kills show `"The Storm"`. |
| T2.5 | Placement | Last team standing gets `Placement` 1 and `YouPlaced` with `victory = true`. |
| T2.6 | Storm | Circle at any time t matches the ARCHITECTURE section 2 formula on both server and client within 0.05 studs. Damage ticks every 0.5 s outside the circle, and shield is not applied to storm damage. |
| T2.7 | Return to lobby | Rejected while `Alive`; accepted once dead; a second call within 1 s is rate-limited. |
| T2.8 | Bad input | `RequestModeVote("Bogus")` and non-boolean `RequestQueue` produce no error and no state change. |
| T2.9 | Reset | After `Ending` (6 s Studio), phase is `Waiting`; `Alive`, `InMatch`, `Shield`, `Eliminations`, `Placement` are reset for all players. |
| T2.10 | Leaver | Leaving mid-match sends `Eliminated` with `reason = "left"` and empty `killerName`. |

Key risks:

| Risk | Mitigation |
|---|---|
| Storm circle drifts between client and server. | Both use `workspace:GetServerTimeNow()` and the shared formula. |
| `Humanoid.Died` fires twice or after `Alive` is cleared. | Guard with `Alive` check and a per-match `Trove`. |
| Spawns inside props. | Spawn picker rejects positions inside prop bounds. |
| Multi-player testing needs more than one client. | Use Studio Local Server with 2+ players for T2.2 and T2.3. |

---

## Phase 3 — Arcade combat, inventory, loot

**Status: Not started.**

| Field | Detail |
|---|---|
| Goal | Blasters, pickaxe, consumables and shield in an arcade-style combat loop; loot spawns with rarity tints; per-match inventory. |
| Services added | `CombatService` (proposed, priority 45), `InventoryService` (proposed, 46), `LootService` (proposed, 47). |
| Controllers added | `WeaponController` (proposed, client, 55). |
| UI added | `UI/InventoryBar` (proposed), `UI/Toasts` already in the architecture. |
| Modules added | `Config/WeaponConfig` (proposed), `Config/LootConfig` (proposed). Prop tag `PR_Loot` (proposed, add to Constants). |
| Remotes added | `RequestFire` (C→S: aim direction, client timestamp; rate limit 10/s), `RequestPickup` (C→S: propId), `RequestSelectSlot` (C→S: slot 1–5), `RequestUseItem` (C→S: slot), `RequestDrop` (C→S: slot). All proposed. |
| Data persisted | None. Inventory is match-scoped and cleared on reset. |

Acceptance tests:

| ID | Test | Pass when |
|---|---|---|
| T3.1 | Pickup | Standing within 6 studs and tapping pickup adds the item; beyond 6 studs the server rejects it. |
| T3.2 | Damage | A Pop Pistol hit deals the `WeaponConfig` damage exactly; shield absorbs first, then health. |
| T3.3 | Fire rate | Firing faster than the blaster's rate is rejected by the server. |
| T3.4 | Range | Shots beyond the weapon range do not register. |
| T3.5 | Consumables | Med kit heals up to 100 and stops at max; bandage heals over 3 s; shield potion sets shield toward `MaxShield` (100). |
| T3.6 | Rarity tint | Each of the five blasters shows its rarity tint on the ground and in hand. |
| T3.7 | Inventory | Five slots; pickup into a full inventory swaps or is rejected by config. |
| T3.8 | Reset | At match end all inventory is removed and no weapon survives into the next match. |

Key risks:

| Risk | Mitigation |
|---|---|
| Client-reported hits are trusted. | Server runs the hit check from the shooter's character to the target within range; client sends aim only. |
| Loot density costs frame time. | Cap loot props per map area; pool loot sprites with `Util/Pool`. |
| Balancing five blasters at launch. | Keep numbers in `WeaponConfig`; tune with a test match before phase 4. |

---

## Phase 4 — Wall building and resources

**Status: Not started.**

| Field | Detail |
|---|---|
| Goal | Harvest trees, rocks and crates for wood, brick and metal, then build and break walls on a grid. Walls are the only build type. |
| Services added | `BuildService` (proposed, 48), `ResourceService` (proposed, 49). |
| Controllers added | `BuildController` (proposed, client, 56) for ghost preview and grid snapping. `HarvestController` (proposed) optional for hit feedback. |
| UI added | `UI/BuildHUD` (proposed): material counts, wall-type picker. |
| Modules added | `Config/BuildConfig` (proposed): `GridSize = 8` studs (reuses `MapConfig.TileSize`; walls stand on grid edges, 8 studs long, 1.2 studs thick, 6.4 studs tall), max walls, resource yields, costs. Constants: `Tags.Wall = "PR_Wall"` (proposed). |
| Remotes added | `RequestHarvest` (C→S: propId; rate limit 6/s), `RequestPlaceWall` (C→S: gridX, gridZ, material, rotation; rate limit 4/s), `RequestSelectMaterial` (C→S: material). All proposed. |
| Data persisted | None. Resources and walls are match-scoped. |

Acceptance tests:

| ID | Test | Pass when |
|---|---|---|
| T4.1 | Harvest | Hitting a tree within range yields the configured wood amount; the tree is removed and returns after the configured delay. |
| T4.2 | Place | Placing a wall on an empty cell deducts the exact cost and spawns the wall. |
| T4.3 | Place rejects | Placing on an occupied cell, inside a player, out of range (> 12 studs), or without resources is rejected with a `Notify` toast. |
| T4.4 | Build animation | Construction plays the 3-frame build sheet and dust VFX. |
| T4.5 | Damage stages | Wall shows `intact`, then `dmg1`, then `dmg2` as its health drops; at 0 it plays the destroy sheet and is removed. |
| T4.6 | Cap | Walls beyond the cap are rejected. |
| T4.7 | Spawn safety | Walls cannot be placed on a spawn point or fully enclose one. |
| T4.8 | Reset | At match end all walls and resources are removed. |

Key risks:

| Risk | Mitigation |
|---|---|
| Grid exploit: placing walls off-grid or inside players. | Server snaps to grid and checks player bounds. |
| Wall count hurts performance. | Cap walls per player and per match; batch removal. |
| Walls trap spawns or stall matches. | Reachability check before a wall is accepted; storm still forces movement. |

---

## Phase 5 — Pixel lobby and gameplay HUD

**Status: Prototype built 2026-12-13. Verified in Play: loading screen, animated lobby (logo, hero, background, news, party panel, honest "--" currency chips, SOON tabs), PLAY/CANCEL, pixel wipe, event-driven HUD zones, banners (match start, supply drop), name tags, toasts (max 3), end screen, touch HUD and lobby on an emulated iPhone 17 Pro (text ≥ 14 px for primary labels), V-wall caps and shadows, no GUI leaks over two cycles. Unverified: real parties/invites (needs Party Simulator), gamepad selection outline, real phones, multi-player spectate.**

| Field | Detail |
|---|---|
| Goal | A readable pixel-style lobby (PLAY, mode vote, nav) and a gameplay HUD (health, shield, alive count, storm timer, kill feed, placement). |
| Services added | None. |
| Controllers added | `UIController` (60). |
| UI added | `Theme`, `UIKit`, `LobbyScreen`, `HUDScreen`, `EndScreen`, `SpectateBar`, `Toasts` (all in ARCHITECTURE section 1). |
| Modules added | `Workspace.Map.Lobby` plaza layout, lobby nav icons. |
| Remotes added | None new. Uses `RequestQueue`, `RequestModeVote`, `RequestReturnToLobby`, `MatchEvent`, `Notify`. |
| Data persisted | None. |

Acceptance tests:

| ID | Test | Pass when |
|---|---|---|
| T5.1 | Layout | No overlap or clipping at 1920x1080, 1280x720, and phone landscape 844x390, with `IgnoreGuiInset` and safe insets respected. |
| T5.2 | Scale | Changing `GameConfig.HUDScale` scales all ScreenGuis through `UIScale`. |
| T5.3 | PLAY | Clicking PLAY sets `Queued`; clicking again clears it; the counter shows `QueuedCount`. |
| T5.4 | Mode vote | Mode buttons send `RequestModeVote` and highlight the chosen mode. |
| T5.5 | HUD | Health bar, shield bar, alive count, storm timer and kill feed update from attributes or `MatchEvent` without polling. |
| T5.6 | Toasts | At most 3 toasts on screen; each fades out after its time. |
| T5.7 | End screen | Shows placement, eliminations and survival time from `YouPlaced`. |
| T5.8 | Spectate | `SpectateBar` shows only when the local player is not `Alive` in a match. |
| T5.9 | Default GUI | Health, Backpack, PlayerList and EmotesMenu CoreGui are off; Chat is on. |

Key risks:

| Risk | Mitigation |
|---|---|
| Pixel font is hard to read at small sizes. | Minimum text size and 1-px dark stroke per UIKit; test on phone. |
| CoreGui conflicts with custom HUD. | Disable on start; verify on each device. |
| UI built as one giant LocalScript. | Keep screens in separate `UI` ModuleScripts. |

---

## Phase 6 — Locker and wall skins

**Status: Prototype built 2026-12-13. Verified in Play (Studio memory store): saving and rejoining keeps owned, equipped and favourite items; a foreign session lock refuses the load and never overwrites the other server's record; schema-0 records migrate with unknown fields kept under Legacy; a newer schema is refused and never saved; unowned, wrong-category, unknown and junk equips are refused with a toast and no server errors; the locker (64 items, 11 categories, search, rarity, owned and favourite filters, owned/locked/equipped markers, animated previews for every type, no GUI leak over 5 opens) on desktop and on an emulated iPhone 17 Pro as a full-screen page; skins on the hero, the world sprite, the held pickaxe and the hotbar; wall skins on walls built afterwards. Measured 2026-12-15: one skinned wall per material (Dark Oak, Ancient Temple, Cyberpunk) has the same size, HP, collision and cost as the default wall; skins Default, Crimson and Gold give the same HumanoidRootPart size, WalkSpeed 16, HipHeight and MaxHealth (the other skins were not measured); walking stops an emote about 0.07 s after movement starts; emotes (B key, touch button, rate limit), all six elimination effects, the victory effect and banner on the end screen. Unverified: the real DataStore path (place unpublished), other players seeing emotes and effects, party-row icons (needs a party), real gamepad input, real phones.**

| Field | Detail |
|---|---|
| Goal | Owned and equipped character skins and wall skins, changed in a locker, saved across sessions. Cosmetic only. |
| Services added | `DataService` (proposed, priority 5, first persistence layer with session locking), `LockerService` (proposed, 52), `SkinService` (proposed, 53). |
| Controllers added | `LockerController` (proposed, client). |
| UI added | `UI/LockerScreen` (proposed). |
| Modules added | `Config/SkinConfig` (proposed): character palette keys, wall skin catalog keyed as in ASSET_MANIFEST section 3. |
| Remotes added | `RequestEquipSkin` (C→S: kind `"Character"` or `"Wall"`, skinId; rate limit 2/s). `RequestLockerData` (RemoteFunction, S→C: owned and equipped, rate limit 1/s). Both proposed. |
| Data persisted | DataStore `PR_Profile_v1`, key `UserId`: `{ schemaVersion, owned = { [skinId] = true }, equipped = { character, wall } }`. |

Acceptance tests:

| ID | Test | Pass when |
|---|---|---|
| T6.1 | Equip | Equipping an owned skin updates the `SkinId` attribute and the hero or wall art for the local player. |
| T6.2 | Ownership | Equipping an unowned or unknown `skinId` is rejected server-side and shows a toast. |
| T6.3 | Persist | After leaving and rejoining the same place, equipped and owned skins are restored. |
| T6.4 | No advantage | Hitbox size, walk speed, outline-based visibility and wall collision are identical across all skins; skin choice does not change loot, sightline or hit registration. |
| T6.5 | Session lock | Two servers loading the same profile do not overwrite each other (second server waits or is refused). |
| T6.6 | Schema | A profile with no `schemaVersion` migrates to version 1 without losing data. |

Key risks:

| Risk | Mitigation |
|---|---|
| Data loss from a failed save. | Use `roblox-datastore-safety` patterns: retries, session lock, save on leave and `BindToClose`. |
| A skin that is brighter or more visible reads as an advantage. | Visual review by QA against C5; no skin uses light colours that out-contrast the default in the field. |
| Asset ID table incomplete at launch. | Missing ids fall back to procedural art (ASSET_MANIFEST section 0). |

---

## Phase 7 — Currency, shop, purchases

**Status: Built 2026-12-15 and checked in Play by one player on desktop, at 1280x720 and on an emulated iPhone 17 Pro (Studio memory store). Wallet and profile rules 162/162 and shop and receipt rules 131/131 automated checks; coins and gems paid exactly once per purchase and per match; all shop labels fit on all 7 tabs at phone and 720p size; a full match, harvesting, building, the locker filters and the settings panel still work. Robux purchases are built but switched off (ids are 0) and were only tested with simulated receipts.**

| Field | Detail |
|---|---|
| Goal | Pixel Coins (earned in play only) and Royale Gems (bought with Robux, plus a small weekly gift), a shop of fixed-price cosmetics, and Robux purchases that are safe to retry. |
| Services added | `CurrencyService` (54), `ShopService` (55), `ReceiptService` (56, the only receipt handler). |
| Controllers added | `ShopController` (46, client). |
| UI added | `UI/ShopScreen` (TODAY, BUNDLES, COLLECTIONS, SEASON, GEMS, FREE, HISTORY; desktop and phone layouts). Coin and gem chips in the lobby, PIXEL COINS row on the end screen, VIEW IN SHOP in the locker. |
| Modules added | `Config/EconomyConfig`, `Config/ShopConfig`, `Data/WalletCore` (pure wallet rules), `Sprites/ShopArt`. |
| Remotes added | Functions `RequestShopData`, `RequestShopBuy`, `RequestShopClaim`, `RequestRobuxPrompt`; events `ShopSync`, `WalletEvent`, `RequestOwnerWallet`. No remote grants a Robux item. |
| Data persisted | `Wallet` inside the player profile: balances, history (50), receipts (200), purchases (100), claims. The grant and its `PurchaseId` go into the same write, so there is no separate receipts store. |

Acceptance tests (full list T7.1 to T7.15 in ARCHITECTURE section 56):

| ID | Test | Result |
|---|---|---|
| T7.1 | Coin purchase | Exact price taken once, also when BUY is confirmed twice in one frame; balance never negative. |
| T7.2 | Gem purchase | Exact price taken. |
| T7.3 | Receipt grant | Simulated receipts only: granted once, acknowledged only after a confirmed save. |
| T7.4 | Idempotent retry | Same `PurchaseId` again: acknowledged, nothing new granted. |
| T7.5 | Save failure | Not acknowledged, so Roblox sends it again; nothing lost. |
| T7.6 | Odds rule (C3, C4) | No random item in the shop. |
| T7.7 | Price honesty (C6) | Robux prices come only from the live product info; without an id the button says COMING SOON. No strike-through, percent or limited-time wording. |
| T7.8 | Rejoin | Purchases survive a rejoin (Studio memory store). |

Needs the owner before launch:

| Step | Why |
|---|---|
| Turn on Allow Mesh / Image APIs (Creator Dashboard, Game details, API services). **Done 2026-12-22** | The pixel art is drawn with EditableImage, which Roblox blocks in every published place by default. Without it the art falls back to thousands of frames (39 fps on the shop screen on a PC). |
| Create 4 gem products and the VIP pass, put the ids into `ShopConfig` | All ids are 0 now (ASSET_MANIFEST section 6.4c). |

Not testable yet: real Robux purchases, real DataStore saving (Studio API access is off), analytics on live servers, real phones and gamepads, two or more players.

---

## Phase 8 — Battle pass, quests, progression, Robux items

**Status: Built 2026-12-15 and checked in Play by one player at 1280x720 and on a simulated iPhone 17 Pro (Studio memory store, saved as place version 26). 85/85 server rule checks and 42/42 tier purchase cases. The 16 Robux items were created on Roblox on 2026-12-21 and show live prices in the shop; no real purchase has been made yet.**

| Field | Detail |
|---|---|
| Goal | A 100-tier seasonal battle pass with free and premium tracks, daily and weekly quests, account levels, achievements, leaderboards, free chests with shown odds, and Robux bundles and passes that are cosmetic or save time. |
| Services added | `ProgressService` (57), `LeaderboardService` (58). |
| UI added | `UI/BattlePassScreen`, `UI/QuestScreen`, `UI/CareerScreen`, `UI/ChestOpening`, `UI/ProgressToasts`, `UI/PageKit`; shop tabs LIMITED and PASSES; six working lobby tabs. |
| Modules added | `Config/ProgressConfig`, `Config/BattlePassConfig`, `Data/ProgressCore`, `Sprites/SkinArtS1`, `Sprites/SkinArtGear`. |
| Data persisted | Progress fields inside the player profile: XP, pass XP and tier, claims, quests, statistics, achievements, chests (ARCHITECTURE section 61). |

| ID | Test | Result |
|---|---|---|
| T8.1 | XP | Practice match of 1:18: +5 coins, +255 account XP, +255 pass XP, shown on the result panel. |
| T8.2 | Claim once | Single claim and claim all pay once. |
| T8.3 | Quest reset | 10/10 rule checks with a moved clock: daily cards change at 00:00:00 UTC, weekly cards on Monday 00:00:00 UTC, nothing pays twice before that. |
| T8.4 | Premium | Unlocks only through the server: 800 gems or a receipt. |
| T8.5 | Level-up | One merged banner, however many levels were gained. |
| T8.6 | Odds | ODDS button on both chests; every table adds up to 100%. No chest can be bought. |
| T8.7 | Persist | Survives a rejoin in the Studio memory store. Real DataStore not tested. |

Needs the owner before launch:

| Step | Why |
|---|---|
| Upload the 16 store pictures (approve the picture folder in MCP Permissions, or add them on the Creator Dashboard) | The items show the default Roblox picture. |
| Turn on Allow Mesh / Image APIs. **Done 2026-12-22** | See Phase 7. |

---

## Phase 9 — Settings and cross-platform

**Status: Built 2026-12-21 and checked in Play by one player at 1256x764 and 1920x1080, on a simulated iPhone 17 Pro and on a simulated iPad at 1024x768 (Studio memory store, saved as place version 41). Real phones and controllers are not tested yet.**

| Field | Detail |
|---|---|
| Goal | A settings menu for sound, graphics, gameplay and controls in which every control does something, plus sound for the whole game, on PC, console controller, tablet and phone. |
| Services added | `SettingsService` (46): checks and saves settings. |
| Controllers added | `SettingsController` (8), `GraphicsController` (36), `AudioController` (37) with the `Audio` folder, `AutoPickupController` (86). |
| UI added | `UI/SettingsScreen`, `UI/SettingsRows`, `UI/TouchEditor`, `UI/KeyNames`; a gear button in the match. |
| Modules added | `Config/SettingsConfig`, `Config/AudioConfig`, `SettingsCore`, `SettingsState`, `AudioCue`. |
| Remotes added | `RequestSettings`, `RequestSaveSettings` (both rate limited; every name, range and key is checked by the server). |
| Data persisted | Profile field `Settings`: only what differs from the defaults (ARCHITECTURE section 71). |

| ID | Test | Result |
|---|---|---|
| T9.1 | Screen shake | Camera moves 0.27 studs on heavy shots; 0 with shake off. |
| T9.2 | HUD size | 80 / 100 / 110 / 120 follow live and only change the match display. The slider ends at the size that fits the screen. |
| T9.3 | Key bindings | Remap, swap on conflict, reserved keys and reset work with keyboard and simulated controller buttons; kept after a rejoin. |
| T9.4 | Controller | D-pad zoom in steps of 10. Menu opens, changes tabs, sliders and bindings, and closes without a mouse (simulated presses). |
| T9.5 | Phone and tablet | Buttons reachable and clear of the HUD at button sizes 80 to 140 %. |
| T9.6 | Invalid settings | Unknown keys, wrong types, out-of-range values and bursts are refused by the server. |
| T9.7 | Volumes | Each of the four sliders changes the measured level; 0 is silent. |
| T9.8 | Graphics | Pixel art, particles, shadows, reduced flashing each change the picture. |
| T9.9 | Auto pickup | Off, ammo and materials, everything. Never swaps a weapon. |
| T9.10 | Apply and reset | Apply saves; undo and reset (page or everything) bring values back. |
| T9.11 | Performance mode | Locks its rows and gives the player's own choices back when it is turned off. |

---

## Phase 10 — Optimisation, security, polish

**Status: Built and tested in Studio.** T10.1 is met on one PC with 23 stand-in characters on screen since the Image API was turned on (2026-12-22). Not tested on real phones, with a controller or with a second player. Results at the end of this file.

| Field | Detail |
|---|---|
| Goal | Hit the performance budget, pass a remote audit, and finish polish (VFX, sound, transitions). |
| Services added | `AntiCheatService` (proposed, 61): logs and flags anomalies (rate breaches, impossible distances); never auto-bans. |
| Controllers added | None. |
| UI added | None. |
| Modules added | Sprite cache limits in `Sprites/SpriteRenderer`; debug-only profiler hooks in `Util` (proposed). |
| Remotes added | None. Existing remotes are audited against `roblox-secure-remotes`. |
| Data persisted | Anomaly flag counters (optional, proposed; no personal data beyond UserId). |

Acceptance tests:

| ID | Test | Pass when |
|---|---|---|
| T10.1 | Frame time | MicroProfiler frame time at or under 16.7 ms on a mid-range PC with 24 players; at or under 33 ms on a mid-range phone. |
| T10.2 | Instance count | Map and walls stay under the proposed budget of 8,000 parts per server. |
| T10.3 | Memory | Memory stays flat over 10 minutes of play; EditableImage cache is bounded. |
| T10.4 | Remote fuzz | Every C→S remote rejects malformed, oversized and out-of-rate input with no error and no state change. |
| T10.5 | Anomaly log | An injected impossible-distance action is logged, not executed. |
| T10.6 | Polish sweep | All P0 and P1 VFX, SFX and music in ASSET_MANIFEST are wired, or are marked as not yet shipped. |

Key risks:

| Risk | Mitigation |
|---|---|
| EditableImage memory on phones. | Cache by key; release unused images; use the mosaic fallback on low-memory devices. |
| Studio results differ from live servers. | Test on a published private server before release. |
| Polish work starts before the perf budget is met. | Gate phase 10 polish on T10.1 to T10.3 passing. |

---

## Cross-phase checklist

- [ ] Every new remote is in `Net.Definitions`, validated, and rate-limited (C7).
- [ ] Every new asset id is recorded in `Config.AssetIds` (ASSET_MANIFEST section 0).
- [ ] No Roblox asset id is invented; unknown ids stay `TBD`.
- [ ] Purchases pass C1 and C2 before release.
- [ ] Random rewards show odds (C4) and are never sold for Robux or Gems (C3).
- [ ] Cosmetics pass the no-advantage test (C5).

---

## Phase 10 results (2026-12-22, one PC in Studio, Image API off unless noted)

| Test | Result |
|---|---|
| T10.1 frame time, Image API on | Met on this PC. Stand-in characters on screen: 4 = 10.6 ms, 8 = 13.3 ms, 14 = 10.7-10.9 ms, 23 = 9.5-13.4 ms. The first seconds with 23 averaged 18.9 ms while their images were made. The PC was busier than in the run below (no stand-ins: 7.8-10.0 ms), so small differences mean nothing. Not measured on a real phone |
| T10.1 frame time, Image API off | Idle match 6.1 ms (was 22.6-24.4), lobby 6.2 ms (was 9.0), 300 walls 9.3 ms (was 30.5). Stand-in characters on screen: 4 = 6.3 ms, 8 = 9.0-9.4 ms, 14 = 16.5-22.7 ms, 23 = 24.9 ms (was 335-345). **The 16.7 ms target is not met from about 14 on screen at once** in this mode. Not measured on a real phone |
| T10.2 parts | Met: about 875 parts on the server |
| T10.3 memory | Met. First run, 14 matches in 14 minutes: server Lua 15.1-15.6 MB, instances unchanged. Second run, 14 matches while moving about, after the limit of 64 spare sprites: client Lua 16-22 MB without a trend, client world instances 4,168 rising to 7,464, 7,491 and 7,494 in the last three matches |
| T10.4 junk requests | Met for 29 of the 30 request remotes: 1,334 malformed and 2,700 rapid requests as a non-owner, no error, no slow call, balances and profile unchanged. The only change was the held-item label in the lobby (Pickaxe). `RequestRobuxPrompt` was left out of this run |
| T10.5 impossible distance | Met: far pickups and builds are refused and logged |
| T10.6 asset manifest | Met: every row has a status; what is not shipped is in ASSET_MANIFEST section 8.1 |

Also passed: melee and pistol through a wall (0 damage, with controls that hit), and honest running, sliding and rounding of
walls at about 300 ms round-trip lag with jitter and packet loss (0 flags, 0 corrections).

Looked at on the simulated phone: match screen, storm pointer, results screen, locker, shop and battle pass. On the desktop: locker, emotes,
chest and shield effects, victory screen and weapons in all directions. The death shrink was checked by its measured sizes.

With the Image API on, the lobby and one match were looked at: characters, held items, trees, loot, name tags and the storm draw correctly,
no character was missing in three captures of the crowd, and there were no new errors.

Not tested: real phones, tablets and controllers, two or more players, saving with real DataStores, real Robux purchases, and the Rojo
project file. With the Image API on, also not tested yet: locker, shop, battle pass and results screens, the phone layout, and memory over
several matches.
