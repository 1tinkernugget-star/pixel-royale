-- CharacterSpriteController (Priority 40)
-- Renders every character as a pixel-sprite BillboardGui with a name label, bars for
-- other players, a client-only drop shadow, walk/idle animation and flip.
-- One shared Heartbeat (_stepAll) drives every character through rec.step. A character
-- out of view is hidden and does no drawing work; its movement state is still tracked.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local CharacterSpriteController = {
	Name = "CharacterSpriteController",
	Priority = 40,
}

local INK = Color3.fromRGB(18, 12, 36)
local HEALTH_COLOR = Color3.fromRGB(75, 214, 90)
local SHIELD_COLOR = Color3.fromRGB(71, 168, 255)
local LOCAL_TOP = 0.6        -- studs above sprite: name only (local player)
local OTHER_TOP = 1.6        -- studs above sprite: name + health + shield (others)
local DEFAULT_SKIN = "Default"
local HRP_CENTRE_HEIGHT = 2 -- HRP centre sits this far above the ground
local NAME_GAP_PX = 3 -- screen pixels between the top edge of the sprite and the bottom of the name tag
local NAME_W_PX = 220
local NAME_H_PX = 24
local NAME_TEXT_PX = 18
local CULL_MARGIN = 14 -- studs outside the view rectangle that still count as in view
-- Studio crowd hook (stand-in characters for load tests)
local CROWD_MAX = 200
local BOARD_DEPTH = 0.05 -- thickness of the invisible part a character sprite is drawn on (studs)
local CANVAS_PX = 4 -- canvas pixels per sprite pixel on that board
local REACH_PX = 32 -- free sprite pixels round the sprite on its board: a SurfaceGui is cut off at the edge of its part (the longest blaster reaches 27)
local HELD_STEP_DEG = 3 -- your own held item turns in steps of this many degrees
local HELD_STEP_OTHERS = 6 -- the same for everyone else (6 degrees move a blaster's tip by about one sprite pixel)
local CROWD_MIN_R, CROWD_MAX_R = 10, 60   -- circle radius, studs
local CROWD_WALK, CROWD_SPRINT = 5, 12    -- speeds, studs per second
local CROWD_AIM_SPEED = 20                -- degrees per second

function CharacterSpriteController:Init(registry)
	self.Registry = registry
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	local util = pr:WaitForChild("Util", 10)
	local sprites = pr:WaitForChild("Sprites", 10)
	self.Trove = require(util:WaitForChild("Trove", 10))
	self.Constants = require(pr:WaitForChild("Constants", 10))
	self.SpriteForge = require(sprites:WaitForChild("SpriteForge", 10))
	self.SpriteAnimator = require(sprites:WaitForChild("SpriteAnimator", 10))
	self.SpriteRenderer = require(sprites:WaitForChild("SpriteRenderer", 10))
	self.SettingsState = require(pr:WaitForChild("SettingsState", 10))
	self.Palettes = require(sprites:WaitForChild("Palettes", 10))
	self.PixelFx = require(script.Parent.Parent:WaitForChild("UI", 10):WaitForChild("PixelFx", 10))
	-- ViewCull is optional here: without it every character counts as in view.
	local viewCullModule = script.Parent.Parent:FindFirstChild("ViewCull")
	self.ViewCull = if viewCullModule then require(viewCullModule) else nil
	-- Skin particles and dust colours (SkinArt.Fx); optional, the base look works without them.
	local artModule = sprites:FindFirstChild("SkinArt")
	if artModule then
		local okArt, art = pcall(require, artModule)
		if okArt and type(art) == "table" and type(art.Fx) == "table" then
			self.SkinFx = art.Fx
		end
	end
	local gameConfig = require(pr:WaitForChild("Config", 10):WaitForChild("GameConfig", 10))
	self.PixelSize = gameConfig.PixelSize or 0.2
	local mapConfig = require(pr:WaitForChild("Config", 10):WaitForChild("MapConfig", 10))
	self.GroundY = mapConfig.GroundY or 0
	self.Players = {}
	self.Records = {}      -- every live character record, stepped by _stepAll
	self.CullReady = false -- true once the view rectangle exists; before that everyone counts as in view
	self.CrowdList = {}    -- Studio crowd stand-ins
	self.CrowdConn = nil
end

function CharacterSpriteController:Start()
	RunService.RenderStepped:Connect(function()
		self:_updateNameTags()
	end)
	RunService.Heartbeat:Connect(function(dt)
		self:_stepAll(dt)
	end)
	for _, player in ipairs(Players:GetPlayers()) do
		self:_trackPlayer(player)
	end
	Players.PlayerAdded:Connect(function(player)
		self:_trackPlayer(player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		self:_untrackPlayer(player)
	end)
	task.spawn(function()
		self:_bindDev()
	end)
end

-- One Heartbeat for all characters. A character that errors is warned about once and keeps going next frame.
function CharacterSpriteController:_stepAll(dt)
	local now = os.clock()
	self.CullReady = self:_cullReady()
	local records = self.Records
	for i = #records, 1, -1 do
		local rec = records[i]
		local ok, err = pcall(rec.step, dt, now)
		if not ok and not rec.warned then
			rec.warned = true
			warn("[CharacterSpriteController] character update failed: " .. tostring(err))
		end
	end
end

-- Workspace.PR_Sprites holds every client-only sprite part (walls, loot and props use it too).
function CharacterSpriteController:_boardFolder()
	local folder = workspace:FindFirstChild("PR_Sprites")
	if folder == nil then
		folder = Instance.new("Folder")
		folder.Name = "PR_Sprites"
		folder.Parent = workspace
	end
	return folder
end

function CharacterSpriteController:_addRecord(rec)
	local list = self.Records
	rec.index = #list + 1
	list[rec.index] = rec
end

-- Swap-remove, so the loop stays O(1) per character.
function CharacterSpriteController:_removeRecord(rec)
	local list = self.Records
	local i = rec.index
	if i == nil or list[i] ~= rec then
		return
	end
	local last = list[#list]
	list[i] = last
	last.index = i
	list[#list] = nil
	rec.index = nil
end

-- True when the camera's view rectangle exists (ViewCull has computed it).
function CharacterSpriteController:_cullReady()
	if self.ViewCull == nil then
		return false
	end
	local ok, minX = pcall(self.ViewCull.GetRect)
	return ok and minX ~= nil
end

function CharacterSpriteController:_inView(pos)
	if not self.CullReady then
		return true
	end
	return self.ViewCull.InView(pos, CULL_MARGIN) ~= false
end

function CharacterSpriteController:_trackPlayer(player)
	if self.Players[player] then
		return
	end
	local trove = self.Trove.new()
	local st = { trove = trove, charTrove = nil, rec = nil, character = nil }
	self.Players[player] = st
	trove:Add(player.CharacterAdded:Connect(function(character)
		self:_onCharacter(player, character)
	end))
	trove:Add(player.CharacterRemoving:Connect(function()
		self:_clearCharacter(player)
	end))
	trove:Add(player:GetAttributeChangedSignal(self.Constants.PlayerAttr.SkinId):Connect(function()
		self:_reskin(player)
	end))
	if player.Character then
		self:_onCharacter(player, player.Character)
	end
end

function CharacterSpriteController:_untrackPlayer(player)
	local st = self.Players[player]
	if not st then
		return
	end
	self:_clearCharacter(player)
	st.trove:Clean()
	self.Players[player] = nil
end

-- A stand-in (Studio crowd) is a Configuration with a cloned body; it is tracked like a player.
function CharacterSpriteController:_trackStandIn(cfg, clone, standIn)
	local trove = self.Trove.new()
	local st = { trove = trove, charTrove = nil, rec = nil, character = nil, standIn = standIn }
	self.Players[cfg] = st
	trove:Add(cfg)
	trove:Add(clone)
	trove:Add(cfg:GetAttributeChangedSignal(self.Constants.PlayerAttr.SkinId):Connect(function()
		self:_reskin(cfg)
	end))
	self:_onCharacter(cfg, clone)
end

function CharacterSpriteController:_untrackStandIn(cfg)
	local st = self.Players[cfg]
	if not st then
		return
	end
	self:_clearCharacter(cfg)
	st.trove:Clean()
	self.Players[cfg] = nil
end

function CharacterSpriteController:_clearCharacter(player)
	local st = self.Players[player]
	if not st then
		return
	end
	st.character = nil
	if st.charTrove then
		local old = st.charTrove
		if st.rec and st.rec.emote then
			local handle = st.rec.emote
			st.rec.emote = nil
			handle:Stop()
		end
		st.charTrove = nil
		st.rec = nil
		st.nameInfo = nil
		old:Clean()
	end
end

function CharacterSpriteController:_skinOf(player)
	local id = player:GetAttribute(self.Constants.PlayerAttr.SkinId)
	local chars = self.Palettes.Characters or {}
	if type(id) ~= "string" or chars[id] == nil then
		id = DEFAULT_SKIN
	end
	return id
end

-- Builds the sprite set for a skin; falls back to Default if the build fails.
function CharacterSpriteController:_buildSet(skin)
	local ok, set = pcall(self.SpriteForge.BuildCharacter, skin)
	if ok and type(set) == "table" then
		return set
	end
	warn("[CharacterSpriteController] BuildCharacter failed for " .. tostring(skin) .. ": " .. tostring(set))
	if skin ~= DEFAULT_SKIN then
		return self:_buildSet(DEFAULT_SKIN)
	end
	return nil
end

function CharacterSpriteController:_onCharacter(player, character)
	local st = self.Players[player]
	if not st then
		return
	end
	self:_clearCharacter(player)
	st.character = character
	local ctrove = self.Trove.new()
	st.charTrove = ctrove
	task.spawn(function()
		local hrp = character:WaitForChild("HumanoidRootPart", 10)
		local humanoid = character:WaitForChild("Humanoid", 10)
		if not hrp or not humanoid or st.charTrove ~= ctrove then
			return
		end
		self:_buildCharacter(player, character, hrp, humanoid, ctrove, st)
	end)
end

-- Held item grip, in sprite pixels of the 24x32 body (x from the left, y from the top).
local HAND_PX_X = 17
local HAND_PX_Y = 17

-- Sprint "gun up": the grip moves to the raised right hand (Templates ARMS.RightHold) and the item turns up past
-- the head. Firing brings it back to the aim first (MovementController waits 0.08 s before the shot).
local SPRINT_GRIP_X = 20
local SPRINT_GRIP_Y = 17
local SPRINT_GUN_DEG = 72                -- item angle while sprinting, toward the facing side (90 = straight up)
local GUN_UP_TIME = 0.12                 -- aim -> up
local GUN_DOWN_TIME = 0.07               -- up -> aim
local RUN_BOB = { -4, 0, 3, -4, 0, 3 }   -- extra item angle per run frame: the muzzle dips on each footfall
local RUN_FPS = 13
local RUN_MIN_SPEED = 4                  -- slower than this, a sprinting character shows the walk / idle
local SLIDE_IN_TIME = 0.05
local SLIDE_OUT_TIME = 0.1
local TRAIL_EVERY = 0.05
local DUST_RANGE = 140                   -- no dust for characters further than this from the camera (flat studs)

local function lerpAngle(a: number, b: number, t: number): number
	return a + ((b - a + 180) % 360 - 180) * t
end

-- Dust puffs (PixelFx.PlayWorld specs, in effect pixels). Angle 0 = up, 90 = right. [false] = facing right (dust
-- kicked back to the left), [true] = facing left.
local DUST_COLORS = { Color3.fromRGB(232, 222, 196), Color3.fromRGB(198, 184, 152), Color3.fromRGB(250, 246, 234) }
local function dustPair(count, angle, speed, size, life, gravity, colors)
	local function spec(a)
		return {
			duration = 0.04,
			extent = 32,
			bursts = {
				{ t = 0, count = count, shape = "square", colors = colors or DUST_COLORS, angle = a, speed = speed, size = size, life = life, gravity = gravity },
			},
		}
	end
	return { [false] = spec(angle), [true] = spec({ 360 - angle[2], 360 - angle[1] }) }
end
local DUST_ARGS = {
	Step = { 3, { 250, 315 }, { 10, 26 }, { 1, 2 }, { 0.2, 0.32 }, 40 },
	Trail = { 2, { 245, 325 }, { 12, 30 }, { 1, 2 }, { 0.22, 0.36 }, 30 },
	SlideStart = { 8, { 200, 340 }, { 16, 42 }, { 1, 3 }, { 0.28, 0.42 }, 25 },
}
local DUST = {}
for kind, a in DUST_ARGS do
	DUST[kind] = dustPair(a[1], a[2], a[3], a[4], a[5], a[6])
end
-- Dust in a skin's colours (SkinArt.Fx.Character[skin].dust), built once per skin and kind.
local skinDust = {}
local function dustSpec(kind, flipped, skin, colors)
	local pair = DUST[kind]
	if colors and skin then
		local key = skin .. ":" .. kind
		pair = skinDust[key]
		if pair == nil then
			local a = DUST_ARGS[kind]
			pair = dustPair(a[1], a[2], a[3], a[4], a[5], a[6], colors)
			skinDust[key] = pair
		end
	end
	return pair[flipped == true]
end
local AMBIENT_HEIGHT = 1.2 -- studs above the root: about the middle of the body sprite

-- Melee (pickaxe) swing, played by PlaySwing for every player who swings. Keys in seconds: rest, wind-up with the
-- head up and back over the shoulder, a fast strike through the aim, a short contact hold, an eased return.
-- deg turns the held item about the hand (+ = head swings down toward the aim, mirrored when facing left);
-- dx / dy move the body sprite in whole sprite pixels (+dx = toward the facing side, +dy = down). `e` eases into the key.
local SWING_KEYS = {
	{ t = 0.00, deg = 0, dx = 0, dy = 0 },
	{ t = 0.06, deg = -105, dx = -1, dy = -1, e = "out" }, -- anticipation: lean back, pick raised
	{ t = 0.085, deg = -35, dx = 0, dy = 0, e = "in" }, -- breakdown: accelerating down
	{ t = 0.105, deg = 40, dx = 2, dy = 1, e = "linear" }, -- contact: head through the target, body lunges in
	{ t = 0.17, deg = 33, dx = 2, dy = 1, e = "out" }, -- contact hold (2 frames at 30 fps) with a tiny settle
	{ t = 0.34, deg = 0, dx = 0, dy = 0, e = "inOut" }, -- recover to rest
}
local SWING_LEN = SWING_KEYS[#SWING_KEYS].t
local SWING_STRIKE = 0.095 -- when the head passes the aim (the arc pixels are drawn then)
CharacterSpriteController.SwingStrikeTime = SWING_STRIKE

local EASE = {
	linear = function(a) return a end,
	["in"] = function(a) return a * a end,
	out = function(a) return 1 - (1 - a) * (1 - a) end,
	inOut = function(a) return a < 0.5 and 2 * a * a or 1 - (-2 * a + 2) ^ 2 / 2 end,
}

-- (deg, dx, dy) of the swing t seconds after it started.
local function sampleSwing(t: number): (number, number, number)
	if t <= 0 then
		return 0, 0, 0
	end
	for i = 2, #SWING_KEYS do
		local b = SWING_KEYS[i]
		if t < b.t then
			local a = SWING_KEYS[i - 1]
			local f = EASE[b.e or "linear"]((t - a.t) / (b.t - a.t))
			return a.deg + (b.deg - a.deg) * f, math.round(a.dx + (b.dx - a.dx) * f), math.round(a.dy + (b.dy - a.dy) * f)
		end
	end
	return 0, 0, 0
end

-- Skin key for a held item (Phase 6): blasters use the owner's BlasterSkin attribute, the pickaxe its PickaxeSkin.
function CharacterSpriteController:_heldSkin(player, itemId, kind)
	local attrs = self.Constants.CosmeticAttr or {}
	if itemId == "Pickaxe" then
		return player:GetAttribute(attrs.PickaxeSkin or "PickaxeSkin")
	elseif kind == "Weapon" then
		return player:GetAttribute(attrs.BlasterSkin or "BlasterSkin")
	end
	return nil
end

local function getItemConfig()
	local ok, mod = pcall(function()
		return require(ReplicatedStorage.PixelRoyale.Config.ItemConfig)
	end)
	if ok and type(mod) == "table" then
		return mod
	end
	return nil
end

-- itemId, rarity, kind of the equipped item when it is drawn in hand (weapon or melee), else nil.
function CharacterSpriteController:_heldInfo(character)
	local attrs = self.Constants.CharAttr
	local itemId = character:GetAttribute(attrs.EquippedItem)
	if type(itemId) ~= "string" or itemId == "" then
		return nil
	end
	local cfg = getItemConfig()
	local item = cfg and cfg.Items and cfg.Items[itemId]
	if not item or item.kind == "Consumable" or item.kind == "Ammo" then
		return nil
	end
	local rarity = character:GetAttribute(attrs.EquippedRarity)
	if type(rarity) ~= "string" then
		rarity = "Common"
	end
	return itemId, rarity, item.kind
end

-- Aim in degrees: the live value for the local player, the replicated attribute for everyone else.
function CharacterSpriteController:_aimOf(character, isLocal)
	if isLocal then
		local combat = self.Registry and self.Registry.CombatController
		if combat and combat.GetAimAngle then
			return combat:GetAimAngle()
		end
	end
	return tonumber(character:GetAttribute(self.Constants.CharAttr.AimAngle)) or 0
end

-- "None" | "Sprint" | "Slide": the live state for the local player, the replicated MoveState for everyone else.
function CharacterSpriteController:_moveStateOf(character, isLocal)
	if isLocal then
		local move = self.Registry and self.Registry.MovementController
		if move and move.GetState then
			return move:GetState()
		end
	end
	local state = character:GetAttribute(self.Constants.CharAttr.MoveState or "MoveState")
	return if type(state) == "string" then state else "None"
end

-- Skin effects of a character sprite set (SkinArt.Fx.Character[skin]), or nil.
function CharacterSpriteController:_charFx(set)
	local list = self.SkinFx and self.SkinFx.Character
	return list and set and set.skin and list[set.skin] or nil
end

local function nearCamera(pos)
	local cam = workspace.CurrentCamera
	if cam == nil then
		return false
	end
	local camPos = cam.CFrame.Position
	return Vector2.new(pos.X - camPos.X, pos.Z - camPos.Z).Magnitude <= DUST_RANGE
end

-- A skin's ambient particles around the body (sparkles, smoke, motes). Skipped far from the camera.
function CharacterSpriteController:_ambient(hrp, spec)
	if self.PixelFx == nil or spec == nil or self.SettingsState.ParticleScale() <= 0 or not nearCamera(hrp.Position) then
		return
	end
	pcall(self.PixelFx.PlayWorld, hrp.Position + Vector3.new(0, AMBIENT_HEIGHT, 0), spec, { maxDistance = 200 })
end

-- One dust puff at a character's feet, kicked away from the facing side, in the skin's dust colours when it has
-- them. Skipped far from the camera.
function CharacterSpriteController:_dust(hrp, flipped, kind, set)
	if self.PixelFx == nil or self.SettingsState.ParticleScale() <= 0 then
		return
	end
	local pos = hrp.Position
	if not nearCamera(pos) then
		return
	end
	local fx = self:_charFx(set)
	local back = flipped and 0.5 or -0.5
	local spec = dustSpec(kind, flipped, set and set.skin, fx and fx.dust)
	local ok, err = pcall(self.PixelFx.PlayWorld, pos + Vector3.new(back, 0.35 - HRP_CENTRE_HEIGHT, 0), spec, { maxDistance = 200 })
	if not ok and not self.dustWarned then
		self.dustWarned = true
		warn("[CharacterSpriteController] dust failed: " .. tostring(err))
	end
end

local function makeBar(parent, yStuds, heightStuds, total, color)
	local back = Instance.new("Frame")
	back.Name = "Back"
	back.BackgroundColor3 = INK
	back.BorderSizePixel = 0
	back.Position = UDim2.fromScale(0.1, yStuds / total)
	back.Size = UDim2.fromScale(0.8, heightStuds / total)
	back.Parent = parent
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BackgroundColor3 = color
	fill.BorderSizePixel = 0
	fill.Size = UDim2.fromScale(1, 1)
	fill.Parent = back
	return fill
end

local function setFill(fill, ratio)
	local r = math.clamp(ratio, 0, 1)
	if fill.Size.X.Scale ~= r then
		fill.Size = UDim2.fromScale(r, 1)
	end
end

-- Pauses or resumes a SpriteAnimator (SetPaused when the animator has it).
local function setPaused(animator, on)
	if type(animator.SetPaused) == "function" then
		animator:SetPaused(on)
	else
		animator.playing = not on
	end
end

function CharacterSpriteController:_buildCharacter(player, character, hrp, humanoid, ctrove, st)
	local ps = self.PixelSize
	local isLocal = player == Players.LocalPlayer
	local set = self:_buildSet(self:_skinOf(player))
	if not set then
		return
	end

	local top = isLocal and LOCAL_TOP or OTHER_TOP
	local spriteH = set.height * ps
	local total = spriteH + top
	local width = set.width * ps

	-- The sprite is drawn on a board: an invisible part that faces the camera (its rotation is fixed in this game) with a
	-- SurfaceGui of a fixed canvas size. A BillboardGui changes its pixel size whenever its distance to the camera changes,
	-- and each change lays out every pixel rectangle of every animation frame again. The sprite's bottom edge sits on the
	-- ground.
	local boardOffset = Vector3.new(0, total / 2 - HRP_CENTRE_HEIGHT, 0)
	local reach = REACH_PX * ps
	local boardSize = Vector3.new(width + 2 * reach, total + 2 * reach, BOARD_DEPTH)
	local board = Instance.new("Part")
	board.Name = "PR_CharacterBoard"
	board.Anchored = true
	board.CanCollide = false
	board.CanQuery = false
	board.CanTouch = false
	board.CastShadow = false
	board.Transparency = 1
	board.Size = boardSize
	board.CFrame = CFrame.new(hrp.Position + boardOffset) * workspace.CurrentCamera.CFrame.Rotation
	board.Parent = self:_boardFolder()
	ctrove:Add(board)
	local billboard = Instance.new("SurfaceGui")
	billboard.Name = "PR_CharacterSprite"
	billboard.Face = Enum.NormalId.Back -- the camera looks along -Z, so the part's +Z side faces it
	billboard.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	local canvasW, canvasH = math.round(width / ps * CANVAS_PX), math.round(total / ps * CANVAS_PX)
	billboard.CanvasSize = Vector2.new(canvasW + 2 * REACH_PX * CANVAS_PX, canvasH + 2 * REACH_PX * CANVAS_PX)
	billboard.ClipsDescendants = false
	billboard.LightInfluence = 0
	billboard.AlwaysOnTop = false
	billboard.MaxDistance = 300
	billboard.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	billboard.Adornee = board
	billboard.Parent = board
	-- The sprite's own area. Weapons, wings and emote particles may reach REACH_PX past it.
	local canvas = Instance.new("Frame")
	canvas.Name = "Canvas"
	canvas.BackgroundTransparency = 1
	canvas.BorderSizePixel = 0
	canvas.Position = UDim2.fromOffset(REACH_PX * CANVAS_PX, REACH_PX * CANVAS_PX)
	canvas.Size = UDim2.fromOffset(canvasW, canvasH)
	canvas.Parent = billboard
	local function setBillboard(on)
		if billboard.Enabled ~= on then
			billboard.Enabled = on
		end
	end
	local function placeBoard()
		board.CFrame = CFrame.new(hrp.Position + boardOffset) * workspace.CurrentCamera.CFrame.Rotation
	end

	local spriteFrame = Instance.new("Frame")
	spriteFrame.Name = "Sprite"
	spriteFrame.ZIndex = 1
	spriteFrame.BackgroundTransparency = 1
	spriteFrame.BorderSizePixel = 0
	spriteFrame.Position = UDim2.fromScale(0, top / total)
	spriteFrame.Size = UDim2.fromScale(1, spriteH / total)
	spriteFrame.Parent = canvas

	-- Name tag: a TextLabel in the PR_NameTags ScreenGui, placed every frame by projecting the top edge of this sprite
	-- into the viewport (see _updateNameTags). A world-space BillboardGui offset does not work here: the -78 degree camera
	-- pitch squashes world height to about 21 % on screen, so the tag landed on the head.
	local nameInfo = { label = nil, hrp = hrp, centerY = total / 2 - HRP_CENTRE_HEIGHT, halfTop = total / 2, dead = false, inView = false }
	st.nameInfo = nameInfo
	local nameGui = self:_getNameGui()
	if nameGui then
		local nameLabel = Instance.new("TextLabel")
		nameLabel.Name = "PR_NameTag"
		nameLabel.BackgroundTransparency = 1
		nameLabel.BorderSizePixel = 0
		nameLabel.AnchorPoint = Vector2.new(0, 0)
		nameLabel.Size = UDim2.fromOffset(NAME_W_PX, NAME_H_PX)
		nameLabel.Visible = false
		nameLabel.FontFace = Font.fromEnum(Enum.Font.Arcade)
		nameLabel.Text = player.Name
		nameLabel.TextColor3 = Color3.new(1, 1, 1)
		nameLabel.TextStrokeColor3 = INK
		nameLabel.TextStrokeTransparency = 0
		nameLabel.TextScaled = false
		nameLabel.TextSize = NAME_TEXT_PX
		nameLabel.TextXAlignment = Enum.TextXAlignment.Center
		nameLabel.TextYAlignment = Enum.TextYAlignment.Bottom
		nameLabel.Parent = nameGui
		ctrove:Add(nameLabel)
		nameInfo.label = nameLabel
	end

	local healthFill, shieldFill
	if not isLocal then
		healthFill = makeBar(canvas, 0.85, 0.3, total, HEALTH_COLOR)
		shieldFill = makeBar(canvas, 1.2, 0.3, total, SHIELD_COLOR)
	end

	-- Drop shadow: flat dark disc welded to the root, client-only.
	local shadow = Instance.new("Part")
	shadow.Name = "PR_Shadow"
	shadow.Shape = Enum.PartType.Cylinder
	shadow.Size = Vector3.new(0.1, 3.2, 3.2)
	shadow.Color = Color3.new(0, 0, 0)
	shadow.Transparency = 0.7
	shadow.Material = Enum.Material.SmoothPlastic
	shadow.CanCollide = false
	shadow.CanQuery = false
	shadow.CanTouch = false
	shadow.Massless = true
	shadow.Anchored = false
	shadow.CastShadow = false
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = hrp
	weld.Part1 = shadow
	weld.Parent = shadow
	-- Shadows setting: off = out of the world (costs nothing), on = back under the feet (the player walked on meanwhile).
	local stopShadowSetting = self.SettingsState.Observe("Shadows", function(on)
		if on then
			shadow.CFrame = CFrame.new(hrp.Position.X, hrp.Position.Y - HRP_CENTRE_HEIGHT + 0.05, hrp.Position.Z)
				* CFrame.Angles(0, 0, math.rad(90))
		end
		shadow.Parent = if on then character else nil
	end)
	ctrove:Add(shadow)
	ctrove:Add(stopShadowSetting)

	-- Animation state. shown: nil = not decided yet, true = drawn, false = hidden (out of view).
	-- visible mirrors the last step's view test. dead is set when the death tween starts.
	local standIn = st.standIn -- stand-ins are anchored: their speed comes from the circle, not the root
	local rec = {
		frame = spriteFrame,
		set = set,
		animator = nil,
		anim = "idle",
		fps = set.fps and set.fps.idle or 3,
		flipped = false,
		isLocal = isLocal,
		dead = false,
		shown = nil,
		visible = nil,
		heldDirty = false,
		velocityOf = function(root)
			if standIn then
				return standIn.vel
			end
			return root.AssemblyLinearVelocity
		end,
	}

	local function createAnimator()
		if rec.animator then
			rec.animator:Destroy()
			rec.animator = nil
		end
		rec.animator = self.SpriteAnimator.new(spriteFrame, rec.set, { ambient = false }) -- characters always animate
		if rec.shown == false then
			-- Hidden: the step plays the right animation and flip when the character comes back into view.
			setPaused(rec.animator, true)
			return
		end
		rec.animator:SetFlipped(rec.flipped)
		rec.animator:Play(rec.anim, rec.fps)
	end
	rec.recreate = createAnimator
	ctrove:Add(function()
		if rec.animator then
			rec.animator:Destroy()
			rec.animator = nil
		end
	end)
	createAnimator()
	st.rec = rec

	-- Held item (weapons and melee only): a pixel icon whose grip sits at the hand.
	local heldStep = if isLocal then HELD_STEP_DEG else HELD_STEP_OTHERS
	local held = nil
	local function clearHeld()
		if held then
			held.pivot:Destroy()
			held = nil
		end
	end
	ctrove:Add(clearHeld)
	local function refreshHeld()
		local itemId, rarity, kind = self:_heldInfo(character)
		rec.holdingWeapon = kind == "Weapon" or kind == "Melee"
		if not rec.visible then
			-- Out of view: the icon is built when the character comes back (step, via heldDirty).
			rec.heldDirty = true
			return
		end
		rec.heldDirty = false
		if itemId == nil then
			clearHeld()
			return
		end
		local skin = self:_heldSkin(player, itemId, kind)
		if held and held.itemId == itemId and held.rarity == rarity and held.skin == skin then
			return
		end
		clearHeld()
		local ok, itemSet = pcall(self.SpriteForge.BuildItem, itemId, rarity, skin)
		if not ok or type(itemSet) ~= "table" then
			warn("[CharacterSpriteController] BuildItem failed for " .. tostring(itemId) .. ": " .. tostring(itemSet))
			return
		end
		-- The icon sits in a pivot frame twice its size whose centre is the grip, so turning the pivot (aim, swing)
		-- turns the icon about the hand. GUI rotation is always about an element's centre.
		local pivot = Instance.new("Frame")
		pivot.Name = "PR_HeldPivot"
		pivot.ZIndex = 2 -- above the body (ZIndex 1)
		pivot.BackgroundTransparency = 1
		pivot.BorderSizePixel = 0
		pivot.AnchorPoint = Vector2.new(0.5, 0.5)
		pivot.Size = UDim2.fromScale(2 * itemSet.width * ps / width, 2 * itemSet.height * ps / total)
		pivot.Parent = canvas
		local frame = Instance.new("Frame")
		frame.Name = "PR_HeldItem"
		frame.ZIndex = 2
		frame.BackgroundTransparency = 1
		frame.BorderSizePixel = 0
		frame.Position = UDim2.fromScale(0.5, 0.5)
		frame.Size = UDim2.fromScale(0.5, 0.5)
		frame.Parent = pivot
		local handle = self.SpriteRenderer.Mount(frame, itemSet, "default", 1)
		held = {
			pivot = pivot,
			frame = frame,
			handle = handle,
			set = itemSet,
			itemId = itemId,
			rarity = rarity,
			skin = skin,
			-- grip point as fractions of the icon (skins may pad the icon), and the skin's animation
			anchor = itemSet.anchor or { 0.15, 0.5 },
			frames = #itemSet.anims.default,
			fps = itemSet.fps and itemSet.fps.default or 8,
		}
	end
	-- bodyFlip: the body is mirrored (aiming left while holding a weapon, or walking left).
	-- swingDeg: the melee swing turn (0 at rest), see SWING_KEYS. gripX / gripY: the grip in sprite pixels of the
	-- unmirrored body (HAND_PX plus the swing lunge, the motion frame's hand offset and the sprint pose).
	local function updateHeld(bodyFlip, aim, swingDeg, gripX, gripY)
		if not held then
			return
		end
		local useFlip = bodyFlip and held.set.anims.default_flip ~= nil
		local frameNo = if held.frames > 1 then math.floor(os.clock() * held.fps) % held.frames + 1 else 1
		if held.useFlip ~= useFlip or held.frameNo ~= frameNo then
			held.useFlip = useFlip
			held.frameNo = frameNo
			held.handle:SetFrame(useFlip and "default_flip" or "default", frameNo)
		end
		local key = (bodyFlip and 1 or 0) + (useFlip and 2 or 0)
		if held.key ~= key then
			held.key = key
			local ax, ay = held.anchor[1], held.anchor[2]
			held.frame.AnchorPoint = Vector2.new(useFlip and 1 - ax or ax, ay)
		end
		-- the grip follows the hand, mirrored with the body
		local handX = bodyFlip and (rec.set.width - gripX) or gripX
		local pos = UDim2.fromScale(handX / rec.set.width, (top + gripY * ps) / total)
		if held.pos ~= pos then
			held.pos = pos
			held.pivot.Position = pos
		end
		-- Icon points right at aim 0; mirrored icons point left, so rotate from 180. The swing is mirrored with them.
		-- Whole steps: every turn lays the icon out again, and an aim moves by hundredths of a degree all the time.
		local rot = math.round((useFlip and (180 - aim - swingDeg) or (swingDeg - aim)) / heldStep) * heldStep
		if held.rot ~= rot then
			held.rot = rot
			held.pivot.Rotation = rot
		end
	end
	local bodyRest = spriteFrame.Position
	local bodyKey = 0
	ctrove:Add(character:GetAttributeChangedSignal(self.Constants.CharAttr.EquippedItem):Connect(refreshHeld))
	ctrove:Add(character:GetAttributeChangedSignal(self.Constants.CharAttr.EquippedRarity):Connect(refreshHeld))
	-- Owner's skin changes rebuild the held icon (refreshHeld compares the skin key).
	local cosAttrs = self.Constants.CosmeticAttr or {}
	ctrove:Add(player:GetAttributeChangedSignal(cosAttrs.BlasterSkin or "BlasterSkin"):Connect(refreshHeld))
	ctrove:Add(player:GetAttributeChangedSignal(cosAttrs.PickaxeSkin or "PickaxeSkin"):Connect(refreshHeld))
	refreshHeld()

	-- Health / shield bars (other players only). They follow signals, so they are right when the character is back in view.
	local attrs = self.Constants.PlayerAttr
	if not isLocal then
		local function refreshHealth()
			local maxHp = humanoid.MaxHealth
			if maxHp <= 0 then
				maxHp = 1
			end
			setFill(healthFill, humanoid.Health / maxHp)
		end
		local function refreshShield()
			local shield = tonumber(player:GetAttribute(attrs.Shield)) or 0
			local maxShield = tonumber(player:GetAttribute(attrs.MaxShield)) or 100
			if maxShield <= 0 then
				maxShield = 1
			end
			setFill(shieldFill, shield / maxShield)
		end
		refreshHealth()
		refreshShield()
		ctrove:Add(humanoid.HealthChanged:Connect(refreshHealth))
		ctrove:Add(humanoid:GetPropertyChangedSignal("MaxHealth"):Connect(refreshHealth))
		ctrove:Add(player:GetAttributeChangedSignal(attrs.Shield):Connect(refreshShield))
		ctrove:Add(player:GetAttributeChangedSignal(attrs.MaxShield):Connect(refreshShield))
	end

	-- Walk / idle / run / slide and flip, from the root's horizontal velocity and the movement state (MoveState).
	-- Called once per frame by _stepAll. MoveState and the slide timers are tracked every frame; everything that draws
	-- (animation, flip, dust, ambient, held item, body offset, billboard) only runs while the character is in view.
	local trailAt = 0
	local lastRunFrame = 0
	local function step(dt, now)
		if not rec.animator or not hrp.Parent then
			return
		end
		local v = rec.velocityOf(hrp)
		local horiz = Vector3.new(v.X, 0, v.Z).Magnitude
		-- Moving cancels an emote (horizontal speed above 2 studs/s).
		if rec.emote and horiz > 2 then
			self:StopEmote(player)
		end
		local moveState = self:_moveStateOf(character, isLocal)
		local slideStarted = false
		if moveState ~= rec.moveState then
			if moveState == "Slide" then
				rec.slideT0 = now
				slideStarted = true
			elseif rec.moveState == "Slide" then
				rec.slideOutUntil = now + SLIDE_OUT_TIME
			end
			rec.moveState = moveState
		end

		local show = isLocal or self:_inView(hrp.Position)
		rec.visible = show
		if not show then
			if rec.shown ~= false then
				rec.shown = false
				setBillboard(false)
				setPaused(rec.animator, true)
				nameInfo.inView = false
			end
			-- The held item lifts at once when the character is back, so it does not ramp up from a stale value.
			rec.gunUp = if moveState == "Sprint" and horiz > RUN_MIN_SPEED and rec.holdingWeapon and not rec.swingT0 then 1 else 0
			return
		end

		placeBoard()
		local cameBack = rec.shown ~= true
		if cameBack then
			rec.shown = true
			setPaused(rec.animator, false)
			-- A dead character's billboard stays off (the death tween owns it).
			if not rec.dead then
				setBillboard(true)
			end
			nameInfo.inView = true
			if rec.heldDirty then
				refreshHeld()
			end
		end

		local sliding = moveState == "Slide"
		local running = moveState == "Sprint" and horiz > RUN_MIN_SPEED
		local setFps = rec.set.fps or {}
		local walkFps, idleFps = setFps.walk or 10, setFps.idle or 3
		local wantAnim, fps
		if sliding then
			wantAnim, fps = (now - rec.slideT0 < SLIDE_IN_TIME) and "slidein" or "slide", 1
		elseif rec.slideOutUntil and now < rec.slideOutUntil then
			wantAnim, fps = "slideout", 1
		elseif running then
			wantAnim, fps = "run", setFps.run or RUN_FPS
		elseif horiz > 1 then
			wantAnim, fps = "walk", walkFps
		else
			wantAnim, fps = "idle", idleFps
		end
		if rec.set.anims[wantAnim] == nil then
			wantAnim = if horiz > 1 then "walk" else "idle"
			fps = if horiz > 1 then walkFps else idleFps
		end
		-- Play on an anim change, and on return into view (the animator was paused while hidden).
		if wantAnim ~= rec.anim or cameBack then
			rec.anim = wantAnim
			rec.fps = fps
			rec.animator:Play(wantAnim, fps)
		end
		local flip = rec.flipped
		local aim = self:_aimOf(character, isLocal)
		if sliding or running then
			-- Sprinting / sliding: face the way the body moves (keep the side when moving straight up or down).
			if v.X < -0.35 * horiz then
				flip = true
			elseif v.X > 0.35 * horiz then
				flip = false
			end
		elseif rec.holdingWeapon then
			-- Holding a weapon: face the aim direction instead of the walk direction.
			flip = math.cos(math.rad(aim)) < 0
		elseif v.X < -0.5 then
			flip = true
		elseif v.X > 0.5 then
			flip = false
		end
		if flip ~= rec.flipped or cameBack then
			rec.flipped = flip
			rec.animator:SetFlipped(flip)
		end
		-- Dust: a puff on each sprint footfall (run frames 1 and 4), a burst when a slide starts, a trail while sliding.
		local frameNo = rec.animator.frame
		local set = rec.set
		local charFx = self:_charFx(set)
		if wantAnim == "run" then
			if frameNo ~= lastRunFrame and (frameNo == 1 or frameNo == 4) then
				self:_dust(hrp, flip, "Step", set)
			end
			lastRunFrame = frameNo
		else
			lastRunFrame = 0
		end
		if slideStarted then
			self:_dust(hrp, flip, "SlideStart", set)
			trailAt = now + TRAIL_EVERY
		elseif sliding and now >= trailAt and horiz > 6 then
			self:_dust(hrp, flip, "Trail", set)
			trailAt = now + TRAIL_EVERY
		elseif running and charFx and charFx.trail and now >= trailAt then
			self:_dust(hrp, flip, "Trail", set) -- Mythic: a star trail behind the sprint
			trailAt = now + TRAIL_EVERY * 2
		end
		-- Skin ambient particles (Epic and up), while alive.
		if charFx and charFx.ambient and humanoid.Health > 0 and now >= (rec.ambientAt or 0) then
			local every = charFx.ambient.every or { 1, 1 }
			rec.ambientAt = now + every[1] + math.random() * (every[2] - every[1])
			self:_ambient(hrp, charFx.ambient.spec)
		end
		-- melee swing (PlaySwing): pick turn plus a whole-pixel body lunge toward the facing side
		local swingDeg, dx, dy = 0, 0, 0
		if rec.swingT0 then
			local t = os.clock() - rec.swingT0
			if t >= SWING_LEN or not held then
				rec.swingT0 = nil
			else
				swingDeg, dx, dy = sampleSwing(t)
			end
		end
		if rec.emote then
			dx, dy = 0, 0 -- emotes own the body sprite
		end
		local bodyDx = flip and -dx or dx
		local key = bodyDx * 100 + dy
		if key ~= bodyKey and not rec.emote then
			bodyKey = key
			spriteFrame.Position = bodyRest + UDim2.fromScale(bodyDx / rec.set.width, dy * ps / total)
		end
		-- Held item: the grip follows the hands of the motion frames; sprinting turns the item up ("gun up").
		local up = rec.gunUp or 0
		local upGoal = if running and rec.holdingWeapon and not rec.swingT0 then 1 else 0
		if up < upGoal then
			up = math.min(upGoal, up + dt / GUN_UP_TIME)
		elseif up > upGoal then
			up = math.max(upGoal, up - dt / GUN_DOWN_TIME)
		end
		rec.gunUp = up
		local gripX, gripY = HAND_PX_X + dx, HAND_PX_Y + dy
		local offsets = rec.set.grip and rec.set.grip[wantAnim]
		local off = offsets and offsets[frameNo]
		if off then
			gripX += off[1]
			gripY += off[2]
		end
		local heldAim = aim
		if up > 0 then
			local k = up * up * (3 - 2 * up)
			gripX += (SPRINT_GRIP_X - HAND_PX_X) * k
			gripY += (SPRINT_GRIP_Y - HAND_PX_Y) * k
			local upAim = SPRINT_GUN_DEG + (if wantAnim == "run" then RUN_BOB[frameNo] or 0 else 0)
			heldAim = lerpAngle(aim, if flip then 180 - upAim else upAim, k)
		end
		-- body pixels -> set pixels (designed skins pad the canvas around the body)
		local bodyOffset = rec.set.bodyOffset
		local ox, oy = if bodyOffset then bodyOffset[1] else 0, if bodyOffset then bodyOffset[2] else 0
		updateHeld(flip, heldAim, swingDeg, math.round(gripX) + ox, math.round(gripY) + oy)
	end
	rec.step = step
	self:_addRecord(rec)
	ctrove:Add(function()
		self:_removeRecord(rec)
	end)

	-- Death: quick shrink, then hide.
	ctrove:Add(humanoid.Died:Connect(function()
		self:StopEmote(player)
		rec.dead = true
		shadow.Transparency = 1
		nameInfo.dead = true
		if nameInfo.label then
			nameInfo.label.Visible = false
		end
		local tween = TweenService:Create(
			board,
			TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{ Size = Vector3.new(0.05, 0.05, BOARD_DEPTH) }
		)
		ctrove:Add(function()
			tween:Cancel()
		end)
		ctrove:Add(tween.Completed:Connect(function()
			billboard.Enabled = false
		end))
		tween:Play()
	end))
end

-- Lazily creates the ScreenGui that holds every name tag (no scale: the tags are constant pixel size).
function CharacterSpriteController:_getNameGui()
	if self.NameGui and self.NameGui.Parent then
		return self.NameGui
	end
	local player = Players.LocalPlayer
	-- Called from a spawned thread (_buildCharacter), so waiting for PlayerGui is safe here.
	local playerGui = player and (player:FindFirstChild("PlayerGui") or player:WaitForChild("PlayerGui", 10))
	if not playerGui then
		return nil
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "PR_NameTags"
	gui.IgnoreGuiInset = true -- WorldToViewportPoint starts at the top of the screen
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 0 -- name tags never draw over HUD panels (ARCHITECTURE 38)
	pcall(function()
		gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets -- not None: on a phone with a notch the tags would sit beside the players
		gui.ClipToDeviceSafeArea = false
	end)
	pcall(function()
		gui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	end)
	gui.Parent = playerGui
	self.NameGui = gui
	return gui
end

-- Places every name tag just above its sprite, in screen pixels. The sprite billboard faces the camera, so its top
-- edge is the billboard centre plus camera up * halfTop; both points are projected with the live camera.
-- Hidden tags cost nothing; Visible and Position are written only when they change (position in whole pixels).
function CharacterSpriteController:_updateNameTags()
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local upVector = cam.CFrame.UpVector
	local viewport = cam.ViewportSize
	for _, st in pairs(self.Players) do
		local info = st.nameInfo
		local label = info and info.label
		if label then
			if info.dead or not info.inView or not info.hrp.Parent then
				if info.tagOn then
					info.tagOn = false
					label.Visible = false
				end
			else
				local centre = info.hrp.Position + Vector3.new(0, info.centerY, 0)
				local topPoint = cam:WorldToViewportPoint(centre + upVector * info.halfTop)
				local centrePoint = cam:WorldToViewportPoint(centre)
				local x = topPoint.X - NAME_W_PX / 2
				local y = topPoint.Y - NAME_GAP_PX - NAME_H_PX
				-- Hidden when either point is behind the camera or the tag would be off screen.
				local onScreen = topPoint.Z > 0 and centrePoint.Z > 0
					and x + NAME_W_PX > 0 and x < viewport.X
					and y + NAME_H_PX > 0 and y < viewport.Y
				if onScreen ~= info.tagOn then
					info.tagOn = onScreen
					label.Visible = onScreen
				end
				if onScreen then
					local px, py = math.round(x), math.round(y)
					if px ~= info.px or py ~= info.py then
						info.px, info.py = px, py
						label.Position = UDim2.fromOffset(px, py)
					end
				end
			end
		end
	end
end

-- Skin changed: rebuild the sprite set and animator in place.
function CharacterSpriteController:_reskin(player)
	local st = self.Players[player]
	local rec = st and st.rec
	if not rec then
		return
	end
	local set = self:_buildSet(self:_skinOf(player))
	if not set then
		return
	end
	if set.width ~= rec.set.width or set.height ~= rec.set.height then
		-- Designed skins have their own canvas size: rebuild the billboard around it.
		if st.character then
			self:_onCharacter(player, st.character)
		end
		return
	end
	rec.set = set
	rec.recreate()
end

-- Plays an emote on a player's sprite via PixelFx.PlayEmote. Replaces an emote already playing. Returns the handle.
function CharacterSpriteController:PlayEmote(player, emoteKey)
	local st = self.Players[player]
	local rec = st and st.rec
	if rec == nil or self.PixelFx == nil then
		return nil
	end
	self:StopEmote(player)
	local handle = self.PixelFx.PlayEmote({
		frame = rec.frame,
		heightPx = rec.set.height,
		setFlip = function(flipped)
			if rec.animator then
				rec.animator:SetFlipped(flipped)
			end
		end,
		getFlip = function()
			return rec.flipped
		end,
	}, emoteKey, {})
	rec.emote = handle
	handle.Finished:Connect(function()
		if rec.emote == handle then
			rec.emote = nil
		end
	end)
	return handle
end

-- Plays the melee (pickaxe) swing on a player's sprite. Restarts it if one is already playing.
function CharacterSpriteController:PlaySwing(player)
	local st = player and self.Players[player]
	local rec = st and st.rec
	if rec and rec.holdingWeapon then
		rec.swingT0 = os.clock()
	end
end

function CharacterSpriteController:StopEmote(player)
	local st = self.Players[player]
	local rec = st and st.rec
	local handle = rec and rec.emote
	if handle then
		rec.emote = nil
		handle:Stop()
	end
end

---------------------------------------------------------------------------------------------------
-- Studio only: crowd hook. PR_DevClient.Crowd(n) makes n stand-in characters (0 removes them); SpriteStats() returns
-- the sprite cache counters.
---------------------------------------------------------------------------------------------------

function CharacterSpriteController:_bindDev()
	if not RunService:IsStudio() then
		return
	end
	local player = Players.LocalPlayer
	local pg = player:FindFirstChildOfClass("PlayerGui") or player:WaitForChild("PlayerGui", 10)
	if pg == nil then
		return
	end
	local dev = pg:FindFirstChild("PR_DevClient")
	if dev == nil then
		dev = Instance.new("Folder")
		dev.Name = "PR_DevClient"
		dev.Parent = pg
	end
	local old = dev:FindFirstChild("Crowd")
	if old then
		old:Destroy()
	end
	local bf = Instance.new("BindableFunction")
	bf.Name = "Crowd"
	bf.OnInvoke = function(n)
		return self:_setCrowd(n)
	end
	bf.Parent = dev
	local oldStats = dev:FindFirstChild("SpriteStats")
	if oldStats then
		oldStats:Destroy()
	end
	local stats = Instance.new("BindableFunction")
	stats.Name = "SpriteStats"
	stats.OnInvoke = function()
		return self.SpriteRenderer.Stats()
	end
	stats.Parent = dev
end

-- Sorted keys of a table (string keys), for spreading skins over the palette.
local function sortedKeys(t)
	local list = {}
	for k in pairs(t or {}) do
		table.insert(list, k)
	end
	table.sort(list)
	return list
end

function CharacterSpriteController:_weaponList()
	if self.Weapons == nil then
		self.Weapons = {}
		local cfg = getItemConfig()
		if cfg and cfg.Items then
			for id, item in pairs(cfg.Items) do
				if item.kind == "Weapon" then
					table.insert(self.Weapons, id)
				end
			end
			table.sort(self.Weapons)
		end
	end
	return self.Weapons
end

function CharacterSpriteController:_rarityList()
	if self.Rarities == nil then
		local cfg = getItemConfig()
		self.Rarities = sortedKeys(cfg and cfg.RarityColors)
		if #self.Rarities == 0 then
			self.Rarities = { "Common", "Uncommon", "Rare", "Epic", "Legendary" }
		end
	end
	return self.Rarities
end

-- Stand-in player (Configuration): character skins, blaster skins and shield values spread over the palettes.
function CharacterSpriteController:_makeStandIn(index)
	local template = game.StarterPlayer:FindFirstChild("StarterCharacter")
	if not template then
		warn("[CharacterSpriteController] crowd: no StarterCharacter to clone")
		return nil
	end
	local okClone, clone = pcall(template.Clone, template)
	if not okClone or not clone then
		warn("[CharacterSpriteController] crowd: StarterCharacter clone failed: " .. tostring(clone))
		return nil
	end
	local hrp = clone:FindFirstChild("HumanoidRootPart")
	if not hrp then
		clone:Destroy()
		return nil
	end
	for _, d in clone:GetDescendants() do
		if d:IsA("LuaSourceContainer") then
			d:Destroy()
		elseif d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		end
	end
	local fx = workspace:FindFirstChild("PR_ClientFX")
	if not fx then
		fx = Instance.new("Folder")
		fx.Name = "PR_ClientFX"
		fx.Parent = workspace
	end

	local chars = sortedKeys(self.Palettes.Characters)
	local blasters = sortedKeys(self.Palettes.ItemSkins and self.Palettes.ItemSkins.Blaster)
	local cfg = Instance.new("Configuration")
	cfg.Name = "PR_Crowd" .. index
	local pa = self.Constants.PlayerAttr
	local cosAttrs = self.Constants.CosmeticAttr or {}
	if #chars > 0 then
		cfg:SetAttribute(pa.SkinId, chars[(index - 1) % #chars + 1])
	end
	if #blasters > 0 then
		cfg:SetAttribute(cosAttrs.BlasterSkin or "BlasterSkin", blasters[(index - 1) % #blasters + 1])
	end
	cfg:SetAttribute(pa.MaxShield, 100)
	cfg:SetAttribute(pa.Shield, math.random(0, 100))

	local radius = CROWD_MIN_R + math.random() * (CROWD_MAX_R - CROWD_MIN_R)
	local angle = math.random() * math.pi * 2
	local center = self:_crowdCenter()
	local pos = Vector3.new(center.X + math.cos(angle) * radius, center.Y, center.Z + math.sin(angle) * radius)
	clone.PrimaryPart = hrp
	clone:PivotTo(CFrame.new(pos))
	clone.Parent = fx

	local standIn = { vel = Vector3.zero }
	local e = {
		cfg = cfg,
		clone = clone,
		char = clone,
		standIn = standIn,
		radius = radius,
		angle = angle,
		omega = 0,
		sprint = false,
		nextSwitch = 0,
		nextWeapon = 0,
		aim = math.random() * 360,
	}
	self:_pickWeapon(e)
	self:_trackStandIn(cfg, clone, standIn)
	return e
end

-- Gives a stand-in a random weapon and rarity (the character's attributes, like a real player's).
function CharacterSpriteController:_pickWeapon(e)
	local weapons = self:_weaponList()
	if #weapons == 0 then
		return
	end
	local rarities = self:_rarityList()
	local attrs = self.Constants.CharAttr
	e.char:SetAttribute(attrs.EquippedItem, weapons[math.random(1, #weapons)])
	e.char:SetAttribute(attrs.EquippedRarity, rarities[math.random(1, #rarities)])
end

-- Where the stand-ins circle: the local character's root, or the ground origin before it exists.
function CharacterSpriteController:_crowdCenter()
	local char = Players.LocalPlayer and Players.LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if root then
		return root.Position
	end
	return Vector3.new(0, self.GroundY + HRP_CENTRE_HEIGHT, 0)
end

-- One Heartbeat for all stand-ins: each walks its circle, sprints now and then, turns its aim and switches weapon.
function CharacterSpriteController:_stepCrowd(dt)
	local list = self.CrowdList
	if #list == 0 then
		self:_stopCrowd()
		return
	end
	local now = os.clock()
	local center = self:_crowdCenter()
	local attrs = self.Constants.CharAttr
	for _, e in list do
		if e.clone.Parent ~= nil then
			if now >= e.nextSwitch then
				e.sprint = not e.sprint
				e.nextSwitch = now + 1.5 + math.random() * 3.5
				e.char:SetAttribute(attrs.MoveState or "MoveState", if e.sprint then "Sprint" else nil)
			end
			local speed = if e.sprint then CROWD_SPRINT else CROWD_WALK
			e.omega = speed / e.radius
			e.angle += e.omega * dt
			local a = e.angle
			local dir = Vector3.new(-math.sin(a), 0, math.cos(a))
			local pos = Vector3.new(center.X + math.cos(a) * e.radius, center.Y, center.Z + math.sin(a) * e.radius)
			e.standIn.vel = dir * speed
			e.clone:PivotTo(CFrame.lookAt(pos, pos + dir))
			e.aim = (e.aim + CROWD_AIM_SPEED * dt) % 360
			e.char:SetAttribute(attrs.AimAngle, e.aim)
			if now >= e.nextWeapon then
				e.nextWeapon = now + 4 + math.random() * 4
				self:_pickWeapon(e)
			end
		end
	end
end

function CharacterSpriteController:_stopCrowd()
	if self.CrowdConn then
		self.CrowdConn:Disconnect()
		self.CrowdConn = nil
	end
end

-- Makes the crowd exactly n stand-ins (capped). Returns the number now alive.
function CharacterSpriteController:_setCrowd(n)
	local want = math.clamp(math.floor(tonumber(n) or 0), 0, CROWD_MAX)
	local list = self.CrowdList
	while #list < want do
		local e = self:_makeStandIn(#list + 1)
		if not e then
			break
		end
		table.insert(list, e)
	end
	while #list > want do
		local e = table.remove(list)
		self:_untrackStandIn(e.cfg)
	end
	if #list == 0 then
		self:_stopCrowd()
	elseif self.CrowdConn == nil then
		self.CrowdConn = RunService.Heartbeat:Connect(function(dt)
			self:_stepCrowd(dt)
		end)
	end
	return #list
end

return CharacterSpriteController
