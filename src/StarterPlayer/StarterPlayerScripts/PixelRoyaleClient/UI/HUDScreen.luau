-- HUDScreen: in-match HUD (ARCHITECTURE sections 19, 27, 33).
-- Zones in logical px (top = TOP_PX / UIScale, so the Roblox top bar buttons stay clear):
--   top-left      kill feed, 5 lines max, each fades after 6 s
--   top-centre    storm panel (360 x 80), "IN THE STORM!" directly under it
--   top-right     ALIVE / ELIMS chips (268 x 44); the toast stack sits directly under them (Toasts)
--   bottom-left   player panel (320 x 124)
--   bottom-centre prompt, use bar, ammo, build banner, hotbar (Hotbar / BuildBanner, 800 wide stack)
--   bottom-right  materials panel (200 x 164); touch layout: materials bottom-left, player panel top-left (ARCHITECTURE 38)
-- Touch layout = PreferredInput Touch (any screen size); re-laid out on change.
-- Event-driven: no Heartbeat polling. Health from Humanoid.HealthChanged, shield / alive / elims from attributes,
-- storm from State attributes and StormController's overlay, inventory and build state from controller signals.
-- The storm countdown ticks at 1 Hz while shown. Per frame only while needed: the low-health edge pulse, the
-- use/reload and chest-hold bars, and the build reason line while build mode is on.
local Players = game:GetService('Players')
local RunService = game:GetService('RunService')
local UserInputService = game:GetService('UserInputService')
local GuiService = game:GetService('GuiService')
local ReplicatedStorage = game:GetService('ReplicatedStorage')

local Theme = require(script.Parent.Theme)
local UIKit = require(script.Parent.UIKit)
local Hotbar = require(script.Parent.Hotbar)
local MaterialsPanel = require(script.Parent.MaterialsPanel)
local BuildBanner = require(script.Parent.BuildBanner)
local Colors = Theme.Colors

local FEED_MAX = 5
local FEED_LIFE = 6
local LOW_HEALTH = 25
local TOP_PAD = 8 -- logical px below the top edge; CoreUISafeInsets keeps the Roblox top bar clear (ARCHITECTURE 38)
local CHIP_H = 44
local STORM_W = 360
local STORM_H = 80
local WARN_H = 34
local PLAYER_H = 124
local MATERIALS_H = 164
local FEED_BLOCK = 146 -- kill feed height (5 lines x 26 + 4 gaps x 4)
local LEFT_MARGIN = 24
local MATERIALS_W = 200 -- logical width of the materials panel
local TOUCH_LEFT_EFF = 258 -- left edge of the touch button cluster, effective px from the right (TouchControls: box x 492)
local TOUCH_GAP_EFF = 8
local HOTBAR_SLOT_MAX = 96
local HOTBAR_GAP_LOGICAL = 11 -- touch hotbar slot gap (logical, = 6 px effective)
local HOTBAR_MIN_EFF = 44 -- tap target floor for touch slots (effective px)
local TOUCH_BANNER_W = 460 -- touch banner size (logical), smaller than the desktop banner
local TOUCH_BANNER_H = 44 -- 24 px effective
-- Touch EMOTE button (FX, ARCHITECTURE 46): 120 x 44 effective px, in the left column gap between the player panel
-- (top) and the materials panel (bottom). Touch and Alive only. EMOTE_GAP is logical px to each neighbour.
local EMOTE_W_PX = 120
local EMOTE_H_PX = 44
local EMOTE_GAP = 8
-- Phone (UIKit.IsPhone) sizes, logical at UIScale 0.55 (lobby / HUD Root 1364 x 589). Primary text 26 px authored
-- (14.3 px rendered). Storm, chips, kill feed and player panel widen so the text fits on one line.
local PHONE_STORM_W = 400
local PHONE_STORM_H = 96
local PHONE_CHIP_W = 210
local PHONE_CHIP_H = 48
local PHONE_FEED_W = 440
local PHONE_PLAYER_W = 460
local PHONE_PLAYER_H = 132
-- Phone match banner: under the character's feet (feet at about y 186 px = logical 338), left of the touch
-- buttons (x 492 px) and right of the player panel (its right edge 266 px). 400 wide, two lines when needed.
local PHONE_BANNER_W = 400
local PHONE_BANNER_H = 68
local PHONE_BANNER_Y = 345
-- Touch banner top (logical, = 142 px effective): between the character's feet (about y 134) and the top touch row
-- (y 169), so it covers neither the character, its name tag, nor the touch buttons.
local TOUCH_BANNER_Y = 258
local BANNER_POP = 0.12
local BANNER_OUT = 0.25
local BANNER_W = 600
local BANNER_H = 96
local BANNER_LIFE = 2.5
local BANNER_COLORS = { gold = Colors.Gold, good = Colors.Green, bad = Colors.Red, info = Colors.Blue }

local HUDScreen = { Name = 'HUDScreen' }

local function chip(parent, order)
    local _, content = UIKit.Panel({ Name = 'Chip' .. order, Size = UDim2.fromOffset(128, CHIP_H), LayoutOrder = order, ZIndex = 5, Parent = parent })
    return UIKit.TextLabel({ Name = 'Value', Text = '', Size = UDim2.fromScale(1, 1), MaxTextSize = 22, ZIndex = 6, Parent = content })
