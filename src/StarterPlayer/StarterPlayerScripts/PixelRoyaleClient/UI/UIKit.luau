-- PixelRoyale UIKit: pixel-style building blocks (ARCHITECTURE section 10).
-- Side-effect free at require time. Shared modules are required lazily inside functions.
local TweenService = game:GetService('TweenService')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local UserInputService = game:GetService('UserInputService')

local Theme = require(script.Parent.Theme)
local Colors = Theme.Colors
local Sizes = Theme.Sizes
local Layout = Theme.Layout

local UIKit = {}

-- Attribute and state names (same strings as Constants.PlayerAttr / Constants.StateAttr).
UIKit.Attr = {
    Queued = 'Queued', ModeVote = 'ModeVote', Alive = 'Alive', Shield = 'Shield',
    MaxShield = 'MaxShield', Eliminations = 'Eliminations', SkinId = 'SkinId',
    Phase = 'Phase', PhaseEndsAt = 'PhaseEndsAt', AliveCount = 'AliveCount',
    QueuedCount = 'QueuedCount', MinPlayers = 'MinPlayers', MaxPlayers = 'MaxPlayers',
    StormPhase = 'StormPhase', StormShrinkStart = 'StormShrinkStart', StormShrinkEnd = 'StormShrinkEnd',
}

local cache = {}

function UIKit.Clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

-- UIScale in effect for obj: the PRScale of its ScreenGui (1 when there is none). AbsoluteSize already includes
-- this scale, so authored (logical) sizes are AbsoluteSize / UIKit.ScaleOf(obj).
function UIKit.ScaleOf(obj)
    local node = obj
    while node and not node:IsA('ScreenGui') do
        node = node.Parent
    end
    local scale = node and node:FindFirstChild('PRScale')
    if scale and scale:IsA('UIScale') and scale.Scale > 0 then
        return scale.Scale
    end
    return 1
end

function UIKit.LogicalSize(obj)
    return obj.AbsoluteSize / UIKit.ScaleOf(obj)
end

-- Smallest authored TextSize whose rendered size (after UIScale) is at least px (default 14, the phone floor).
function UIKit.TextFloor(obj, px)
    return math.ceil((px or 14) / UIKit.ScaleOf(obj) - 1e-6)
end

-- Phone text authoring (ARCHITECTURE 38a): on the phone the lobby / HUD ScreenGui UIScale is 0.55, so an authored
-- TextSize renders at TextSize x 0.55. Primary text needs >= 14 px rendered (26 authored), secondary >= 11 px (20).
UIKit.PhoneText = { Primary = 26, Secondary = 20 }

-- Screen size in px. The camera reports 1 x 1 until it has drawn a frame (start of the game, window not drawn); until then a
-- full-screen probe gui answers, so the first layout already has the right scale. OnViewport(fn) runs fn when the probe's size changes
-- (screens keep their own camera ViewportSize signal for everything after that).
local viewportProbe = nil
local function probeGui()
    if viewportProbe and viewportProbe.Parent then return viewportProbe end
    local player = game:GetService('Players').LocalPlayer
    local playerGui = player and player:FindFirstChildOfClass('PlayerGui')
    if not playerGui then return nil end
    local gui = Instance.new('ScreenGui')
    gui.Name = 'PR_Viewport'
    gui.ResetOnSpawn = false
    gui.DisplayOrder = -10
    gui.ScreenInsets = Enum.ScreenInsets.None
    gui.Parent = playerGui
    viewportProbe = gui
    return gui
end

function UIKit.Viewport()
    local camera = workspace.CurrentCamera
    local size = camera and camera.ViewportSize or Vector2.zero
    if size.X > 1 and size.Y > 1 then return size end
    local gui = probeGui()
    size = gui and gui.AbsoluteSize or Vector2.zero
    if size.X > 1 and size.Y > 1 then return size end
    return Vector2.new(1280, 720)
end

function UIKit.OnViewport(fn)
    local gui = probeGui()
    return gui and gui:GetPropertyChangedSignal('AbsoluteSize'):Connect(fn) or nil
end

-- Phone layout = PreferredInput Touch and the viewport short side under Theme.Layout.PhoneShortSide (same test as
-- LobbyScreen and the lobby). Desktop callers never take the phone branch.
function UIKit.IsPhone()
    local ok, pref = pcall(function()
        return game:GetService('UserInputService').PreferredInput
    end)
    if not ok or pref ~= Enum.PreferredInput.Touch then return false end
    local vp = UIKit.Viewport()
    return math.min(vp.X, vp.Y) < Layout.PhoneShortSide
end

-- Size of one sprite pixel, in logical px, so that a w x h sprite fills maxW x maxH. Whole numbers keep pixels crisp on a
-- desktop. A phone shows about half a real point per logical px, so whole numbers only made larger sprites tiny there:
-- quarter steps are used instead.
function UIKit.FitPixels(w: number, h: number, maxW: number, maxH: number): number
    local k = math.min(maxW / w, maxH / h)
    if UIKit.IsPhone() then return math.max(0.25, math.floor(k * 4) / 4) end
    return math.max(1, math.floor(k))
