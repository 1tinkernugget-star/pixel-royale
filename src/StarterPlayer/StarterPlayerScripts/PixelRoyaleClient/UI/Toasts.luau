-- Toasts: notification stack under the HUD chips (top-right, right-aligned, newest on top).
-- Usage: require(script.Parent.Toasts):Show(text, style, duration). Styles: good, bad, info, gold (default info).
-- At most 3 toasts on screen; extra ones wait in a queue and enter as others leave. Driven by the Notify remote.
local Theme = require(script.Parent.Theme)
local UIKit = require(script.Parent.UIKit)
local Colors = Theme.Colors
local AudioCue = require(game:GetService('ReplicatedStorage').PixelRoyale.AudioCue)

local MAX_VISIBLE = 3
local MAX_QUEUE = 10
local DEFAULT_LIFE = 2.5
local SLIDE_PX = 40
local TOAST_W = 420
local TOAST_H = 46
local TOAST_GAP = 8
local CHIP_H = 44 -- HUD chip row height (HUDScreen)
local TOP_PAD = 8 -- logical px below the top edge; CoreUISafeInsets keeps the Roblox top bar clear (ARCHITECTURE 38)
local SLIDE_TIME = 0.18 -- toast slide in, Quad Out
local FADE_TIME = 0.25 -- toast fade out
-- Phone (UIKit.IsPhone): 26 px text (14.3 px rendered), two-line toasts. The stack starts below the lobby chip row
-- (y 84) and keeps the right 400 px, so it never sits on the storm panel, the tabs or the lobby mode row.
local PHONE_TOAST_W = 400
local PHONE_TOAST_H = 60 -- 2 lines of 26 px (52) with a little air; three toasts end above the lobby mode row
local PHONE_TOP = 84

-- These messages arrive with a match sound of their own (MatchStart, StormWarning): the toast stays silent.
local HAS_OWN_SOUND = { ['Match starting!'] = true, ['Storm shrinking!'] = true }

local STYLES = {
    info = { Accent = Colors.Blue, Text = Colors.White },
    good = { Accent = Colors.Green, Text = Colors.White },
    bad = { Accent = Colors.Red, Text = Colors.White },
    gold = { Accent = Colors.Gold, Text = Colors.Gold },
}

local Toasts = { Name = 'Toasts' }
local sequence = 0

local function liveCount(stack)
    local n = 0
    for _, child in ipairs(stack:GetChildren()) do
        if child:IsA('CanvasGroup') and child:GetAttribute('Dismissed') ~= true then
            n += 1
        end
    end
    return n
end

function Toasts:Init(registry, playerGui)
    self.Registry = registry
    self.Queue = {}
    local gui = UIKit.ScreenGui('PR_Toasts', playerGui)
    gui.DisplayOrder = 30
    self.Gui = gui
    self.ScaleObj = gui:FindFirstChild('PRScale')
    -- Height fits 3 visible toasts plus one fading out (4 x 46 + 3 gaps); it must end above the touch button rows.
    local stack = UIKit.Frame({ Name = 'Stack', AnchorPoint = Vector2.new(1, 0), Size = UDim2.fromOffset(TOAST_W, 220), Transparency = 1, ZIndex = 20, Parent = gui })
    local layout = Instance.new('UIListLayout')
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
    layout.Padding = UDim.new(0, TOAST_GAP)
    layout.Parent = stack
    self.Stack = stack
    self.List = layout
    self.Placement = 'bottom' -- 'bottom' in the lobby and shop (centre, above the bottom bar); 'top' in a match (under the ALIVE/ELIMS chips)
    self:Layout()
    if self.ScaleObj then
        self.ScaleObj:GetPropertyChangedSignal('Scale'):Connect(function()
            self:Layout()
        end)
    end
end