end

local function edge(root, name, position, size, rotation, list)
    local frame = UIKit.Frame({ Name = name, Position = position, Size = size, Color = Colors.Red, Transparency = 1, ZIndex = 2, Parent = root })
    local gradient = Instance.new('UIGradient')
    gradient.Rotation = rotation
    gradient.Transparency = NumberSequence.new(0, 1)
    gradient.Parent = frame
    table.insert(list, frame)
end

-- Calls a controller method if it exists; returns nil on any failure (controllers may be missing or not ready).
local function callMethod(obj, method)
    if type(obj) ~= 'table' then return nil end
    local fn = obj[method]
    if type(fn) ~= 'function' then return nil end
    local ok, value = pcall(fn, obj)
    if ok then return value end
    return nil
end

local function localPlayer()
    return Players.LocalPlayer
end

function HUDScreen:Init(registry, playerGui)
    self.Registry = registry
    self.Shown = false
    self.Edges = {}
    self.FeedOrder = 0
    self.TotalZones = 5
    self.Touch = false
    self.HealthNow = nil
    self.Low = false
    self.FlashConn = nil
    self.CharConns = {}
    self.CamConn = nil
    self.StormTint = nil
    self.BannerNode = nil
    self.InvWired = false
    self.BuildWired = false
    self.BuildOn = false
    self.BuildMat = nil

    local gui = UIKit.ScreenGui('PR_HUD', playerGui, { Hud = true })
    gui.DisplayOrder = 5
    self.Gui = gui
    self.ScaleObj = gui:FindFirstChild('PRScale')
    local root = Instance.new('CanvasGroup')
    root.Name = 'Root'
    root.BackgroundTransparency = 1
    root.BorderSizePixel = 0
    root.Size = UDim2.fromScale(1, 1)
    root.Visible = false
    root.Parent = gui
    self.Root = root

    -- Low-health vignette: four red edge gradients.
    edge(root, 'EdgeTop', UDim2.fromScale(0, 0), UDim2.new(1, 0, 0.2, 0), 90, self.Edges)
    edge(root, 'EdgeBottom', UDim2.new(0, 0, 0.8, 0), UDim2.new(1, 0, 0.2, 0), 270, self.Edges)
    edge(root, 'EdgeLeft', UDim2.fromScale(0, 0), UDim2.new(0.14, 0, 1, 0), 0, self.Edges)
    edge(root, 'EdgeRight', UDim2.new(0.86, 0, 0, 0), UDim2.new(0.14, 0, 1, 0), 180, self.Edges)

    -- Bottom-left player panel: name, health bar, shield bar.
    local playerPanel, playerContent = UIKit.Panel({ Name = 'PlayerPanel', AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 24, 1, -24), Size = UDim2.fromOffset(320, PLAYER_H), ZIndex = 5, Parent = root })
    self.PlayerPanel = playerPanel
    self.NameLabel = UIKit.TextLabel({ Name = 'Name', Size = UDim2.new(1, -24, 0, 28), Position = UDim2.fromOffset(12, 8), XAlign = Enum.TextXAlignment.Left, TextColor = Colors.Gold, MaxTextSize = 24, ZIndex = 6, Parent = playerContent })
    local healthBar, healthFill = UIKit.Bar({ Name = 'Health', Size = UDim2.new(1, -24, 0, 28), Position = UDim2.fromOffset(12, 42), Color = Colors.HealthGreen, ZIndex = 6, Parent = playerContent })
    self.HealthFill = healthFill
    self.HealthText = UIKit.TextLabel({ Name = 'HealthText', Size = UDim2.fromScale(1, 1), MaxTextSize = 20, ZIndex = 10, Parent = healthBar })
    local shieldBar, shieldFill = UIKit.Bar({ Name = 'Shield', Size = UDim2.new(1, -24, 0, 22), Position = UDim2.fromOffset(12, 80), Color = Colors.ShieldBlue, ZIndex = 6, Parent = playerContent })
    self.ShieldFill = shieldFill
    self.ShieldText = UIKit.TextLabel({ Name = 'ShieldText', Size = UDim2.fromScale(1, 1), MaxTextSize = 16, ZIndex = 10, Parent = shieldBar })

    -- Top-centre storm panel, with the warning directly under it.
    local stormPanel, stormContent = UIKit.Panel({ Name = 'StormPanel', AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 0), Size = UDim2.fromOffset(STORM_W, STORM_H), ZIndex = 5, Parent = root })
    self.StormPanel = stormPanel
    self.StormLabel = UIKit.TextLabel({ Name = 'Storm', Size = UDim2.new(1, -20, 0, 36), Position = UDim2.fromOffset(10, 8), TextColor = Colors.Gold, MaxTextSize = 26, ZIndex = 6, Parent = stormContent })
    self.ZoneLabel = UIKit.TextLabel({ Name = 'Zone', Size = UDim2.new(1, -20, 0, 24), Position = UDim2.fromOffset(10, 48), MaxTextSize = 20, ZIndex = 6, Parent = stormContent })
    self.StormWarn = UIKit.TextLabel({ Name = 'StormWarning', Text = 'IN THE STORM!', AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 0), Size = UDim2.fromOffset(STORM_W, WARN_H), TextColor = Colors.White, MaxTextSize = 26, ZIndex = 8, Parent = root })
    self.StormWarn.Visible = false

    -- Top-right chips: ALIVE and ELIMS.
    self.Chips = UIKit.Frame({ Name = 'Chips', AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -24, 0, 0), Size = UDim2.fromOffset(268, CHIP_H), Transparency = 1, ZIndex = 5, Parent = root })
    local chipLayout = Instance.new('UIListLayout')
    chipLayout.FillDirection = Enum.FillDirection.Horizontal
    chipLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
    chipLayout.Padding = UDim.new(0, 12)
    chipLayout.SortOrder = Enum.SortOrder.LayoutOrder
    chipLayout.Parent = self.Chips
    self.AliveLabel = chip(self.Chips, 1)
    self.ElimLabel = chip(self.Chips, 2)

    -- Top-left kill feed.
    self.Feed = UIKit.Frame({ Name = 'KillFeed', Position = UDim2.fromOffset(24, 0), Size = UDim2.fromOffset(420, FEED_BLOCK), Transparency = 1, ZIndex = 5, Parent = root })
    local feedLayout = Instance.new('UIListLayout')
    feedLayout.SortOrder = Enum.SortOrder.LayoutOrder
    feedLayout.Padding = UDim.new(0, 4)
    feedLayout.Parent = self.Feed

    -- Bottom-centre hotbar stack (prompt, use bar, ammo, build banner, hotbar row).
    self.Hotbar = Hotbar.new(root, registry)

    -- Bottom-right materials panel (shown while Alive); the build banner lives in the hotbar stack.
    -- Created in pcall so a failure here never takes the rest of the HUD down.
    local okMat, materials = pcall(MaterialsPanel.new, root, registry)
    if okMat then
        self.Materials = materials
    else
        warn('[PixelRoyale] MaterialsPanel failed: ' .. tostring(materials))
    end
    local okBanner, banner = pcall(BuildBanner.new, self.Hotbar.Stack, registry, self.Hotbar)
    if okBanner then
        self.BuildBanner = banner
    else
        warn('[PixelRoyale] BuildBanner failed: ' .. tostring(banner))
    end

    -- Touch-only EMOTE button, placed by _layoutEmote. Re-laid out whenever the HUD root changes size.
    local emoteButton, emoteFace = UIKit.Button({ Name = 'EmoteButton', Size = UDim2.fromOffset(EMOTE_W_PX, EMOTE_H_PX), Text = 'EMOTE', Color = Colors.Purple, ZIndex = 6, Parent = root })
    emoteButton.Visible = false
    emoteFace.TextScaled = false
    emoteFace.TextSize = UIKit.TextFloor(emoteButton)
    emoteFace.Activated:Connect(function()
        self:_requestEmote()
    end)
    self.EmoteButton = emoteButton
    self.Root:GetPropertyChangedSignal('AbsoluteSize'):Connect(function()
        self:_layoutEmote(self.Touch == true)
    end)
    self:_bindViewport()