end

function UIKit.Tween(obj, props, duration, style, direction)
    local info = TweenInfo.new(duration or 0.2, style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.Out)
    local tween = TweenService:Create(obj, info, props)
    tween:Play()
    return tween
end

-- Lazy, cached access to shared modules. Only successful requires are cached.
local function lazyRequire(key, getModule)
    local hit = cache[key]
    if hit ~= nil then return hit end
    local ok, mod = pcall(getModule)
    if ok and mod ~= nil then
        cache[key] = mod
        return mod
    end
    return nil
end

-- Plays a UI cue (AudioCue, ARCHITECTURE 75). Never errors; silent when AudioCue is not there.
function UIKit.Cue(name)
    local cue = lazyRequire('AudioCue', function()
        return require(ReplicatedStorage.PixelRoyale.AudioCue)
    end)
    if cue and type(cue.Play) == 'function' then
        pcall(cue.Play, name)
    end
end

function UIKit.Config(name)
    return lazyRequire('Config.' .. name, function()
        return require(ReplicatedStorage.PixelRoyale.Config[name])
    end)
end

function UIKit.Net()
    return lazyRequire('Net', function()
        return require(ReplicatedStorage.PixelRoyale.Net)
    end)
end

-- Client remote lookup; returns nil if Net or the remote is unavailable.
function UIKit.RemoteEvent(name)
    local net = UIKit.Net()
    if not net then return nil end
    local ok, ev = pcall(net.Event, name)
    if ok then return ev end
    return nil
end

function UIKit.Sprites()
    return lazyRequire('Sprites', function()
        local folder = ReplicatedStorage.PixelRoyale.Sprites
        return {
            Forge = require(folder.SpriteForge),
            Animator = require(folder.SpriteAnimator),
        }
    end)
end

function UIKit.StateFolder()
    local pr = ReplicatedStorage:FindFirstChild('PixelRoyale')
    return pr and pr:FindFirstChild('State')
end

function UIKit.GetState(name, default)
    local folder = UIKit.StateFolder()
    if folder then
        local v = folder:GetAttribute(name)
        if v ~= nil then return v end
    end
    return default
end

function UIKit.ServerNow()
    return workspace:GetServerTimeNow()
end

