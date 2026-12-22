# PIXEL ROYALE — Architecture Contract (v1, Phase 1–2 prototype)

Every executor agent MUST follow this file exactly. Names, paths, attribute names and remote
names here are a contract between agents working in parallel: do not rename anything.

## 0. Executor protocol

- Roblox Studio is open in **Edit** mode. `studio_id = d5ac4eb1-329b-4f8e-976f-afaf3897fcb9`.
- Load tools first with ToolSearch, one call:
  `select:mcp__Roblox_Studio__execute_luau,mcp__Roblox_Studio__multi_edit,mcp__Roblox_Studio__script_read,mcp__Roblox_Studio__search_game_tree,mcp__Roblox_Studio__get_console_output,mcp__Roblox_Studio__start_stop_play,mcp__Roblox_Studio__get_studio_state,mcp__Roblox_Studio__screen_capture,mcp__Roblox_Studio__user_keyboard_input,mcp__Roblox_Studio__user_mouse_input`
- Create Folders / non-script instances with `execute_luau` (datamodel_type "Edit"). Make creation idempotent
  (`FindFirstChild` before `Instance.new`).
- Create scripts with `multi_edit` (`file_path` like `game.ReplicatedStorage.PixelRoyale.Util.Signal`,
  `className` ModuleScript/Script/LocalScript, first edit `old_string: ""`). Parent folders must exist first.
  To rewrite an existing script fully, read it, then replace its entire content.
- After writing each ModuleScript, compile-check it in Edit with `execute_luau`:
  `local ok, err = pcall(require, game.ReplicatedStorage.PixelRoyale.Util.Signal) return tostring(ok) .. " " .. tostring(err)`.
  (Server-only/client-only modules that touch `Players.LocalPlayer` at require time cannot be required in Edit:
  instead check with `loadstring` is NOT available — so keep top-level code side-effect free and do all work in
  `:Init()`/`:Start()`, which makes `require` safe in Edit.)
- **Only touch the paths assigned to you.** Never start a playtest unless your task says you are the QA agent.
- Never invent Roblox asset IDs (no `rbxassetid://` numbers). All art is procedural pixel art (section 5).
- Modern Luau only: `task.wait/spawn/delay/defer`, `game:GetService`, no `wait()`, `spawn()`, `delay()`.
  Use `--!strict` only if you can make it type-check; otherwise omit it.
- Final message: list every instance path you created/changed, what you verified and how, and anything
  left unfinished. Be honest — say "not verified" when you did not verify.

## 1. Instance layout

```
ReplicatedStorage
  PixelRoyale (Folder)
    Config (Folder)            ModuleScripts: GameConfig, MatchConfig, StormConfig, CameraConfig, MapConfig, Keybinds
    Util (Folder)              ModuleScripts: Signal, Trove, RateLimiter, Validate, Pool
    Net (ModuleScript)         remote registry (section 3)
    Constants (ModuleScript)   tag + attribute names (section 2)
    Sprites (Folder)           ModuleScripts: Palettes, Templates, SpriteForge, SpriteRenderer, SpriteAnimator
    Remotes (Folder)           created at runtime by server Net
    State (Folder)             created at runtime by MatchService; match state as attributes
ServerScriptService
  PixelRoyale (Folder)
    Main (Script)              server bootstrap
    Services (Folder)          ModuleScripts: PlayerService, MapService, MatchmakingService, MatchService, StormService
StarterPlayer
  StarterCharacter (Model)     invisible root-only rig (section 6)
  StarterPlayerScripts
    PixelRoyaleClient (Folder)
      Main (LocalScript)       client bootstrap
      Controllers (Folder)     ModuleScripts: InputController, CameraController, CharacterSpriteController,
                               PropSpriteController, StormController, UIController
      UI (Folder)              ModuleScripts: Theme, UIKit, LobbyScreen, HUDScreen, EndScreen, SpectateBar, Toasts
Workspace
  Map (Folder)                 built at runtime by MapService: Ground, GridLines, Props, Lobby
```

## 2. Constants (ReplicatedStorage.PixelRoyale.Constants)

```lua
return {
  Tags = { Prop = "PR_Prop", Harvestable = "PR_Harvestable" },
  -- Player attributes (server-set, replicate to everyone)
  PlayerAttr = {
    Queued = "Queued",           -- bool: clicked PLAY in lobby
    ModeVote = "ModeVote",       -- "Solo"|"Duo"|"Squad"
    InMatch = "InMatch",         -- bool: participant of current match
    Alive = "Alive",             -- bool: in match and not eliminated
    TeamId = "TeamId",           -- number, 0 = none
    Shield = "Shield",           -- number 0..MaxShield
    MaxShield = "MaxShield",     -- number (100)
    Eliminations = "Eliminations",
    Placement = "Placement",     -- number, 0 = not placed yet
    SkinId = "SkinId",           -- string, default "Default"
  },
  -- Prop attributes (on parts tagged PR_Prop)
  PropAttr = { SpriteId = "SpriteId", PaletteId = "PaletteId", PixelSize = "PixelSize" },
  -- State folder attributes (ReplicatedStorage.PixelRoyale.State)
  StateAttr = {
    Phase = "Phase",                 -- "Waiting"|"Countdown"|"InProgress"|"Ending"
    PhaseEndsAt = "PhaseEndsAt",     -- server time (workspace:GetServerTimeNow()), 0 if none
    Mode = "Mode",                   -- "Solo"|"Duo"|"Squad"
    MatchId = "MatchId",             -- number, increments each match
    AliveCount = "AliveCount",       -- alive players
    AliveTeams = "AliveTeams",
    QueuedCount = "QueuedCount",
    MinPlayers = "MinPlayers",
    MaxPlayers = "MaxPlayers",
    StormPhase = "StormPhase",       -- 0 = not started, 1..N
    StormCenterX = "StormCenterX", StormCenterZ = "StormCenterZ", StormRadius = "StormRadius",           -- circle at shrink start
    StormTargetX = "StormTargetX", StormTargetZ = "StormTargetZ", StormTargetRadius = "StormTargetRadius", -- circle at shrink end
    StormShrinkStart = "StormShrinkStart", StormShrinkEnd = "StormShrinkEnd", -- server times
    StormDamage = "StormDamage",     -- dps outside the circle
    WinnerText = "WinnerText",
  },
  Phases = { Waiting = "Waiting", Countdown = "Countdown", InProgress = "InProgress", Ending = "Ending" },
  Modes = { Solo = "Solo", Duo = "Duo", Squad = "Squad" },
}
```
Current storm circle at time t (both sides compute it the same way):
`a = clamp((t - ShrinkStart) / (ShrinkEnd - ShrinkStart), 0, 1)` (a = 0 if ShrinkEnd <= ShrinkStart);
center = lerp(Center, Target, a); radius = lerp(Radius, TargetRadius, a). Use `workspace:GetServerTimeNow()`.

## 3. Net (ReplicatedStorage.PixelRoyale.Net)

```lua
local Net = {}
Net.Definitions = {
  Events = { "RequestQueue", "RequestModeVote", "RequestReturnToLobby", "MatchEvent", "Notify" },
  Functions = {},
}
function Net.Event(name: string): RemoteEvent   -- server: creates under ReplicatedStorage.PixelRoyale.Remotes if missing; client: WaitForChild(name, 10)
function Net.Function(name: string): RemoteFunction
function Net.Setup()  -- server only: creates every defined remote (called first thing in server Main)
return Net
```
Errors if `name` is not in Definitions. Remote contracts:
- `RequestQueue` C→S `(queued: boolean)` — enter/leave the queue for the next match. Rate limit 4/s.
- `RequestModeVote` C→S `(mode: string)` — must be one of Constants.Modes. Rate limit 4/s.
- `RequestReturnToLobby` C→S `()` — only honoured when the player is not `Alive`; server reloads their character
  on the lobby plaza (they keep spectating rights until the match ends). Rate limit 1/s.
- `MatchEvent` S→C `(kind: string, data: table)` kinds:
  - `"Eliminated"` `{ victimName, killerName (or "The Storm"), placement, aliveCount }` — broadcast (kill feed).
  - `"YouPlaced"` `{ placement, total, eliminations, survived (seconds), victory (bool) }` — to that player only.
  - `"MatchStarted"` `{ mode, total }` — to participants.
  - `"StormPhase"` `{ phase, waitSeconds, shrinkSeconds }` — broadcast.
- `Notify` S→C `(text: string, style: string?)` — style "info"|"good"|"bad"|"gold" toast.
- Leavers (integration): an `Eliminated` payload for a player who left the match has `killerName = ""` and `reason = "left"` (UI shows "<victim> left the match"). Other `Eliminated` payloads have no `reason` field.

Server validation rule for every C→S handler: `typeof` check every arg, check against allowed values,
pass through a per-player `RateLimiter` before doing anything, ignore (never error) on bad input.

## 4. Util contracts

- `Signal.new()` → `:Connect(fn)` returns connection with `:Disconnect()`, `:Fire(...)`, `:Wait()`, `:DestroyAll()`.
- `Trove.new()` → `:Add(thing)` (Instance → Destroy, RBXScriptConnection → Disconnect, function → call,
  table with Destroy/Disconnect → call), returns thing; `:Clean()`; `:Destroy()` (= Clean).
- `RateLimiter.new(maxPerSecond: number, burst: number?)` → `:Check(key: any): boolean` token bucket per key;
  `:Remove(key)`.
- `Validate`: `Validate.string(v, maxLen)`, `Validate.number(v, min, max)` (rejects NaN/inf),
  `Validate.oneOf(v, list)`, `Validate.boolean(v)` → each returns boolean.
- `Pool.new(createFn, resetFn?)` → `:Get()`, `:Release(obj)`, `:Clear()`.

## 5. Pixel-art sprite system (ReplicatedStorage.PixelRoyale.Sprites)

No uploaded images. Sprites are drawn from code as RGBA pixel buffers and shown with
**EditableImage** (`AssetService:CreateEditableImage({ Size = Vector2.new(w, h) })`,
`img:WritePixelsBuffer(Vector2.zero, Vector2.new(w, h), buf)`, `label.ImageContent = Content.fromObject(img)`,
`label.ResampleMode = Enum.ResamplerMode.Pixelated`). If EditableImage creation fails (pcall), fall back to a
Frame mosaic: one Frame per horizontal run of same-colour pixels (run-merged) inside a container Frame, sized
with scale UDim2 so it stretches with the parent. EditableImage is client-only: SpriteForge works anywhere,
SpriteRenderer is used on the client.

- `Palettes` — `Palettes.Outline = Color3.fromRGB(26, 16, 32)`; `Palettes.Characters[id]` and
  `Palettes.Props[id]`: maps slot letter → `{ base = Color3, shade = Color3, light = Color3 }`.
  Character slots: `S` skin, `H` hair, `P` outfit primary, `Q` outfit secondary, `B` boots, `E` eyes (no shading),
  `W` white (no shading), `A` accent/belt. Character palettes at least: `Default` (blue knight-ish adventurer),
  `Crimson`, `Forest`, `Shadow`, `Gold`. Prop palettes: `Tree`, `PineTree`, `Rock`, `Bush`, `Crate`, `ChestCommon`,
  `ChestRare`, `ChestEpic`, `ChestLegendary`.
- `Templates` — pixel grids as arrays of equal-length strings, `.` = transparent, letters = palette slots.
  Leave a 1-pixel transparent margin on every side (outline is added there).
  - `Templates.Character.Default = { width = 24, height = 32, upper = {rows 1..24}, legs = { {rows 25..32} x4 } }`:
    a chibi 3/4-front-facing hero (big head ~ 12 px wide, hair, eyes, outfit, belt), legs variants:
    1 = standing, 2 = left foot forward, 3 = standing, 4 = right foot forward.
  - `Templates.Props[id] = { width, height, frames = { {rows...}, ... } }` for `Tree` (32x40), `PineTree` (28x40),
    `Rock` (24x16), `Bush` (24x18), `Crate` (18x18), `Chest` (20x16, frame 1 closed, frame 2 open).
- `SpriteForge.BuildCharacter(paletteId) -> SpriteSet` and `SpriteForge.BuildProp(spriteId, paletteId) -> SpriteSet`.
  `SpriteSet = { width, height, anims = { [name] = { buffer, ... } } }`. Character anims: `idle` (2 frames:
  frame 2 = upper body moved down 1 px), `walk` (4 frames: legs variants 1..4, upper body bobs 1 px on frames 2 and 4),
  plus mirrored `idle_flip`, `walk_flip`. Prop anims: `default` (frame 1) and, for Chest, `open` (frame 2).
  Rendering rules applied to every frame:
  1. Filled pixel colour = slot `base`.
  2. Shading: if the pixel below OR to the right is transparent/out of bounds → `shade`; else if the pixel above
     AND the pixel to the left are transparent → `light`. Slots `E` and `W` are never shaded.
  3. Outline: every transparent pixel 4-adjacent to a filled pixel becomes `Palettes.Outline` (alpha 255).
  Results cached by key (`"char:" .. paletteId`, `"prop:" .. spriteId .. ":" .. paletteId`).
  Buffers: `buffer.create(w * h * 4)`, RGBA 0..255, row-major, top row first.
- `SpriteRenderer.Mount(parent: GuiObject, set: SpriteSet, animName: string, frameIndex: number)` → handle with
  `:SetFrame(animName, frameIndex)`, `:Destroy()`. EditableImages are cached per (set key, anim, frame) and shared;
  never create one per character per frame tick.
- `SpriteAnimator.new(parent: GuiObject, set: SpriteSet)` → `:Play(animName, fps)`, `:SetFlipped(bool)` (switches to
  `<anim>_flip` if present), `:Destroy()`. Drives frames from one shared RunService.Heartbeat loop for all animators.
- Scale: 1 sprite pixel = `GameConfig.PixelSize` studs (0.2). A 24x32 character = 4.8 x 6.4 studs.

## 6. Character (no Roblox avatar)

`StarterPlayer.StarterCharacter` Model: `HumanoidRootPart` (Part 2.5 x 2 x 2.5, Transparency 1, CanCollide true,
PrimaryPart), `Head` (Part 1x1x1, Transparency 1, CanCollide false, Massless, welded to root with WeldConstraint),
`Humanoid` (RigType R15, HipHeight 1, MaxHealth 100, Health 100, RequiresNeck false, BreakJointsOnDeath false,
DisplayDistanceType None, NameDisplayDistance 0, HealthDisplayType AlwaysOff, UseJumpPower true, JumpPower 0).
`StarterPlayer`: CharacterWalkSpeed = GameConfig.WalkSpeed (16), CharacterJumpPower 0, CharacterUseJumpPower true,
`LoadCharacterAppearance` false (StarterCharacter already overrides appearance).
Movement uses Roblox's default control scripts (keyboard / gamepad / touch thumbstick) — they move relative to the
camera, which has a fixed yaw, so W is always screen-up. The client renders each character as a pixel sprite
on a board that faces the camera (CharacterSpriteController, section 86).

## 7. Camera

Near-top-down, fixed yaw (screen-up = world -Z): pitch `CameraConfig.Pitch` (-78°), FieldOfView
`CameraConfig.FOV` (28). Distance is derived from the desired visible height in studs:
`distance = (viewHeight / 2) / tan(rad(FOV / 2))`; `viewHeight` = CameraConfig.ViewHeight (75), zoom range
`CameraConfig.MinViewHeight` (50) .. `MaxViewHeight` (110), mouse-wheel / gamepad DPad zoom steps of 10.
Smoothing: exponential follow `pos = pos:Lerp(target, 1 - exp(-CameraConfig.FollowSharpness * dt))` (12).
Camera.CameraType = Scriptable, updated in `RunService:BindToRenderStep("PR_Camera", Enum.RenderPriority.Camera.Value + 1, ...)`.
Optional orthographic beta: if `CameraConfig.UseOrthographicBeta` is true, pcall-set
`ProjectionType = Enum.ProjectionType.Orthographic` and `OrthographicSize = viewHeight`; default false
(published games cannot use the beta yet).
API: `CameraController:SetTarget(instance: BasePart?)` (nil = local character), `:Shake(intensity, duration)`
(no-op if `Settings.ScreenShake` is false; settings come later), `:GetZoom()`.

## 8. Match flow (server authoritative)

Phases: **Waiting** → (QueuedCount ≥ MinPlayers) → **Countdown** (MatchConfig.CountdownSeconds; cancels back to
Waiting if queue drops below MinPlayers) → **InProgress** → (≤ 1 team alive when ≥ 2 teams started, OR every
participant eliminated, OR final storm phase finished in a 1-team practice match) → **Ending**
(MatchConfig.EndingSeconds) → reset everything → **Waiting**.
- Lobby: players spawn on the lobby plaza (`MapConfig.LobbyCenter`) whenever they are not `Alive` in a match.
- Match start: mode = most-voted `ModeVote` among queued players (ties → MatchConfig.DefaultMode). Take up to
  MaxPlayers queued players in join order. Teams of size 1/2/4. Spawn points: random inside the arena,
  ≥ MapConfig.MinSpawnSeparation apart (team-mates within 8 studs of each other), not inside props.
  Reset health 100, Shield 0, Eliminations 0, Placement 0, Alive true, InMatch true. Fire "MatchStarted".
- Elimination: Humanoid.Died while Alive → Alive false, Placement = (alive teams after death)+1 when their team is
  out, credit killer via `Humanoid:GetAttribute("LastDamagerUserId")` (set by PlayerService:ApplyDamage) else
  "The Storm". Broadcast "Eliminated", send "YouPlaced" to everyone on a team that just got knocked out.
  Eliminated players do not respawn until the match ends (they spectate). Set `Players.CharacterAutoLoads = false`
  and call `LoadCharacter` from PlayerService.
- Winner: last team → Placement 1, "YouPlaced" with victory = true, WinnerText set.
- `PlayerService:ApplyDamage(target: Player, amount: number, source: Player? | "Storm")` → shield absorbs first
  except for "Storm"; sets `LastDamagerUserId`.
- Studio fast timers: if `RunService:IsStudio()` and `MatchConfig.FastTimersInStudio`, use
  `MatchConfig.Studio` overrides (countdown 5 s, ending 6 s) and `StormConfig.StudioPhases` (short phases).
- MinPlayers default 1 (so one person can test in Studio), MaxPlayers 24.

## 9. Storm

`StormConfig.Phases` = list of `{ wait = seconds, shrink = seconds, radiusFraction = 0..1 of initial radius, dps = n }`
(5 phases; last radiusFraction 0). Initial circle: arena center, radius = `MapConfig.ArenaSize * 0.75`.
Each next center is random so the new circle lies fully inside the previous one. Server applies damage every
0.5 s to every `Alive` player whose XZ distance from the current center > current radius
(`ApplyDamage(p, dps * 0.5, "Storm")`). Client `StormController` draws a translucent purple/magenta wall
(a hollow ring: a cylinder part is NOT hollow, so use ~48 thin tall wall segments arranged in a circle, updated
every frame, from a Pool) plus a full-screen purple tint + "IN THE STORM" pixel warning when the local character is
outside, and exposes `StormController:GetCircle()`.

## 10. UI style (match the reference image)

`Theme`: Font `Font.fromEnum(Enum.Font.Arcade)` for headings and numbers, same for body; colours:
panel fill `#2B2257`, inner fill `#3A2F78`, border gold `#E8B92F`, border dark `#120C24`, shadow `#000000` 60 %,
purple button `#7A4CD9`, blue button `#3E8EDE`, green button `#3FB84A`, red `#D94848`, health green `#4BD65A`,
shield blue `#47A8FF`, text white `#FFFFFF`, text gold `#FFD54A`.
`UIKit` builds: `Panel(props)` = shadow frame offset (4,4) + dark 3-px outer border (UIStroke Thickness 3,
LineJoinMode Miter) + gold 2-px inner border + fill, NO rounded corners (no UICorner anywhere);
`Button(props)` with hover (brighten + 2 px lift) and press (sink 2 px) tweens 0.08 s, `TextLabel(props)` with a
1-px dark text stroke, `Bar(props)` health/progress bar with pixel segments; all sizes in UDim2 scale + a
`UIScale` on each ScreenGui bound to `GameConfig.HUDScale` and the viewport so it works on phone/tablet/PC.
ScreenGuis: `IgnoreGuiInset = true`, `ResetOnSpawn = false`, `ZIndexBehavior = Sibling`.
Disable default CoreGui: Health, Backpack, PlayerList, EmotesMenu (keep Chat).

## 11. Bootstrap and module registry

Server `Main` (Script) and client `Main` (LocalScript) work the same way:
1. Server only: `Net.Setup()` first.
2. Require every ModuleScript child of `Services` (server) / `Controllers` (client) inside `pcall`; warn with the
   module name on failure and continue. Registry table: `registry[module.Name] = module`.
3. Sort by numeric field `module.Priority` (default 100, lower first) and call `module:Init(registry)` (pcall each).
   Modules keep `self.Registry = registry` and look other modules up as `self.Registry.MatchService` etc.
   Never require another service/controller module directly (avoids cycles).
4. Then `task.spawn` each `module:Start()` in the same order.
5. Print `[PixelRoyale] server ready (N services)` / `[PixelRoyale] client ready (N controllers)`.
Every service/controller module returns a table with `Name`, optional `Priority`, `Init(self, registry)`,
`Start(self)`, and keeps ALL side effects inside Init/Start (so `require` in Edit mode is safe).
Priorities: server — PlayerService 10, MapService 20, StormService 30, MatchmakingService 40, MatchService 50.
Client — InputController 10, CameraController 20, PropSpriteController 30, CharacterSpriteController 40,
StormController 50, UIController 60.
UI modules in the client `UI` folder are NOT auto-loaded; UIController requires them.

## 12. Ownership map (who writes what)