end

-- Touch EMOTE button: the emote is owned by CosmeticFxController (it checks Alive, the TextBox focus and the rate limit).
function HUDScreen:_requestEmote()
    local fx = self.Registry and self.Registry.CosmeticFxController
    if type(fx) == 'table' and type(fx.RequestEmote) == 'function' then
        local ok, err = pcall(fx.RequestEmote, fx)
        if not ok then warn('[PixelRoyale] EMOTE failed: ' .. tostring(err)) end
    end
end

-- Logical top inset for the top-row zones (CoreUISafeInsets already keeps the Roblox top bar clear).
function HUDScreen:_topY()
    return TOP_PAD
end

-- Positions every zone from the current top inset and the touch flag.
function HUDScreen:Layout()
    if not self.Root then return end
    local top = self:_topY()
    local phone = UIKit.IsPhone()
    if phone then self:_applyPhoneSizes() end
    self.Feed.Position = UDim2.fromOffset(24, top)
    self.StormPanel.Position = UDim2.new(0.5, 0, 0, top)
    self.StormWarn.Position = UDim2.new(0.5, 0, 0, top + (phone and PHONE_STORM_H or STORM_H) + 8)
    self.Chips.Position = UDim2.new(1, -24, 0, top)
    local touch = self.Touch == true
    if touch then
        -- Touch: player panel under the kill feed (top-left); TouchControls own the bottom-right corner.
        self.PlayerPanel.AnchorPoint = Vector2.new(0, 0)
        self.PlayerPanel.Position = UDim2.fromOffset(24, top + FEED_BLOCK + 8)
    else
        self.PlayerPanel.AnchorPoint = Vector2.new(0, 1)
        self.PlayerPanel.Position = UDim2.new(0, 24, 1, -24)
    end
    if self.Materials then
        local panel = self.Materials.Root
        if touch then
            panel.AnchorPoint = Vector2.new(0, 1)
            panel.Position = UDim2.new(0, 24, 1, -24)
        else
            panel.AnchorPoint = Vector2.new(1, 1)
            panel.Position = UDim2.new(1, -24, 1, -24)
        end
    end
    local spec = touch and self:_touchHotbarSpec() or nil
    if self.Hotbar then
        self.Hotbar:SetLayout(spec)
    end
    if self.BuildBanner then
        self.BuildBanner:SetWidth(spec and spec.width or nil)
    end
    self:_layoutEmote(touch)