-- Formats whole seconds as m:ss (floored; pass math.ceil for countdowns).
function UIKit.FormatTime(seconds)
    local total = math.max(0, math.floor(seconds))
    return string.format('%d:%02d', total // 60, total % 60)
end

function UIKit.Stroke(parent, color, thickness)
    local stroke = Instance.new('UIStroke')
    stroke.Color = color
    stroke.Thickness = thickness
    stroke.LineJoinMode = Enum.LineJoinMode.Miter
    stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    stroke.Parent = parent
    return stroke
end

local function applyCommon(obj, props)
    if props.Name then obj.Name = props.Name end
    if props.Size then obj.Size = props.Size end
    if props.Position then obj.Position = props.Position end
    if props.AnchorPoint then obj.AnchorPoint = props.AnchorPoint end
    if props.ZIndex then obj.ZIndex = props.ZIndex end
    if props.LayoutOrder then obj.LayoutOrder = props.LayoutOrder end
    if props.Visible ~= nil then obj.Visible = props.Visible end
    if props.Parent then obj.Parent = props.Parent end
    return obj
end

function UIKit.Frame(props)
    props = props or {}
    local frame = Instance.new('Frame')
    frame.BorderSizePixel = 0
    frame.BackgroundColor3 = props.Color or Colors.PanelFill
    frame.BackgroundTransparency = props.Transparency or 0
    return applyCommon(frame, props)
end

-- Panel: dark offset shadow, dark 3 px outer border, gold 2 px inner border, no rounded corners.
-- Returns root, content (content is the frame to put children in).
function UIKit.Panel(props)
    props = props or {}
    local root = Instance.new('Frame')
    root.BackgroundTransparency = 1
    root.BorderSizePixel = 0
    root.Size = props.Size or UDim2.fromOffset(300, 200)
    root.ZIndex = props.ZIndex or 1

    local shadow = Instance.new('Frame')
    shadow.Name = 'Shadow'
    shadow.BackgroundColor3 = Colors.Shadow
    shadow.BackgroundTransparency = Theme.Alpha.Shadow
    shadow.BorderSizePixel = 0
    shadow.Size = UDim2.fromScale(1, 1)
    shadow.Position = UDim2.fromOffset(Sizes.Shadow, Sizes.Shadow)
    shadow.ZIndex = root.ZIndex
    shadow.Parent = root

    local body = Instance.new('Frame')
    body.Name = 'Body'
    body.BackgroundColor3 = props.Fill or Colors.PanelFill
    body.BorderSizePixel = 0
    body.Size = UDim2.fromScale(1, 1)
    body.ZIndex = root.ZIndex + 1
    body.Parent = root
    UIKit.Stroke(body, Colors.BorderDark, Sizes.OuterBorder)

    local inner = Instance.new('Frame')
    inner.Name = 'Inner'
    inner.BackgroundTransparency = 1
    inner.BorderSizePixel = 0
    inner.Position = UDim2.fromOffset(Sizes.OuterBorder, Sizes.OuterBorder)
    inner.Size = UDim2.new(1, -2 * Sizes.OuterBorder, 1, -2 * Sizes.OuterBorder)
    inner.ZIndex = body.ZIndex + 1
    inner.Parent = body
    UIKit.Stroke(inner, props.Accent or Colors.BorderGold, Sizes.InnerBorder)

    local content = Instance.new('Frame')
    content.Name = 'Content'
    content.BackgroundTransparency = 1
    content.BorderSizePixel = 0
    content.Size = UDim2.fromScale(1, 1)
    content.ZIndex = inner.ZIndex + 1
    content.Parent = inner

    applyCommon(root, props)
    return root, content
end

-- Recolours the gold inner border of a Panel (for toast styles).
function UIKit.SetPanelAccent(root, color)
    local body = root:FindFirstChild('Body')
    local inner = body and body:FindFirstChild('Inner')
    local stroke = inner and inner:FindFirstChildOfClass('UIStroke')
    if stroke then stroke.Color = color end
end

-- Button: container Frame (shadow + face). Returns container, face.
-- Attributes: BaseColor (Color3), Disabled (bool). Hover lifts 2 px, press sinks 2 px, 0.08 s tweens.
function UIKit.Button(props)
    props = props or {}
    local container = Instance.new('Frame')
    container.BackgroundTransparency = 1
    container.BorderSizePixel = 0
    container.Size = props.Size or UDim2.fromOffset(200, 56)
    container.ZIndex = props.ZIndex or 1
    container:SetAttribute('BaseColor', props.Color or Colors.Purple)
    container:SetAttribute('Disabled', props.Disabled == true)
    applyCommon(container, props)

    local shadow = Instance.new('Frame')
    shadow.Name = 'Shadow'
    shadow.BackgroundColor3 = Colors.Shadow
    shadow.BackgroundTransparency = Theme.Alpha.Shadow
    shadow.BorderSizePixel = 0
    shadow.Size = UDim2.fromScale(1, 1)
    shadow.Position = UDim2.fromOffset(0, Sizes.ButtonDepth)
    shadow.ZIndex = container.ZIndex + 1
    shadow.Parent = container

    local face = Instance.new('TextButton')
    face.Name = 'Face'
    face.AutoButtonColor = false
    face.BorderSizePixel = 0
    face.Size = UDim2.fromScale(1, 1)
    face.BackgroundColor3 = (props.Disabled == true) and Colors.Grey or (props.Color or Colors.Purple)
    face.FontFace = Theme.Font
    face.Text = props.Text or ''
    face.TextColor3 = props.TextColor or Colors.White
    face.TextStrokeColor3 = Colors.BorderDark
    face.TextStrokeTransparency = 0
    face.TextWrapped = props.TextWrapped == true -- before TextScaled (see UIKit.TextLabel)
    face.TextScaled = true
    face.ZIndex = container.ZIndex + 2
    face.Selectable = true
    face.Parent = container
    UIKit.Stroke(face, Colors.BorderDark, Sizes.OuterBorder)
    local constraint = Instance.new('UITextSizeConstraint')
    constraint.MinTextSize = props.MinTextSize or 8
    -- Phone: a button label may grow to the 26 px primary text (14.3 px rendered). Touch buttons passed a max of 20
    -- (11 px rendered), so the phone raises that max only; desktop keeps the authored max.
    local maxText = props.TextSize or 28
    if UIKit.IsPhone() then maxText = math.max(maxText, UIKit.PhoneText.Primary) end
    constraint.MaxTextSize = maxText
    constraint.Parent = face

    local gloss = Instance.new('Frame')
    gloss.Name = 'Gloss'
    gloss.BackgroundColor3 = Colors.White
    gloss.BackgroundTransparency = 0.75
    gloss.BorderSizePixel = 0
    gloss.Position = UDim2.fromOffset(Sizes.OuterBorder, Sizes.OuterBorder)
    gloss.Size = UDim2.new(1, -2 * Sizes.OuterBorder, 0, 4)
    gloss.ZIndex = face.ZIndex + 1
    gloss.Parent = face

    local hovered, pressed, selected = false, false, false
    -- Hover or gamepad selection: lift ButtonLift px and 10 % brighter. Press: sink by ButtonDepth.
    -- Release: spring back (Back easing). Tweens run in Theme.TweenTime.Button.
    local function refresh(style)
        local base = container:GetAttribute('BaseColor') or Colors.Purple
        local color = base
        local offsetY = 0
        if container:GetAttribute('Disabled') == true then
            color = Colors.Grey
        elseif pressed then
            color = base:Lerp(Colors.BorderDark, 0.15)
            offsetY = Sizes.ButtonDepth
        elseif hovered or selected then
            color = base:Lerp(Colors.White, 0.10)
            offsetY = -Sizes.ButtonLift
        end
        UIKit.Tween(face, { BackgroundColor3 = color, Position = UDim2.fromOffset(0, offsetY) }, Theme.TweenTime.Button, style or Enum.EasingStyle.Quad)
    end
    -- Sounds: Sound = false silences the button; a name (UiTab, UiBack, UiToggle) replaces the default click.
    -- Hover ticks only with a mouse; gamepad selection ticks too.
    local sound = props.Sound
    face.MouseEnter:Connect(function()
        hovered = true
        refresh()
        if sound ~= false and UserInputService.PreferredInput == Enum.PreferredInput.KeyboardAndMouse then UIKit.Cue('UiHover') end
    end)
    face.Activated:Connect(function()
        if sound ~= false and container:GetAttribute('Disabled') ~= true then UIKit.Cue(sound or 'UiClick') end
    end)
    face.MouseLeave:Connect(function() hovered = false; pressed = false; refresh() end)
    face.MouseButton1Down:Connect(function() pressed = true; refresh() end)
    face.MouseButton1Up:Connect(function() pressed = false; refresh(Enum.EasingStyle.Back) end)
    face.SelectionGained:Connect(function()
        selected = true
        refresh()
        if sound ~= false then UIKit.Cue('UiHover') end
    end)
    face.SelectionLost:Connect(function() selected = false; pressed = false; refresh() end)
    container:GetAttributeChangedSignal('BaseColor'):Connect(function() refresh() end)
    container:GetAttributeChangedSignal('Disabled'):Connect(function() refresh() end)
    return container, face
end

function UIKit.Face(container)
    return container:FindFirstChild('Face')
end

function UIKit.SetButtonColor(container, color)
    container:SetAttribute('BaseColor', color)
end

function UIKit.SetButtonDisabled(container, disabled)
    container:SetAttribute('Disabled', disabled == true)
end

-- TextLabel with a 1 px dark text stroke, scaled text with a max size.
function UIKit.TextLabel(props)
    props = props or {}
    local label = Instance.new('TextLabel')
    label.BackgroundTransparency = 1
    label.BorderSizePixel = 0
    label.Size = props.Size or UDim2.fromOffset(200, 30)
    label.FontFace = Theme.Font
    label.Text = props.Text or ''
    label.TextColor3 = props.TextColor or Colors.White
    label.TextStrokeColor3 = Colors.BorderDark
    label.TextStrokeTransparency = props.StrokeTransparency or 0
    -- TextWrapped is set BEFORE TextScaled: Roblox turns TextScaled off when TextWrapped is assigned false after it.
    label.TextWrapped = props.TextWrapped == true
    label.TextScaled = true
    label.TextXAlignment = props.XAlign or Enum.TextXAlignment.Center
    label.TextYAlignment = props.YAlign or Enum.TextYAlignment.Center
    local constraint = Instance.new('UITextSizeConstraint')
    constraint.MinTextSize = props.MinTextSize or 6
    constraint.MaxTextSize = props.MaxTextSize or 28
    constraint.Parent = label
    if props.TextSize then
        -- Explicit mode (the owning module sizes the text itself): TextScaled off, no constraint.
        label.TextScaled = false
        label.TextSize = props.TextSize
        constraint:Destroy()
    end
    applyCommon(label, props)
    return label
end

-- Segmented pixel bar. Returns root, fill (set fill.Size or use UIKit.SetBar).
function UIKit.Bar(props)
    props = props or {}
    local segments = props.Segments or 10
    local root = Instance.new('Frame')
    root.BackgroundColor3 = Colors.BorderDark
    root.BorderSizePixel = 0
    root.Size = props.Size or UDim2.fromOffset(260, 24)
    root.ZIndex = props.ZIndex or 1
    applyCommon(root, props)

    local track = Instance.new('Frame')
    track.Name = 'Track'
    track.BackgroundColor3 = Colors.InnerFill
    track.BorderSizePixel = 0
    track.Position = UDim2.fromOffset(3, 3)
    track.Size = UDim2.new(1, -6, 1, -6)
    track.ZIndex = root.ZIndex + 1
    track.Parent = root

    local fill = Instance.new('Frame')
    fill.Name = 'Fill'
    fill.BackgroundColor3 = props.Color or Colors.HealthGreen
    fill.BorderSizePixel = 0
    fill.Size = UDim2.fromScale(1, 1)
    fill.ZIndex = track.ZIndex + 1
    fill.Parent = track

    for i = 1, segments - 1 do
        local divider = Instance.new('Frame')
        divider.Name = 'Divider'
        divider.BackgroundColor3 = Colors.BorderDark
        divider.BackgroundTransparency = 0.2
        divider.BorderSizePixel = 0
        divider.Size = UDim2.new(0, 2, 1, 0)
        divider.Position = UDim2.new(i / segments, -1, 0, 0)
        divider.ZIndex = track.ZIndex + 2
        divider.Parent = track
    end
    return root, fill
end

function UIKit.SetBar(fill, fraction, instant)
    local target = UDim2.fromScale(UIKit.Clamp(fraction, 0, 1), 1)
    if instant then
        fill.Size = target
    else
        UIKit.Tween(fill, { Size = target }, 0.15)
    end
end

-- Gold-icon plus text row. Returns root, textLabel, icon.
function UIKit.IconText(props)
    props = props or {}
    local root = UIKit.Frame({ Name = props.Name or 'IconText', Size = props.Size or UDim2.fromOffset(180, 36), Transparency = 1, Parent = props.Parent, ZIndex = props.ZIndex })
    local icon = Instance.new('Frame')
    icon.Name = 'Icon'
    icon.BackgroundColor3 = props.IconColor or Colors.BorderGold
    icon.BorderSizePixel = 0
    icon.AnchorPoint = Vector2.new(0, 0.5)
    icon.Position = UDim2.new(0, 0, 0.5, 0)
    icon.Size = UDim2.fromOffset(30, 30)
    icon.ZIndex = root.ZIndex + 1
    icon.Parent = root
    UIKit.Stroke(icon, Colors.BorderDark, Sizes.OuterBorder)
    UIKit.TextLabel({ Name = 'IconGlyph', Text = props.Icon or '', Size = UDim2.fromScale(1, 1), TextColor = Colors.BorderDark, StrokeTransparency = 1, MaxTextSize = 20, ZIndex = 5, Parent = icon })
    local label = UIKit.TextLabel({ Name = 'Text', Text = props.Text or '', Size = UDim2.new(1, -40, 1, 0), Position = UDim2.fromOffset(40, 0), XAlign = Enum.TextXAlignment.Left, MaxTextSize = props.MaxTextSize or 22, Parent = root })
    return root, label, icon
end

local function viewportY()
    return UIKit.Viewport().Y
end

local function hudScale()
    local cfg = UIKit.Config('GameConfig')
    if cfg and type(cfg.HUDScale) == 'number' then return cfg.HUDScale end
    return 1
end

local HUD_MIN_W = 1330 -- logical px the desktop HUD needs (health box, hotbar, materials)

-- Biggest HUD size (percent, steps of 10) that fits this screen: a phone takes at most the phoneMax of the setting (100),
-- other screens grow while the health box, the hotbar and the materials still fit side by side. The settings slider ends here.
function UIKit.HudMax(): number
    if UIKit.IsPhone() then
        local cfg = lazyRequire('SettingsConfig', function()
            return require(ReplicatedStorage.PixelRoyale.Config.SettingsConfig)
        end)
        for _, def in ipairs(cfg and cfg.Settings or {}) do
            if def.key == 'HudScale' and type(def.phoneMax) == 'number' then return def.phoneMax end
        end
        return 100
    end
    local vp = UIKit.Viewport()
    local base = UIKit.Clamp(vp.Y / 900, 0.55, 1.4)
    return math.clamp(math.floor(vp.X / HUD_MIN_W / base * 10 + 0.01) * 10, 100, 120)
end

-- HUD size from the settings (HudScale, percent, 80..120), at most what fits this screen.
local function hudSetting()
    local state = lazyRequire('SettingsState', function()
        return require(ReplicatedStorage.PixelRoyale.SettingsState)
    end)
    local value = state and state.Get('HudScale') or 100
    if type(value) ~= 'number' then value = 100 end
    return math.min(value, UIKit.HudMax()) / 100
end

-- ScreenGui with a UIScale = clamp(viewportY / 900, 0.55, 1.4) * GameConfig.HUDScale.
-- Interactive guis use ScreenInsets CoreUISafeInsets (ARCHITECTURE 29). options.FullScreen = true makes a
-- full-screen art gui instead: ScreenInsets None and no UIScale, so backgrounds reach every edge.
-- Returns gui, scale.
function UIKit.ScreenGui(name, playerGui, options)
    local fullScreen = type(options) == 'table' and options.FullScreen == true
    local gui = Instance.new('ScreenGui')
    gui.Name = name
    gui.ResetOnSpawn = false
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    pcall(function() gui.IgnoreGuiInset = false end)
    pcall(function() gui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None end)
    pcall(function()
        gui.ScreenInsets = fullScreen and Enum.ScreenInsets.None or Enum.ScreenInsets.CoreUISafeInsets
    end)
    local scale = Instance.new('UIScale')
    scale.Name = 'PRScale'
    scale.Parent = gui
    if fullScreen then
        scale.Scale = 1
        gui.Parent = playerGui
        return gui, scale
    end

    -- Options.Hud = true: the HUD size setting (HudScale) instead of GameConfig.HUDScale; it follows the setting live.
    local hud = type(options) == 'table' and options.Hud == true
    local cameraConn
    local function update()
        local base = UIKit.Clamp(viewportY() / 900, 0.55, 1.4)
        scale.Scale = base * (if hud then hudSetting() else hudScale())
    end
    local function bindCamera()
        if cameraConn then
            cameraConn:Disconnect()
            cameraConn = nil
        end
        local camera = workspace.CurrentCamera
        update()
        if camera then
            cameraConn = camera:GetPropertyChangedSignal('ViewportSize'):Connect(update)
        end
    end
    bindCamera()
    workspace:GetPropertyChangedSignal('CurrentCamera'):Connect(bindCamera)
    UIKit.OnViewport(update)
    if hud then
        local state = lazyRequire('SettingsState', function()
            return require(ReplicatedStorage.PixelRoyale.SettingsState)
        end)
        if state and state.Changed then
            local conn = state.Changed:Connect(function(key)
                if key == 'HudScale' then update() end
            end)
            gui.Destroying:Connect(function() conn:Disconnect() end)
        end
        update()
    end
    gui.Parent = playerGui
    return gui, scale
end

-- Pixel-snappy pop: scale 0.85 to 1 over 0.15 s.
function UIKit.PopIn(obj)
    local scale = obj:FindFirstChild('PopScale')
    if not scale then
        scale = Instance.new('UIScale')
        scale.Name = 'PopScale'
        scale.Parent = obj
    end
    scale.Scale = 0.85
    UIKit.Tween(scale, { Scale = 1 }, Theme.TweenTime.Pop, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
end

local SLIDE_PX = 24
local bases = setmetatable({}, { __mode = 'k' })
local tokens = setmetatable({}, { __mode = 'k' })

-- Menu transition: slide up 24 px and fade (CanvasGroup roots fade with GroupTransparency).
function UIKit.FadeSlide(gui, visible)
    if not bases[gui] then bases[gui] = gui.Position end
    local base = bases[gui]
    local token = (tokens[gui] or 0) + 1
    tokens[gui] = token
    local isGroup = gui:IsA('CanvasGroup')
    if visible then
        if gui.Visible and gui.Position == base then return end
        gui.Visible = true
        gui.Position = base + UDim2.fromOffset(0, SLIDE_PX)
        local props = { Position = base }
        if isGroup then
            gui.GroupTransparency = 1
            props.GroupTransparency = 0
        end
        UIKit.Tween(gui, props, Theme.TweenTime.Fade * 1.5)
    else
        if not gui.Visible then return end
        local props = { Position = base + UDim2.fromOffset(0, SLIDE_PX) }
        if isGroup then props.GroupTransparency = 1 end
        local tween = UIKit.Tween(gui, props, Theme.TweenTime.Fade)
        tween.Completed:Connect(function()
            if tokens[gui] == token then
                gui.Visible = false
                gui.Position = base
                if isGroup then gui.GroupTransparency = 0 end
            end
        end)
    end
end

-- Gold pixel selection outline for gamepad focus: four gold edges (Theme.Layout.SelectionPx thick) with a
-- 2-px dark inner line. Built from plain Frames, no UICorner. Hidden until the engine selects it.
function UIKit.SelectionImage(parent)
    local px = Theme.Layout.SelectionPx
    local root = Instance.new('Frame')
    root.Name = 'PRSelection'
    root.BackgroundTransparency = 1
    root.BorderSizePixel = 0
    root.Size = UDim2.fromScale(1, 1)
    root.Visible = false
    root.ZIndex = 50
    root.Parent = parent
    local function bar(name, size, pos, color, z)
        local f = Instance.new('Frame')
        f.Name = name
        f.BackgroundColor3 = color
        f.BorderSizePixel = 0
        f.Size = size
        f.Position = pos
        f.ZIndex = z
        f.Parent = root
    end
    bar('EdgeTop', UDim2.new(1, 0, 0, px), UDim2.fromOffset(0, 0), Colors.BorderGold, 50)
    bar('EdgeBottom', UDim2.new(1, 0, 0, px), UDim2.new(0, 0, 1, -px), Colors.BorderGold, 50)
    bar('EdgeLeft', UDim2.new(0, px, 1, 0), UDim2.fromOffset(0, 0), Colors.BorderGold, 50)
    bar('EdgeRight', UDim2.new(0, px, 1, 0), UDim2.new(1, -px, 0, 0), Colors.BorderGold, 50)
    bar('InnerTop', UDim2.new(1, -2 * px, 0, 2), UDim2.fromOffset(px, px), Colors.BorderDark, 51)
    bar('InnerBottom', UDim2.new(1, -2 * px, 0, 2), UDim2.new(0, px, 1, -px - 2), Colors.BorderDark, 51)
    bar('InnerLeft', UDim2.new(0, 2, 1, -2 * px), UDim2.fromOffset(px, px), Colors.BorderDark, 51)
    bar('InnerRight', UDim2.new(0, 2, 1, -2 * px), UDim2.new(1, -px - 2, 0, px), Colors.BorderDark, 51)
    return root
end

local selectionTracked = setmetatable({}, { __mode = 'k' })

-- The outline is a hidden template parented to the ScreenGui, NOT a child of the button: the engine draws the
-- SelectionImageObject around the selected object (vault: Gamepad and Console UX, custom indicator).
local function assignSelection(obj)
    if not (obj:IsA('TextButton') or obj:IsA('ImageButton')) then return end
    if selectionTracked[obj] then return end
    local gui = obj:FindFirstAncestorWhichIsA('ScreenGui')
    if not gui then return end
    selectionTracked[obj] = true
    obj.Selectable = true
    local template = UIKit.SelectionImage(gui)
    obj.SelectionImageObject = template
    -- The template lives under the ScreenGui, so remove it with its button (no leak on repeated mounts).
    obj.Destroying:Connect(function()
        if template then template:Destroy() end
    end)
end

-- Gives every selectable TextButton / ImageButton under root a gold pixel SelectionImageObject, and keeps
-- buttons added later covered (DescendantAdded hook, once per root).
function UIKit.AssignSelectionImages(root)
    for _, d in ipairs(root:GetDescendants()) do assignSelection(d) end
    if not selectionTracked[root] then
        selectionTracked[root] = true
        root.DescendantAdded:Connect(assignSelection)
    end
end

-- Visible in the GUI tree: every GuiObject ancestor visible and every ScreenGui enabled.
function UIKit.ChainVisible(obj)
	local node = obj
	while node do
		if node:IsA('GuiObject') and not node.Visible then return false end
		if node:IsA('LayerCollector') and not node.Enabled then return false end
		node = node.Parent
	end
	return true
end

-- RarityFrame (ARCHITECTURE 41): rarity-coloured card. Outer ring = style.border px of the rarity colour, then a 1 px
-- dark line, then the content frame "Inner" (put children there). Square corners, no UICorner.
-- Patterns use alpha 0.25 over the panel fill. Animations (Legendary glint, Mythic cycle) run only while visible.
local rarityTiles = {}
local TILE_ALPHA = 64 -- 0.25 alpha in 0..255

-- Stripes (8 px) and checker (2 px cells, 4 px tile) as tiny EditableImages tinted by ImageColor3. Nil if unavailable.
local function rarityTile(kind)
	if rarityTiles[kind] ~= nil then
		return rarityTiles[kind] or nil
	end
	local side = (kind == 'checker') and 4 or 8
	local ok, image = pcall(function()
		local img = game:GetService('AssetService'):CreateEditableImage({ Size = Vector2.new(side, side) })
		local buf = buffer.create(side * side * 4)
		for y = 0, side - 1 do
			for x = 0, side - 1 do
				local on
				if kind == 'checker' then
					on = ((x // 2) + (y // 2)) % 2 == 0
				else
					on = (x + y) % 8 < 2
				end
				local i = (y * side + x) * 4
				buffer.writeu8(buf, i, 255)
				buffer.writeu8(buf, i + 1, 255)
				buffer.writeu8(buf, i + 2, 255)
				buffer.writeu8(buf, i + 3, on and TILE_ALPHA or 0)
			end
		end
		img:WritePixelsBuffer(Vector2.zero, Vector2.new(side, side), buf)
		return img
	end)
	rarityTiles[kind] = ok and image or false
	return ok and image or nil
end

-- Runs step() every period seconds while root is in the tree and visible; stops when root is destroyed.
local function loopWhileVisible(root, period, step)
	local alive = true
	root.Destroying:Connect(function() alive = false end)
	task.spawn(function()
		while alive and root.Parent ~= nil do
			if UIKit.ChainVisible(root) then
				local ok, err = pcall(step)
				if not ok then
					warn('[PixelRoyale] RarityFrame animation stopped: ' .. tostring(err))
					return
				end
			end
			task.wait(period)
		end
	end)
end

function UIKit.RarityFrame(props)
	props = props or {}
	local cfg = UIKit.Config('CosmeticConfig')
	local styles = (cfg and cfg.RarityStyle) or {}
	local style = styles[props.Rarity] or styles.Common or {
		label = string.upper(tostring(props.Rarity or 'COMMON')), color = Colors.Grey, dark = Colors.BorderDark,
		border = 2, pattern = 'plain', anim = 'none',
	}
	local b = style.border or 2
	local z = props.ZIndex or 1

	local root = Instance.new('Frame')
	root.BackgroundColor3 = style.color
	root.BorderSizePixel = 0
	root.Size = props.Size or UDim2.fromOffset(160, 200)
	applyCommon(root, props)

	UIKit.Frame({ Name = 'Dark', Position = UDim2.fromOffset(b, b), Size = UDim2.new(1, -2 * b, 1, -2 * b), Color = style.dark or Colors.BorderDark, ZIndex = z + 1, Parent = root })
	local inner = UIKit.Frame({ Name = 'Inner', Position = UDim2.fromOffset(b + 1, b + 1), Size = UDim2.new(1, -2 * (b + 1), 1, -2 * (b + 1)), Color = Colors.PanelFill, ZIndex = z + 2, Parent = root })
	inner.ClipsDescendants = true

	local pz = z + 3
	local kind = style.pattern or 'plain'
	local a = 0.75 -- pattern transparency = 0.25 alpha
	if kind == 'inner' then
		UIKit.Frame({ Name = 'LineTop', Position = UDim2.fromOffset(2, 2), Size = UDim2.new(1, -4, 0, 1), Color = style.color, Transparency = a, ZIndex = pz, Parent = inner })
		UIKit.Frame({ Name = 'LineBottom', Position = UDim2.new(0, 2, 1, -3), Size = UDim2.new(1, -4, 0, 1), Color = style.color, Transparency = a, ZIndex = pz, Parent = inner })
		UIKit.Frame({ Name = 'LineLeft', Position = UDim2.fromOffset(2, 2), Size = UDim2.new(0, 1, 1, -4), Color = style.color, Transparency = a, ZIndex = pz, Parent = inner })
		UIKit.Frame({ Name = 'LineRight', Position = UDim2.new(1, -3, 0, 2), Size = UDim2.new(0, 1, 1, -4), Color = style.color, Transparency = a, ZIndex = pz, Parent = inner })
	elseif kind == 'corners' then
		local spots = { UDim2.fromOffset(0, 0), UDim2.new(1, -4, 0, 0), UDim2.new(0, 0, 1, -4), UDim2.new(1, -4, 1, -4) }
		for i, pos in ipairs(spots) do
			UIKit.Frame({ Name = 'Corner' .. i, Position = pos, Size = UDim2.fromOffset(4, 4), Color = style.color, Transparency = a, ZIndex = pz, Parent = inner })
		end
	elseif kind == 'stripes' or kind == 'checker' then
		local img = rarityTile(kind == 'checker' and 'checker' or 'stripes')
		if img then
			local side = (kind == 'checker') and 4 or 8
			local pattern = Instance.new('ImageLabel')
			pattern.Name = 'Pattern'
			pattern.BackgroundTransparency = 1
			pattern.BorderSizePixel = 0
			pattern.Size = UDim2.fromScale(1, 1)
			pattern.ScaleType = Enum.ScaleType.Tile
			pattern.TileSize = UDim2.fromOffset(side, side)
			pattern.ResampleMode = Enum.ResamplerMode.Pixelated
			pattern.ImageColor3 = style.color
			pattern.ImageContent = Content.fromObject(img)
			pattern.ZIndex = pz
			pattern.Parent = inner
		end
	end

	if props.Label then
		local h = props.StripHeight or 22
		UIKit.Frame({ Name = 'LabelStrip', Position = UDim2.new(0, 0, 1, -h), Size = UDim2.new(1, 0, 0, h), Color = style.color, ZIndex = pz + 1, Parent = inner })
		UIKit.TextLabel({ Name = 'RarityLabel', Text = style.label or '', TextColor = Colors.White, Size = UDim2.new(1, 0, 0, h), Position = UDim2.new(0, 0, 1, -h), TextSize = props.LabelSize or 16, ZIndex = pz + 2, Parent = inner })
	end

	if style.anim == 'glint' then
		local glint = UIKit.Frame({ Name = 'Glint', Position = UDim2.new(-0.3, 0, -0.2, 0), Size = UDim2.new(0, 6, 1.4, 0), Color = Colors.White, Transparency = 0.5, ZIndex = pz + 3, Parent = inner })
		glint.Rotation = 25
		loopWhileVisible(root, 2.4, function()
			glint.Position = UDim2.new(-0.3, 0, -0.2, 0)
			UIKit.Tween(glint, { Position = UDim2.new(1.3, 0, -0.2, 0) }, 0.35, Enum.EasingStyle.Linear)
		end)
	elseif style.anim == 'cycle' then
		local colors = style.cycle or { style.color }
		local sparks = {}
		for i = 1, 2 do
			sparks[i] = UIKit.Frame({ Name = 'Spark' .. i, Size = UDim2.fromOffset(4, 4), Color = Colors.White, ZIndex = z + 6, Visible = false, Parent = root })
		end
		sparks[1].Position = UDim2.new(0.2, 0, 0, 0)
		sparks[2].Position = UDim2.new(0.75, 0, 1, -4)
		local index = 1
		loopWhileVisible(root, 0.25, function()
			index = index % #colors + 1
			root.BackgroundColor3 = colors[index]
			sparks[1].Visible = index % 2 == 1
			sparks[2].Visible = index % 2 == 0
		end)
	end
	return root
end

return UIKit