- Agent FOUNDATION: Config/*, Util/*, Net, Constants, both Main bootstraps, StarterCharacter, StarterPlayer and
  Lighting settings, removes default Workspace.Baseplate and Workspace.SpawnLocation, creates every Folder in §1.
- Agent SPRITES: Sprites/* (Palettes, Templates, SpriteForge, SpriteRenderer, SpriteAnimator).
- Agent MAP: Services/MapService.
- Agent CLIENT: Controllers/InputController, CameraController, CharacterSpriteController, PropSpriteController.
- Agent MATCH: Services/PlayerService, MatchmakingService, MatchService, StormService; Controllers/StormController.
- Agent UI: Controllers/UIController and everything in the client UI folder.
- QA agents: may edit any file, but only to fix a reported bug, and must say exactly what they changed.

---------------------------------------------------------------------------------------------------
# PHASE 3 — Arcade combat, inventory and loot (sections 13–19)

Phases 1–2 are built and playtested. Read the EXISTING scripts you touch before editing them
(script_read). Do not rename anything that exists. Studio caches `require`, so compile-check an edited
module by requiring a `:Clone()` parented next to the original, then destroy the clone.

## 13. Items — ReplicatedStorage.PixelRoyale.Config.ItemConfig (new)

```lua
ItemConfig.Rarities = { "Common", "Uncommon", "Rare", "Epic", "Legendary" }   -- in-match gear rarity
ItemConfig.RarityColors = { Common = Color3.fromRGB(176,176,176), Uncommon = Color3.fromRGB(88,200,72),
  Rare = Color3.fromRGB(64,150,255), Epic = Color3.fromRGB(176,80,240), Legendary = Color3.fromRGB(255,176,40) }
ItemConfig.RarityDamageMult = { Common = 1, Uncommon = 1.08, Rare = 1.16, Epic = 1.25, Legendary = 1.35 }
ItemConfig.Items = {
  -- kind "Weapon": damage per hit (pellet), fireRate = shots (or bursts) per second, mag, reload seconds,
  -- range studs, spread degrees (full cone), pellets per shot, burst count/interval, auto = hold to fire
  PixelPistol   = { kind="Weapon", name="Pixel Pistol",   ammo="Light",  damage=20, fireRate=4,   auto=false, mag=12, reload=1.2, range=90,  spread=2,  pellets=1 },
  RapidRepeater = { kind="Weapon", name="Rapid Repeater", ammo="Light",  damage=13, fireRate=10,  auto=true,  mag=30, reload=1.8, range=70,  spread=6,  pellets=1 },
  BurstBlaster  = { kind="Weapon", name="Burst Blaster",  ammo="Medium", damage=24, fireRate=2.2, auto=false, mag=27, reload=2.0, range=110, spread=2,  pellets=1, burst=3, burstInterval=0.07 },
  ScatterCannon = { kind="Weapon", name="Scatter Cannon", ammo="Shells", damage=9,  fireRate=1.1, auto=false, mag=5,  reload=3.0, range=40,  spread=16, pellets=8 },
  LongLaser     = { kind="Weapon", name="Long Laser",     ammo="Heavy",  damage=95, fireRate=0.6, auto=false, mag=1,  reload=2.2, range=220, spread=0,  pellets=1 },
  Pickaxe       = { kind="Melee",  name="Pickaxe", damage=20, fireRate=1.6, range=7, arc=70 },
  Bandage       = { kind="Consumable", name="Bandage",       heal=15,  healCap=75,  useTime=2.5, stack=15 },
  MedKit        = { kind="Consumable", name="Med Kit",       heal=100, healCap=100, useTime=7,   stack=3 },
  MiniShield    = { kind="Consumable", name="Mini Shield",   shield=25, shieldCap=50,  useTime=2, stack=6 },
  ShieldPotion  = { kind="Consumable", name="Shield Potion", shield=50, shieldCap=100, useTime=4, stack=3 },
  Ammo_Light  = { kind="Ammo", name="Light Ammo",  ammo="Light",  amount=30 },
  Ammo_Medium = { kind="Ammo", name="Medium Ammo", ammo="Medium", amount=30 },
  Ammo_Shells = { kind="Ammo", name="Shells",      ammo="Shells", amount=10 },
  Ammo_Heavy  = { kind="Ammo", name="Heavy Ammo",  ammo="Heavy",  amount=6 },
}
ItemConfig.AmmoTypes = { "Light", "Medium", "Shells", "Heavy" }
ItemConfig.AmmoMax = { Light = 999, Medium = 999, Shells = 99, Heavy = 60 }
ItemConfig.SlotCount = 6            -- slot 1 = Pickaxe (fixed, cannot be dropped), slots 2..6 = items
ItemConfig.FalloffStart = 0.6       -- damage falls linearly from 100 % at 60 % of range to 60 % at full range
ItemConfig.PickupRange = 8          -- studs (server check), chest/supply open range 9
ItemConfig.FloorLootSpots = 140
ItemConfig.SupplyDropPhases = { 2, 3, 4 }   -- storm phases that drop one supply crate
-- Loot tables: entries { weight, kind = "Weapon"|"Consumable"|"Ammo", ids = {...} } and a rarity weight table.
-- Every table must expose odds that the UI can show as percentages (weights / total).
ItemConfig.LootTables = {
  Floor        = { rolls = 1, itemChance = 0.75, ammoChance = 0.6,  kinds = { Weapon = 50, Consumable = 35, Ammo = 15 },
                   rarity = { Common = 45, Uncommon = 30, Rare = 17, Epic = 6, Legendary = 2 } },
  ChestCommon    = { rolls = 2, kinds = { Weapon = 50, Consumable = 50 }, ammoDrops = 1, rarity = { Common = 40, Uncommon = 35, Rare = 18, Epic = 6, Legendary = 1 } },
  ChestRare      = { rolls = 2, kinds = { Weapon = 55, Consumable = 45 }, ammoDrops = 1, rarity = { Common = 15, Uncommon = 35, Rare = 35, Epic = 12, Legendary = 3 } },
  ChestEpic      = { rolls = 3, kinds = { Weapon = 60, Consumable = 40 }, ammoDrops = 2, rarity = { Common = 0,  Uncommon = 20, Rare = 40, Epic = 32, Legendary = 8 } },
  ChestLegendary = { rolls = 3, kinds = { Weapon = 65, Consumable = 35 }, ammoDrops = 2, rarity = { Common = 0,  Uncommon = 0,  Rare = 35, Epic = 40, Legendary = 25 } },
  SupplyDrop     = { rolls = 3, kinds = { Weapon = 60, Consumable = 40 }, ammoDrops = 2, rarity = { Common = 0,  Uncommon = 0,  Rare = 20, Epic = 50, Legendary = 30 } },
}
-- Weapon pick weights inside kind "Weapon": PixelPistol 30, RapidRepeater 22, BurstBlaster 22, ScatterCannon 18, LongLaser 8.
-- Consumable weights: Bandage 40, MiniShield 30, ShieldPotion 18, MedKit 12. Consumables have no rarity (use "Common").
-- Ammo drop: weighted Light 35, Medium 35, Shells 20, Heavy 10.
function ItemConfig.GetOdds(tableName) -> { { rarity = "Rare", percent = 18.0 }, ... } -- rarity odds rounded to 0.1, zero-weight rows omitted
```
Item spec (used everywhere): `{ itemId = "BurstBlaster", rarity = "Rare", count = 1, mag = 27 }`
(`count` for consumables/ammo, `mag` for weapons; missing rarity = "Common").

## 14. Constants additions (append, do not rename)

```lua
Constants.Tags.Loot = "PR_Loot"
Constants.CharAttr = { EquippedItem = "EquippedItem", EquippedRarity = "EquippedRarity",
                       AimAngle = "AimAngle", Using = "Using" }        -- on the character Model, server-set
Constants.PropAttr.Opened = "Opened"      -- chests / supply drops, server-set bool
Constants.PropAttr.Landed = "Landed"      -- supply drops, server-set bool
Constants.LootAttr = { ItemId = "ItemId", Rarity = "Rarity", Count = "Count", Mag = "Mag", DropId = "DropId" }
```
AimAngle = integer degrees, `math.deg(math.atan2(-dir.Z, dir.X)) % 360` (0 = screen-right / +X, 90 = screen-up / -Z).

## 15. Net additions

Add to `Net.Definitions.Events`: `RequestEquip, RequestFire, RequestReload, RequestUseItem, RequestDrop,
RequestPickup, RequestOpenChest, InventorySync, DamageFx`. Add `Net.Definitions.Unreliable = { "RequestAim", "CombatFx" }`
and `Net.Unreliable(name) -> UnreliableRemoteEvent` (created by Setup like the others).
- `RequestEquip(slot: number)` 1..6, 10/s.
- `RequestFire(dir: Vector3, seq: number)` 25/s raw; the SERVER enforces weapon fire rate (10 % tolerance), ammo,
  burst, and requires Alive + Phase InProgress. Server normalises the flat direction itself (Y = 0, reject NaN/zero).
  If the equipped item is a consumable, RequestFire is ignored (consumables use RequestUseItem).
- `RequestReload()` 2/s. `RequestUseItem()` 2/s (starts using the equipped consumable; cancelled by equip change,
  firing, or taking any action; finishes after useTime on the server). `RequestDrop(slot)` 4/s (slot 2..6).
- `RequestPickup(dropId: number)` 8/s (server checks distance ≤ PickupRange from HRP, Alive).
- `RequestOpenChest(part: BasePart)` 4/s (must be tagged PR_Prop with SpriteId "Chest" or ("SupplyDrop" and Landed),
  not Opened, distance ≤ 9).
- `RequestAim(angle: number)` unreliable C→S, 15/s → server sets character AimAngle (rounded integer).
- `InventorySync` S→C to the owner: snapshot
  `{ selected = n, slots = { [1]=spec|false, ..., [6]=spec|false }, ammo = { Light=n, Medium=n, Shells=n, Heavy=n },
     using = { itemId=..., startedAt=t, endsAt=t } | nil, reloading = { startedAt=t, endsAt=t } | nil }`
  (times are workspace:GetServerTimeNow()). Sent on every change.
- `CombatFx` unreliable S→C broadcast `(kind, data)`:
  `"Shot"` `{ userId, itemId, rarity, origin = Vector3, ends = { Vector3, ... } (one per pellet), hitPlayer = { bool, ... } }`;
  `"Melee"` `{ userId, origin, angle }`; `"Break"` `{ pos }` (reserved for walls, phase 4).
- `DamageFx` S→C: to the attacker `("Hit", { pos, amount, shield = bool, eliminated = bool })`;
  to the victim `("Hurt", { amount, fromPos })`.

## 16. Server services (new; registry pattern §11)

- `InventoryService` (Priority 60): per-player in-match inventory (in memory, reset every match).
  `:ResetPlayer(player)` → slot 1 Pickaxe, others empty, ammo 0, selected 1; called when the player's Alive attribute
  becomes true. `:TryAddItem(player, spec) -> (ok: boolean, leftover: spec?)` (ammo → reserves capped by AmmoMax;
  consumables stack into an existing stack first; weapons/consumables need a free slot 2..6; if none free, returns false).
  `:Swap(player, spec) -> droppedSpec?` (replace the SELECTED slot if it is 2..6, else the first item slot).
  `:TakeAll(player) -> { spec }` (all items + ammo as Ammo_* specs, inventory emptied). `:GetSnapshot(player)`,
  `:GetEquipped(player) -> spec?, slot`, `:ConsumeAmmo/:SetMag` helpers for CombatService, Signal `Changed(player)`.
  Handles RequestEquip, RequestUseItem, RequestDrop (drop via `Registry.LootService:SpawnDrop(spec, position)`),
  RequestReload (reload timer; fills mag from reserves at the end; cancelled by equip change). Using a consumable:
  sets character `Using = true`; on finish applies heal (health capped at healCap) or shield (Shield attribute capped
  at shieldCap and MaxShield), consumes 1. Sets character EquippedItem / EquippedRarity on equip changes.
  Pushes `InventorySync` on every change. On PlayerService `Died`: `LootService:SpawnDropsAround(TakeAll(player), deathPos)`.
- `CombatService` (Priority 80): RequestFire / RequestAim. Hitscan from the server HRP position (Y = HRP.Y) along the
  flat direction with spread (server RNG); `RaycastParams` Exclude {shooter character, workspace.LootDrops,
  workspace.PR_ClientFX if present}, `RespectCanCollide = true` (bushes/pond visuals don't block). A hit on any
  descendant of another player's character = player hit; no damage to team-mates when TeamId > 0 and the mode is not
  Solo. Damage = damage × RarityDamageMult × falloff; apply via `PlayerService:ApplyDamage(target, dmg, shooter)`.
  Melee (Pickaxe): nearest enemy HRP within range and inside ±arc/2 of the aim angle. Bursts: server fires the burst
  shots itself, burstInterval apart, consuming 1 ammo each. Broadcast CombatFx "Shot"/"Melee"; send DamageFx Hit/Hurt.
  Track last-fire time per player; anything faster than 1/fireRate × 0.9 is ignored. Firing cancels Using.
- `LootService` (Priority 70): owns `workspace.LootDrops` (Folder). Drop = anchored Part "Drop" (Size 2×1×2,
  Transparency 1, CanCollide false, CanQuery false, CanTouch false) on the ground (Y = GroundY + 0.5), tagged
  `PR_Loot`, attributes ItemId/Rarity/Count/Mag/DropId (unique increasing integer). `:SpawnDrop(spec, pos)`,
  `:SpawnDropsAround(specs, pos)` (ring, radius 3–5, avoid overlap), `:RollTable(name) -> { spec }` (uses ItemConfig
  weights; weapons spawn with a full mag; ammo spawns `amount`), RequestPickup (validates, `InventoryService:TryAddItem`;
  if no room and the drop is a weapon/consumable, `InventoryService:Swap` and spawn the swapped-out item at the player's
  feet), RequestOpenChest (sets Opened = true, rolls the chest table named by its PaletteId — ChestCommon/Rare/Epic/
  Legendary — or SupplyDrop, spawns drops around it). Listens to State Phase: on "InProgress" spawn FloorLootSpots floor
  drops (random arena points via `MapService:GetRandomSpawnPoint`, roll Floor; an ammo drop next to every weapon) and
  reset every chest to Opened = false; on "Waiting" destroy all drops and supply crates. Supply drops: when StormPhase
  becomes one of SupplyDropPhases, spawn a supply crate Part (4×4×4, anchored, Transparency 1, CanCollide true after
  landing) tagged PR_Prop with SpriteId "SupplyDrop", PaletteId "SupplyDrop", PixelSize 0.2, Landed = false, at a
  random point inside the storm TARGET circle, falling from Y = 90 to the ground over 8 s (server-side CFrame steps or
  TweenService), then Landed = true and a Notify "SUPPLY DROP LANDED!" (gold). Supply crates and drops are destroyed at
  match end.

## 17. Sprites additions (extend existing modules; keep existing APIs)

- Item icon templates (same string-grid format, 1-px margin, auto outline/shading): `PixelPistol` 20x12,
  `RapidRepeater` 24x12, `BurstBlaster` 26x12, `ScatterCannon` 26x12, `LongLaser` 30x10, `Pickaxe` 16x16,
  `Bandage` 14x14, `MedKit` 16x14, `MiniShield` 12x14 (small blue flask), `ShieldPotion` 14x16 (big blue flask),
  `Ammo_Light`, `Ammo_Medium`, `Ammo_Shells`, `Ammo_Heavy` 14x10 (ammo boxes with a coloured label).
  Weapons use a slot letter `R` for a rarity-coloured trim, filled from `ItemConfig.RarityColors[rarity]`.
- `SpriteForge.BuildItem(itemId, rarity?) -> SpriteSet` (anim "default"; weapons also "default_flip" mirrored),
  cache key `"item:" .. itemId .. ":" .. rarity`.
- New prop `SupplyDrop` 24x30: frame 1 "default" = crate hanging under a small pixel parachute, frame 2 "open" =
  opened crate with glow; palette `SupplyDrop` (blue/gold crate, red-white parachute).

## 18. Client (new controllers + edits)

- `InventoryController` (Priority 70): mirror of the last InventorySync snapshot, Signal `Changed(snapshot)`,
  `:GetSnapshot()`, `:GetSelectedSpec()`.
- `CombatController` (Priority 80): aim angle = from the local HRP to `InputController:GetMouseWorldPoint()` (mouse),
  or the right thumbstick when its magnitude > 0.3 (`InputController:GetAimStick()`; screen-up = -Z), sends
  RequestAim when it changes by ≥ 4° (max 15/s). Fire: Fire action pressed (auto weapons: held) → if the selected item
  is a consumable → RequestUseItem; else RequestFire(dir, seq) paced locally by fireRate; play a local tracer
  immediately (client raycast, same params) and a muzzle flash; ignore our own CombatFx "Shot" for tracers. Reload
  action → RequestReload (also auto when mag hits 0 and reserves > 0). Slot keys → RequestEquip; NextSlot/PrevSlot
  cycle. Drop action → RequestDrop(selected). Interact: nearest PR_Loot drop within PickupRange or chest/landed supply
  crate (not Opened) within 9 studs; Signal `InteractTargetChanged(info)` where info = `{ kind = "Loot"|"Chest",
  instance, label = "PICK UP BURST BLASTER", rarity = "Rare", odds = ItemConfig.GetOdds(table) (chests only) }` or nil;
  Interact action → RequestPickup(DropId) / RequestOpenChest(part) (chests: 0.5 s hold, progress exposed via
  `:GetHoldProgress()`). Effects (all pooled, cleaned up): tracers = thin Neon parts in rarity colour lasting 0.07 s;
  impact = 6–10 tiny square "pixel" parts flying out and fading (0.3 s); damage numbers = BillboardGui Arcade text
  popping up and fading (white, blue when shield, gold + bigger when eliminated); crosshair = pixel crosshair Frame
  that follows the mouse (UserInputService.MouseIconEnabled = false while Alive, restored otherwise) and flashes
  an X hit-marker on DamageFx Hit; hurt = brief red screen-edge flash (skip if ReducedFlashing); camera shake on
  firing LongLaser/ScatterCannon via `CameraController:Shake`.
- `LootSpriteController` (Priority 90): renders PR_Loot drops: BillboardGui with the item icon (SpriteForge.BuildItem)
  bobbing ±0.3 studs, a rarity-coloured glow square under it (flat translucent Neon part, client-only) and a small
  count label for ammo/consumables; cleaned up when the drop is removed.
- Edit `PropSpriteController`: when a prop's `Opened` attribute is true show anim "open", else "default"
  (listen to the attribute). Supply crates must render while falling (they are PR_Prop parts).
- Edit `CharacterSpriteController`: draw the held item next to the sprite (ImageLabel/mosaic of BuildItem in the same
  BillboardGui, anchored at the hands, `Rotation` = -AimAngle (flipped sprite when aiming left, using the `_flip`
  variant and Rotation = 180 - AimAngle), hidden for consumables/none); when the player holds a weapon, flip the body
  by aim (cos(AimAngle) < 0 → flipped) instead of by velocity. Reads character attributes EquippedItem,
  EquippedRarity, AimAngle; for the LOCAL player use CombatController's live aim angle (no network delay).
- Edit `InputController` + `Config.Keybinds`: add actions Fire {Enum.UserInputType.MouseButton1, Enum.KeyCode.ButtonR2},
  Reload {R, ButtonX}, Interact {E, ButtonY}, Drop {G}, Slot1..Slot6 {One..Six}, NextSlot {ButtonR1},
  PrevSlot {ButtonL1}; support UserInputType entries; `IsDown(action)` must work for held mouse buttons;
  `:GetAimStick() -> Vector2` (Thumbstick2). SpectateNext/Prev keep E/Q? NO — E is now Interact: change
  SpectateNext to {Enum.KeyCode.Right, Enum.KeyCode.ButtonR1} and SpectatePrev to {Enum.KeyCode.Left, Enum.KeyCode.ButtonL1}
  (SpectateBar only reacts while spectating, CombatController only while Alive).

## 19. HUD additions (UI folder; extend HUDScreen, keep its existing parts)

Bottom-centre hotbar: 6 slot Panels (pickaxe + 5) with the item icon (SpriteRenderer), rarity-coloured border,
key number 1–6, count (consumables) or mag (weapons); selected slot gold border + raised 6 px. Above it: ammo line
"MAG 27  |  RESERVE 90" for weapons. Centre-bottom progress bar for using/reloading ("BANDAGE", "RELOADING") from
snapshot startedAt/endsAt vs server time. Interact prompt above the hotbar from `CombatController.InteractTargetChanged`:
"[E] PICK UP BURST BLASTER" in the rarity colour (key label from the current binding / PreferredInput), and for chests
"[E] OPEN RARE CHEST" with a hold bar and an odds line built from `info.odds` ("COMMON 40%  UNCOMMON 35% ..."). Toasts for
"INVENTORY FULL" are server Notify. The hotbar hides when not Alive. Must be usable on a 16:9 PC screen and not
overlap
the bottom-left health panel.

## 20. Phase 3 ownership

- Agent ITEMS: Config/ItemConfig, Sprites/* additions (Templates, Palettes, SpriteForge.BuildItem, SupplyDrop prop).
- Agent COMBAT-SERVER: Constants additions, Net additions, Services/InventoryService, Services/CombatService.
- Agent LOOT: Services/LootService.
- Agent COMBAT-CLIENT: Controllers/InventoryController, CombatController, LootSpriteController; edits to
  PropSpriteController, CharacterSpriteController, InputController, Config/Keybinds.
- Agent HUD: UI/HUDScreen (hotbar, ammo, progress, prompts) and any new UI module it needs (e.g. UI/Hotbar);
  update SpectateBar key hints if they mention E/Q.

---------------------------------------------------------------------------------------------------
# PHASE 4 — Wall building and resource collection (sections 21–28)

Phases 1–3 are built and playtested. Read EXISTING scripts before editing them (script_read); never rename
existing names. Compile-check edited modules by requiring a `:Clone()` parented next to the original, then destroy it.
Walls only: NO ramps, floors or roofs.

## 21. BuildConfig — ReplicatedStorage.PixelRoyale.Config.BuildConfig (new)

```lua
BuildConfig.GridSize = 8                 -- = MapConfig.TileSize; walls stand on grid EDGES
BuildConfig.WallHeight = 6.4             -- studs (32 sprite px × 0.2)
BuildConfig.WallThickness = 1.2
BuildConfig.PlaceDistance = 6            -- target point = HRP + aimDir * PlaceDistance
BuildConfig.MaxBuildDistance = 16        -- server: HRP → wall centre (XZ) must be ≤ this
BuildConfig.PlaceInterval = 0.15         -- seconds between placements while holding Fire in build mode
BuildConfig.MaxWallsPerPlayer = 80
BuildConfig.MaxWallsTotal = 800
BuildConfig.PickaxeWallDamage = 50       -- pickaxe vs walls
BuildConfig.HarvestDamage = 50           -- pickaxe vs harvestable props (ResourceHP)
BuildConfig.MaterialCap = 999
BuildConfig.Materials = {
  Wood  = { name = "WOOD",  cost = 10, maxHP = 150, buildTime = 1.5, startFraction = 0.3, order = 1 },
  Brick = { name = "BRICK", cost = 10, maxHP = 300, buildTime = 3.0, startFraction = 0.3, order = 2 },
  Metal = { name = "METAL", cost = 10, maxHP = 500, buildTime = 5.0, startFraction = 0.3, order = 3 },
}
BuildConfig.MaterialOrder = { "Wood", "Brick", "Metal" }
BuildConfig.HarvestYield = { Tree = { "Wood", 8 }, PineTree = { "Wood", 8 }, Crate = { "Wood", 12 },
                             Rock = { "Brick", 7 }, MetalScrap = { "Metal", 6 } }   -- per pickaxe hit
BuildConfig.DamageStates = { { above = 0.66, state = "intact" }, { above = 0.33, state = "dmg1" }, { above = 0, state = "dmg2" } }
```
Wall HP grows linearly from `maxHP * startFraction` to `maxHP` over `buildTime` (damage taken while building is
kept: server stores `damageTaken`, HP = growthHP - damageTaken).

## 22. BuildGrid — ReplicatedStorage.PixelRoyale.BuildGrid (new, pure functions, used by server AND client)

Edges: `"H:i:k"` = horizontal wall along X on the line z = k·G spanning x ∈ [i·G, (i+1)·G];
`"V:i:k"` = vertical wall along Z on the line x = i·G spanning z ∈ [k·G, (k+1)·G] (G = GridSize, i/k integers).
- `BuildGrid.EdgeFromAim(hrpPos: Vector3, aimDir: Vector3) -> string`: T = hrpPos + flat(aimDir)·PlaceDistance;
  if |dir.X| > |dir.Z| → V edge with i = round(T.X/G), k = floor(T.Z/G); else H edge with k = round(T.Z/G),
  i = floor(T.X/G).
- `BuildGrid.EdgeToCFrame(edge) -> (CFrame, Vector3 size)`: centre H = (i·G + G/2, GroundY + WallHeight/2, k·G),
  size (G, WallHeight, WallThickness); V = (i·G, GroundY + WallHeight/2, k·G + G/2), size (WallThickness, WallHeight, G).
- `BuildGrid.Parse(edge) -> (kind "H"|"V", i, k)` or nil — strict pattern `^([HV]):(%-?%d+):(%-?%d+)$`, |i|,|k| ≤ 100.
- `BuildGrid.IsInsideArena(edge) -> boolean` (whole wall inside MapConfig arena square).
- `BuildGrid.GetOverlapParts(edge, ignoreList) -> {BasePart}`: `workspace:GetPartBoundsInBox` with the wall box shrunk
  by 0.3 studs on every axis, OverlapParams RespectCanCollide = true, Exclude = ignoreList; then filter OUT the arena
  ground/patch parts (descendants of workspace.Map.Ground and workspace.Map.GridLines) and loot drops.
  Placement is invalid if the result contains any part (props, pond blockers, characters, other walls).

## 23. Constants / Net / Items additions

Constants (append): `Tags.Wall = "PR_Wall"`; `WallAttr = { Material = "Material", SkinId = "SkinId", HP = "HP",
MaxHP = "MaxHP", OwnerUserId = "OwnerUserId", BuiltAt = "BuiltAt", BuildTime = "BuildTime", Edge = "Edge" }`;
`PropAttr.ResourceType = "ResourceType"`, `PropAttr.ResourceHP = "ResourceHP"`, `PropAttr.MaxResourceHP = "MaxResourceHP"`,
`PropAttr.Destroyed = "Destroyed"`.
Net (append Events): `RequestBuild`. Remote contract: `RequestBuild(edge: string, material: string)` 12/s raw;
server enforces PlaceInterval × 0.9.
CombatFx (existing unreliable broadcast) new kinds: `"Break" { pos, material }` (wall destroyed),
`"WallHit" { pos, material }`, `"Harvest" { part = <prop BasePart>, pos, resource }`, `"PropBreak" { part, pos }`.
DamageFx new kind to the harvester: `("Harvest", { pos, resource = "Wood", amount = 8 })`.
ItemConfig (append): `Mat_Wood = { kind = "Material", name = "Wood", material = "Wood", amount = 30 }`, same for
`Mat_Brick`, `Mat_Metal`. InventorySync snapshot gains `materials = { Wood = n, Brick = n, Metal = n }`.

## 24. Server

- `BuildService` (new, Priority 85): owns `workspace.Walls` (Folder). Handles RequestBuild: Validate (string edge via
  BuildGrid.Parse, material ∈ MaterialOrder), RateLimiter, player Alive + Phase InProgress, PlaceInterval per player,
  edge inside arena, distance HRP→wall centre ≤ MaxBuildDistance, no wall already on that edge (dictionary edge → wall),
  BuildGrid.GetOverlapParts(edge, {}) empty, player wall count < MaxWallsPerPlayer, total < MaxWallsTotal, then
  `InventoryService:SpendMaterial(player, material, cost)` (must succeed). Wall = anchored Part from a Pool (Material
  SmoothPlastic, Color = fallback colour per material: Wood (150,100,55), Brick (170,70,55), Metal (140,150,165),
  CanCollide true, CanQuery true, CanTouch false, Transparency 0), CFrame/size from EdgeToCFrame, tagged PR_Wall,
  attributes per WallAttr (SkinId = player's attribute "WallSkin_<Material>" or "Default"), parented to workspace.Walls.
  HP growth loop (one Heartbeat loop for all building walls). API: `BuildService:DamageWall(wall, amount, attacker?)`
  (validates it is a live wall; updates HP; at ≤ 0 → destroy: broadcast CombatFx "Break", untag, return to Pool),
  `:IsWall(part)`, `:ClearAll()`. On State Phase "Waiting" → ClearAll. On player leave → their walls stay (like Fortnite).
- Harvesting + materials (edits): `InventoryService` gains materials per player (reset to 0 each match),
  `:AddMaterial(player, mat, n) -> added` (capped by MaterialCap), `:SpendMaterial(player, mat, n) -> boolean`,
  `:GetMaterial(player, mat)`, snapshot `materials`, TryAddItem handles kind "Material" (adds to materials, partial with
  leftover like ammo), TakeAll includes `Mat_*` specs for non-zero materials (so materials drop on death).
  `CombatService` edits: bullets that hit a wall → `BuildService:DamageWall(wall, dmg, shooter)` + CombatFx "WallHit";
  Pickaxe swing: enemy in arc first (existing); else the first wall/harvestable prop in the arc within range (ray along
  the aim + a small GetPartBoundsInRadius check) → wall: DamageWall(PickaxeWallDamage); harvestable prop (tagged
  PR_Harvestable, Destroyed ~= true): ResourceHP -= HarvestDamage, `InventoryService:AddMaterial` with HarvestYield
  by SpriteId, DamageFx "Harvest" to the player, CombatFx "Harvest" broadcast; when ResourceHP ≤ 0 → Destroyed = true,
  CanCollide = false, CanQuery = false, CombatFx "PropBreak". Pickaxe still does nothing to Chests/SupplyDrops/Bushes.
  `MapService` edits: add a `MetalScrap` prop (collision part 4.5×2.5×3.5, CanCollide true, tagged PR_Prop +
  PR_Harvestable, SpriteId "MetalScrap", PaletteId "MetalScrap", ResourceType "Metal", ResourceHP 180) with
  `MapConfig.PropCounts.MetalScrap = 50` (edit MapConfig); every harvestable gets MaxResourceHP = its ResourceHP; on
  State Phase "Waiting" restore every harvestable (ResourceHP = MaxResourceHP, Destroyed = false, CanCollide/CanQuery
  back to their original values).
  `LootService`: Mat_* drops are picked up through TryAddItem like ammo (verify; no other change expected).

## 25. Sprites additions

- `SpriteForge.BuildWallFace(material, skinId, state) -> SpriteSet` 40×32 (anim "default") and
  `SpriteForge.BuildWallCap(material, skinId, state) -> SpriteSet` 40×6. state ∈ "intact" | "dmg1" | "dmg2"
  (damage adds deterministic dark crack pixels and a few missing chunks; dmg2 heavier). Cache keys
  `"wallface:<mat>:<skin>:<state>"`, `"wallcap:..."`. Default skins: Wood = horizontal planks with dark grain and
  nail dots; Brick = red bricks in a running bond with grey mortar; Metal = steel plates with rivets and a diagonal
  hazard stripe band. Skin palettes live in `Palettes.WallSkins[material][skinId]` (only "Default" now; unknown
  skin → Default) so Phase 6 can add the 12 named skins without touching templates.
- Item icons via BuildItem: `Mat_Wood`, `Mat_Brick`, `Mat_Metal` 14×14 (log stack, brick pair, steel plate).
- Prop `MetalScrap` 26×18 (pile of grey/rusty metal plates and a pipe) with palette `MetalScrap`.

## 26. Client

- `BuildController` (new, Priority 85): build mode toggle (action `BuildToggle`), material select (`MaterialNext`,
  `MaterialPrev`, and while in build mode the Slot1..Slot3 actions select Wood/Brick/Metal instead of hotbar slots —
  CombatController must ignore slot/fire/reload/drop actions while `BuildController:IsBuilding()`), preview: a
  client-only ghost Part (in workspace.PR_ClientFX, CanCollide/CanQuery/CanTouch false, Transparency 0.55, Neon)
  green (80,220,100) when valid, red (230,70,70) when invalid (not enough material, wall exists on edge, overlap,
  out of range/arena), updated every RenderStepped from `BuildGrid.EdgeFromAim(hrpPos, aimDir)` using
  `CombatController:GetAimAngle()`; hidden when `BuildController.ShowPreview == false` (setting later). Fire held in
  build mode → RequestBuild(edge, material) every PlaceInterval when the preview is valid. Leaving build mode: action
  again, or any hotbar slot key, or death. Signals `BuildModeChanged(bool)`, `MaterialChanged(mat)`; `:GetMaterial()`.
- `WallRenderController` (new, Priority 95): for every PR_Wall part: SurfaceGuis (Face Top → cap sprite; Face Front
  AND Face Back for H walls / Left AND Right for V walls → face sprite; `LightInfluence = 0`, `SizingMode =
  PixelsPerStud`, PixelsPerStud 5, ImageLabel `ResampleMode = Pixelated` via SpriteRenderer.Mount), swap to the
  damage-state sprite when HP crosses thresholds, construction animation (wall part Transparency stays 0 but the
  SurfaceGuis' content slides/rises from the bottom over min(0.3, buildTime) and a pixel "scaffold" stripe overlay
  blinks until HP reaches MaxHP), a small HP bar BillboardGui shown for 2 s after HP decreases, and on CombatFx
  "Break": pooled pixel debris squares in the material colours flying out + fading (0.5 s). On CombatFx "WallHit":
  3–5 small debris squares. Remove SurfaceGuis when the wall is untagged/destroyed.
- `PropSpriteController` edit: CombatFx "Harvest" → quick shake of that prop's billboard (±0.15 studs, 0.15 s) and
  3 chip squares; prop with `Destroyed == true` → hide its billboard (show again when false). MetalScrap renders
  like other props.
- `CombatController` edit: world popup "+8 WOOD" (Arcade, material colour) on DamageFx "Harvest"; respect
  BuildController:IsBuilding() as above.
- `InputController` / `Keybinds` additions: `BuildToggle = {Enum.KeyCode.Q, Enum.KeyCode.ButtonB}`,
  `MaterialNext = {Enum.KeyCode.F, Enum.KeyCode.DPadRight}`, `MaterialPrev = {Enum.KeyCode.DPadLeft}`.

## 27. HUD

Bottom-right materials panel (always visible while Alive): three rows WOOD / BRICK / METAL with their icons and
counts (from snapshot.materials), the selected material highlighted gold when in build mode. Build-mode banner above
the hotbar: "BUILD MODE — WOOD (10)  [Q] EXIT  [F] SWITCH" (cost from BuildConfig; red cost text when not enough
material); the hotbar dims while building. Must not overlap the hotbar, health panel, or chips.

## 28. Phase 4 ownership

- Agent BUILD-DATA: Config/BuildConfig, BuildGrid, ItemConfig Mat_* additions, Sprites additions (§25).
- Agent BUILD-SERVER: Constants + Net additions (§23), Services/BuildService (§24).
- Agent HARVEST-SERVER: edits to InventoryService, CombatService, MapService, Config/MapConfig, LootService check (§24).
- Agent BUILD-CLIENT: Controllers/BuildController, WallRenderController; edits to PropSpriteController,
  CombatController, InputController, Config/Keybinds (§26).
- Agent BUILD-HUD: UI modules (§27) — new UI/MaterialsPanel (or inside Hotbar), HUDScreen hook-up.

## 28a. Phase 4 facts checked in the live place (orchestrator, before dispatch)

- MapConfig today: ArenaSize 640, ArenaCenter (0,0,0), GroundY 0, TileSize 8, PropCounts {Tree 140, PineTree 60,
  Rock 90, Crate 40, Bush 110, Chest 30}. `Constants.Tags.Harvestable = "PR_Harvestable"` exists but NOTHING uses it
  yet, and no prop has ResourceType/ResourceHP. So MapService (HARVEST-SERVER) must, when it creates props, tag these
  as PR_Harvestable and set ResourceType/ResourceHP/MaxResourceHP:
  Tree → Wood 150, PineTree → Wood 150, Crate → Wood 100, Rock → Brick 210, MetalScrap (new) → Metal 180.
  Bush and Chest are NOT harvestable. Pickaxe hits = ceil(ResourceHP / HarvestDamage) → Tree 3 hits = 24 wood.
- Keybinds free for building: Q, F, ButtonB, DPadLeft, DPadRight (DPadUp/Down are zoom).
- Existing Services: MapService, PlayerService, MatchmakingService, StormService, MatchService, InventoryService,
  LootService, CombatService. Controllers: InputController, CameraController, CharacterSpriteController,
  PropSpriteController, StormController, UIController, InventoryController, CombatController, LootSpriteController.
  UI: Theme, UIKit, Toasts, LobbyScreen, HUDScreen, EndScreen, SpectateBar, Hotbar.
  After Phase 4: "server ready (9 services)", "client ready (11 controllers)".
- Parallel build: modules owned by another Phase 4 agent may not exist yet when you start. Never require them at
  module top level from a server/client module unless the contract says it is a pure shared module
  (BuildConfig, BuildGrid are shared and may be required at top level; if they are missing when you compile-check,
  wait 60 s and look again, up to 10 minutes, before reporting). Services/controllers are reached only through
  `self.Registry.X` inside Init/Start/handlers, and must tolerate `self.Registry.BuildService == nil` /
  `self.Registry.BuildController == nil` without erroring.

---------------------------------------------------------------------------------------------------
# PHASE 5 — Pixel lobby and gameplay HUD (sections 29–37)

Phases 1–4 are built and playtested. The lobby (UI.LobbyScreen), HUD (UI.HUDScreen, Hotbar, MaterialsPanel,
BuildBanner), Toasts, EndScreen and SpectateBar already exist. Phase 5 UPGRADES them to the brief (§10 Main Lobby,
§13 UI) and roadmap tests T5.1–T5.9. Read every existing module before editing it; keep existing public names.
Compile-check edits by requiring a `:Clone()` parented next to the original, then destroy it.

Honesty rules (brief): no decorative or fake UI. Values not built yet (coins, gems, battle pass) show "--" or a
SOON tag, never invented numbers. Tabs for later phases keep a SOON tag; clicking one shows a toast
"<TAB> ARRIVES IN A LATER UPDATE".

## 29. Shared definitions

- Screen interface (UIController mounts these): module table with `Init(registry, playerGui)`, `Start()`,
  `SetVisible(bool)`. UIController.SCREEN_ORDER becomes
  `{ 'Toasts', 'LobbyScreen', 'HUDScreen', 'EndScreen', 'SpectateBar', 'TouchControls', 'Transitions' }`.
- Lobby component interface (mounted by LobbyScreen into named slots): `Comp.new(parent: GuiObject, registry) -> obj`
  with `obj:SetActive(bool)` (pause/resume animations while the lobby is hidden) and `obj:Destroy()`. LobbyScreen
  mounts each inside `pcall` and tolerates a missing module.
- Player attributes for the lobby top bar (set by the server; clients only read):
  `Level` (number), `XP` (number), `XPToNext` (number) — PlayerService sets defaults 1 / 0 / 100 on join now
  (Phase 9 makes them move). `Coins`, `Gems` (Phase 7), `BPTier`, `BPOwned` (Phase 8) are NOT set yet: the UI shows
  "--" (dimmed) while nil. `PartyId` (string, "" when not in a party) — see §32.
- Input mode: `UserInputService.PreferredInput` (Enum.PreferredInput.KeyboardAndMouse / Gamepad / Touch, else
  fallback) and its GetPropertyChangedSignal. NEVER TouchEnabled / LastInputType. Key labels from
  `UserInputService:GetStringForKeyCode(keyCode)` (keyboard) and short names for gamepad (e.g. ButtonX → "X",
  ButtonR2 → "RT"). Layout family from viewport: phone = PreferredInput Touch AND short side of the viewport < 520 px;
  also react to `GuiService.ViewportDisplaySize`.
- Safe areas: interactive ScreenGuis use `ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets`; full-screen art
  (backgrounds, transitions, loading) uses `ScreenInsets = None`. Set `SafeAreaCompatibility = None` on new guis.
- Minimums: tap targets ≥ 44 px on phones; effective text ≥ 14 px (after UIScale); pixel art always
  `ResampleMode = Pixelated`; no UICorner anywhere.
- HUD scale: every ScreenGui has a UIScale = viewport-fit scale × `GameConfig.HUDScale` (UIKit.ScreenGui already
  computes `hudScale` — keep one implementation, in UIKit).
- `InputController` virtual input API (new, §34): `InputController:SetVirtualAim(dir: Vector2?)` (screen-space unit
  vector, nil = none), `InputController:VirtualAction(actionName: string, isDown: boolean)` → fires the same
  ActionBegan / ActionEnded signals and makes `IsDown(actionName)` true while held. Hotbar taps and touch buttons use it.
- Client ready flag: client Main sets `Players.LocalPlayer:SetAttribute("PR_ClientReady", true)` after every
  controller has started (local only; the loading screen waits for it).

## 30. Lobby layout (LOBBY-CORE owns UI.LobbyScreen)

Desktop / console (16:9, also 1280x720): full-screen animated background slot (behind everything) → top bar
(left: player card = hero icon, display name, gold "LV n" badge, XP bar "XP / XPToNext"; centre: nav tabs
PLAY | LOCKER | SHOP | BATTLE PASS | QUESTS | CAREER — every tab except PLAY has a SOON tag (CAREER is missing one
today: fix); right: Pixel Coins chip, Royale Gems chip, Battle Pass chip "BATTLE PASS --") → logo slot centred under
the tabs → left column: large hero slot → right column: mode select SOLO / DUO / SQUAD (vote highlight), PLAY
(toggles queue; label "CANCEL" while queued), queue status (QueuedCount / MaxPlayers, phase text, mode vote) →
bottom-left: party slot → bottom-right: news slot. Nothing overlaps; the middle stays clear for the hero.
Phone (rule in §29): tabs become a horizontally scrolling row; logo smaller; hero smaller on the left; right column
keeps mode/PLAY/status; party and news collapse into two top-bar buttons that open full-height overlay panels with a
close (X) button. Tab switches: content slides 12 px + fades in 0.15 s.
Gamepad: when the lobby opens and PreferredInput is Gamepad, select PLAY (`GuiService.SelectedObject`); set
NextSelection* so D-pad moves tabs ↔ mode ↔ PLAY ↔ party/news predictably; a custom gold pixel
`SelectionImageObject` on every selectable; ButtonB closes an open overlay.
Buttons (UIKit.Button, LOBBY-CORE owns UIKit): hover / gamepad selection = lift 2 px + 10 % brighter in 0.08 s;
press = sink by ButtonDepth; release = spring back. Every existing button gets this for free.

## 31. Lobby showcase components (LOBBY-SHOWCASE owns UI.LobbyFX.* and Config.NewsConfig)

New folder `UI.LobbyFX` with four components (§29 interface):
- `Logo`: "PIXEL ROYALE" in chunky gold pixel letters with a dark 2-px outline and purple drop shadow; letters bob in a
  sine wave (amplitude 3 px, whole-pixel steps, each letter delayed 0.08 s), a white shine sweeps across every 4 s.
- `HeroPreview`: the local player's pixel character (SpriteForge.BuildCharacter + SpriteRenderer, same palette as in
  match) drawn LARGE (≥ 8x the sprite pixel size, crisp), playing its idle animation (SpriteAnimator) with an
  occasional 1-s walk-in-place cycle every 6–9 s; a pedestal with a slow pulsing glow; the display name and LV badge
  under it. Rebuilds when the character palette changes (Phase 6 will change it).
- `Background`: animated pixel-art background: 3 parallax layers built procedurally (no asset ids) — twinkling star
  field (stepped blink), drifting pixel clouds, and a pixel skyline/hills silhouette at the bottom scrolling slowly;
  colours from Theme (Backdrop, BackdropLow, Purple, Blue). Cheap: ≤ 120 GuiObjects total, one Heartbeat connection,
  stops when SetActive(false).
- `NewsPanel`: season/event announcements from `Config.NewsConfig` = list of
  `{ id, title, body, accent = "Gold"|"Purple"|"Blue"|"Green", icon = <SpriteForge item/prop id or nil> }`; auto-rotates
  every 6 s with a pixel page-dot row and ◄ ► buttons (pausing rotation for 10 s after a manual flip); card slide
  transition. Initial truthful content: WELCOME TO PIXEL ROYALE (how to win), NEW: WALL BUILDING (Q to build, F to
  switch, harvest with the pickaxe), LOOT & CHESTS (rarity colours, hold E, odds shown on chests), SEASON 1: PIXEL DAWN
  (locker, shop and battle pass are on the way — no dates, no prices).

## 32. Party and friends (SOCIAL owns: Services.PlayerService edits, Services.MatchmakingService edits, UI.PartyPanel)

Server: PlayerService sets the §29 defaults (Level/XP/XPToNext) on join and mirrors `player.PartyId` into the player
attribute `PartyId` (and updates it on `GetPropertyChangedSignal("PartyId")`, pcall'd). MatchmakingService: when it
builds teams for Duo/Squad, it first groups queued players that share a non-empty PartyId (largest groups first,
split only when a party is bigger than the team size), then fills with the rest; Solo is unchanged. Use
`SocialService:GetPlayersByPartyId(partyId)` where useful; never trust client data.
Client `UI.PartyPanel` (lobby component, §29 interface): "YOUR PARTY" list (players in this server whose PartyId
attribute equals yours, with name + LV, you first; "NOT IN A PARTY" otherwise), "FRIENDS HERE" (players in this server
for which `LocalPlayer:IsFriendsWith(userId)` is true — call in task.spawn + pcall, cache per userId), "FRIENDS ONLINE: n"
(`LocalPlayer:GetFriendsOnline(200)` in pcall, refreshed at most every 60 s), and an INVITE FRIENDS button →
`SocialService:CanSendGameInviteAsync(LocalPlayer)` (pcall) then `SocialService:PromptGameInvite(LocalPlayer)`; button
disabled with "INVITES UNAVAILABLE" when not allowed. Reacts to PlayerAdded/Removing and PartyId changes.

## 33. HUD (HUD owns: UI.HUDScreen, UI.Toasts, UI.Hotbar, UI.BuildBanner, UI.MaterialsPanel, Controllers.CharacterSpriteController name tag)

- Event-driven (T5.5): remove the 10 Hz polling Update; drive health/shield from Humanoid.HealthChanged and the Shield
  attribute, alive count / elims / phase from AttributeChanged, inventory from InventoryController.Changed, build state
  from BuildController signals; only the storm countdown may tick (once per second, task.delay chain or a 1-s loop).
- Zones (desktop 16:9, scaled by UIScale; must hold at 1280x720 and phone 844x390 too):
  top-left: kill feed (under the Roblox top-bar buttons, max 5 lines, fade after 6 s);
  top-centre: storm panel, then the big "IN THE STORM!" warning directly under it;
  top-right: ALIVE / ELIMS chips, then the toast stack directly under them (right-aligned, max 3 visible, newest on
  top, slide in from the right, fade after their time; extra toasts queue) — so toasts never sit under the storm
  warning; bottom-left: player panel; bottom-centre: prompt / use bar / ammo / build banner / hotbar;
  bottom-right: materials panel. On phone the TouchControls (§34) own the bottom-right and the right half's lower 45 %:
  move the materials panel to above the player panel (bottom-left stack) when the phone layout is active.
- Toasts API unchanged (`Toasts:Show(text, style, duration)`), styles "good" (green), "bad" (red), "info" (blue),
  "gold"; each with a small pixel icon square; at most 3 on screen.
- New `HUDScreen:Banner(text, style, duration)`: a big centred pixel banner (e.g. "MATCH STARTED", "SUPPLY DROP
  INCOMING") with a pop-in; used for MatchEvent kinds the HUD already receives.
- Prompts show the right glyph for the input mode (§29): "[E] PICK UP" / "[Y] PICK UP" / "TAP USE"; the build banner
  likewise ("[Q] EXIT" / "[B] EXIT"); update on PreferredInput change.
- Hotbar slots are tappable/clickable: a tap calls `registry.InputController:VirtualAction("Slot"..i, true)` then
  `false` (works in build mode too, where Slot1–3 pick materials).
- NAME TAG BUG: in matches no name is visible above the local character (PR_NameTag BillboardGui exists, Enabled,
  AlwaysOnTop, StudsOffsetWorldSpace (0, 6.7, 0), label text set). Find the root cause in
  CharacterSpriteController and fix it so names are readable above every character (other players and yourself),
  above the held weapon and bars, not overlapping the sprite; verify in a capture.

## 34. Touch and gamepad controls (INPUT-MOBILE owns: Controllers.InputController, Controllers.CombatController aim/fire
input, Controllers.BuildController input, new UI.TouchControls)

- InputController: implement the §29 virtual API; track PreferredInput (`InputController.PreferredInput`, signal
  `PreferredInputChanged`); keep keyboard/gamepad behaviour unchanged.
- `UI.TouchControls` (screen, §29; visible only while Alive in a match AND PreferredInput == Touch): right-side
  virtual AIM STICK (radius 70 px; drag sets `SetVirtualAim`; beyond 35 % deflection it holds "Fire" via
  VirtualAction, releasing stops), buttons BUILD (BuildToggle), MAT (MaterialNext), RELOAD, USE (Interact; hold for
  chests), each ≥ 56 px, pixel style, pressed state; layout keeps clear of Roblox's own left-side move thumbstick and
  the jump-button area (the character has JumpPower 0 — no jump needed). Movement stays the default Roblox touch
  thumbstick.
- CombatController / BuildController: aim direction priority = virtual aim (when set) → gamepad right stick → mouse
  world point; build-mode placement and auto-fire work from the virtual stick; when the virtual stick is released
  the last aim direction is kept for 0.3 s.

## 35. Loading screen, transitions, wall readability (FX-LOAD owns: ReplicatedFirst.PR_Loading, client Main,
Controllers.UIController, new UI.Transitions, Controllers.WallRenderController)

- `ReplicatedFirst.PR_Loading` (LocalScript, plain instances only — no requires from ReplicatedStorage):
  `ReplicatedFirst:RemoveDefaultLoadingScreen()`; a ScreenGui (DisplayOrder 1000, ScreenInsets None, IgnoreGuiInset)
  with the Backdrop colour, "PIXEL ROYALE" in Arcade gold, a chunky segmented pixel progress bar (fills in steps as
  game:IsLoaded() → PixelRoyale folder present → PR_ClientReady), a rotating gameplay tip line (truthful tips), and
  a pixel dissolve out (grid of squares disappearing in a random order over 0.4 s) once PR_ClientReady is true or
  after a 25 s timeout; then Destroy.
- Client Main: set PR_ClientReady after all controllers' Start (see §29).
- `UI.Transitions` (screen §29, DisplayOrder above HUD/lobby, ScreenInsets None, never blocks input when idle): API
  `Transitions:Wipe(midpoint: () -> ())` — a full-screen grid of Backdrop-coloured squares (16 x 9 cells, scaled to
  the viewport) fills in a diagonal sweep in 0.22 s, calls midpoint, then clears in 0.22 s; overlapping calls queue.
  No white flashes. UIController uses it when the lobby ↔ HUD visibility switches because of a phase/Alive change
  (switch inside midpoint); not for spectate toggles.
- WallRenderController readability: (a) V walls' top cap must be the 40x6 cap sprite ROTATED 90° to run along the
  wall (holder sized to the face's swapped aspect, Rotation 90, AnchorPoint 0.5) — today it is stretched; (b) add a
  client-only flat drop shadow under every wall (Part, Anchored, CanCollide/CanQuery/CanTouch false, black,
  Transparency 0.6, Y = 0.06, size = wall footprint, offset +0.7 X and +0.7 Z — light from the top-left), pooled and
  removed with the wall, so V walls read about twice as wide from the game camera.

## 36. Acceptance (QA, in addition to roadmap T5.1–T5.9)

Lobby shows logo animation, big animated hero, animated background, top bar (LV/XP, "--" chips), party panel,
news rotation, SOON tags on 5 tabs with the toast; PLAY/CANCEL + mode vote work; gamepad navigation (select PLAY, move
with D-pad); phone layout at 844x390 with no overlap (use the Device Simulator skill rbx-device-simulator-lua); loading
screen appears and dissolves; wipe on match start and on return to lobby; HUD zones with no overlap (toasts under the
chips, storm warning clear); name tags visible; prompts switch glyphs with PreferredInput; touch controls aim/fire/build
on the Touch emulator; V walls readable; console "server ready (9 services)", "client ready (11 controllers)", no
PixelRoyale errors.

## 37. Phase 5 ownership

- LOBBY-CORE: UI.LobbyScreen, UI.UIKit (button states, selection image), UI.Theme (additions only).
- LOBBY-SHOWCASE: new folder UI.LobbyFX (Logo, HeroPreview, Background, NewsPanel) + new Config.NewsConfig.
- SOCIAL: Services.PlayerService, Services.MatchmakingService (edits), new UI.PartyPanel.
- HUD: UI.HUDScreen, UI.Toasts, UI.Hotbar, UI.BuildBanner, UI.MaterialsPanel, Controllers.CharacterSpriteController
  (name tag only).
- INPUT-MOBILE: Controllers.InputController, Controllers.CombatController (input/aim only), Controllers.BuildController
  (input only), new UI.TouchControls.
- FX-LOAD: new ReplicatedFirst.PR_Loading, client Main, Controllers.UIController, new UI.Transitions,
  Controllers.WallRenderController.

---
## 38. Phase 5 integration decisions (orchestrator, after the build wave)

- **Insets (one rule):** every interactive ScreenGui keeps UIKit's ScreenInsets = CoreUISafeInsets. Roblox already keeps
  that area clear of the top-bar buttons, so NO module adds its own top-bar offset (HUDScreen's `48 / UIScale` top
  offset must go: top row starts at 8 px logical). Full-screen art guis (PR_LobbyArt, PR_Transitions, PR_Loading) use None.
- **DisplayOrder ladder:** PR_NameTags 0 < PR_LobbyArt 1 < lobby/HUD/hotbar guis 5–20 < Toasts 30 < EndScreen/SpectateBar 40
  < TouchControls 45 < PR_Transitions 60 < PR_Loading 1000. Name tags never draw over HUD panels.
- **Phone layout trigger:** event-driven only (camera ViewportSize, PreferredInput, GuiService.ViewportDisplaySize). No
  polling loops for layout.
- **Phone text floor:** effective text ≥ 14 px after UIScale (news body, party rows, tab labels).
- **Touch layout (phone 844x390):** TouchControls own the bottom-right corner; the HUD materials panel moves above the
  player panel (left) and the hotbar must stay left of the touch buttons; the toast stack must end above the top touch
  button row. No overlaps at 844x390, 1280x720, 1920x1080.
- **Touch fire:** while the aim stick is past 35 %, semi-auto weapons re-fire at their fire rate (hold = repeat on Touch).
- **One storm warning:** StormController's own "IN THE STORM!" label is removed in StormController itself; the HUD's
  label is the only one.
- **Supply-drop banner:** if the server spawns supply drops, LootService fires the existing MatchEvent remote with
  `{ kind = "SupplyDrop" }` at spawn; the HUD shows `HUDScreen:Banner("SUPPLY DROP INCOMING", "gold", 2.5)`.
- **Hero idle:** no dead holds > 0.3 s: a 1-px stepped breathing bob on a 2.4 s loop on top of the 2-frame idle.
- **Logo glint:** the shine sweep ends with a white 4-point pixel glint on the last letter, 0.2 s (in 0.05, out 0.15).
- **Banner/toast motion:** fast in, slow out: banner pop 0.12 s Back Out, hold, 0.25 s Quad In out; toast slide 0.18 s
  Quad Out in, fade 0.25 s out.

## 38a. Phone text rule (orchestrator, measured in Play on iPhone 17 Pro, viewport 750x382)
- UIScale DOES scale text. Rendered text px = TextSize (after UITextSizeConstraint clamping) x the product of every
  UIScale up the parent chain. TextBounds is reported in unscaled units, so it must NOT be used as the rendered size.
- Measured: phone chain scale 0.55, so TextSize 14 renders at 7.7 px (tab labels rendered at ~5 px). Too small.
- Rule on the phone layout: buttons, tabs, chips, status and banner text render at >= 14 px
  (TextSize >= ceil(14 / chainScale)); secondary labels (material names, slot numbers, sub-lines) at >= 11 px.
  Make containers fit the text (wider/taller boxes, shorter phone wording, fewer items per row), never shrink the
  text below the rule to make it fit.

---

# PHASE 6 — Locker, cosmetics and saved profiles (sections 39–47)

Facts checked in the live place before dispatch (orchestrator):
- The place is unpublished (GameId 0): `DataStoreService:GetDataStore` errors "You must publish this place to the web to
  access DataStore." Real saving cannot run in Studio until the user publishes. Studio uses a memory store (section 42).
- `BuildService:_place` already stamps walls with `player:GetAttribute("WallSkin_" .. material)` (default "Default").
- `CharacterSpriteController`, `HeroPreview` and `LobbyScreen` already rebuild on the player attribute `SkinId`
  (a `Palettes.Characters` key). `SpriteForge.BuildWallFace/Cap(material, skinId, state)` falls back to Default.
- `PlayerService:_applyDefaults` runs once on PlayerAdded and sets `SkinId = "Default"`; CosmeticService overrides it later.
- `MatchService:_eliminate` fires `MatchEvent "Eliminated"` without a position; `PlayerService.Died:Fire(victim, killer)`
  fires on every player death (killer may be nil = storm). `MatchEvent "YouPlaced" { placement, total, eliminations,
  survived, victory }` drives `UI.EndScreen` ("#1 VICTORY!" banner + `Celebrate(token)`).
- `Util.RateLimiter.new(maxPerSecond, burst)`, `:Check(key) -> bool`, `:Remove(key)`.
- Sprite sets are `{ key, width, height, anims = { [name] = { buffer, ... } } }` (RGBA buffers); `SpriteRenderer` and
  `SpriteAnimator` display any set in this format.

## 39. Catalog — ReplicatedStorage.PixelRoyale.Config.CosmeticConfig (WRITTEN BY THE ORCHESTRATOR, read-only)
- 64 items, 11 categories, 6 rarities. Validate() returns {} (checked).
- Categories (locker order): PlayerSkin "SKINS", BlasterSkin "BLASTERS", PickaxeSkin "PICKAXES", WoodWall, BrickWall,
  MetalWall, Emote, ElimEffect, Banner, ProfileIcon, VictoryEffect. Each has `default` (an item id) and, for the first
  six, `renderAttr` ("SkinId", "BlasterSkin", "PickaxeSkin", "WallSkin_Wood", "WallSkin_Brick", "WallSkin_Metal").
- Item: `{ id, name, category, rarity, source, visual = { key }, desc }`. `visual.key` is the renderer key (palette name
  or CosmeticArt key). Sources: Default (owned by everyone, never stored), Starter (welcome gift, granted once),
  Shop / BattlePass / Event (NOT obtainable in Phase 6; UI shows `SourceText[source]`, e.g. "ITEM SHOP - COMING SOON").
- `StarterIds` = skin_forest, blaster_jungle, wall_wood_darkoak, emote_hop, banner_sunset, icon_heart.
- API: `Get(id)` (nil for non-string / >64 chars / unknown), `GetCategory(id)`, `ItemsIn(categoryId)` (sorted rarity then
  name; do not mutate), `DefaultFor(categoryId)`, `IsDefault(id)`, `AttrFor(categoryId)` -> "Cos_<id>", `RarityStyle`,
  `RarityIndex`, `Rarities`, `Categories`, `SourceText`, `MaxFavorites` (200), `Validate()`.
- Renderer keys that must exist (ART, section 44):
  - Palettes.Characters: Default, Forest, Crimson, Ocean (new), Shadow, Gold, Void (new)
  - Palettes.ItemSkins.Blaster: Default, Jungle, Candy, Toxic, Gilded, Galaxy
  - Palettes.ItemSkins.Pickaxe: Default, Copper, Frost, Lava, Royal, Prism
  - Palettes.WallSkins.Wood: Default, DarkOak, CherryBlossom, HauntedTimber, GoldenBamboo
  - Palettes.WallSkins.Brick: Default, AncientTemple, FrozenStone, NeonCity, RoyalMarble
  - Palettes.WallSkins.Metal: Default, Cyberpunk, GalaxySteel, MoltenAlloy, DiamondChrome
  - CosmeticArt.Emotes: Wave, Hop, Spin, Groove, PixelParty
  - CosmeticArt.ElimEffects: Poof, PixelPop, Hearts, Lightning, CoinBurst, BlackHole
  - CosmeticArt.Banners: NightSky, Sunset, Checker, Circuit, Royal, Aurora
  - CosmeticArt.Icons: Initial, Heart, Star, Bolt, Diamond, Crown, Phoenix
  - CosmeticArt.VictoryEffects: GoldRain, Confetti, Fireworks, Rainbow, CrownFall, Supernova

## 40. Net and Constants (DONE by the orchestrator)
Net.Definitions additions — Events: RequestEquipCosmetic, RequestFavorite, RequestEmote, LockerSync, CosmeticFx;
Functions: RequestLockerData. Constants.CosmeticAttr = { Prefix "Cos_", BlasterSkin, PickaxeSkin, WallSkinPrefix
"WallSkin_", SaveMode "PR_SaveMode", ProfileReady "PR_ProfileReady" }.

| Remote | Dir | Payload | Server rules |
|---|---|---|---|
| RequestLockerData (RemoteFunction) | C→S→C | none → `LockerState` | RateLimiter(1, 3). Not ready → `{ ok = false, reason = "LOADING" }`. Rate-limited → `{ ok = false, reason = "RATE" }`. |
| RequestEquipCosmetic | C→S | (categoryId: string, itemId: string) | RateLimiter(2, 4). Types string, #≤64, category exists, item exists, item.category == categoryId, owned. Reject → `Notify` toast (bad) + LockerSync. |
| RequestFavorite | C→S | (itemId: string, on: boolean) | RateLimiter(4, 6). Item exists. At most MaxFavorites. Any item may be a favourite (wishlist). |
| RequestEmote | C→S | none | RateLimiter(0.5, 1) (one per 2 s). Player has a character with Humanoid.Health > 0. Plays the equipped emote. |
| LockerSync | S→C | `LockerState` | Sent on profile ready and after every change. |
| CosmeticFx | S→all | (kind: "Emote" \| "Elim", data) | Emote: `{ userId, key }`. Elim: `{ x, y, z, key, killerId }` (key = killer's ElimEffect visual.key, "Poof" with no killer). |

`LockerState = { ok = true, ready = true, owned = { ids… incl. every Default }, equipped = { [categoryId] = itemId },
favorites = { ids… }, saveMode = "datastore" | "studio" | "off" }`

## 41. Rarity presentation (LOCKER owns UIKit.RarityFrame)
`UIKit.RarityFrame({ Rarity, Size, Position, Parent, ZIndex, Name }) -> Frame` (content goes in its child "Inner"):
- Border: `RarityStyle[r].border` px solid `color`, then 1 px `dark` inside, square corners (no UICorner).
- Background pattern inside (built from Frames, nearest-neighbour look, alpha ≤ 0.25 over Theme panel colour):
  plain; inner (1 px inner line in color); corners (4x4 px notches in color at each corner); stripes (diagonal
  2 px steps every 8 px); checker (2 px checker).
- Anim: Legendary "glint" — a white 6 px wide diagonal bar at 0.5 transparency sweeps across in 0.35 s every 2.4 s.
  Mythic "cycle" — the border colour steps through `cycle` every 0.25 s (stepped, no tween) plus 2 white sparkle pixels
  that blink. Anims run only while the frame is visible (pause on Visible false / not in DataModel; no leak).
- Rarity label strip: rarity colour bar with the label ("LEGENDARY") in Theme ink text, ≥ 14 px rendered.

## 42. Data — ServerScriptService.PixelRoyale.Data.{ProfileCore, StoreAdapter} + Services.DataService (DATA owns)
Follow the roblox-datastore-safety rules: one writer, UpdateAsync only (never SetAsync for profiles), lease + token
fencing, ready/locked/failed kept apart, failed never saves, no yield in transforms, per-player template copies.
- The Data folder is NOT under Services (Main requires every child of Services as a service).
- Store name: live `PR_Profile_v1`; Studio `PR_Profile_Studio_v1` (so Studio can never touch live keys).
  Key `"User_" .. player.UserId`; pass `{ player.UserId }` as the userIds of every write (RTBF-ready).
- Record = `{ Data = <profile data>, Lease = { JobId, Token, ExpiresAt } or nil, SavedAt = os.time() }`.
- Profile data schema 1 (ProfileCore.CURRENT_SCHEMA = 1):
  `{ Schema = 1, Cosmetics = { Owned = { [id] = true }, Equipped = { [categoryId] = id }, Favorites = { [id] = true } },
     Meta = { Created = os.time(), LastJoin = os.time(), Joins = 0, StarterGiven = true }, Legacy = nil }`
  New profiles get every StarterIds item in Owned. Defaults are never stored in Owned.
- Schema 0 (any record whose Data has no `Schema`) = the roadmap's old shape
  `{ owned = { [paletteKey] = true }, equipped = { character = <Palettes.Characters key>, wall = <wood wall key> } }`.
  Migrate 0→1: map character palette keys → the PlayerSkin item whose visual.key matches; wall key → the WoodWall item
  whose visual.key matches; unknown keys are kept in `Legacy` (copy of the original table) so no data is lost; grant the
  starter items; Meta.StarterGiven = true. Migration steps are ordered, pure and never edited after release.
- A profile with `Schema > CURRENT_SCHEMA` is REFUSED: outcome "failed" (never overwritten).
- ProfileCore (pure, unit-testable in Edit): `CURRENT_SCHEMA`, `NewData(now)`, `Migrate(data) -> data, err`,
  `Reconcile(data)` (adds missing fields from a fresh template copy, never removes), `Claim(record, ctx) -> newRecord?,
  outcome` (ctx = { JobId, Token, Now, LeaseSeconds = 90 }; outcome "claimed" | "locked" | "newer"; a lease is live when
  ExpiresAt > Now and JobId ~= ctx.JobId), `Save(record, ctx, data, release) -> newRecord?, outcome` ("saved" |
  "released" | "lost" when the record's lease token is not ctx.Token).
- StoreAdapter: `Open(name) -> store` with `store.Kind = "datastore" | "memory"`, `store:Update(key, transform,
  userIds) -> ok, result|err` (UpdateAsync with pcall, 3 tries, backoff 1/2/4 s + jitter, no retry on permanent
  errors), `store:Read(key)` (uncached GetAsync for tests). In Studio, or when GetDataStore fails, Open returns a
  memory store that lives for the server's lifetime (shared per name) and emulates UpdateAsync (transform(old,
  keyInfo), nil = cancel; keyInfo:GetUserIds(), :GetMetadata()). Also `StoreAdapter.NewMemory()` for tests.
- DataService (Priority 5): `ProfileReady: Signal(player, profile)`, `ProfileChanged: Signal(player, profile)`,
  `GetProfile(player)`, `WaitForProfile(player, timeout = 30)`, `Update(player, fn) -> bool` (fn(data) must not yield;
  marks dirty; fires ProfileChanged), `SaveNow(player) -> bool`. profile = `{ Player, Data, State = "ready" | "failed",
  SaveMode = "datastore" | "studio" | "off" }`.
  - Load: up to 6 claim attempts over about 7.5 s. claimed → ready (SaveMode "datastore", or "studio" with the memory
    store). locked after all attempts → live: Kick("Your profile is still saving on another server. Please rejoin in a
    moment."); Studio memory store: report outcome "locked" (tests). newer / errors → State "failed", SaveMode "off":
    session-only defaults, NO save path, toast "YOUR LOCKER COULD NOT LOAD - CHANGES WON'T SAVE THIS VISIT".
  - Studio memory store: toast once "STUDIO TEST: SAVING IS OFF UNTIL THE PLACE IS PUBLISHED".
  - Player attribute `PR_SaveMode` = SaveMode. If the player left while loading, release the lease at once.
  - Autosave: every 30 s per profile (lease 90 s), staggered by a random 0–10 s offset per player, renews the lease;
    skips SaveMode "off". Save result "lost" → stop saving (SaveMode "off"), toast, live: Kick.
  - PlayerRemoving: save with release immediately (no yield before it). BindToClose: all saves in parallel with
    release, wait up to 25 s; in Studio do not hold BindToClose open.
- Studio-only dev hooks (only when `RunService:IsStudio()`), BindableFunctions in `ServerStorage.PR_DevHooks`:
  `Data_Inspect(userId) -> JSON string { data, saveMode, record }`, `Data_Rejoin(userId) -> outcome` (save+release,
  drop the profile, load again, fire ProfileReady again), `Data_SeedRecord(userId, json) -> bool` (writes a raw record
  into the memory store), `Data_ForeignLease(userId) -> bool` (sets a live lease from another JobId on the stored record).

## 43. CosmeticService — Services.CosmeticService, Priority 52 (COSMETIC-SERVER owns)
- On `DataService.ProfileReady`: for every category, equipped = data.Cosmetics.Equipped[cat] if it exists, belongs to
  the category and is owned; else the category default (and fix the data). Set `Cos_<cat>` = id and, for the six render
  categories, `renderAttr` = item.visual.key. Then `PR_ProfileReady = true` and LockerSync.
- Owned(player, id) = IsDefault(id) or data.Cosmetics.Owned[id] == true. Never trust the client.
- Remote handlers per section 40; every handler validates types first and never errors on junk input.
- `CosmeticService:Grant(player, id, source) -> bool` for later phases (Shop, Battle Pass): adds to Owned via
  DataService:Update, LockerSync. Not reachable from any remote.
- Emote: on RequestEmote, FireAllClients CosmeticFx("Emote", { userId, key = equipped Emote visual.key }).
- Elim FX: on `PlayerService.Died(victim, killer)`: position = victim HumanoidRootPart position (skip if missing);
  key = killer's equipped ElimEffect visual.key when killer ~= nil and killer ~= victim, else "Poof";
  FireAllClients CosmeticFx("Elim", { x, y, z, key, killerId }).
- Studio-only dev hooks in ServerStorage.PR_DevHooks: `Cos_Grant(userId, id) -> bool`, `Cos_GrantAll(userId) -> count`,
  `Cos_TestFx(userId, kind, key)` (kind "Elim": FireAllClients at that player's position; "Victory": MatchEvent
  FireClient(player, "YouPlaced", { placement = 1, total = 1, eliminations = 0, survived = 60, victory = true })).
- Cosmetics never change gameplay: no edits to CombatService, BuildService stats, Humanoid, HRP size or loot.

## 44. Art — Palettes, SpriteForge, Sprites.CosmeticArt, UI.PixelFx, CharacterSpriteController (ART owns)
- Palettes: add Characters Ocean and Void; WallSkins (4 new per material, the SAME slot letters as that material's
  Default: Wood O A B L S G N X, Brick O R r h k M X, Metal O M H K S V Y Z X; O stays the outline colour);
  `Palettes.ItemSkins = { Blaster = { [key] = { M, K, G } }, Pickaxe = { [key] = { H, M } } }` (ramps). Skins never
  touch slot R (weapon rarity trim stays readable). In-field rule (C5): no skin may out-contrast the Default against
  the grass map (no near-white bodies, no neon fills on characters).
- `SpriteForge.BuildItem(itemId, rarity, skinKey?)`: Weapon kinds use ItemSkins.Blaster[skinKey], Pickaxe uses
  ItemSkins.Pickaxe[skinKey]; unknown/nil skin = no override; cache key includes the skin. 2-argument calls unchanged.
- `Sprites.CosmeticArt` (ModuleScript, pure, shared): data tables Emotes, ElimEffects, VictoryEffects, Banners, Icons
  (keys in section 39) and builders returning sprite sets:
  `BuildIcon(key) -> 12x12 set` (Initial = a plain coloured square; the UI overlays the letter);
  `BuildBanner(key, w, h) -> set` (anims.default; Aurora has 4 frames);
  `BuildEffectIcon(kind "Emote" | "Elim" | "Victory", key) -> 16x16 set` (for locker cards).
- PixelFx spec (data, in CosmeticArt): `{ duration, bursts = { { t, count, shape = "square" | "heart" | "star" |
  "coin" | "note" | "bolt", size = { min, max } (effect px), colors = { Color3 }, speed = { min, max } (px/s),
  angle = { min, max } (deg), gravity (px/s²), life = { min, max }, from = "center" | "top" | "ring", inward = bool } },
  flash = { t, color, size, life }? }`. Particle counts ≤ 40 per effect. Elim effects ≤ 0.9 s; victory effects loop.
  Emote spec: `{ duration (2–3 s), steps = { { t, dy (sprite px, up positive), flip } }, bursts = <PixelFx bursts> }`.
  Wave = a small hand icon beside the head moving left/right + "HI!" pixel bubble; Hop = 3 hops of 3 px; Spin = flip
  toggles every 0.1 s + rising stars; Groove = bob + flip on the beat + notes; PixelParty = Groove + falling confetti.
- `UI.PixelFx` (client ModuleScript in PixelRoyaleClient.UI): positions snap to whole effect pixels and update at 30 Hz
  (stepped, retro), particles are pooled Frames, one shared Heartbeat updater, everything cleaned on Stop/end:
  `PixelFx.Play(parent: GuiObject, spec, opts) -> handle` (opts: pixel = screen px per effect px (default 3),
  loop, origin (UDim2, default centre), zIndex), `PixelFx.PlayWorld(position: Vector3, spec, opts) -> handle`
  (client-only BillboardGui in workspace folder "PR_ClientFX", effect pixel = GameConfig.PixelSize studs, LightInfluence
  0, AlwaysOnTop false, destroys itself), `PixelFx.PlayEmote(target, emoteKey, opts) -> handle` (target = { frame =
  the sprite GuiObject, heightPx = 32, setFlip = function(bool), particleParent = GuiObject }; restores position and
  flip on Stop). `handle:Stop()`, `handle.Finished` (Signal).
- CharacterSpriteController: held weapon/pickaxe icons use that player's `BlasterSkin` / `PickaxeSkin` attributes
  (rebuild on change); `:PlayEmote(player, emoteKey)` / `:StopEmote(player)` via PixelFx.PlayEmote; an emote stops when
  the character moves (HRP horizontal speed > 2 studs/s), dies or respawns.

## 45. Locker UI — UI.LockerScreen, Controllers.CosmeticController, UI.LobbyScreen, UI.UIKit, UI.Theme (LOCKER owns)
- CosmeticController (client, Priority 45): waits for `PR_ProfileReady`, InvokeServer RequestLockerData (pcall, 3 tries
  1.5 s apart), listens to LockerSync. API: `GetState()`, `Changed: Signal(state)`, `IsOwned(id)`, `GetEquipped(cat)`,
  `IsFavorite(id)`, `Equip(cat, id)` (marks pending; a pending equip that gets no LockerSync in 3 s shows a toast),
  `SetFavorite(id, on)`.
- LobbyScreen: the LOCKER tab opens the locker (its SOON tag removed); PLAY returns. While the locker is open the PLAY
  content, logo, hero, news and party panels hide; the background art, top bar and nav stay. SHOP, BATTLE PASS, QUESTS
  and CAREER keep SOON. Player card: the equipped ProfileIcon replaces the initial box (Initial icon = coloured square +
  the letter) and the equipped Banner fills the card background (dim enough that text stays readable).
- LockerScreen (mounted by LobbyScreen into a host frame under the nav):
  - Header: "LOCKER", owned count "OWNED 12 / 64", save badge: datastore "SAVED" (green), studio "STUDIO TEST - NOT
    SAVED" (orange), off "NOT SAVING THIS VISIT" (red).
  - Category rail: ALL + the 11 categories (label + count owned/total).
  - Toolbar: search TextBox (placeholder "SEARCH", max 24 characters, filters by name, case-insensitive, live), rarity
    filter (ALL + 6 rarity toggles in rarity colours, multi-select), OWNED toggle, FAVORITES toggle (star). An empty
    result shows "NO ITEMS MATCH".
  - Grid (ScrollingFrame): cards use UIKit.RarityFrame; pixel preview at an integer scale (nearest), name, rarity strip,
    EQUIPPED ribbon, star if favourite, unowned = dimmed + pixel lock icon. Card icons: PlayerSkin idle frame,
    blaster = BuildItem("BurstBlaster", "Common", key), pickaxe = BuildItem("Pickaxe", "Common", key), walls =
    BuildWallFace(material, key, "intact"), others = CosmeticArt.BuildEffectIcon / BuildIcon / BuildBanner.
  - Preview panel (animated): skins walk cycle, flipping every 2 s; blasters: the five blasters in the skin, one
    enlarged in turn every 1.5 s; pickaxe: 3-step swing; walls: face + cap cycling intact → dmg1 → dmg2 every 1 s;
    emote: hero sprite playing it via PixelFx.PlayEmote (repeats every 3.5 s); elim: a grey dummy that pops with the
    effect every 2 s; banner: large banner with the player's icon and name; icon: large; victory: a gold "#1" plate
    with the effect looping. Under it: name, rarity strip, description, "HOW TO GET: <SourceText>" for unowned,
    EQUIP button (EQUIP / EQUIPPED (disabled) / LOCKED (disabled) / EQUIPPING...), FAVORITE toggle (★ / ☆ text-free
    pixel star + label).
  - Gamepad: rail, toolbar and cards are Selectable with the gold selection image; LB/RB change category.
  - Phone (Touch and short side < 520): categories as a horizontal scrolling chip row; rarity filter = one cycling
    button "RARITY: ALL"; grid left about 58 %, preview right; tap targets ≥ 44 px; text per section 38a.
  - Equip from the locker updates the lobby hero immediately (SkinId) — no extra code if the attribute is set.

## 46. Presentation — Controllers.CosmeticFxController, UI.EndScreen, UI.HUDScreen, UI.Hotbar, UI.PartyPanel, Config.Keybinds (FX owns)
- CosmeticFxController (client, Priority 47): CosmeticFx "Elim" → PixelFx.PlayWorld(Vector3(x, y, z),
  CosmeticArt.ElimEffects[key]); "Emote" → CharacterSpriteController:PlayEmote(player, key). Emote input while the
  local player is Alive: B key and gamepad ButtonR3 (add Keybinds.Emote = { B, ButtonR3 }; DPadUp is already ZoomIn), ignored while a TextBox has focus; sends
  RequestEmote. `CosmeticFxController:RequestEmote()` for the touch button.
- HUDScreen: touch layout only, an EMOTE button 120x44 (≥ 44 px) at the left under the player panel, inside the gap
  above the materials panel; hidden when not Touch.
- Hotbar: weapon icons use the local player's BlasterSkin, the pickaxe uses PickaxeSkin (rebuild on attribute change).
  Floor loot keeps the default look (LootSpriteController unchanged).
- EndScreen: on victory, PixelFx.Play(the result panel area, CosmeticArt.VictoryEffects[equipped key], { loop = true })
  until the panel hides (replaces or sits behind the existing Celebrate sparkles; no leak). The equipped Banner
  pattern fills the result banner strip behind its text.
- PartyPanel: party and friend rows show that player's ProfileIcon (Cos_ProfileIcon attribute when they are in this
  server; Initial otherwise).

## 47. Phase 6 ownership, protocol and acceptance
| Agent | Owns (exclusive) |
|---|---|
| DATA | ServerScriptService.PixelRoyale.Data (Folder: ProfileCore, StoreAdapter), Services.DataService |
| COSMETIC-SERVER | Services.CosmeticService |
| ART | Sprites.Palettes, Sprites.SpriteForge, Sprites.CosmeticArt (new), UI.PixelFx (new), Controllers.CharacterSpriteController |
| LOCKER | UI.LockerScreen (new), Controllers.CosmeticController (new), UI.LobbyScreen, UI.UIKit, UI.Theme |
| FX | Controllers.CosmeticFxController (new), UI.EndScreen, UI.HUDScreen, UI.Hotbar, UI.PartyPanel, Config.Keybinds |
Read-only for everyone: Config.CosmeticConfig, Net, Constants and every other file.
- Build wave: EDIT MODE ONLY (several agents share one Studio). Do not start Play. Compile-check every edited module
  with a fresh `:Clone()` parented next to the original + `pcall(require, clone)` + Destroy. Unit-test pure code by
  requiring clones in Edit.
- Ready marker: when a module compiles and its own tests pass, set the attribute `P6Ready = true` on that ModuleScript.
  Agents that depend on another agent's module code against this contract and, before reporting, check the marker
  (poll up to 10 minutes) and re-check their integration points against the real API.
- Acceptance (QA, in Play): T6.1 equip updates SkinId, hero, world sprite, held items, walls built afterwards;
  T6.2 unowned/unknown/junk equips rejected with a toast, no server errors; T6.3 Data_Rejoin restores owned, equipped
  and favourites (memory store; real DataStore needs a published place); T6.4 HRP size, WalkSpeed, wall Size/HP/
  CanCollide identical across skins; T6.5 Data_ForeignLease + Data_Rejoin → "locked", foreign record untouched,
  ProfileCore contention test; T6.6 schema 0 record migrates without loss, newer schema refused and never saved;
  T6.7 locker: ALL + 11 categories, search, rarity, owned and favourite filters, favourites persist, owned/locked/
  equipped indicators, every preview type animates, equip states, desktop + phone + gamepad; T6.8 emote plays and
  cancels on move, elim effect (Cos_TestFx), victory effect (Cos_TestFx Victory), banner and icon on the lobby card,
  end screen and party rows, blaster/pickaxe skins in hand and hotbar; no GuiObject leak after opening the locker 5×.

---

# PHASE 7 — Currency, item shop, purchases

Brief §6–7. Hard rules: the server decides balances, ownership, prices and claims; nothing the client sends is trusted.
No random items for sale. No fake discounts, timers or purchase confirmations. No invented product ids. Every button works
or says honestly why it cannot. Since Phase 6 another session added: sprint/slide (MovementService / MovementController),
redrawn skins (Sprites.SkinArt), UI.SettingsPanel and the owner-only UNLOCK EVERYTHING switch (OwnerAccess,
CosmeticService). Keep all of it working.

## 48. Config.EconomyConfig (WRITTEN BY THE ORCHESTRATOR, read-only)
Currencies, match coin formula `MatchCoins(result, vip) -> total, lines`, free gifts `Claims`, limits. Coins are earned only,
never sold. Gem prices, packs and gifts are multiples of 50.

## 49. Config.ShopConfig (WRITTEN BY THE ORCHESTRATOR, read-only; checked: Validate() empty, 400-day sweep)
`Rotation(now)`, `SectionOf(id, rotation)`, `NextSale(id, now)`, `PriceOf(id)`, `GetBundle`, `BundleQuote(bundleId, ownedSet)`,
`GetPack(key)`, `PackForProduct(productId)`, `ReasonText`, `Groups`, `Vip`, `Packs`, `Bundles`. All pack/pass ids are 0 until the
user creates them: 0 = COMING SOON, never prompted.

## 50. Net and Constants (DONE by the orchestrator)
Constants.EconomyAttr = { Coins="Coins", Gems="Gems", Vip="PR_Vip" } (Player attributes, display only).
Functions (client invokes, server answers a table, never errors to the client):
- `RequestShopData()` -> ShopState
- `RequestShopBuy(kind, id, currency, expectedPrice)` kind "item"|"bundle"; currency "Coins"|"Gems" ->
  { ok=true, granted={itemIds}, spent=n, currency=c, state=ShopState } or { ok=false, reason=CODE, state=ShopState? }
- `RequestShopClaim(kind)` "Daily"|"Weekly"|"Welcome" -> { ok=true, currency, amount, state } or { ok=false, reason, state? }
- `RequestRobuxPrompt(kind, key)` "pack"|"pass" -> { ok=true } (Roblox prompt opened) or { ok=false, reason }
Events server -> client:
- `ShopSync(state)` after a rotation change, a receipt, a pass change, an owner grant
- `WalletEvent(kind, payload)`: "MatchReward" { coins, lines={{label,coins}}, vip=bool }; "GemsBought" { gems, packKey }
  (only after the purchase is saved)
Event client -> server: `RequestOwnerWallet()` (owner tool, no arguments).
Reason codes are the keys of ShopConfig.ReasonText.

ShopState = {
  ok = true, now = shop clock (unix s) when sent, key = rotation.key,
  season = { index, name }, featured = {ids}, daily = {ids}, seasonal = {ids}, bundles = {bundleIds},
  endsAt = { daily, weekly, season },            -- unix s on the same clock as `now`
  owned = { ids },                               -- REALLY owned ids that the shop sells (ignores the owner's UNLOCK EVERYTHING)
  wallet = { Coins = n, Gems = n },
  claims = { Daily = { ready, nextAt, amount, currency }, Weekly = {..}, Welcome = { ready, claimed, amount, currency } },
  vip = { owned = bool, known = bool, onSale = bool, passId = n },
  packs = { { key, productId, onSale } },        -- onSale = productId > 0
  history = { newest first, at most 20: { t, k, id, c, a, b } },  -- k "buy"|"bundle"|"claim"|"robux"|"owner"; a signed amount; b balance after
  saveMode = "datastore"|"studio"|"off",
}
or { ok = false, reason = "LOADING"|"DATA_OFF"|"RATE" }.

## 51. Economy core — Data.WalletCore (new), Data.ProfileCore, Services.DataService, Services.CurrencyService (54), Services.MatchService (ECONOMY owns)
WalletCore: pure functions on profile data, no yields, no services, safe to require as a clone in Edit. It is the ONLY code that
changes balances.
```
data.Wallet = { Coins=0, GemsPaid=0, GemsFree=0, CoinsEarned=0, Receipts={purchaseIds, oldest first}, Purchases={{t,key,gems,robux,id}}, History={{t,k,id,c,a,b,p?}} }
data.Claims = { DailyDay=0, WeeklyWeek=0, Welcome=false }
Ensure(data) -> wallet            -- adds missing fields, repairs broken numbers (non-number, NaN, inf, negative -> 0; fractions floored). Never removes fields.
Balance(data, currency) -> n      -- Gems = GemsPaid + GemsFree; unknown currency 0
Grant(data, currency, amount, opts) -> ok, reason   -- opts { kind, id, now, paid?, history? (default true) }
Spend(data, currency, amount, opts) -> ok, reason, paidUsed   -- free gems first, then paid
BuyItem(data, itemId, currency, price, now) -> ok, reason       -- "OWNED" | "NOT_ENOUGH_COINS" | "NOT_ENOUGH_GEMS" | "BAD_REQUEST"
BuyBundle(data, bundleId, itemIds, currency, price, now) -> ok, reason
CanClaim(data, kind, now) -> ready, nextAt
Claim(data, kind, currency, amount, now) -> ok, reason          -- day/week must be GREATER than the stored one
ApplyReceipt(data, purchaseId, packKey, gems, robux, now) -> "applied" | "duplicate" | "bad"
RecentHistory(data, n) -> newest first copies
```
- Amounts must be whole, finite, > 0; check everything BEFORE changing anything, so a refused call leaves data untouched.
- BuyItem / BuyBundle take the currency and set `Cosmetics.Owned[id] = true` in the same call: both happen or neither.
- ApplyReceipt records PurchaseId, the purchase log entry, the history entry and the gems together. Receipts keep the newest
  EconomyConfig.ReceiptsMax, Purchases PurchasesMax, History HistoryMax. Coins and free gems stop at MaxBalance; paid gems are
  always granted in full. Paid gems are `Grant(..., { paid = true })`.
- ProfileCore: `NewData` and `Reconcile` call WalletCore.Ensure. CURRENT_SCHEMA stays 1 (fields are additive). A migrated schema-0
  `coins` value stays in Legacy and is not converted. Existing T1–T7 data tests must still pass.
- DataService: no behaviour change except a Studio-only dev hook `Data_FailSaves(on)`: while on, `_write` returns "error" without
  touching the store (releases excepted). Never active outside Studio.
- CurrencyService (Priority 54): on ProfileReady and ProfileChanged sets Player attributes Coins and Gems from WalletCore.Balance
  when profile.State == "ready", nil otherwise. `GrantCurrency(player, currency, amount, kind, id) -> bool` (server only, ready
  profiles only). Connects MatchService.PlayerFinished(player, result): EconomyConfig.MatchCoins(result, ShopService:IsVip(player))
  -> Grant with history=false, then WalletEvent "MatchReward" to that player (also when the total is 0). No ready profile: no grant, no event.
  `RequestOwnerWallet`: OwnerAccess.IsOwner re-checked on every request, RateLimiter(0.5, 2), zero arguments, grants
  EconomyConfig.OwnerGrant (gems as free gems, kind "owner", id "owner"), toasts, then ShopService:SyncPlayer(player) if present.
  Non-owners are ignored without a reply.
- AnalyticsService:LogEconomyEvent in pcall for match coins, outside Studio only; a failure never affects the grant.
- MatchService: `self.PlayerFinished = Signal.new()` in Init, fired exactly once per participant from `_sendYou` (where `notified`
  is set) with the same table that YouPlaced sends. No other change.
- Dev hooks (Studio only, ServerStorage.PR_DevHooks): `Eco_Grant(userId, currency, amount) -> bool`, `Eco_Set(userId, coins, gems) -> bool`
  (sets balances; gems as free), `Eco_MatchReward(userId, resultJson) -> total` (runs the same path as a real match).

## 52. Shop server — Services.ShopService (55), Services.ReceiptService (56), small edit in Services.CosmeticService (SHOP-SERVER owns)
ShopService
- Clock: `self:_now()` = os.time() + dev offset. Rotation always from ShopConfig.Rotation(self:_now()); never from the client.
- Buy checks in order: argument count and types (strings 1..64, expectedPrice whole number), RateLimiter(2, 4) -> RATE, profile
  exists -> LOADING, State ready -> DATA_OFF, item/bundle known -> UNKNOWN_ITEM, on sale now -> NOT_IN_SHOP, owned / nothing
  missing -> OWNED, server price == expectedPrice -> else PRICE_CHANGED (never charge a price the player did not see), then ONE
  DataService:Update that calls WalletCore.BuyItem / BuyBundle. Nothing yields between the checks and the write. Bundles use
  ShopConfig.BundleQuote with the REAL owned set and grant only the missing items.
- Ownership always from profile.Data.Cosmetics.Owned (plus defaults), never from the owner's UNLOCK EVERYTHING switch.
- After a purchase or claim: CosmeticService:SyncPlayer(player) (items only), then a background SaveNow, coalesced per player
  (one save 2 s after the last change). LogEconomyEvent (sink / source) in pcall outside Studio.
- `IsVip(player) -> bool`, `SyncPlayer(player)` (sends ShopSync), `BuildState(player)`.
- VIP pass: passId 0 -> { owned=false, known=true, onSale=false }. Otherwise UserOwnsGamePassAsync on ProfileReady, 3 tries with
  backoff; an error means known=false (never cached as "not owned") and is retried on the next RequestShopData after 30 s.
  PromptGamePassPurchaseFinished with wasPurchased and our passId sets owned=true, sets attribute PR_Vip, syncs.
- RequestRobuxPrompt: ready profile with SaveMode ~= "off", known key, id > 0 -> else NOT_ON_SALE / DATA_OFF / LOADING; VIP owned -> OWNED;
  then PromptProductPurchase / PromptGamePassPurchase on the server in pcall. Refuse here, never at receipt time.
- A 1 s loop compares the rotation key and sends ShopSync to every ready player when it changes.
- At Start: warn once per ShopConfig.Validate() problem; assert every pack has a key and gems.
- Dev hooks: `Shop_SetClock(offsetSeconds)`, `Shop_SetVip(userId, true|false|nil)` (nil = back to real), `Shop_State(userId) -> json`.
ReceiptService — the only receipt code in the game
- One catch-all `MarketplaceService:BindReceiptHandler(Enum.ReceiptType.DeveloperProduct, handler)` (current API; returns
  Enum.ReceiptDecision). If the bind call errors, fall back to the single `MarketplaceService.ProcessReceipt` assignment returning
  Enum.ProductPurchaseDecision. Both are thin adapters over `_process(userId, packKey, purchaseId, robux) -> bool`.
- `_process`: valid PurchaseId; not already in flight for this id; pack known; player in this server; DataService:WaitForProfile
  (60 s) and State ready; ONE Update with WalletCore.ApplyReceipt ("applied" or "duplicate" go on, "bad" stops);
  DataService:SaveNow must return true; only then true = Processed. Any other outcome = NotProcessedYet. A failed save leaves the
  receipt recorded in memory, so the retry saves again without granting again.
- WalletEvent "GemsBought" and ShopSync once per purchase, after the save (also when the save only succeeds on a retry).
- Unknown product: warn and NotProcessedYet. Never grant from PromptProductPurchaseFinished or a client remote.
- Dev hook: `Shop_FakeReceipt(userId, packKey, purchaseId, robux) -> "Processed" | "NotProcessedYet"` runs `_process`.
CosmeticService: add `CosmeticService:SyncPlayer(player)` (public wrapper of `_sync`) and change nothing else.

## 53. Shop art — Sprites.ShopArt (new, ART owns)
Same conventions as CosmeticArt (sprite sets, palette outline, buffers, memo, deterministic, pure at require).
`ShopArt.BuildIcon(key) -> set { key, width, height, anims = { default = {frames} }, fps = { default = n } }`:
Coin 16x16 (gold pixel coin with a P, 6-frame spin), Gem 16x16 (cyan-violet cut gem, 4-frame glint; clearly different from
CosmeticArt's purple Diamond icon), GemPackS / M / L / XL 32x32 (pouch, sack, crate, vault with visibly more gems each time),
GiftDaily / GiftWeekly / GiftWelcome 24x24 (wrapped boxes: gold with coin, violet with gem, red-gold with crown, 2-frame bob of the bow),
Vip 32x32 (crowned badge, 4-frame shine), History 16x16 (scroll), Bundle 24x24 (stacked boxes). Unknown keys return nil.
`ShopArt.Fx = { CoinBurst, GemBurst, Unlock }` in PixelFx spec format, each under 1 s, at most 24 particles.
Set keys are unique ("Shop_" prefix) so they never collide in SpriteRenderer's cache.

## 54. Shop client — Controllers.ShopController (46), UI.ShopScreen (SHOP-UI owns)
ShopController: GetState, GetStatus ("loading"|"ready"|"failed"), GetReason, Changed (Signal), IsOwned(id) (from ShopState.owned),
Now() (= state.now + elapsed GetServerTimeNow since it arrived), SecondsLeft("daily"|"weekly"|"season"), PriceText helpers,
Buy(kind, id, currency, expectedPrice) and Claim(kind) (yielding, one request at a time, return the server's answer and apply its
state), PromptRobux(kind, key), GetRobuxPrice(kind, key) -> "soon"|"loading"|"failed"|"price", number (client GetProductInfoAsync per
id > 0, PriceInRobux, cached, retried), Refresh(). Refreshes on PR_ProfileReady, on every shop open, and 1–3 s after a countdown
reaches zero. Follows ShopSync. Toasts use ShopConfig.ReasonText. Never changes a balance or ownership locally.
ShopScreen.new(parent, registry) -> obj: SetActive(bool), Focus(), Destroy(), Back(), OpenTab(tabId), SelectItem(itemId), field OnBack
(function or nil), field OnViewLocker (function(itemId) or nil). Same construction style, layout rules (§38a) and cleanup rules as LockerScreen.
- Tabs: TODAY, BUNDLES, COLLECTIONS, SEASON, GEMS, FREE, HISTORY. Desktop: left rail 220 px. Phone: BACK plus a scrolling chip row.
- Header: ITEM SHOP, coin and gem balance with the pixel icons, STUDIO TEST badge when saveMode is "studio", NOT SAVING badge when "off".
- TODAY: FEATURED row (2 large cards) and DAILY row (6 cards), one countdown line "NEW ITEMS IN 14:22:05".
  BUNDLES: 2 wide cards with all three items drawn, kind, countdown "NEW BUNDLES IN 5D 14H". COLLECTIONS: ShopConfig.Groups, every
  rotating item; on sale -> price, otherwise "BACK IN 2D" from ShopConfig.NextSale; group header shows owned / total.
  SEASON: season number, name, countdown, 4 cards, line "SEASON ITEMS CAN RETURN IN A LATER SEASON".
  GEMS: 4 pack cards (icon, gem amount, live Robux price or COMING SOON) and the VIP card with its perks.
  FREE: 3 gift cards (icon, what you get, CLAIM / "READY IN 9:12:44" / CLAIMED). HISTORY: list with date, what, signed amount, balance after.
- Cards: UIKit.RarityFrame, art, name, rarity strip, both prices with coin and gem icon, OWNED ribbon when owned.
- Detail panel (right, animated preview through LockerScreen.NewPreview §55): name, rarity, category, description, "LEAVES THE SHOP IN ...",
  two buy buttons (coins / gems) that show the price; grey with "NEED 120 MORE" when the balance is short (pressing the gem one then opens the GEMS
  tab). Owned: one button VIEW IN LOCKER (OnViewLocker). Not on sale: disabled "BACK IN 2D".
- Every coin or gem purchase asks first: confirm dialog with art, name, price, "YOU HAVE 1,250", "AFTER 650", BUY and CANCEL. BUY is disabled
  while the request runs. CANCEL is the default gamepad selection. Success: PixelFx ShopArt.Fx.Unlock, toast "FOREST RANGER UNLOCKED" only after the
  server says ok, and an EQUIP NOW button (CosmeticController:Equip).
- Bundles list their items, which you own already, the bundle price and "BOUGHT ONE BY ONE: 2,200". Do not write SALE, % OFF or limited-time wording.
- Robux buttons show the live price with the text ROBUX; "soon" -> disabled COMING SOON; "failed" -> "PRICE UNAVAILABLE" and no prompt.
- Countdowns update once per second only while visible. No client clock: always ShopController:Now().
- Gamepad: LB / RB tabs, cards selectable, ButtonB closes the dialog, then goes back. Phone: tap targets >= 44 px, text per §38a.
- Studio-only dev events in PlayerGui.PR_DevClient: ShopTab(tabId), ShopSelect(id), ShopBuy(currency) (same as the buy button: opens the
  dialog), ShopConfirm(), ShopCancel(), ShopClaim(kind).

## 55. Lobby, locker, end screen, settings, news — UI.LobbyScreen, UI.LockerScreen, UI.EndScreen, UI.SettingsPanel, Config.NewsConfig (LOBBY owns)
- LobbyScreen: the SHOP tab opens ShopScreen in its own host, with the same geometry and behaviour as the locker host (other lobby parts
  hidden and paused, phone chrome hidden, ButtonB and Back return to PLAY, SetActive follows visibility). LOCKER, SHOP and PLAY switch directly
  between each other. Remove SOON from SHOP only. The lobby still works when ShopScreen fails to load (toast, as today).
- Coins and Gems chips: animated ShopArt Coin / Gem icon plus the number ("1,250"; from 1,000,000 "1.25M"; "--" while the attribute is nil), short gold
  count-up and a small bounce when the value rises. Fits in the chip at desktop and phone sizes. Fallback to today's text if ShopArt is missing.
- LockerScreen: export `LockerScreen.NewPreview(stage, cosmeticController) -> { Show(item), Clear(), Destroy() }` and
  `LockerScreen.MountCardArt(parent, item, w, h)` built on the existing PREVIEW functions (no copies; locker behaviour unchanged). For an
  unowned item with source Shop or Event the LOCKED button becomes VIEW IN SHOP and calls `self.OnOpenShop(itemId)`.
- LobbyScreen wires ShopScreen.OnBack, ShopScreen.OnViewLocker (locker + SelectItem) and LockerScreen.OnOpenShop (shop + SelectItem).
  OpenLobbyTab("SHOP") works.
- EndScreen: fourth row PIXEL COINS "+85" from WalletEvent "MatchReward" with a small line of its parts ("SURVIVAL 30  TOP 25% 40"). The event
  can arrive before or after YouPlaced; show the row only for the current match, hide it when no event comes. Buttons move down; nothing overlaps on
  desktop or phone.
- SettingsPanel: below UNLOCK EVERYTHING an owner-only button "+10,000 COINS AND 1,000 GEMS" firing RequestOwnerWallet (amounts from
  EconomyConfig.OwnerGrant). It waits for the Coins attribute to change or 3 s.
- NewsConfig: season card says the item shop is open; the battle pass is still coming later. No dates, no prices.

## 56. Phase 7 ownership, protocol and acceptance
One owner per script (headings of §51–55). Build wave: Edit mode only, never start Play, never call save_place, never edit another owner's
script. Read the whole script before editing it and keep changes small. Test with fresh clones (the Edit require cache is stale) and
Destroy them. When finished set the attribute P7Ready = true on each script you own.
Acceptance (QA in Play, Studio memory store):
| Id | Test |
|---|---|
| T7.1 | Coin purchase deducts exactly the shown price once; balance never negative; double click buys once |
| T7.2 | Gem purchase likewise; free gems are used before paid gems |
| T7.3 | Fake receipt grants exactly once, "Processed" only after the save |
| T7.4 | Same PurchaseId again: "Processed", nothing new granted; two at the same time grant once |
| T7.5 | Data_FailSaves on: "NotProcessedYet"; off and retried: "Processed" with a single grant |
| T7.6 | No random items sold; coins cannot be bought by any path |
| T7.7 | Ids of 0 show COMING SOON and cannot be prompted; no hard-coded Robux price anywhere |
| T7.8 | Balance, items, claims, history and receipts survive Data_Rejoin |
| T7.9 | Wrong price, off-sale, unknown, owned, NaN, negative, missing or extra arguments: refused, data unchanged |
| T7.10 | Rotation: Shop_SetClock over day, week and season boundaries changes offers and open shops by themselves; countdowns match |
| T7.11 | Claims: once per day / week / ever; moving the clock back does not allow another claim |
| T7.12 | Match reward: real match pays MatchCoins once, end screen shows the same number, a failed profile pays nothing |
| T7.13 | Failed profile: shop says why and sells nothing; no Robux prompt |
| T7.14 | Owner's UNLOCK EVERYTHING does not mark shop items as owned and does not block buying |
| T7.15 | UI at 1736x764, 1280x720 and iPhone 17 Pro: nothing overlaps or is cut, tap targets and text sizes per §38a, no instance growth over 5 opens |
Carried over from Phase 6: HRP size, WalkSpeed and wall stats measured on Crimson, Gold and one brick and one metal skin; walking cancels an emote.

## 57. Shop layout v2 (replaces the look in §54; behaviour, API and dev events of §54 stay)
Reason: in Play the first version looked unfinished next to the locker: no panels (lobby clouds behind the text), cards using half the
width, letters C / G instead of the coin and gem icons, an empty detail column. The shop must look like a sibling of LockerScreen:
reuse its panel, rail, card, badge and preview styling (read LockerScreen first and copy its measures).
Common
- Item, bundle and set names in capitals, as in the locker. All numbers with commas. Rarity colours exactly as in the locker (Mythic is pink).
- A price is always icon + number (ShopArt Coin / Gem), never the word COINS or GEMS alone: `(coin) 900   (gem) 300`.
- Every button lies fully inside its card or panel with at least 8 px of margin. No blank gaps between text blocks: stack with a
  UIListLayout and 6-10 px padding.
Desktop (logical px; host width is about 1704 at 1736x764 and about 1476 at 1280x720, compute everything from the real width)
- Header bar like the locker's: title ITEM SHOP left, the countdown of the open tab next to it, STUDIO TEST badge right with the locker's
  size and text. No BACK button (the lobby tabs are right above) and no second wallet (the chips are right above).
- Left rail with the locker's width and button height, selected tab gold with dark text. FREE carries a small red "!" while a gift is ready.
- Content panel and detail panel (about 300 wide) with the locker's solid background and gold border. On GEMS, FREE and HISTORY there is no
  detail panel and the content uses the full width.
- TODAY, complete without scrolling at 1736x764: FEATURED = 2 wide cards sharing the full width, art left (about 180 px), right of it name,
  rarity, category and prices. DAILY = 6 cards in one row sharing the width (3 x 2 below 900 px of inner width).
- BUNDLES: 2 cards sharing the width: three art cells with the item name under each and an OWNED tag on owned ones, then name, kind,
  description, "BOUGHT ONE BY ONE" with struck-out-free plain numbers, bundle price. No bullet list. No scrolling at 1736x764.
- COLLECTIONS: the small DAILY card, as many per row as fit (min 150 px). SEASON: 4 cards sharing the width.
- GEMS: 4 pack cards sharing the width (art at 4x), "1,200" with gem icon, name, button 48 high. Under it one full-width VIP card: badge left,
  perks in the middle (one line each, no "+ +"), button right. All without scrolling.
- FREE: 3 gift cards sharing the width, art at 5x, amount with icon, button 48 high.
- HISTORY: rows of 44 px with alternating background, date on one line, name, signed amount with icon (green for plus), balance after. Empty:
  "NOTHING YET - CLAIM YOUR FREE GIFTS".
- Opening TODAY, BUNDLES, COLLECTIONS or SEASON selects its first entry, so the detail panel is never empty.
- Detail panel: square animated preview stage, name, rarity strip, category, description (TextSize 16, not the locker's large size), "LEAVES THE SHOP IN ...",
  buy buttons at the bottom (52 high, coin button gold with dark text, gem button blue, icon + number; short balance: grey, "NEED 650 MORE").
- Confirm dialog: art, name, then three rows PRICE / YOU HAVE / AFTER with labels left and icon + number right, BUY and CANCEL inside the frame.
  Switching the lobby tab or the shop tab closes it.
Phone: same content rules; keep BACK, the chip row, the wallet in the header (with icons) and the fixed buy bar; panels with the same background and
border; all text and tap sizes per §38a.
Also: the lobby tab BATTLE PASS needs at least 6 px of air left and right (shorten to PASS when narrower) and SOON tags never wrap; the locker's
detail panel shows VIEW IN SHOP and FAVORITE completely without scrolling at 1736x764 (smaller description text).

## 58. Phase 7 as built (deviations and additions)
- Place: since 2026-12-15 the game is the Roblox place "pixel royale". EditableImage was refused there until the owner turned on Mesh / Image
  APIs on 2026-12-22 (Creator Dashboard, Game details > API services). While it is off, SpriteRenderer notes the first refusal, prints one clear line, stops trying and draws Frame mosaics (slow: about 15,600 frames on the shop).
- Text measuring in ShopScreen and LobbyScreen uses Enum.Font.Arcade (TextService refuses a FontFace) and, on phone, the real drawn size
  (TextSize x UIScale). A one-em estimate was used before and was wrong by about 40 %.
- Price icons in the shop are still pictures; only the currency chips, pack, gift and VIP art animate.
- Desktop: no BACK button and no second wallet in the shop header; lobby tabs up to 140 px wide; label size 16 down to 12 px, never scaled, never wrapped.
- Phone: FREE shows 3 gifts and GEMS 4 packs in one row without scrolling; the bundle detail panel shows art and buy buttons only (the prices are on the card).
- Anything the detail panel creates must go into DetailTrove (or BundleTrove for the stage). Leaving it out shows the previous item's text.
- COLLECTIONS lists only items the shop sells; a tab opens with its first card selected.

---

# PHASE 8 — Progression, battle pass, quests, Robux products (sections 59–69)

studio_id for Phase 8: `ed2c9994-f241-4c5e-9d22-0f9c2a5a5b75`. Root paths: RS = ReplicatedStorage.PixelRoyale, SSS =
ServerScriptService.PixelRoyale, CL = StarterPlayer.StarterPlayerScripts.PixelRoyaleClient.

## 59. Decisions
- All progression is cosmetic. Nothing here changes damage, speed, health, loot or walls.
- Two XP totals from the same play: **account XP** (level, never boosted) and **battle pass XP** (boosted by the BATTLE BOOST pass and doubled for
  everyone in the final week). Only account levels, weekly quests and achievements give chests, so no Robux reaches a random reward.
- Quests, levels and achievements pay automatically. Battle pass tiers are claimed by hand (one, or CLAIM ALL); whatever is left is granted by
  itself the first time the player loads in after the season ended.
- The premium track is owned per season: `Progress.Pass["1"].Premium`. It can be bought with gems or with a Robux product.
- Every Robux product goes through WalletCore.ApplyReceipt: PurchaseId, log entry and grant in one profile update, acknowledged after the save.
- Limited bundles have fixed UTC sale windows (ShopConfig.Window). Late receipts are honoured.

## 60. Shared config (WRITTEN BY THE ORCHESTRATOR, read-only)
CosmeticConfig (126 items, new sources Limited / Pack / Vip / Builder / Level / Achievement / Chest), ShopConfig (Passes, Products, GetProduct,
ProductId, ProductForId, Window, InWindow, GetPass, PassForId), EconomyConfig (Claims.*.pass, DoublePercent, MatchCoins(result, perks)),
ProgressConfig, BattlePassConfig, Net, Constants.ProgressAttr, SSS.StatBus and its Report calls, DataService.BeforeRelease.

## 61. Profile data (added by ProgressCore.Ensure, additive, schema stays 1)
```
data.Progress = {
  Level = 1, XP = 0,                          -- XP inside the level
  Stats = { [statId] = n }, Records = { BestPlacement = 0, MostEliminations = 0, LongestSurvival = 0 },
  Quests = { Day = 0, Daily = { [questId] = { base = n, done = bool } }, DailyBonus = false,
             Week = 0, Weekly = { [questId] = { base = n, done = bool } }, WeeklyBonus = false },
  Ach = { [achId] = highestStepPaid },
  Chests = { Pixel = 0, Royal = 0 },
  FirstMatchDay = 0,
  Pass = { ["1"] = { XP = 0, Premium = false, Free = { ["1"] = true }, Prem = { ["1"] = true }, BonusPaid = 0, Settled = false, Stats = { [statId] = n } } },
}
data.PassGifts = { [passKey] = true }          -- one-time gems of a game pass already given
```
Quest progress = Stats[stat] - base (base = the lifetime value when the card came up), so a quest needs no counter of its own. String keys only.

## 62. SSS.Data.ProgressCore (new, pure like WalletCore; CORE owns)
Requires ProgressConfig, BattlePassConfig, CosmeticConfig, EconomyConfig, WalletCore (WalletCore must not require ProgressCore). Never yields, no services
except ReplicatedStorage to find the configs. `now` is always passed in. Every function tolerates missing or broken stored values (Ensure repairs: numbers
finite, >= 0, whole; tables where tables belong) and never removes unknown fields.
- `Ensure(data, now) -> progress`. Also rolls the quest boards: when Day ~= today's board day, or a card of today's board is missing, build the Daily map for
  today's ids with base = current stat (a card that is already there for the same day keeps its base and done). Same for Week.
- `ApplyReward(data, reward, ctx) -> granted` where ctx = { kind = historyKind, id = text, now = n }. item: Cosmetics.Owned[id] = true (already owned ->
  coins from ProgressConfig.DuplicateCoins[rarity] or 100 when the rarity is not listed; granted.duplicate = true, granted.coins = n); coins / gems:
  WalletCore.Grant (free gems); chest: Chests[id] += n. granted = { kind, id?, n?, duplicate?, coins? } (JSON-safe), for the client's toast.
- `AddAccountXP(data, amount, now) -> events`: adds XP, carries over levels (several at once), pays ProgressConfig.LevelRewards for every new level,
  stops at MaxLevel (XP stays 0 there). events = { { level = n, rewards = { granted... } } ... }.
- `AddPassXP(data, season, amount, now) -> { before = tier, after = tier, bonusCoins = n }` (amount is already scaled). Pays Bonus.coins for every new
  BonusSteps step (BonusPaid). Does nothing (before == after, 0) for a season without a pass.
- `AddStat(data, season, statId, amount, now) -> events`: Stats and the season's Pass[tostring(season)].Stats += floor(amount); then checks the quests that use this
  stat and the achievements on it. events = list of { kind = "quest", id, scope, xp, coins, season XP included? no }, { kind = "questBonus", scope, rewards },
  { kind = "achievement", id, step, rewards }. A finished quest: done = true once, coins by WalletCore.Grant (kind "quest"), account XP by AddAccountXP and Stats.Quests += 1 (which can
  finish achievements: no endless recursion); pass XP is NOT added here: the event carries `xp` and ProgressService scales and adds it. Level events that
  happen inside are appended as { kind = "level", level, rewards }. All daily done -> DailyBonus once; all weekly done -> WeeklyBonus once.
- `FinishMatch(data, season, result, now) -> { xp, lines, events, firstToday }`: ignores anything under Match.MinSeconds except TimeAlive. Matches +1; Wins +1 only when
  victory and total >= 2; TopHalf +1 when total >= 4 and placement <= ceil(total / 2); Eliminations += eliminations; TimeAlive += survived; Records
  (BestPlacement only when total >= 2, lower is better, 0 = none). XP from ProgressConfig.MatchXP(result, firstToday): firstToday when FirstMatchDay ~= today,
  then FirstMatchDay = today. Account XP is added here; pass XP is returned in `xp` for the service.
- `ClaimTier(data, season, track, tier, now) -> ok, reason, granted`. Order of checks: pass exists (NO_PASS), track / tier valid whole 1..100 and a reward there (BAD_REQUEST), tier reached
  (LOCKED), Premium track needs Premium (NEEDS_PREMIUM), not claimed (ALREADY_CLAIMED). Marks claimed and applies the reward in the same call.
- `ClaimAll(data, season, now) -> { granted... }` everything claimable on both tracks, lowest tier first.
- `GrantPremium(data, season) -> bool` (false when already premium). `GrantTiers(data, season, n, now) -> { before, after, bonusCoins }`: adds the XP cost of the next n tiers (past
  tier 100: Bonus.xp per tier), keeping the XP inside the current tier.
- `BuyPass(data, season, kind, n, gems, now) -> ok, reason`: kind "premium" (n must be 1, price pass.gems, refused OWNED) or "tiers" (n whole 1..25, price n * TierGems, refused MAX_TIER
  when tier + n > 100); gems must equal the price (PRICE_CHANGED); WalletCore.Spend with { kind = "pass" | "tiers", id = "S1" }; then the grant, same call.
- `Settle(data, now) -> { granted... }`: for every stored season whose season has ended (season < current) and that is not Settled: ClaimAll, then Settled = true.
- `OpenChest(data, chestId, roll, now) -> ok, reason, granted`: NO_CHEST when none; takes one, ProgressConfig.ChestRow(chestId, roll), ApplyReward. roll is a whole number 1..ChestWeight.
- `State(data, season, now, perks) -> table` as in section 64 (pure read, after Ensure).
WalletCore (CORE edits): `ApplyReceipt(data, purchaseId, key, robux, now, progress)` now takes any ShopConfig.GetProduct key and returns
"applied" | "duplicate" | "bad", info. progress = ProgressCore, passed in so WalletCore does not require it. Steps in one call: duplicate check; record PurchaseId;
decide `nothingNew` = the grant has items or premium, and every item is already owned and premium is already owned (a product with only gems or tiers never counts as nothingNew); when nothingNew grant dupGems
instead of everything, else gems (paid = true), items (Owned = true), premium (GrantPremium), tiers (GrantTiers); log entry { t, key, gems = gems given, robux, id }; history entry kind "robux", id = key
(a product without gems gets a history entry with c = "Gems", a = 0). info = { key, gems = n, items = { new ids }, premium = season?, tiers = n?, duplicate = bool }.
`ApplyPass(data, passKey, now) -> info?`: for a ShopConfig.Passes entry: owns its items (no coins for owned ones) and grants gemsNow once (data.PassGifts). Returns nil when nothing changed.
`Claim` accepts amount or vipAmount as before. ProfileCore.NewData and Reconcile call ProgressCore.Ensure after WalletCore.Ensure (ProfileCore requires ProgressCore).

## 63. SSS.Services.ProgressService (57), LeaderboardService (58) (PROGRESS-SERVER owns)
ProgressService: StatBus.Listen collects counts per player in memory and writes them once per second (only players with something pending), at once at match end, before a state request
and in DataService.BeforeRelease. Counts only while the player is InMatch (attribute). MatchService.PlayerFinished -> flush, FinishMatch, pass XP. Every flow ends in `_emit(player, ...)`: sets
attributes Level, XP, XPToNext, PR_PassTier, PR_PassPremium, fires ProgressEvent for what happened and one ProgressSync (at most one per second while in a match, at once
in the lobby). Profiles that are not "ready" are never touched. Pass XP = BattlePassConfig.ScaleXP(base, HasPass(BattleBoost), now). now = ShopService:_now() (dev clock included).
ProfileReady -> Ensure, Settle (event "Settled"), sync. A clock tick once per second re-syncs everybody when the day, week or season changes.
ProgressEvent(kind, payload): "Match" { xp, passXp, lines, level, boosted, finalWeek } · "Quest" { id, xp, coins, passXp } · "QuestBonus" { scope, rewards } · "Level" { level, rewards } · "Tier" { tier, from }
· "Achievement" { id, step, rewards } · "Bonus" { coins } · "Settled" { season, rewards } · "Premium" { season, tiers } (after a gem or Robux purchase).
RemoteFunctions (all: type checks, argument count, RateLimiter, guarded like ShopService; replies { ok, reason?, state? ... }, state = the full ProgressState):
RequestProgress() · RequestPassClaim(track, tier) or ("All") -> granted list · RequestPassBuy(kind, n, gems) (then ShopService:SyncPlayer) · RequestChestOpen(chestId) -> granted, server Random ·
RequestLeaderboard(boardId) -> { ok, board, rows = { { rank, userId, name, value } }, you = { value, rank? }, at, saved = bool }.
After any item, coin or gem reward: CosmeticService:SyncPlayer and ShopService:SyncPlayer (debounced 0.5 s). A background save 2 s after claims, purchases and chests.
Public: `GrantReceipt(player, info)` called by ReceiptService._announce for products with premium or tiers: emits "Premium" / "Tier" and syncs.
Dev hooks (Studio): Prog_State(userId) -> JSON, Prog_AddXP(userId, accountXp, passXp), Prog_Stat(userId, stat, n), Prog_Finish(userId, resultJson), Prog_SetPassXP(userId, xp), Prog_Chest(userId, id, n), Prog_Reset(userId), Prog_Board(json rows) fills the Studio boards.
LeaderboardService: one OrderedDataStore per board: "PR_Board_v1_<id>" + ("_S" .. season when board.season), key = tostring(UserId), integer value. Writes the score after a match and on leave (only when it changed, UpdateAsync with
math.max, pcall, at most one write per player and board per 60 s). Reads GetSortedAsync(false, BoardSize) at most once per BoardRefresh per board, keeps the last good page, names by
Players:GetNameFromUserIdAsync (cached, pcall). In Studio without API access (SaveMode "studio" or "off") an in-memory table is used and `saved = false`.

## 64. ProgressState (server -> client, JSON-safe)
```
{ ok = true, now, level, xp, xpToNext, maxLevel,
  season = { index, name, startsAt, endsAt, finalWeek, hasPass },
  pass = { index, name, tier, xp, need (nil at 100), total, premium, boosted, claimed = { Free = { 1, 2 }, Premium = {} }, claimable = n, products = { premium = onSale, plus = onSale, tiers = onSale } } or nil,
  quests = { daily = { { id, have, goal, done } }, weekly = { ... }, dailyEndsAt, weeklyEndsAt, dailyBonus, weeklyBonus },
  ach = { [id] = { step, have } }, stats = { life = { [id] = n }, season = { [id] = n }, records = { ... } },
  chests = { Pixel = n, Royal = n } }
```
have is capped at goal. onSale = ProductId > 0 and InWindow.

## 65. Shop server changes (SHOP-SERVER owns ShopService, ReceiptService, CurrencyService)
- Passes: the single VIP record becomes one record per pass key (same rules: one query at a time, errors never mean "not owned", ownership gained this session is never taken back). `HasPass(player, key)`,
  `IsVip(player)` = HasPass "Vip". After a confirmed ownership or purchase: WalletCore.ApplyPass in one Update, then sync and save. The PR_Vip attribute stays. Dev hook Shop_SetPass(userId, key, bool | nil); Shop_SetVip stays.
- Claims: the raised amount goes to owners of `Claims[kind].pass`. A pass that is not known yet is checked first, as today.
- Match coins: perks = { vip = HasPass Vip, double = HasPass DoubleCoins }.
- `_robux(ctx, kind, key)`: kind "pack" (gem pack) | "product" (ShopConfig.Products) | "pass". Product checks: ProductId > 0 (NOT_ON_SALE), InWindow (ENDED), bundles: not every item owned (OWNED), pass product: not premium yet
  (OWNED), tiers: tier < 100 (MAX_TIER). Limited and pass products stop being offered 60 s before their end.
- ReceiptService: looks up ShopConfig.ProductForId, calls the new ApplyReceipt with ProgressCore. Announce: WalletEvent "GemsBought" { gems, packKey } for gem packs (as now) and "ProductBought" { key, name, gems, items, premium, tiers, duplicate }
  for the rest; CosmeticService:SyncPlayer, ShopService:SyncPlayer, ProgressService:GrantReceipt. Shop_FakeReceipt accepts every product key.
- ShopState additions: `passes = { [key] = { owned, known, onSale, passId } }`, `products = { { key, kind, productId, onSale, owned, startsAt, endsAt } }` (limited, starter, pass, tiers; owned = all items owned / premium owned), `claims.*` as before. `vip` stays.

## 66. Art (ORCHESTRATOR draws Sprites.SkinArtS1: 12 characters, 6 blasters, 6 pickaxes, 6 walls; ART owns CosmeticArt and ShopArt)
CosmeticArt keys to add: see the Phase 8 items of CosmeticConfig (banners, icons, emotes, elimination and victory effects). ShopArt icon keys to add: "Boost", "Hologram", "CoinPile", "PassBadge", "PassBadgePremium", "QuestScroll", "Trophy", "Lock", "Check", "Star".

## 67. Client: progression, battle pass, quests, career, shop tabs, lobby (UI owners)
Common rules for all pages
- Base: `UI.PageKit` (WRITTEN BY THE ORCHESTRATOR, read-only; read it completely first). BattlePassScreen, QuestScreen and CareerScreen are `PageKit.Class(...)` pages: same
  header, panels, buttons, dialog and Robux button as the shop. Compute everything from self.W / self.BodyH / self.Phone / self.G. Typical logical sizes: desktop 1704 x 610 and
  1476 x 640, phone 1364 x 485. Nothing overlaps, nothing is cut, no text below G.small (phone 20), tap targets >= G.minTap, no rounded corners, no smooth gradients.
- The server decides. Never change a balance, tier, quest or ownership locally; show what ProgressController / ShopController say. Every number shown comes from the configs or
  the state. No invented discounts, no "limited" words on things that are not limited, no fake urgency; countdowns use the real window.
- Everything drawn in Render goes into self.RenderTrove. Refresh runs on every ProgressSync, so keep the scroll position and the selection over a Refresh, and skip the rebuild when nothing that
  is shown changed (compare a small key string). Long lists are virtualised: the sprite art is heavy.
- Upper case text, "PIXEL COINS", "ROYALE GEMS", colours: XP PageKit.XP green, coins gold, gems cyan. Rarity through UIKit.RarityFrame.
- Motion (frame counts at 60 fps): card select lift 4 px in 5 frames; claim = card sinks 3 frames, pops to 1.12 in 5, settles in 6, with a PixelFx burst; numbers count up in at most 0.6 s. Use UIKit.Tween.
- Dev events through page:Dev(name, fn): they run the same handler as the real control.

### 67a. Controllers.ProgressController (47), UI.ProgressToasts, UI.ChestOpening (PROG-CLIENT owns)
ProgressController: Name, Priority 47, Init(registry), Start(). `GetState()`, `GetStatus()` "loading" | "ready" | "failed", `GetReason()`, `Changed` (Signal, after every new state), `Event` (Signal: kind, payload of every
ProgressEvent), `Now()` (state.now + GetServerTimeNow elapsed since it arrived), `SeasonLeft()`, `DailyLeft()`, `WeeklyLeft()`, `Claim(track, tier)`, `ClaimAll()`, `BuyPass(kind, n, gems)`, `OpenChest(id)`, `GetBoard(id, force)` (cached
60 s, yields), `Badges()` -> { pass = claimable tiers, quests = 0, chests = chests in hand }. One request at a time per kind; every call returns { ok, reason?, ... } and applies the returned state. Refreshes on PR_ProfileReady, on
every page open (`Refresh()`), and 1-3 s after a countdown reaches zero. Mirrors ShopController's structure (read it first).
ProgressToasts (own ScreenGui "PR_Progress", above the lobby and the HUD, below nothing interactive: it must never block clicks except in ShowRewards):
- Big banners, one at a time from a queue, top centre, 520 x 120 (phone 620 x 130), slide down 8 frames with a 6 px overshoot, hold 2.0 s, slide up 8 frames: LEVEL UP ("LEVEL 12", its rewards as small art + name), TIER UP
  ("TIER 13 REACHED", art of that tier's reward, "CLAIM IT IN THE BATTLE PASS"; several tiers at once -> one banner "TIER 10 -> 13"), ACHIEVEMENT (name, step text, rewards), PREMIUM UNLOCKED. Behind the art a 2-frame pixel ray burst; a PixelFx burst on landing.
- During a match (player attribute InMatch true and Alive true) only compact toasts through Toasts:Show ("QUEST DONE: OPEN 3 CHESTS  +200 XP"); level, tier and achievement banners wait until the player is back in the lobby or on the end screen.
- `ShowRewards(title, grantedList, opts)`: centred panel over a dim overlay (blocks clicks), up to 10 reward cards in rows that pop in one after another (4 frames apart; the rest as "+12 MORE"), totals of coins and gems counted up, button "NICE!" (ButtonA /
  ButtonB close). Coins and gems in the list are merged into one card each. Duplicates show "ALREADY OWNED: +150 COINS". Used by claims, Settled ("SEASON 1 REWARDS") and Robux product purchases (WalletEvent "ProductBought").
ChestOpening: `ChestOpening.Open(registry, host, chestId, onClosed)`: calls ProgressController:OpenChest first and shows nothing invented: on failure a toast with the reason. Then full overlay: the chest (ShopArt ChestPixel / ChestRoyal at 8x desktop, 7x phone)
drops in, shakes three times (each shake faster, 3 px, 4 px, 6 px), flashes 2 frames white, swaps to the open sprite, burst in the reward's rarity colour, the reward rises out and becomes a RarityFrame card with name, rarity and category (or the coin amount). About 1.9 s; a
tap or ButtonA skips to the end. Then: OPEN ANOTHER (n LEFT) when there are more, EQUIP NOW for items (CosmeticController:Equip), CLOSE. Duplicate: "YOU HAVE IT ALREADY: +75 PIXEL COINS".
`ChestOpening.Odds(registry, host, chestId)`: overlay with every possible reward (art, name, rarity, ProgressConfig.ChanceText), highest chance first, two columns on desktop, scrollable, owned ones marked OWNED, the line "EARNED BY PLAYING. CHESTS ARE NOT FOR SALE." and "IF YOU OWN THE ITEM YOU GET COINS INSTEAD: UNCOMMON 75, RARE 150, EPIC 300"
(from ProgressConfig.DuplicateCoins). Dev events: ProgBanner(kind), ProgRewards(json), ChestOpen(id), ChestOdds(id), ChestSkip(), ChestClose().

### 67b. UI.BattlePassScreen (PASS-UI owns)
Header: BATTLE PASS, line "SEASON 1: PIXEL DAWN   ENDS IN 55D 04H" (Tick). No pass this season (state.pass nil): message "THE NEXT BATTLE PASS IS NOT OUT YET" and nothing else.
Top band (desktop 116 high, phone 96): tier shield 92 px (ShopArt PassBadge or PassBadgePremium with the tier number), "TIER 12 / 100", XP bar "340 / 1,000 XP" (at 100: "BONUS 340 / 1,000 XP, 50 COINS EACH"), chips "+50% BATTLE BOOST" when boosted and "FINAL WEEK: DOUBLE XP" when
season.finalWeek. Right: CLAIM ALL (n) gold, grey at 0; GET PREMIUM purple (or the text PREMIUM ACTIVE with a check); BUY TIERS blue (hidden at tier 100).
Track: fixed row heads at the left (FREE, PREMIUM with a lock while not owned), then a horizontal ScrollingFrame with 100 columns: free card on top, the tier rail in the middle (number box per tier, line filled gold up to the current tier, current tier box larger and gold), premium card below. Column 132 (desktop) /
150 (phone) wide, card height from the space that is left (rail 36). Every tenth tier box is gold-rimmed. Cards: reward art, short name or amount, RarityFrame for items, gold panel for coins, cyan panel for gems; nothing on free tiers without a reward (a dim empty slot, no "nothing" text).
States: claimed = darker art + green Check icon; claimable = gold border pulsing (2 frames, 3 per second) and a CLAIM strip; reached but premium missing = Lock icon, full colour; not reached = normal colour with a small Lock at 60 %. Premium cards stay bright so people see what they would get.
Virtualised: keep only the columns in view plus 2 on each side; build them from a pool-free create / destroy with a small per-frame budget (2 columns per frame while scrolling); canvas width fixed (CanvasSize), no UIListLayout. Mouse wheel scrolls sideways (InputChanged MouseWheel over the track -> CanvasPosition), LB / RB jump 5 tiers.
On open: scroll to the first claimable tier, else the current tier.
Highlights strip under the track on desktop (72 high, only when BodyH >= 560): the BattlePassConfig season highlights (tiers 1, 25, 50, 75, 90, 100) as small cards "TIER 25 ASTRONAUT" that scroll to that tier and select it.
Detail panel right (desktop 300, phone 380): animated preview (LockerScreen.NewPreview) for items, big icon for coins / gems; name, rarity, category, description (one line on the phone), "TIER 25  PREMIUM", one button: CLAIM / REACH TIER 25 (grey) / GET PREMIUM / CLAIMED (grey) / EQUIP (owned item).
Claiming: ProgressController:Claim, then the card's claim animation and a PixelFx burst; a toast with the name; CLAIM ALL -> ProgressToasts:ShowRewards("BATTLE PASS REWARDS", granted).
GET PREMIUM opens an overlay (own panel, desktop 980 x 560, phone 1240 x 500): title PREMIUM BATTLE PASS, left the six highlight rewards as art cards, right "19 COSMETICS", "4,300 PIXEL COINS", "1,000 ROYALE GEMS" (BattlePassConfig.Totals), "THE TIERS YOU REACHED (12) UNLOCK AT ONCE", when Totals gems > price the line
"PLAY ALL 100 TIERS AND YOU EARN MORE GEMS THAN IT COSTS"; buttons: gems (800, icon; short balance: grey "NEED 200 MORE", pressing it opens the shop's GEMS tab through OnOpenShop('Gems')), RobuxButton 'product' season.product, RobuxButton 'product' season.plusProduct with the label "+20 TIERS". The gem button goes through page:Confirm
(PRICE / YOU HAVE / AFTER). On success ProgressEvent "Premium" -> the overlay closes and the banner plays.
BUY TIERS overlay: 1 / 5 / 10 / 25 tiers (only amounts that fit under 100), price n * TierGems, "TIER 12 -> 17" and the rewards it reaches as a row of small art; gem button through Confirm; RobuxButton 'product' "TiersS1" (10 TIERS) only when tier + 10 <= 100.
Dev events: PassScroll(tier), PassSelect(track, tier), PassClaim(), PassClaimAll(), PassPremium(), PassTiers(n), PassGem(), PassConfirm(), PassClose().

### 67c. UI.QuestScreen, UI.CareerScreen (QUEST-UI owns)
QuestScreen: header QUESTS, line "NEW DAILY QUESTS IN 9:12:44". Desktop three columns in panels: DAILY (3 cards + bonus bar "ALL 3 DONE: +50 PIXEL COINS"), WEEKLY (4 cards + bonus "ALL 4 DONE: ROYAL CHEST", countdown in the panel head), CHESTS. Phone: TabRow DAILY | WEEKLY | CHESTS (marks: chests in hand), cards two per row.
Quest card: difficulty chip (EASY green, MEDIUM blue, HARD red, WEEKLY purple), text, progress bar "3 / 5" (time goals as minutes: "4 / 6 MIN"), reward line: XP icon + xp (the boosted pass XP in brackets only when boosted) and coins. Done: green border, Check icon, "DONE", bar full. Cards in progress first, done last.
Chests panel: one card per ProgressConfig.ChestOrder: chest art (animated idle), name, "x2", where it comes from (chest.from), OPEN (gold, grey at 0) -> ChestOpening.Open, and a button with the word ODDS -> ChestOpening.Odds.
CareerScreen: header CAREER, TabRow OVERVIEW | ACHIEVEMENTS | LEADERBOARDS (desktop: in the header line at the right; phone: under the header).
- OVERVIEW: left profile panel (equipped banner as background, profile icon, name, gold VIP tag when PR_Vip, LEVEL n, XP bar, "NEXT REWARD: LEVEL 10" with its art from ProgressConfig.NextLevelItem, else the chest or coins of the next level); right: 3 record tiles (BEST PLACEMENT "#1", MOST ELIMINATIONS, LONGEST
  SURVIVAL; "--" when none), then a switch LIFETIME | THIS SEASON and the ProgressConfig.Stats as tiles (minor ones smaller or left out on the phone), plus WIN RATE when matches > 0. TIME SURVIVED through PageKit.Duration.
- ACHIEVEMENTS: cards (desktop 3 per row, phone 2): icon, name, text with the next goal, bar, step pips (done gold), next rewards as small art + amount; all steps done: gold border, COMPLETE. Sorted by how close the next step is; complete ones last.
- LEADERBOARDS: board buttons (ProgressConfig.Boards), table rank / name / value (44 high, phone 56), ranks 1-3 gold / silver / bronze with a Trophy icon, own row highlighted, "YOU" row fixed at the bottom, "UPDATES EVERY 2 MINUTES"; empty: "NOBODY HERE YET - BE THE FIRST"; saved = false: badge "STUDIO TEST - NOT SAVED"; loading and error texts.
  Up to 50 rows: text only, so no virtualisation needed. Names from the server as they are, TextTruncate AtEnd.
Dev events: QuestTab(id), QuestOpenChest(id), QuestOdds(id), CareerTab(id), CareerSeason(bool), CareerBoard(id).

### 67d. UI.ShopScreen, Controllers.ShopController (SHOP-UI owns)
Tabs: TODAY, LIMITED, BUNDLES, COLLECTIONS, SEASON, PASSES, GEMS, FREE, HISTORY. LIMITED shows its "LIMITED" chip in gold text on purple. Text sizes and geometry rules of §57 stay.
ShopController: GetRobuxPrice / PromptRobux accept kind "product" (developer product through ShopConfig.ProductId(key)); same cache, retries and states. New Signal `ProductBought` (WalletEvent "ProductBought"). Read state.passes / state.products (§65).
LIMITED: one large card per ShopConfig.Products entry of kind "limited" that is in its window, sharing the width (3 at launch), and the STARTER PACK as a full-width strip below. Card: coloured theme head (fire: red / orange, neon: magenta / cyan, spirit: violet / blue; 2-tone pixel stripes, not a gradient) with the name and "LIMITED BUNDLE";
the skin large and ANIMATED (its walk or idle through the same preview code, about 150 px), the other six items as a 3 x 2 grid of art cells with rarity borders and an OWNED tag on owned ones; "+700" with the gem icon; desc; "LEAVES IN 55D 03H" from the window; RobuxButton. All items owned: OWNED, no button. Ended: not shown. No value claims,
only what is inside: "7 COSMETICS + 700 ROYALE GEMS". Selecting a cell shows that item's animated preview in the detail panel with "PART OF THE DRAGON LORD BUNDLE" and the bundle's Robux button; opening the tab selects the first bundle's skin.
"NOT SOLD AGAIN THIS SEASON" must not be written; only the countdown.
PASSES: 5 cards (ShopConfig.Passes): icon 96 px, name, perks one per line with a Check icon, the items it gives as art cells, price button; owned: OWNED with a check. VIP gets a gold frame and stands first and wider. VIP leaves the GEMS tab; GEMS gets one line "ROYALE GEMS EVERY WEEK: SEE PASSES" that opens the tab. Line at the top: "PASSES ARE YOURS FOREVER. NONE OF THEM GIVES AN ADVANTAGE IN A MATCH."
GEMS: under each pack a small line computed from the live prices only: "31% MORE GEMS PER ROBUX" = (gems / price) / (smallest pack's gems / price) - 1, floored to whole percent, hidden for the smallest pack, when any price is missing or when it is below 1.
FREE: the claim cards name the pass that raises the gift ("GEM PASS: 150") from EconomyConfig.Claims[kind].pass. HISTORY: kinds "quest", "level", "pass", "tiers", "chest", "achievement", "robux" get readable names (read WalletCore / ProgressCore for what is stored).
A battle pass teaser at the end of TODAY (desktop and phone, 96 high): PassBadge, "PIXEL DAWN BATTLE PASS", "TIER 12 / 100", button VIEW -> self.OnOpenPass(). Robux success: ProgressToasts:ShowRewards(name, rewards) (items and gems) instead of a plain toast.
Dev events as before plus ShopRobux(kind, key).

### 67e. UI.LobbyScreen, UI.EndScreen, Config.NewsConfig and, if needed, the client module list (LOBBY-UI owns)
- Tabs BATTLE PASS, QUESTS, CAREER open BattlePassScreen, QuestScreen, CareerScreen in their own hosts with the geometry and behaviour of the shop host (generalise: one table page -> host, screen). A screen that fails to load keeps the old toast. No SOON tags any more. A red "!" on BATTLE PASS when Badges().pass > 0, on QUESTS when
  Badges().chests > 0. OpenLobbyTab works for every tab. Wire: OnBack, OnOpenShop(tabId) (shop + OpenTab), OnViewLocker, Shop.OnOpenPass.
- Player card: LV and XP from the attributes (exists). Clicking the card opens CAREER. VIP: gold name and a VIP tag when PR_Vip is true (check whether Phase 7 did it already).
- Battle Pass chip: "TIER 12" from PR_PassTier with a thin progress bar under it (state.pass.xp / need), PassBadge or PassBadgePremium icon; clicking opens the pass. "--" while loading.
- News: the season card says the battle pass is open ("SEASON 1: PIXEL DAWN", "100 TIERS, 26 COSMETICS", live "ENDS IN 55D 04H" from ProgressController:SeasonLeft()), one card for the limited bundles with their real end, one for daily quests. Clicking a card opens its page. No prices.
- EndScreen: rows ACCOUNT XP "+320" with its parts in the small line (ProgressEvent "Match" lines), BATTLE PASS XP "+480" with "+50% BOOST" / "DOUBLE XP" when they applied, above or next to PIXEL COINS; then a level bar that fills to the new value. Same arrival rule as the coin row (event before or after YouPlaced; only this match). Nothing overlaps on desktop or phone.

## 68. Executor rules for Phase 8
Same as §0, plus: work only on your files; no Play mode unless your task says so; test pure code in Edit with fresh clones of the modules in a temporary folder that you destroy; tabs for indentation; leave no test instances; report honestly, with the numbers your checks printed.

## 69. Phase 8 as built (deviations and additions)
- Place saved as version 26 on 2026-12-15. 101 scripts, all compile. Temporary QA modules removed. The 11 products and
  5 passes were created on Roblox on 2026-12-21 through Open Cloud and their ids are in `ShopConfig` (table in ASSET_MANIFEST 6.4c). Checked in
  Play: GetProductInfoAsync returns the agreed name and price for all 16, and the prompt opens for a pack, a bundle and a pass.
  The game's creator owns every pass automatically, so the owner always sees OWNED on the PASSES tab.
- Chests are earned only. The battle pass holds items, gems and coins, never a chest, so neither bought tiers, the pass XP boost nor gems lead to a
  random reward. Keep it that way when a new season is written.
- Tier products: `ShopService._robux` refuses TiersS1 and PassPlusS1 when tier + n > 100 (reason TOO_MANY_TIERS), so no paid tier is lost.
- A second receipt for an already owned pass, bundle or PassPlus pays replacement gems; PassPlus also still gives its 20 tiers. The toast says so.
- The BUY TIERS window lists only what the player will really get (premium rewards only when the premium track is owned).
- Reward panels and chest panels close by themselves when a match starts or the page closes. Banners wait while a match or a panel is open.
- Match XP needs 60 s of survival. Practice matches (one player) give 5 XP per minute plus the 250 XP first match bonus, and reduced coins.
- Phone lobby: all six tabs fit in the row (`phoneTabW` measures the labels and shares the padding). Do not let the row scroll again: the last two
  pages would be hidden. The "!" marks stick out 12 px above the tab.
- `TABS` in LobbyScreen is a list of strings, `self.Tabs` a list of tables.
- Launch week set by the owner: `ShopConfig.Season.StartDay` = 20822 (Monday 2027-01-04). Season 1 ends 2027-03-01; Kitsune leaves 2027-02-01,
  Ronin 2027-02-15, Dragon Lord with the season (all 00:00 UTC). Before the start day the game already counts as season 1 and everything is on
  sale. Checked in Play with a moved clock on 9 dates. Do not move StartDay once players have joined.
- Checked: 85 server rule checks, 10 quest reset checks, 42 tier purchase cases, and live Play runs at 1280 x 720 and on a simulated iPhone 17 Pro with simulated receipts.
  Not checked: real Robux purchases, real DataStore saving, two or more players, real phones and gamepads, and the look of animations in
  motion (the PC display was asleep, so Studio did not render; layouts were drawn from exported GUI data).

---

# Phase 9 — Settings, audio, cross-platform (contract)

## 70. Rules for this phase
- Every setting must visibly or audibly do what its line in the menu says. No decorative control.
- One source of truth: `Config.SettingsConfig` (list, ranges, defaults, reserved keys, rebindable actions) → `SettingsCore` (rules, shared by server and client) → `SettingsState` (values in force on the client). Nobody writes a second list.
- Read a setting with `SettingsState.Get(key)` at the moment you need it, or `SettingsState.Observe(key, fn)` when something has to change right away. Never cache a value at require time. `SettingsState` works before `SettingsController` runs (defaults).
- Performance mode is already folded into `SettingsState` (it forces PixelArt Low, Particles Off, Shadows off). Do not test `PerformanceMode` in effect code.
- Sounds: `AudioCue.Play(name, position?, opts?)`; names and volumes only in `Config.AudioConfig`.
- Settings never give an advantage by data: hiding effects is fine, information (storm edge, enemies, loot, walls and their health) must stay visible at every quality level.
- Key hints on screen come from `InputController.ActionKeys` (live), never from `Config.Keybinds`.

### Owners (nobody edits a file of somebody else; ask the orchestrator)
| Owner | Files |
|---|---|
| CORE | NEW `Services.SettingsService`, `Data.ProfileCore`, NEW `Controllers.SettingsController`, `Controllers.InputController`, `Controllers.MovementController`, `Controllers.CameraController`, `Controllers.BuildController`, NEW `Controllers.AutoPickupController`, `Controllers.InventoryController`, NEW `UI.KeyNames`, `UI.Hotbar`, `UI.BuildBanner` |
| EFFECTS | NEW `Controllers.GraphicsController`, `UI.PixelFx`, `Sprites.SpriteAnimator`, `Controllers.StormController`, `WallRenderController`, `PropSpriteController`, `CharacterSpriteController`, `LootSpriteController`, `CombatController`, `CosmeticFxController`, `UI.LobbyFX.*`, `UI.Transitions` |
| AUDIO | NEW `Controllers.AudioController` (+ helper modules inside a folder `PixelRoyaleClient.Audio`), `UI.ProgressToasts`, `UI.ChestOpening`, `UI.Toasts` |
| MENU | NEW `UI.SettingsScreen` (+ helper modules `UI.SettingsRows`, `UI.TouchEditor` if useful), `UI.SettingsPanel`, `UI.TouchControls`, `UI.HUDScreen`, `UI.SpectateBar`, `UI.UIKit`, `UI.PageKit`, `UI.LobbyScreen`, `Controllers.UIController`, `UI.EndScreen` |
| Orchestrator | `Config.SettingsConfig`, `Config.AudioConfig`, `Config.Keybinds`, `Net`, `SettingsCore`, `SettingsState`, `AudioCue` |

## 71. Data
`SettingsConfig.Settings`: 20 settings in 4 categories. `SettingsCore` functions: `Check`, `Sanitize`, `Accept(stored, raw)`, `Full(sparse, env)`, `Effective(full)`, `DefaultOf(key, env)`, `KeysOf(binds, id, device)`, `DefaultKeys`, `Conflict`, `Bind(binds, id, device, keyName, swap)`, `BuildBindings(binds)`, `CheckTouchPos`, `Ensure(data)`, `KeyItem(name)`, `DeviceOf(item)`, `IsReserved(name)`, `CanRebind(id, device)`. device is "kb" (keyboard and mouse) or "pad".
Saved in the profile as `data.Settings`: only what differs from the defaults, `{ [key] = value, Binds = { kb = { Reload = { "T" } }, pad = {...} }, TouchPos = { Build = { x, y } } }`. Additive field, schema stays 1; `ProfileCore.NewData` and `Reconcile` call `SettingsCore.Ensure(data)` next to `WalletCore.Ensure`.
Device wishes: when Roblox asks for reduced motion (`GuiService.ReducedMotionEnabled`), shake is off and flashes are reduced until the player chooses otherwise (`env.reducedMotion`, `motionDefault`).

## 72. CORE: server, SettingsController, input, camera, pickup, hints
**Services.SettingsService** (Priority 46, after DataService). RemoteFunctions (Net.Definitions has them):
- `RequestSettings()` → `{ ok = true, settings = sparse }`; waits for the profile (`DataService:WaitForProfile`), `{ ok = false, reason = "NOT_READY" }` when it never comes. Limit 1/s burst 3.
- `RequestSaveSettings(raw)` → limiter `SettingsConfig.SaveRate` / `SaveBurst` (`{ ok = false, reason = "RATE" }`), `raw` must be a table; `clean, refused = SettingsCore.Accept(profile.Settings, raw)`; write with `DataService:Update`; return `{ ok = true, settings = clean, refused = refused }`. Never trusts names, ranges or keys from the client. Remove limiter entries when a player leaves.

**Controllers.SettingsController** (Priority 8, so it exists before the others). Fields `Changed`, `Saved` (Util.Signal), `Loaded`. Values: `Stored` (sparse, from the server), `Draft` (sparse, what the menu edits).
- `Init`: env from GuiService; `SettingsState.Replace(SettingsCore.Full({}, env))`; ReducedMotionEnabled changes re-apply.
- `Start`: load in a task (up to 5 tries, 2 s apart), then `Draft = copy(Stored)`, apply. If it never loads: defaults, `Loaded = false`, play goes on.
- `GetFull()` full draft · `IsDirty()` · `Set(key, value) → ok` (checked with SettingsCore.Check, live at once) · `Bind(id, device, keyName, swap) → ok, reason?, other?` · `ResetBind(id, device)` · `SetTouchPos(map | nil) → ok` · `Reset(categoryId | nil)` (one category or everything; Controls includes Binds and TouchPos; it changes the draft, saving needs Apply) · `Apply() → { ok, reason }` (yields; stores the server's answer; on failure the draft stays in force and dirty) · `Discard()`.
- A sparse draft keeps a value only when it differs from `DefaultOf(key, env)`, or when the setting has `motionDefault` and the player set it.
- Every change of the draft: `SettingsState.Replace(full)`, `InputController:SetBindings(SettingsCore.BuildBindings(binds))` when Binds changed, player attribute `ReducedFlashing` = value, `registry.Settings` = SettingsState.Values, then `Changed:Fire()`.
- Studio test events in `PlayerGui.PR_DevClient` (BindableEvents, same style as PageKit `Dev`): `SettingsSet(key, value)`, `SettingsBind(id, device, key, swap)`, `SettingsTouchPos(map)`, `SettingsApply`, `SettingsDiscard`, `SettingsReset(cat)`; BindableFunction `SettingsInfo` → `{ loaded, dirty, stored, draft, effective }`.

**InputController**: `SetBindings` fires new signal `BindingsChanged`. While `SettingsState.IsMenuOpen()`: no ActionBegan except "OpenSettings", `IsDown` returns false, `GetAimStick` zero, wheel ignored; when the menu opens, `ActionEnded` fires once for every action that is held (real or virtual) so nothing stays pressed. "OpenSettings" also passes when `gpe` is true for ButtonSelect (Roblox uses that button for its own selection mode). `IsDown` also asks `IsGamepadButtonDown` for connected pads. Wheel: `WheelAction` "Zoom" as today; "Slots" fires PrevSlot (up) / NextSlot (down) while the player is Alive, else zoom.
`InputController:Capture(device, callback, timeout) → cancel()`: listens to the next raw key for rebinding (default 6 s). callback(result, keyName): "key" with the name, "cancel" (Escape, or ButtonSelect on the pad), "reserved" (keeps listening), "device" (keeps listening, wrong device), "timeout". While capturing nothing else in the game gets input, `GuiService.SelectedObject` is nil and `GuiService.GuiNavigationEnabled` is false (restored after). The key press that started the capture (mouse click, ButtonA, Return) must not count.
**MovementController**: `SprintMode` "Toggle": a press of Sprint switches it on the keyboard as L3 does today, holding means nothing. "Hold": as today.
**CameraController**: Shake reads `SettingsState.Get("ScreenShake")`; `CameraZoom` sets `ViewTarget` now, on every change, and when the local player becomes Alive; zoom keys still move it in steps of 10 between 50 and 110; follow sharpness and zoom easing are multiplied by CameraSensitivity / 100.
**BuildController**: the ghost follows `BuildPreview` (building works the same without it; the build banner still tells the material).
**AutoPickupController** (Priority 86): every 0.15 s while Alive, menu closed or open, not dead: nearest drop within 5 studs that fits the mode. "Supplies": ammo and materials below their caps. "All": also weapons and consumables, only when a slot is free or a consumable stack has room, and never drops with attribute `FromPlayer`. Sends `RequestPickup` like CombatController; one request per 0.25 s, the same drop again only after 1.5 s; never causes a swap or an "INVENTORY FULL" message (check the snapshot first).
**UI.KeyNames**: `Short(name | EnumItem) → "R"`, `"LMB"`, `"RT"`; `Long(...) → "LEFT SHIFT"`, `"MOUSE 2"`, `"RIGHT TRIGGER"`. Letters through `UserInputService:GetStringForKeyCode` (keyboard layout), pad names Xbox style. Hotbar.Glyph uses it (mouse buttons too). Hotbar slot numbers, the prompt, and BuildBanner read `InputController.ActionKeys` and refresh on `BindingsChanged`; an action without a key shows no bracket.

## 73. EFFECTS: graphics settings
**GraphicsController** (Priority 36): Lighting effects by PixelArt: High = all as they are in the place, Medium = Bloom only, Low = Bloom, SunRays, DepthOfField off (remember and restore the original Enabled values).
**Particles** (`SettingsState.ParticleCount(n)`): PixelFx bursts (0 = no particles; an effect still finishes and fires Finished), dust, chips, wall debris and `_pixel` sparks, storm pixels, ambient skin particles. Tracers, hit markers and the storm wall itself always show.
**PixelArt** (`SettingsState.SpriteRate()`): Low = decorative animation stands still: animated icons and cards (SpriteAnimator option `ambient = true` or an equal rule in `PageKit.Icon` callers: SpriteAnimator decides by `opts.preload`/set so callers need no change), wall skin ambient frames, loot bob and glow pulse, storm wall flicker and extra haze layers, lobby background effects. Medium = half speed / half layers. Walking, idle, aiming, building and damage animation of characters and walls always run. A frozen animation shows a complete frame.
**Shadows**: flat pixel blobs (black cylinder, height 0.1, transparency 0.7, no collision, query, touch or cast) under characters (existing `PR_Shadow`), and new ones under trees, rocks, bushes and other props: width 0.8 × the sprite's width, at ground +0.05, client only, in one folder, removed with the prop. `Shadows` off removes them all from the world; on brings them back. Real `GlobalShadows` stays off.
**ReducedFlashing**: no red hurt flash (exists), no storm lightning flicker (one steady dim bolt or none), PixelFx `flash` squares off, wall hit / done white flashes and scaffold blink replaced by steady colours, no blinking warnings. Transitions wipe stays.
**CombatController**: `DamageNumbers` off hides damage numbers on players, dummies and walls; the "+10 WOOD" harvest text stays. Cues: `Shot_<itemId>` at the local shot, `Swing`, `DryFire`, `ReloadStart` when a local reload begins, `HitPlayer` on DamageFx Hit, `Hurt` on Hurt. Other players' shots are AUDIO's.
Cues here too: `Break_<Material>` / `Build_<Material>` / `Harvest_<Material>` at the place where the picture effect is drawn (WallRenderController, CombatController or PropSpriteController, once per event), `Thunder` with a bolt (StormController).

## 74. MENU: settings screen, touch layout, HUD size
**UI.SettingsScreen** (screen in UIController SCREEN_ORDER after TouchControls; ScreenGui `PR_Settings`, DisplayOrder 59, below Transitions). Works in the lobby, in a match, while spectating. `Open(tabId?)`, `Close()`, `Toggle()`, `IsOpen`. Opened by the lobby SETTINGS button, by the action OpenSettings (P, controller View button) and by a small gear button in the match (always there on touch; on desktop too, with the key under it). Opening: `SettingsState.SetMenuOpen(true)`, `PageKit.OpenModal()`, dim 0.45, panel pops in; B, the close button or the key again closes. In a match a line says "THE MATCH KEEPS RUNNING". The menu closes by itself never; dying does not close it.
Panel: desktop 1080 × 700 logical (never larger than the screen minus 24), phone the whole root minus 8. Header: SETTINGS, tab buttons AUDIO / GRAPHICS / GAMEPLAY / CONTROLS (+ OWNER for the owner), close X. Body: a scrolling list of rows drawn from `SettingsConfig` (row 72 desktop, 104 phone): name (20 / 26 px), hint (14 / 20 px), control on the right. Footer: state text ("ALL CHANGES SAVED" / "NOT SAVED YET"), RESET TO DEFAULT, APPLY (green, disabled when nothing changed).
Controls: slider = minus button, pixel track with a block handle (drag, click, or left / right on a controller), plus button, value text such as "80%"; toggle = ON (green) / OFF; choice = all options as buttons, the current one gold. Changes are live at once (preview) and saved with APPLY. Rows forced by performance mode are greyed with "SET BY PERFORMANCE MODE". Closing with changes that are not saved asks: KEEP CHANGES (applies) / UNDO CHANGES. RESET asks: THIS PAGE / EVERYTHING / CANCEL.
CONTROLS: `touch` settings and EDIT TOUCH LAYOUT on touch devices; the key list (groups from `ActionGroups`; columns KEYBOARD + MOUSE and CONTROLLER) when the device has a keyboard or a pad. A key cell shows its keys (`KeyNames.Long`, "-" for none); press it → "PRESS A KEY" (Esc cancels) through `InputController:Capture`; reserved key → "THAT KEY IS RESERVED"; conflict → dialog "E IS USED BY PICK UP / OPEN" SWAP / CANCEL. A small arrow button per changed row puts the default back.
Controller: something is selected on open, selection stays inside the panel, LB / RB change tabs, B closes, dialogs take the selection and give it back. No selection box for mouse and touch.
**UI.SettingsPanel**: only the lobby button (visible to everybody) → `SettingsScreen:Open()`. The two owner tools move, unchanged in behaviour and still checked by the server, into the OWNER tab.
**UIKit**: `ScreenGui(name, gui, { Hud = true })` multiplies the scale by HudScale / 100 (phone: at most `phoneMax`) and follows it live; used by HUDScreen and SpectateBar. `UIKit.Button` and `PageKit.Hit` play `UiHover` (mouse enter, controller selection) and `UiClick`; options `Sound = "UiTab"` / `"UiBack"` / false. `GameConfig.HUDScale` is no longer read.
**UI.TouchControls**: sizes × TouchSize / 100, transparency from TouchOpacity (100 = as today; the picture never blocks touches less), positions from `TouchPos` (px from the bottom-right corner to the centre, clamped so every control is fully on the screen). `GetReservedLeft()` = left edge of the bottom cluster in effective px from the right edge, counting only controls whose box reaches into the hotbar band; signal `LayoutChanged`. HUDScreen uses it in place of TOUCH_LEFT_EFF and relayouts. `BeginEdit(onDone)` / `EndEdit(save)`: full-screen editor over a dim background, works in the lobby too: controls can be dragged, stay on the screen, a control dropped on another one goes back; buttons SAVE LAYOUT, DEFAULT LAYOUT, CANCEL; the result goes to `SettingsController:SetTouchPos`.
Every tap target on touch ≥ 44 px on the screen, text ≥ 14 px (hints ≥ 11 px).

## 75. AUDIO
**AudioController** (Priority 37). Graph, client only, folder `SoundService.PR_Audio`: voices → `AudioFader` Sfx / Ui / Music → `AudioFader` Master → `AudioLimiter` → own `AudioDeviceOutput`; every link an explicit `Wire`. Bus volumes = `AudioConfig.Gain(setting)`, live through `SettingsState.Observe`.
World sounds: pooled `AudioPlayer` → `Wire` → `AudioEmitter` in an `Attachment` at the position, and one own `AudioListener` at the point the camera looks at (`CameraController.Pos`, facing world -Z so left and right match the screen) → Sfx fader. `AudioInteractionGroup = "PR"` on emitters and listener, so Roblox's default camera listener does not play them a second time. Distance curve from `range`: 1 at 0, 0.6 at a third, 0 at range. A position farther than `range` starts nothing.
Voices are made once per cue (`voices`), never per play; when all are busy the oldest restarts. `gap`, `pitch`, `volume`, `at` as described in AudioConfig. All cue assets are loaded in the background after the lobby is up.
**Music** state: Lobby (not in a match) → Match (Alive or spectating) → Final (AliveCount ≤ FinalAlive with more than that at the start, or StormPhase ≥ 4) → Victory sting on YouPlaced with place 1, then Lobby. Crossfade `CrossfadeTime`. A volume of 0 stops the players instead of running silently.
**Game events** without touching other files: CombatFx "Shot" and "Melee" of other players (own ones are played by CombatController), CosmeticFx Elim → PlayerOut, DamageFx none, MatchEvent (MatchStarted, StormPhase / warning, SupplyDrop, Eliminated by me → Elimination, YouPlaced > 1 → Defeat), InventorySync (item gained → PickupItem, ammo or material gained outside harvesting → PickupSupply, slot changed → SlotChange, reload finished → ReloadDone, used heal / shield → HealDone / ShieldDone), BuildController signals (BuildMode, MaterialChange), MoveState Slide → Slide, storm damage → StormHit, chest opened → ChestOpen, storm wind loop. ProgressToasts, ChestOpening and Toasts call cues directly (UiLevelUp, UiTierUp, UiQuest, UiAchievement, UiReward, UiChestCharge, UiChestReveal, UiNotify, UiError for "bad" toasts).
**Footsteps** for every visible character: one `Footstep` per `StepStuds` walked on the ground (0.7 × louder while sprinting is not needed; keep it simple), own steps without position. Roblox's own character sounds are silenced by AudioController, so nothing plays outside the volume settings.
Studio test function `PR_DevClient.AudioInfo` (BindableFunction) → `{ buses = { Master, Music, Sfx, Ui }, music = state, counts = { [cue] = plays }, voices = n, peak = AudioAnalyzer peak on the master }`.

## 76. Tests (orchestrator, Play)
T9.1 shake off · T9.2 HUD size 80 / 100 / 120 · T9.3 rebinding, swap, reserved key, rejoin · T9.4 controller zoom, menu by controller only · T9.5 phone 844 × 390 and tablet 1024 × 768 · T9.6 invalid saves refused · T9.7 every audio bus changes the measured level · T9.8 each graphics setting changes the picture · T9.9 auto pickup modes · T9.10 reset, discard, apply · T9.11 performance mode restores the player's own choices.

## 77. Phase 9 as built (deviations and additions)
- Place saved as version 41 on 2026-12-21 (not published). 20 client controllers, 18 services.
- **Test hooks**: `PR_DevClient` is a ScreenGui with ResetOnSpawn off, made by the client bootstrap in Studio only (a Folder in PlayerGui is wiped at every
  spawn). BindableEvents run deferred: wait a frame before you read `SettingsInfo`.
- **Default character sounds**: an empty `RbxCharacterSounds` LocalScript did not replace Roblox's own; AudioController silences them instead.
- **Cues**: `Build_<Material>` plays once, when the wall is placed, not again when it is finished. `ReloadStart` comes from the inventory snapshot.
  Thunder has a gap of 9 s and a range of 160. `Toasts:Show` takes an optional 4th parameter, the cue (a purchase plays `UiPurchase`).
- **HUD size**: `UIKit.HudMax()` is the biggest size that fits the screen (`HUD_MIN_W` = 1330 logical px for health box, hotbar and materials; phones
  100). The slider ends there and a saved bigger value is capped, so every step does something: 120 at 16:9, 110 at 1256 x 764, 100 on a phone or a 4:3 tablet.
- **Touch layout**: positions are px at button size 100 %, from the bottom-right corner, and the whole layout grows with TouchSize. On a phone, buttons
  bigger than 100 % also move up onto the hotbar (`PHONE_BAND` 70) instead of pushing it over the materials. Only controls that reach down into the hotbar
  band count for `GetReservedLeft` (320 at the default layout). The controls use the area below the Roblox top bar. The editor hides the menu while it is open.
- **Menu on a phone**: title, tabs and close button share one row. The dark layer reaches past the safe area.
- **Controller**: the menu takes the selection when Gamepad is the preferred input, or when something else was selected. LB / RB, B and the capture of a
  key never act twice: 0.1 s quiet after a capture or the touch editor (`QuietUntil`), and InputController ignores the press that closes the menu (B is also
  the build button). ButtonX does not close.
- **Gear button** in the match: 44 px, 56 on touch, 48 logical on big screens; toasts sit left of it. RESET is hidden on the OWNER page.
- `Hotbar.PROMPT_WIDTH` = 616, the width of the hotbar, so the prompt never covers the health box.
- The movement keys W A S D stay Roblox's own: they are reserved and cannot be rebound.
- Measured: camera reaches 90 % of a 15 stud jump after 0.40 / 0.20 / 0.11 s at sensitivity 50 / 100 / 200. Peak level on the master: lobby music 0.13 at 50 %,
  0.50 at 100 %, 0.13 with the master at 40 %; music, effects, menu sounds and master each measure 0 at 0 %.
- Not checked: a real phone, tablet or controller. Studio's simulator does not report a connected pad, so moving the selection was checked with the arrow keys
  (same Roblox navigation) and the pad buttons with simulated presses. Also not checked: saving in a real DataStore, two or more players.

# PHASE 10: OPTIMISATION, SECURITY, POLISH

## 78. Rules and baseline
- One change per measurement. "Before" (Studio, this PC, Image API off, one player): lobby 9.0 ms, match standing still 23.5 ms (p99 31), 300 walls 30.5 ms
  (275,588 Frames in Workspace). 84,000 to 90,000 GUI Frames with no walls. Loot alone cost 11 ms: 215 drops bobbed and pulsed every frame, on screen or not.
- Budgets: 16.7 ms on a mid-range PC with 24 players, 33 ms on a mid-range phone, under 8,000 parts per server, flat memory over 10 minutes.
- Principle: **only what the camera can see exists**. Off screen: no sprite, no animation, no property write.
- Looks, timings, sizes, sounds and gameplay values do not change. No setting changes meaning. Public functions named in earlier sections keep working.
- No new remotes. No thresholds or test tools in replicated containers. Studio hooks only behind `RunService:IsStudio()`.

## 79. RENDER: Sprites.SpriteRenderer, Sprites.SpriteAnimator
(The plan. Templates, `KEEP = 24` and the cache sizes were changed while measuring: section 86 is what is in the code.)
Same public API: `Mount(parent, set, anim, frame) → { Root, SetFrame(anim, frame), Destroy }`, `MountFrames(parent, set, anim) → { Count, SetFrame, SetShown, Destroy }`.
New: `SpriteRenderer.UsesImages() → boolean` (probes the Image API once with a 1 x 1 EditableImage, destroys it, remembers the answer; false in mosaic mode) and
`SpriteRenderer.Stats() → { images, imagesFree, rects, templates, mode = "image" | "mosaic" }`.
**Mosaic (Image API off)**
- Greedy rectangles instead of one-row runs: at the next unvisited opaque pixel, extend right while colour and alpha are equal and unvisited, then down while the whole row
  matches; mark; repeat. Every opaque pixel is covered exactly once by its own colour. Pure function `SpriteRenderer._rects(buf, w, h) → { {x,y,w,h,color,alpha} }`.
- One **template** Frame ("Mosaic", with its rectangle Frames) per frame key, never parented; showing a frame = `template:Clone()`. Property writes happen once, on the template.
- A Mount handle keeps the clones it has shown (key → Frame) and only switches `Visible`: the new one on, then the old one off, in the same step. At most `KEEP = 24` per
  handle; the least recently shown is destroyed first. Never ClearAllChildren + rebuild.
- `MountFrames` in mosaic mode mounts lazily: one Mount handle, SetFrame switches it, SetShown sets `Root.Visible`.
**Bounded caches**: rectangles 500 keys, templates 300 keys, least recently used goes first (templates are destroyed). EditableImages: each key counts its users (handles that show
it now); when more than 600 exist, unused ones are destroyed, oldest first; one in use is never destroyed. An evicted key is simply built again. Keep eviction O(1) amortised
(a tick counter per entry and a sweep down to 90 % when the limit is passed is fine).
**SpriteAnimator**: `opts.preload` uses `preloadedHandle` only when `UsesImages()`; in mosaic mode the normal Mount handle does the same without mounting everything. New
`animator:SetPaused(on)`: a paused animator is skipped by the shared Heartbeat and keeps its frame; Play / SetFlipped while paused store the state and show it at once.
Iterate without allocations; a destroyed animator leaves the list by swap-remove.

## 80. CULL: PixelRoyaleClient.ViewCull (new ModuleScript next to Controllers), LootSpriteController, PropSpriteController
**ViewCull** (side effects only from the first `new`): one RenderStepped connection for all groups.
`GetRect() → minX, minZ, maxX, maxZ` = the ground area (plane Y = MapConfig.GroundY) under the four viewport corners of CurrentCamera, refreshed at most 10 times a second and when the
camera has moved more than 4 studs. `InView(pos: Vector3, margin: number?) → boolean`. `Stats() → { [name] = { total, shown } }`.
`ViewCull.new({ name, show = 16, hide = 30, perFrame = 6, onShow = fn(key), onHide = fn(key) }) → group` with `Add(key, pos, radius?)`, `Move(key, pos)`, `Remove(key)` (calls onHide
when it was shown), `IsShown(key)`, `Refresh()` (everything now, no budget), `Shown` (a set, read only), `Destroy()`.
A key is shown when its position is within `show` + radius studs of the rectangle and hidden when farther than `hide` + radius. Keys live in a grid of 32-stud cells, so a pass only
looks at cells under the rectangle. New keys are shown nearest first, `perFrame` per frame; after a jump of the view (more than 60 studs between two refreshes, or the first
refresh) the budget is 40 per frame until the queue is empty. `Add` of a key inside the view is shown in the same or the next frame. onShow / onHide run in pcall (one warning per group).
No table is allocated per frame when nothing changes.
**LootSpriteController**: a drop has only a light record { part, set, rarity, phase, count } until it is shown. Shown: icon billboard, count billboard, glow part (exactly as today), all
from pools: icon billboards pooled per sprite set key (Adornee and offset are set again, `Enabled` true), glow parts and count billboards from one pool each. Hidden: Adornee nil,
Enabled false, back to the pool. Pooled GUIs live in `Workspace.PR_Sprites` (client folder), not in the part. Bob and pulse only for `group.Shown`, at 30 steps a second; the glow
Transparency is written in steps of 0.05, only when it changes. Pools keep at most 24 free entries per key, the rest is destroyed. PixelArt "still" behaviour stays.
**PropSpriteController**: the same for props: light record until shown; pooled billboard per set key. On show apply the live state: Opened → "open" frame, Destroyed → stays hidden,
pixel size, offset. Shadows are pooled and shown with the prop; the Shadows setting still empties the folder. `_shake`, `_chips`, cues, `SetPropAnim` work for shown props and do
nothing visible for hidden ones (the state is applied on show). A shake never leaves an offset behind on a pooled billboard. A falling supply crate moves: call
`group:Move` while its `Landed` is false (10 times a second at most). Destroying of a part always frees its visuals.

## 81. WORLD: WallRenderController, CharacterSpriteController
**Walls** use `ViewCull.new({ name = "Walls", perFrame = 4 })`. A hidden wall has a record and its attribute connections, no GUI and no shadow.
- Two SurfaceGuis per shown wall instead of three: the cap (Top) and one long side. H walls (long in X): always the +Z side (`Back`), the camera looks from +Z. V walls: the side
  toward the camera, `Right` when camera X is greater than the wall's X, else `Left`; checked in `_update`, switched by writing `gui.Face`, with 2 studs of hysteresis.
- Wall visuals { cap gui, side gui, flash, scaffold, mounted sprites } are pooled by material | skin | state | orientation (cap turned or not), at most 6 free per key and 60 in total,
  Adornee instead of Parent, in `Workspace.PR_Sprites`. A pooled visual comes back with rise offset 0, flash and scaffold hidden. Damage state changes swap the visual.
- HP bar: made on the first damage while shown, from a pool, given back when its 2 s are over.
- `_update` loops only over shown walls, and writes a property only when its value changes. Becoming visible while under construction shows scaffold and the right state with no
  rise animation; the finished flash and dust only play for shown walls. Break debris, hit chips, Recent skins and the Build cue behave as today.
- `Studio only`: BindableFunction `PR_DevClient.WallStats` → `{ walls, shown, free }`.
**Characters**: one shared Heartbeat loop instead of one connection per character. A character out of view (`ViewCull.InView(root position, 14)`) has `billboard.Enabled = false`, a paused animator, no
dust, ambient or held-item work and a hidden name tag; coming back into view shows the right animation and flip in the same frame. The local character is always in view. Property
writes only on change (name tags too: position rounded to whole pixels). Death shrink, emotes, swings, reskin and spectating behave as today.
- `Studio only`: BindableFunction `PR_DevClient.Crowd(n: number) → number` makes n stand-in characters for load tests (0 removes them): client-only anchored StarterCharacter clones under
  `Workspace.PR_ClientFX`, a Configuration object as the stand-in player (attributes SkinId, BlasterSkin, Shield, MaxShield; skins spread over the palette list), each walking a circle of 10 to 60
  studs around the local player with a weapon in hand, drawn by exactly the same code as real players. The drawing code must take speed from a function so anchored stand-ins animate.

## 82. SECURITY (server)
Threats, most serious first, and the answer:
| Threat | Answer |
|---|---|
| Hovering or sinking (shots are flat, so the player cannot be hit) | height check, put back on the ground |
| Teleport and speed, also for a single pickup, chest or shot | distance budget, checked again at every action |
| Walking through walls | wall crossing check |
| Pickaxe hits through walls, shots fired from inside a wall (bugs, no cheat needed) | line of sight for melee, no shot from inside a wall |
| Reach claims, malformed or flooding requests | existing checks, now logged |
| Economy, purchases, saves | audited in Phases 6 to 9: one synchronous commit, receipts only in ReceiptService, session lease. No change |
| Seeing players off screen | accepted: positions must replicate for 24 players on one map |
**SSS.PixelRoyale.SecurityConfig** (orchestrator, read-only): every threshold and the mode of each rule: "enforce" | "log" | "off".
**Services.AntiCheatService** (Priority 61). Never kicks, never bans, never tells the player. It refuses, puts back and logs.
- `NoteMove(player, position)`: every server-made move calls it before or right after moving (PlayerService: spawn in the arena, lobby). The record waits for the character to arrive
  within SettleRadius; after SettleTime it is put there. CharacterAdded starts a new waiting record.
- `CanAct(player) → boolean`: samples the position now; false while a correction is pending or when this sample broke an enforced rule. Players that are not Alive or have no record → true (the
  handlers have their own checks). Never errors.
- `Reach(player, action, distance, limit)`: called by a handler that refuses for distance; logs rule "Reach" when distance > limit x ReachFactor + ReachSlack.
- `Flag(player, rule, detail)`: score, ring buffer (last 100), one `warn` per player and rule each LogEvery seconds:
  `[Security] Speed user=123 moved 212.0 in 0.10 s, allowed 34.1 | ping 80 ms | server 16 ms | v41`. Nothing else is stored; it goes away with the server.
- Loop: Heartbeat, every CheckEvery seconds with the real dt, only players with Alive = true and a living character. A server hitch (dt > HitchTime) resets baselines instead of judging.
  1. Not finite, or outside the arena by more than BoundsMargin → rule Bounds.
  2. Speed: budget of studs, refilled with WalkSpeed x SpeedFactor x dt up to BurstStuds + refill x min(ping, PingMax); flat distance is taken out; below 0 → rule Speed.
     WalkSpeed = GameConfig.WalkSpeed, never the value on the Humanoid the client owns.
  3. Height: ray down from the root against everything but characters, loot and effects. Farther than HoverHeight, or root below ground, for HoverTime → rule Hover.
  4. Walls: the straight line from the last good position to this one crosses a wall of BuildService that is older than WallAge + ping, and the shorter way around its ends (the run of
     touching walls in line counts as one wall, up to 3 each way) is longer than the distance the player can have moved (WalkSpeed x SpeedFactor x time since the last changed position,
     clamped to 0.35 s, + WallSlack) → rule Noclip.
  Broken + enforce: PivotTo the last good position (keep rotation), zero velocity, wait for arrival like NoteMove. Broken + log: only the flag, baseline moves on.
- Safety: when a rule flags at least 3 different players and more than 30 % of the living players inside 60 s, it drops to "log" for the rest of the server and warns once.
- Studio hooks in ServerStorage.PR_DevHooks: `Sec_State(userId) → JSON { rules, flags = {rule = n}, score, recent }`, `Sec_Mode(rule, mode) → boolean`, `Sec_Clear(userId)`.
**SSS.PixelRoyale.FxCast** (ModuleScript): `Near(remote, kind, data, posA, posB?)` fires only to players who can see or hear it: a player in the match who is not Alive (spectator) always, everybody
else when their character is within SecurityConfig.FxRadius studs (flat) of posA or posB. Used for CombatFx Shot, WallHit, Harvest, PropBreak, Melee (CombatService) and Break (BuildService).
**CombatService**: `_onFire` asks `CanAct` after the cheap checks; `_melee` skips a target when a wall stands between (ray against the Walls folder only), so the wall takes the hit;
`_canFire` is false while the root point is inside a wall. **LootService** pickup and chest, **BuildService** build: `CanAct`, and `Reach` when refused for distance.
**PlayerService**: sets `Humanoid.WalkSpeed = GameConfig.WalkSpeed`, JumpPower 0 on every spawn (single source: the value 22 written in section 6 was never in effect, StarterCharacter carries 16;
GameConfig is now 16, the speed the game has always been played at) and calls NoteMove. Missing AntiCheatService = everything allowed (tolerate nil registry entries).

## 83. POLISH: Controllers.WorldFxController (new, Priority 96), UI.StormArrow (new)
Gaps found against brief section 14: shield effects, item pickups, chest opening in the world, equipment use; and the storm says "IN THE STORM!" but not where to go.
**WorldFxController**: short pixel effects through `PixelFx.PlayWorld` (specs in effect pixels, 0.2 studs each; Particles and ReducedFlashing are already handled there), only for things in view
(`ViewCull.InView(pos, 10)`), at most 8 new effects per 0.1 s:
| Moment | Seen from | Look |
|---|---|---|
| Shield hit | `Shield` of any Alive player goes down | ring of blue squares pushed outward around the body, 0.3 s |
| Shield broken | reaches 0 from above | bigger burst: blue and white shards with gravity, 0.45 s |
| Shield gained | goes up | blue squares rising inward from a ring, 0.5 s |
| Healed | own or other Humanoid health goes up by 5 or more in one step | green plus signs or squares rising, 0.5 s |
| Item in use | character attribute `Using` set | small motes in the item's colour every 0.25 s while it lasts |
| Pickup | a loot drop is removed while an Alive player stands within 9 studs | 6 squares in the rarity colour flying toward that player, 0.25 s |
| Chest or supply crate opened | `Opened` becomes true | gold and rarity-coloured fountain with gravity, 0.6 s |
Spawning (attribute set from nil, respawn, match start) never plays an effect. Clean connections when a player or character goes.
**UI.StormArrow** (client, created by WorldFxController): one pixel arrow (built from Frames or a SpriteRenderer sprite, 3 px outline INK) on a circle of 120 logical px around the screen point of the local
character, pointing to the nearest point of the target circle (State StormTargetX / Z / Radius), under it the distance ("84 M", 1 stud = 1 M). Shown while Alive, InProgress and StormPhase ≥ 1 and the player
is outside the target circle: white outside the target, red while also outside the present circle (same formula as StormController). Hidden inside, when dead, in the lobby, and when a menu is open.
Updated 20 times a second, written only on change. Its own ScreenGui, DisplayOrder 4 (under the HUD), never over the hotbar or panels on a phone.

## 84. Executor rules for Phase 10
Edit only the files you own, in Studio (datamodel Edit). `src/` in the repository is a read-only copy of the same code for reading. Never start or stop Play, never save or publish, never touch settings of the place.
After writing: every changed script compiles (`loadstring` is off: `require` a clone in Edit where the module allows it) and give an honest report: what is done, what is not, what you could not check.
Side effects only in Init / Start. Comments short and in English, no phase history. No `wait()`, no per-frame allocation in loops, no `while true` without a wait.

## 85. Tests (orchestrator, Play)
T10.1 frame time: lobby, match, 300 walls, 24 characters, moving · T10.2 parts · T10.3 memory and caches over 10 minutes and repeated matches · T10.4 junk requests on every remote with state compared before and after ·
T10.5 teleport, speed, hover, sink, wall crossing and long reach refused and logged; normal play (walk, sprint, slide, slide around wall ends, building while running, lag of 300 ms) flags nothing · T10.6 manifest.

## 86. Phase 10 as built (deviations and additions)
**Measured** (Studio on one PC, Image API off, average ms per frame, before → after): lobby 9.0 → 6.2; match standing still 22.6-24.4 → 6.1; 300 walls 30.5 → 9.3;
stand-in characters on screen: 4 = 6.3, 8 = 9.0-9.4, 14 = 16.5-22.7, 23 = 24.9 (before: 335-345). Runs differ by a few ms. The 16.7 ms target is not met from about 14 characters on
screen while the Image API is off.
**Image API on** (since 2026-12-22, same PC but busier, no stand-ins = 7.8-10.0): 4 = 10.6, 8 = 13.3, 14 = 10.7-10.9, 23 = 9.5-13.4, and 18.9 in the first seconds with 23 while
their images were made. 23 different skins use 540 to 600 images, about the limit of 600; most of them are unused at any moment. Lobby and one match looked at in Play; other screens,
the phone layout and memory over several matches have not been checked in this mode.

**SpriteRenderer (mosaic)**
- No templates. A handle keeps every frame it has shown under its own root and only switches `Visible`: moving a frame in or out of the tree costs about 1.7 ms, `Visible` almost nothing.
- One limit for all hidden frames together: `HIDDEN_LIMIT` = 60,000 rectangles, longest hidden first. Rectangle lists: 200 keys. EditableImages: 600, only unused ones are destroyed.
- `BUILD_BUDGET` = 2 ms per frame: a handle that already shows something waits for its next frame, so a crowd coming into view does not freeze the game.
- `Stats()` → `{ mode, images, imagesFree, rects, hidden, waiting }`. Studio only: BindableFunction `PR_DevClient.SpriteStats`.
- Moving, turning or resizing a parent lays out hidden frames too. So: draw animated sprites on a canvas of a fixed pixel size.

**Characters** are drawn on a board: an invisible anchored part (`PR_CharacterBoard` in `Workspace.PR_Sprites`) turned to the camera, with a SurfaceGui of a fixed canvas size (4 canvas px per
sprite pixel). A BillboardGui changes its pixel size with the camera distance, and each change laid out every rectangle again.
- **A SurfaceGui is cut off at the edge of its part, also with `ClipsDescendants = false`.** The board is therefore `REACH_PX` = 32 sprite pixels larger than the sprite on every side, and
  everything hangs in the Frame `Canvas` in its middle. The longest blaster reaches 27 px, emote particles about 25 px. A longer item needs a larger `REACH_PX`.
- Held items turn in steps: 3 degrees for your own, 6 for others. The death shrink tweens the board's size.

**Pools**: spare prop sprites and spare loot icons: at most 24 per sprite type and 64 in all, per controller. Walls: 6 per key, 60 in all.

**Screen space**: `WorldToViewportPoint` counts from the corner of the device safe area. A ScreenGui that places things with it uses `ScreenInsets.DeviceSafeInsets` with
`ClipToDeviceSafeArea = false` (name tags, storm pointer). With `None` they sit beside their place on a phone with a notch.
- StormArrow: a compass needle; it stays between the storm panel and the bottom bar on every screen, and its distance label moves beside it where it would cover the player's head.
- EndScreen: the dark backdrop is its own oversized Frame, so it also covers the area beside a notch.
- `UIKit.FitPixels(w, h, maxW, maxH)`: size of one sprite pixel for previews. Whole numbers on desktop; quarter steps on a phone, where whole numbers made larger skins tiny.

**Security**: section 82 as planned; values in `SecurityConfig`. Two lessons from testing: weapon rays ignore parts that do not collide, so a test target must have `CanCollide = true`; and the place
owner may use owner tools, so junk-request tests need a non-owner. Walk speed is 16 (`GameConfig.WalkSpeed`).

**Tests**: `tests/` in the repository. Results: ROADMAP, "Phase 10 results".