end

-- EMOTE button geometry (logical units = effective px / HUD UIScale). Shown only in touch mode while Alive.
-- Left column: x = LEFT_MARGIN; y = centred in the gap between the player panel bottom and the materials panel top.
function HUDScreen:_layoutEmote(touch)
    local button = self.EmoteButton
    if not button or not self.PlayerPanel or not self.Materials or not self.Root then
        return
    end
    if touch ~= true then
        button.Visible = false
        return
    end
    local player = localPlayer()
    local alive = player ~= nil and player:GetAttribute('Alive') == true
    local scale = self.ScaleObj and self.ScaleObj.Scale or 1
    if scale <= 0 then
        scale = 1
    end
    local rootHeight = UIKit.LogicalSize(self.Root).Y
    if rootHeight <= 0 then
        button.Visible = false
        return
    end
    local panelBottom = self.PlayerPanel.Position.Y.Offset + self.PlayerPanel.Size.Y.Offset
    local materialsTop = rootHeight - 24 - self.Materials.Root.Size.Y.Offset
    local gapTop = panelBottom + EMOTE_GAP
    local gapBottom = materialsTop - EMOTE_GAP
    -- UDim2 offsets are whole numbers: round UP so the rendered size (offset * UIScale) never drops below 44 px.
    local height = math.ceil(EMOTE_H_PX / scale)
    button.AnchorPoint = Vector2.new(0, 0)
    button.Size = UDim2.fromOffset(math.ceil(EMOTE_W_PX / scale), height)
    button.Position = UDim2.fromOffset(LEFT_MARGIN, gapTop + math.max(0, gapBottom - gapTop - height) / 2)
    button.Visible = alive
    local face = UIKit.Face(button)
    if face then
        face.TextSize = UIKit.TextFloor(button)
    end
end

-- Phone sizes and 26 px text (ARCHITECTURE 38a). Idempotent; only called while UIKit.IsPhone() is true, so desktop
-- keeps the sizes it was built with.
function HUDScreen:_applyPhoneSizes()
    local function fixed(label, size)
        label.TextScaled = false
        label.TextSize = size
    end
    self.Feed.Size = UDim2.fromOffset(PHONE_FEED_W, FEED_BLOCK)
    self.StormPanel.Size = UDim2.fromOffset(PHONE_STORM_W, PHONE_STORM_H)
    self.StormLabel.Size = UDim2.new(1, -20, 0, 40)
    self.StormLabel.Position = UDim2.fromOffset(10, 6)
    fixed(self.StormLabel, UIKit.PhoneText.Primary)
    self.ZoneLabel.Size = UDim2.new(1, -20, 0, 34)
    self.ZoneLabel.Position = UDim2.fromOffset(10, 52)
    fixed(self.ZoneLabel, UIKit.PhoneText.Primary)
    self.StormWarn.Size = UDim2.fromOffset(PHONE_STORM_W, 36)
    fixed(self.StormWarn, UIKit.PhoneText.Primary)
    self.Chips.Size = UDim2.fromOffset(2 * PHONE_CHIP_W + 12, PHONE_CHIP_H)
    for _, child in ipairs(self.Chips:GetChildren()) do
        if child:IsA('Frame') and string.sub(child.Name, 1, 4) == 'Chip' then
            child.Size = UDim2.fromOffset(PHONE_CHIP_W, PHONE_CHIP_H)
        end
    end
    fixed(self.AliveLabel, UIKit.PhoneText.Primary)
    fixed(self.ElimLabel, UIKit.PhoneText.Primary)
    self.PlayerPanel.Size = UDim2.fromOffset(PHONE_PLAYER_W, PHONE_PLAYER_H)
    self.NameLabel.Size = UDim2.new(1, -24, 0, 34)
    self.NameLabel.Position = UDim2.fromOffset(12, 8)
    fixed(self.NameLabel, UIKit.PhoneText.Primary)
    local healthRoot = self.HealthText.Parent
    healthRoot.Size = UDim2.new(1, -24, 0, 34)
    healthRoot.Position = UDim2.fromOffset(12, 48)
    fixed(self.HealthText, UIKit.PhoneText.Primary)
    local shieldRoot = self.ShieldText.Parent
    shieldRoot.Size = UDim2.new(1, -24, 0, 30)
    shieldRoot.Position = UDim2.fromOffset(12, 92)
    fixed(self.ShieldText, UIKit.PhoneText.Primary)
end

-- Effective px the touch controls take on the right edge (TouchControls:GetReservedLeft, which follows the touch layout).
-- Without TouchControls the old fixed value stands in.
function HUDScreen:_touchReserved(): number
    local ui = self.Registry and self.Registry.UIController
    local tc = ui and ui.Screens and ui.Screens.TouchControls
    if tc and type(tc.GetReservedLeft) == 'function' then
        local ok, value = pcall(tc.GetReservedLeft, tc)
        if ok and type(value) == 'number' then return value end
    end
    return TOUCH_LEFT_EFF