-- Right edge aligned with the chips; top = top bar inset + chip row + gap, in the logical units of this UIScale.
-- Bottom centre is free in the lobby and in the shop (the header balance, chips and SETTINGS stay clear, and the
-- shop's buy bar sits on the right). In a match the bottom centre is the hotbar, so matches keep the top-right stack.
local BOTTOM_PAD = 24
local PHONE_BOTTOM_PAD = 56 -- clears the hero's name label in the lobby

function Toasts:Layout()
    if not self.Stack then
        return
    end
    local phone = UIKit.IsPhone()
    if self.Placement == 'bottom' then
        self.Stack.AnchorPoint = Vector2.new(0.5, 1)
        -- Phone: centred over the left column of the shop (the detail panel and its buy bar take the right 500 px of 1364).
        local x = phone and 0.26 or 0.5
        self.Stack.Position = UDim2.new(x, 0, 1, -(phone and PHONE_BOTTOM_PAD or BOTTOM_PAD))
        if self.List then
            self.List.HorizontalAlignment = Enum.HorizontalAlignment.Center
            self.List.VerticalAlignment = Enum.VerticalAlignment.Bottom
        end
        return
    end
    self.Stack.AnchorPoint = Vector2.new(1, 0)
    if self.List then
        self.List.HorizontalAlignment = Enum.HorizontalAlignment.Right
        self.List.VerticalAlignment = Enum.VerticalAlignment.Top
    end
    -- In a match the settings gear sits at the right edge under the chips: the toasts stay left of it and follow the HUD size.
    local own = if self.ScaleObj and self.ScaleObj.Scale > 0 then self.ScaleObj.Scale else 1
    local hud = self.Gui.Parent and self.Gui.Parent:FindFirstChild('PR_HUD')
    local hudScale = hud and hud:FindFirstChild('PRScale')
    local ratio = if hudScale and hudScale.Scale > 0 then hudScale.Scale / own else 1
    local gearPx = math.max(if game:GetService('UserInputService').PreferredInput == Enum.PreferredInput.Touch then 56 else 44, 48 * own)
    local right = -(24 * ratio + gearPx / own + TOAST_GAP)
    self.Stack.Position = UDim2.new(1, right, 0, (if phone then PHONE_TOP else TOP_PAD + CHIP_H + TOAST_GAP) * ratio)
end

-- 'bottom' or 'top'. Driven by UIController: bottom while the lobby (shop included) is shown.
function Toasts:SetPlacement(placement)
    placement = placement == 'top' and 'top' or 'bottom'
    if self.Placement == placement then
        return
    end
    self.Placement = placement
    self:Layout()
end

function Toasts:Dismiss(wrapper)
    if not wrapper or not wrapper.Parent then
        return
    end
    if wrapper:GetAttribute('Dismissed') == true then
        return
    end
    wrapper:SetAttribute('Dismissed', true)
    local panel = wrapper:FindFirstChild('Panel')
    UIKit.Tween(wrapper, { GroupTransparency = 1 }, FADE_TIME)
    if panel then
        UIKit.Tween(panel, { Position = UDim2.fromOffset(SLIDE_PX, 0) }, SLIDE_TIME)
    end
    task.delay(FADE_TIME + 0.05, function()
        if wrapper.Parent then
            wrapper:Destroy()
        end
        self:_pump()
    end)
end

-- Moves queued toasts onto the screen while there is room.
function Toasts:_pump()
    while #self.Queue > 0 and liveCount(self.Stack) < MAX_VISIBLE do
        local item = table.remove(self.Queue, 1)
        self:_spawn(item.text, item.style, item.life, item.cue)
    end
end

function Toasts:_spawn(text, style, life, cue)
    if not HAS_OWN_SOUND[text] then
        AudioCue.Play(cue or (style == 'bad' and 'UiError' or 'UiNotify'))
    end
    local look = STYLES[style] or STYLES.info
    sequence += 1
    local wrapper = Instance.new('CanvasGroup')
    wrapper.Name = 'Toast'
    wrapper.BackgroundTransparency = 1
    wrapper.BorderSizePixel = 0
    local phone = UIKit.IsPhone()
    wrapper.Size = phone and UDim2.fromOffset(PHONE_TOAST_W, PHONE_TOAST_H) or UDim2.fromOffset(TOAST_W, TOAST_H)
    wrapper.GroupTransparency = 1
    wrapper.LayoutOrder = -sequence -- newest sorts first (top of the stack)
    wrapper.Parent = self.Stack

    local panel, content = UIKit.Panel({ Name = 'Panel', Size = UDim2.fromScale(1, 1), Position = UDim2.fromOffset(SLIDE_PX, 0), Accent = look.Accent, Parent = wrapper })
    local icon = UIKit.Frame({ Name = 'Icon', AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 12, 0.5, 0), Size = UDim2.fromOffset(14, 14), Color = look.Accent, ZIndex = 8, Parent = content })
    UIKit.Stroke(icon, Colors.BorderDark, 2)
    UIKit.TextLabel({ Name = 'Text', Text = string.upper(text), TextColor = look.Text, Position = UDim2.fromOffset(36, 0), Size = UDim2.new(1, -46, 1, 0), XAlign = Enum.TextXAlignment.Left, MaxTextSize = 22, TextSize = phone and UIKit.PhoneText.Primary or nil, TextWrapped = phone, ZIndex = 8, Parent = content })

    UIKit.Tween(wrapper, { GroupTransparency = 0 }, SLIDE_TIME)
    UIKit.Tween(panel, { Position = UDim2.fromOffset(0, 0) }, SLIDE_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
    task.delay(life, function()
        self:Dismiss(wrapper)
    end)
end

-- text, style (good / bad / info / gold), duration in seconds (optional, default 2.5), cue = its sound (optional).
function Toasts:Show(text, style, duration, cue)
    if not self.Stack then
        return
    end
    if STYLES[style] == nil then
        style = 'info'
    end
    local life = math.max(0.5, tonumber(duration) or DEFAULT_LIFE)
    if liveCount(self.Stack) >= MAX_VISIBLE then
        table.insert(self.Queue, { text = tostring(text), style = style, life = life, cue = cue })
        while #self.Queue > MAX_QUEUE do
            table.remove(self.Queue, 1)
        end
        return
    end
    self:_spawn(tostring(text), style, life, cue)
end

function Toasts:Start()
    -- HUD size (setting) and input device move the match placement.
    local hud = self.Gui.Parent and self.Gui.Parent:FindFirstChild('PR_HUD')
    local hudScale = hud and hud:FindFirstChild('PRScale')
    if hudScale then
        hudScale:GetPropertyChangedSignal('Scale'):Connect(function() self:Layout() end)
    end
    game:GetService('UserInputService'):GetPropertyChangedSignal('PreferredInput'):Connect(function() self:Layout() end)
    task.spawn(function()
        local ev = UIKit.RemoteEvent('Notify')
        if ev then
            ev.OnClientEvent:Connect(function(text, style)
                if type(text) == 'string' then
                    self:Show(text, type(style) == 'string' and style or 'info')
                end
            end)
        end
    end)
end

return Toasts