end

-- Touch hotbar band (ARCHITECTURE 38): right of the materials column, left of the touch button cluster.
-- Effective px from the viewport, converted to logical units with the HUD UIScale. Returns width, centre X, slot, gap.
function HUDScreen:_touchHotbarSpec()
    local scale = self.ScaleObj and self.ScaleObj.Scale or 1
    if scale <= 0 then
        scale = 1
    end
    local viewportX = UIKit.Viewport().X
    -- The band starts right of the materials column and right of the EMOTE button (both in the left column).
    local leftEff = math.max((LEFT_MARGIN + MATERIALS_W) * scale + 8, LEFT_MARGIN * scale + EMOTE_W_PX + 8)
    local rightEff = viewportX - self:_touchReserved() - TOUCH_GAP_EFF
    local gap = HOTBAR_GAP_LOGICAL
    -- A player's own touch layout can leave less than six slots need: the bar then keeps its size and stays right of the materials.
    rightEff = math.max(rightEff, leftEff + 6 * HOTBAR_MIN_EFF + 5 * gap * scale)
    local width = math.floor((rightEff - leftEff) / scale)
    local slot = math.min(HOTBAR_SLOT_MAX, math.floor((width - 5 * gap) / 6))
    -- Tap targets stay >= 44 px effective; the band is sized so six slots always fit (see Hotbar:SetLayout).
    slot = math.max(slot, math.ceil(HOTBAR_MIN_EFF / scale))
    return {
        width = width,
        centreX = ((leftEff + rightEff) / 2) / scale,
        slot = slot,
        gap = gap,
    }
end

function HUDScreen:_detectTouch()
    local ok, pref = pcall(function()
        return UserInputService.PreferredInput
    end)
    return ok and pref == Enum.PreferredInput.Touch
end

function HUDScreen:_refreshLayout()
    self.Touch = self:_detectTouch()
    self:Layout()
end

-- Re-layout on viewport, UIScale, input-mode and GuiService viewport changes.
function HUDScreen:_bindViewport()
    -- Viewport and camera callbacks stop once this screen is unmounted (root Gui has no Parent):
    -- they disconnect every listener they own and return.
    local viewportConns = {}
    local function unmounted()
        if self.Gui and self.Gui.Parent ~= nil then
            return false
        end
        for _, conn in ipairs(viewportConns) do
            conn:Disconnect()
        end
        table.clear(viewportConns)
        if self.CamConn then
            self.CamConn:Disconnect()
            self.CamConn = nil
        end
        return true
    end
    local function bindCamera()
        if self.CamConn then
            self.CamConn:Disconnect()
            self.CamConn = nil
        end
        local camera = workspace.CurrentCamera
        if camera then
            self.CamConn = camera:GetPropertyChangedSignal('ViewportSize'):Connect(function()
                if unmounted() then
                    return
                end
                self:_refreshLayout()
            end)
        end
        self:_refreshLayout()
    end
    bindCamera()
    table.insert(viewportConns, workspace:GetPropertyChangedSignal('CurrentCamera'):Connect(function()
        if unmounted() then
            return
        end
        bindCamera()
    end))
    if self.ScaleObj then
        table.insert(viewportConns, self.ScaleObj:GetPropertyChangedSignal('Scale'):Connect(function()
            if unmounted() then
                return
            end
            self:Layout()
        end))
    end
    pcall(function()
        UserInputService:GetPropertyChangedSignal('PreferredInput'):Connect(function()
            self:_refreshLayout()
            if self.Hotbar then self.Hotbar:Update() end
            if self.BuildBanner then self.BuildBanner:Refresh() end
        end)
    end)
    pcall(function()
        table.insert(viewportConns, GuiService:GetPropertyChangedSignal('ViewportDisplaySize'):Connect(function()
            if unmounted() then
                return
            end
            self:_refreshLayout()
        end))
    end)
end

function HUDScreen:AddFeed(killer, victim)
    if not self.Feed then return end
    self.FeedOrder += 1
    local phone = UIKit.IsPhone()
    local entry = UIKit.TextLabel({ Name = 'Entry', Text = tostring(killer) .. '  X  ' .. tostring(victim), Size = UDim2.fromOffset(phone and PHONE_FEED_W or 420, 26), XAlign = Enum.TextXAlignment.Left, TextColor = Colors.White, MaxTextSize = 20, TextSize = phone and UIKit.PhoneText.Secondary or nil, LayoutOrder = self.FeedOrder, ZIndex = 6, Parent = self.Feed })
    local entries = {}
    for _, child in ipairs(self.Feed:GetChildren()) do
        if child:IsA('TextLabel') then table.insert(entries, child) end
    end
    table.sort(entries, function(a, b) return a.LayoutOrder < b.LayoutOrder end)
    while #entries > FEED_MAX do
        local oldest = table.remove(entries, 1)
        oldest:Destroy()
    end
    task.delay(FEED_LIFE, function()
        if entry.Parent then
            UIKit.Tween(entry, { TextTransparency = 1, TextStrokeTransparency = 1 }, 0.6)
            task.delay(0.65, function()
                if entry.Parent then entry:Destroy() end
            end)
        end
    end)
end

-- Storm panel text. Runs at 1 Hz while shown, and when a State storm attribute changes.
function HUDScreen:UpdateStorm()
    local now = UIKit.ServerNow()
    local phase = tonumber(UIKit.GetState('StormPhase', 0)) or 0
    local startAt = tonumber(UIKit.GetState('StormShrinkStart', 0)) or 0
    local endAt = tonumber(UIKit.GetState('StormShrinkEnd', 0)) or 0
    -- Phone wording drops the word STORM so the line fits 400 px at 26 px text.
    local prefix = UIKit.IsPhone() and '' or 'STORM '
    if endAt > startAt and now >= startAt and now < endAt then
        self.StormLabel.Text = prefix .. 'SHRINKING ' .. UIKit.FormatTime(math.ceil(endAt - now))
    elseif startAt > now then
        self.StormLabel.Text = prefix .. 'CLOSES IN ' .. UIKit.FormatTime(math.ceil(startAt - now))
    else
        self.StormLabel.Text = 'STORM HOLDING'
    end
    self.ZoneLabel.Text = 'ZONE ' .. tostring(math.max(1, math.floor(phase))) .. '/' .. tostring(self.TotalZones)
end

function HUDScreen:_renderChips()
    local player = localPlayer()
    self.AliveLabel.Text = 'ALIVE ' .. tostring(math.floor(tonumber(UIKit.GetState('AliveCount', 0)) or 0))
    local elims = player and player:GetAttribute('Eliminations') or 0
    self.ElimLabel.Text = 'ELIMS ' .. tostring(math.floor(tonumber(elims) or 0))
end

function HUDScreen:_renderName()
    local player = localPlayer()
    if player then
        self.NameLabel.Text = string.upper(player.Name)
    end
end

function HUDScreen:_renderShield()
    local player = localPlayer()
    if not player then return end
    local shield = tonumber(player:GetAttribute('Shield')) or 0
    local maxShield = tonumber(player:GetAttribute('MaxShield')) or 100
    self.ShieldText.Text = string.format('SHIELD %d / %d', math.floor(shield), math.floor(maxShield))
    UIKit.SetBar(self.ShieldFill, maxShield > 0 and shield / maxShield or 0)
end

-- Low-health edge pulse: runs per frame only while the pulse is on (health below LOW_HEALTH while alive).
function HUDScreen:_updateLow()
    local player = localPlayer()
    local alive = player ~= nil and player:GetAttribute('Alive') == true
    local health = self.HealthNow or 100
    local low = alive and health > 0 and health < LOW_HEALTH
    if low == self.Low then return end
    self.Low = low
    if self.FlashConn then
        self.FlashConn:Disconnect()
        self.FlashConn = nil
    end
    if low then
        self.FlashConn = RunService.RenderStepped:Connect(function()
            self:UpdateFlash()
        end)
        self:UpdateFlash()
    else
        for _, edgeFrame in ipairs(self.Edges) do
            edgeFrame.BackgroundTransparency = 1
        end
    end
end

function HUDScreen:_renderHealth(humanoid)
    local health = humanoid.Health
    local maxHealth = humanoid.MaxHealth > 0 and humanoid.MaxHealth or 100
    self.HealthNow = health
    self.HealthText.Text = string.format('%d / %d', math.floor(health + 0.5), math.floor(maxHealth))
    UIKit.SetBar(self.HealthFill, health / maxHealth)
    self:_updateLow()
end

-- Binds the health panel to the Humanoid of a character (HealthChanged / MaxHealth, no polling).
function HUDScreen:_bindCharacter(character)
    for _, conn in ipairs(self.CharConns) do
        conn:Disconnect()
    end
    table.clear(self.CharConns)
    self.HealthNow = nil
    self.HealthText.Text = '--'
    UIKit.SetBar(self.HealthFill, 0)
    self:_updateLow()
    if not character then return end
    task.spawn(function()
        local humanoid = character:FindFirstChildOfClass('Humanoid') or character:WaitForChild('Humanoid', 10)
        if not humanoid or localPlayer() == nil or localPlayer().Character ~= character then return end
        table.insert(self.CharConns, humanoid.HealthChanged:Connect(function()
            self:_renderHealth(humanoid)
        end))
        table.insert(self.CharConns, humanoid:GetPropertyChangedSignal('MaxHealth'):Connect(function()
            self:_renderHealth(humanoid)
        end))
        self:_renderHealth(humanoid)
    end)
end

-- Alive attribute: player panel, materials panel, hotbar gate and the low-health pulse.
function HUDScreen:_renderAlive()
    local player = localPlayer()
    local alive = player ~= nil and player:GetAttribute('Alive') == true
    if self.PlayerPanel then
        self.PlayerPanel.Visible = alive
    end
    if self.Materials then
        self.Materials.Root.Visible = alive
    end
    if self.Hotbar then
        self.Hotbar:Update()
    end
    self:_layoutEmote(self.Touch == true)
    self:_updateLow()
end

-- Per-frame edge pulse (static at 50 % when ReducedFlashing is true). Only connected while low health.
function HUDScreen:UpdateFlash()
    local player = localPlayer()
    local transparency = 1
    if self.Low and self.Shown then
        if player and player:GetAttribute('ReducedFlashing') == true then
            transparency = 0.5
        else
            transparency = 0.5 + 0.3 * math.sin(os.clock() * 6)
        end
    end
    for _, edgeFrame in ipairs(self.Edges) do
        edgeFrame.BackgroundTransparency = transparency
    end
end

-- Storm warning: StormController owns the overlay that is visible while the local player is outside the circle.
-- The HUD draws the single warning in its own zone (StormController draws no label; ARCHITECTURE 38).
function HUDScreen:_syncStormWarn()
    if not self.StormWarn then return end
    local tint = self.StormTint
    self.StormWarn.Visible = self.Shown and tint ~= nil and tint.Visible == true
end

function HUDScreen:_wireStormOverlay(playerGui)
    local function hookTint(tint)
        self.StormTint = tint
        tint:GetPropertyChangedSignal('Visible'):Connect(function()
            self:_syncStormWarn()
        end)
        self:_syncStormWarn()
    end
    local function hookOverlay(gui)
        local tint = gui:FindFirstChild('Tint')
        if tint then
            hookTint(tint)
        else
            gui.ChildAdded:Connect(function(child)
                if child.Name == 'Tint' then hookTint(child) end
            end)
        end
    end
    local existing = playerGui:FindFirstChild('PR_StormOverlay')
    if existing then
        hookOverlay(existing)
    end
    playerGui.ChildAdded:Connect(function(child)
        if child.Name == 'PR_StormOverlay' then hookOverlay(child) end
    end)
end

function HUDScreen:OnSnapshot(snapshot)
    if type(snapshot) ~= 'table' then return end
    if self.Materials then self.Materials:Update(snapshot) end
    if self.BuildBanner then self.BuildBanner:Update(snapshot) end
end

-- Lazy: InventoryController may not exist yet when the HUD starts.
function HUDScreen:WireInventory()
    if self.InvWired then return end
    local inv = self.Registry and self.Registry.InventoryController
    if type(inv) ~= 'table' or not inv.Changed then return end
    self.InvWired = true
    inv.Changed:Connect(function(snapshot)
        self:OnSnapshot(snapshot)
    end)
    self:OnSnapshot(callMethod(inv, 'GetSnapshot'))
end

function HUDScreen:ApplyBuildState(on, material)
    self.BuildOn = on == true
    if material ~= nil then self.BuildMat = material end
    if self.Materials then self.Materials:SetBuildState(self.BuildOn, self.BuildMat) end
    if self.BuildBanner then self.BuildBanner:SetBuildState(self.BuildOn, self.BuildMat) end
end

-- Lazy: BuildController is written in parallel and may be nil; nothing here may error.
function HUDScreen:WireBuild()
    if self.BuildWired then return end
    local bc = self.Registry and self.Registry.BuildController
    if type(bc) ~= 'table' then return end
    local ok = pcall(function()
        bc.BuildModeChanged:Connect(function(on)
            self:ApplyBuildState(on, callMethod(bc, 'GetMaterial'))
        end)
        bc.MaterialChanged:Connect(function(mat)
            self:ApplyBuildState(self.BuildOn, mat)
        end)
    end)
    if not ok then return end
    self.BuildWired = true
    self:ApplyBuildState(callMethod(bc, 'IsBuilding') == true, callMethod(bc, 'GetMaterial'))
end

-- Big centred banner, e.g. "MATCH STARTED" or "SUPPLY DROP INCOMING". style: gold, good, bad or info. One at a time.
-- Motion (ARCHITECTURE 38): pop 0.12 s Back Out, hold, fade out 0.25 s Quad In Out.
function HUDScreen:Banner(text, style, duration)
    if not self.Root then return end
    local accent = BANNER_COLORS[style] or Colors.Gold
    if self.BannerNode then
        self.BannerNode:Destroy()
        self.BannerNode = nil
    end
    local node = Instance.new('CanvasGroup')
    node.Name = 'Banner'
    node.BackgroundTransparency = 1
    node.BorderSizePixel = 0
    node.AnchorPoint = Vector2.new(0.5, 0.5)
    local phoneBanner = self.Touch == true and UIKit.IsPhone()
    if self.Touch == true then
        -- Touch: a smaller banner directly under the storm panel and warning, clear of the character at screen centre.
        node.AnchorPoint = Vector2.new(0.5, 0)
        node.Position = UDim2.new(0.5, 0, 0, phoneBanner and PHONE_BANNER_Y or TOUCH_BANNER_Y)
        node.Size = phoneBanner and UDim2.fromOffset(PHONE_BANNER_W, PHONE_BANNER_H) or UDim2.fromOffset(TOUCH_BANNER_W, TOUCH_BANNER_H)
    else
        node.Position = UDim2.new(0.5, 0, 0.3, 0) -- above the character (screen centre), below the storm panel
        node.Size = UDim2.fromOffset(BANNER_W, BANNER_H)
    end
    node.ZIndex = 30
    node.Parent = self.Root
    local scale = Instance.new('UIScale')
    scale.Name = 'PopScale'
    scale.Scale = 0.6
    scale.Parent = node
    local _, content = UIKit.Panel({ Name = 'Panel', Size = UDim2.fromScale(1, 1), Accent = accent, ZIndex = 30, Parent = node })
    UIKit.TextLabel({ Name = 'Text', Text = string.upper(tostring(text)), TextColor = accent, Size = UDim2.new(1, -48, 1, -16), Position = UDim2.fromOffset(24, 8), MaxTextSize = 44, TextSize = phoneBanner and UIKit.PhoneText.Primary or nil, TextWrapped = phoneBanner, ZIndex = 33, Parent = content })
    self.BannerNode = node
    UIKit.Tween(scale, { Scale = 1 }, BANNER_POP, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
    local life = math.max(0.5, tonumber(duration) or BANNER_LIFE)
    local hold = math.max(0, life - BANNER_POP - BANNER_OUT)
    task.delay(BANNER_POP + hold, function()
        if node.Parent == nil then return end
        local tween = UIKit.Tween(node, { GroupTransparency = 1 }, BANNER_OUT, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
        tween.Completed:Connect(function()
            if self.BannerNode == node then
                self.BannerNode = nil
            end
            node:Destroy()
        end)
    end)
end

function HUDScreen:_renderAll()
    self:_renderName()
    self:_renderShield()
    self:_renderAlive()
    self:_renderChips()
    self:UpdateStorm()
    self:_syncStormWarn()
end

function HUDScreen:SetVisible(value)
    if self.Shown == value then return end
    self.Shown = value
    UIKit.FadeSlide(self.Root, value)
    if value then
        self:_renderAll()
    end
    self:_syncStormWarn()
end

function HUDScreen:Start()
    if self.Hotbar then self.Hotbar:Start() end
    -- The touch controls change size or place: the hotbar band follows them.
    local uiScreens = self.Registry and self.Registry.UIController and self.Registry.UIController.Screens
    local touchScreen = uiScreens and uiScreens.TouchControls
    if touchScreen and touchScreen.LayoutChanged then
        touchScreen.LayoutChanged:Connect(function() self:_refreshLayout() end)
    end
    local cfg = UIKit.Config('StormConfig')
    if cfg and type(cfg.Phases) == 'table' and #cfg.Phases > 0 then
        self.TotalZones = #cfg.Phases
    end

    local player = localPlayer()
    if player then
        player:GetAttributeChangedSignal('Alive'):Connect(function() self:_renderAlive() end)
        player:GetAttributeChangedSignal('Shield'):Connect(function() self:_renderShield() end)
        player:GetAttributeChangedSignal('MaxShield'):Connect(function() self:_renderShield() end)
        player:GetAttributeChangedSignal('Eliminations'):Connect(function() self:_renderChips() end)
        player.CharacterAdded:Connect(function(character) self:_bindCharacter(character) end)
        self:_bindCharacter(player.Character)
        self:_renderName()
        self:_renderAlive()
        task.spawn(function()
            local playerGui = player:WaitForChild('PlayerGui', 30)
            if playerGui then
                self:_wireStormOverlay(playerGui)
            end
        end)
    end

    -- Storm and alive-count changes come from the State folder attributes.
    task.spawn(function()
        local pr = ReplicatedStorage:WaitForChild('PixelRoyale', 30)
        local state = pr and pr:WaitForChild('State', 30)
        if state then
            state.AttributeChanged:Connect(function(name)
                if name == 'AliveCount' then
                    self:_renderChips()
                elseif name == 'StormPhase' or name == 'StormShrinkStart' or name == 'StormShrinkEnd' then
                    self:UpdateStorm()
                end
            end)
        end
    end)

    task.spawn(function()
        local ev = UIKit.RemoteEvent('MatchEvent')
        if ev then
            ev.OnClientEvent:Connect(function(kind, data)
                if kind == 'Eliminated' and type(data) == 'table' then
                    self:AddFeed(data.killerName, data.victimName)
                elseif kind == 'MatchStarted' then
                    self:Banner('MATCH STARTED', 'gold', BANNER_LIFE)
                elseif kind == 'SupplyDrop' then
                    self:Banner('SUPPLY DROP INCOMING', 'gold', 2.5)
                end
            end)
        end
    end)

    -- Controllers may finish their Start after the HUD: retry briefly until inventory and build are wired.
    task.spawn(function()
        for _ = 1, 60 do
            self:WireInventory()
            self:WireBuild()
            if self.InvWired and self.BuildWired then return end
            task.wait(0.25)
        end
    end)

    -- The only timer: the storm countdown, once per second while shown.
    task.spawn(function()
        while true do
            task.wait(1)
            if self.Shown then
                self:UpdateStorm()
            end
        end
    end)

    -- Per frame only for animations that must move: use/reload and chest-hold bars, build reason line.
    RunService.RenderStepped:Connect(function()
        if not self.Shown then return end
        if self.Hotbar then self.Hotbar:Frame() end
        if self.BuildOn and self.BuildBanner then self.BuildBanner:Tick() end
    end)
    self:_refreshLayout()
end

return HUDScreen
