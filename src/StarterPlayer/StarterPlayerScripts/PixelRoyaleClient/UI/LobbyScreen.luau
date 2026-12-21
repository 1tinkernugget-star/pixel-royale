-- LobbyScreen (ARCHITECTURE sections 29-30): pre-match lobby.
-- Two guis: PR_LobbyArt (full-screen art behind everything, no safe-area inset) and PR_Lobby (interactive,
-- CoreUISafeInsets). Top bar: player card (LV badge, XP bar), nav tabs with a red "!" when something waits there, Coins /
-- Gems / Battle Pass chips ("--" until their attributes exist). Named slots for the LobbyFX showcase and PartyPanel
-- (component interface: new(parent, registry) -> obj with SetActive / Destroy); missing modules are skipped.
-- Pages (ARCHITECTURE 67e): every tab except PLAY is a page in its own host under the nav (PAGES: tab name -> screen module). A page whose
-- module is missing or fails keeps a toast. _setPage(name, ...) shows one page; _openLink('SHOP:Limited') opens a page with a target.
-- Phone layout (PreferredInput Touch and short side under Theme.Layout.PhoneShortSide): scrolling tabs, party
-- and news as top-bar buttons that open overlay panels with an X close button.
-- Gamepad: PLAY is selected on open, NextSelection links, ButtonB closes an open overlay.
local Players = game:GetService('Players')
local RunService = game:GetService('RunService')
local GuiService = game:GetService('GuiService')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local UserInputService = game:GetService('UserInputService')

local Theme = require(script.Parent.Theme)
local UIKit = require(script.Parent.UIKit)
local PageKit = require(script.Parent.PageKit)
local Trove = require(ReplicatedStorage.PixelRoyale.Util.Trove)
local Colors = Theme.Colors
local Layout = Theme.Layout

local LOGO_TEXT = 'PIXEL ROYALE'
local LOGO_WIDTH = 900
local LOGO_CELL = 66
local LOGO_SPACE = 30
local STROKE_OFFSETS = { { -3, 0 }, { 3, 0 }, { 0, -3 }, { 0, 3 }, { -3, -3 }, { 3, 3 }, { -3, 3 }, { 3, -3 } }
local TABS = { 'PLAY', 'LOCKER', 'SHOP', 'BATTLE PASS', 'QUESTS', 'CAREER' }
local PAGES = { 'LOCKER', 'SHOP', 'BATTLE PASS', 'QUESTS', 'CAREER' }
local PAGE_MODULE = { LOCKER = 'LockerScreen', SHOP = 'ShopScreen', ['BATTLE PASS'] = 'BattlePassScreen', QUESTS = 'QuestScreen', CAREER = 'CareerScreen' }
local MODES = { 'Solo', 'Duo', 'Squad' }
local MODE_LABEL = { Solo = 'SOLO', Duo = 'DUO', Squad = 'SQUAD' }
local PODIUM = {
    { width = 320, color = Colors.BorderDark, y = -12 },
    { width = 272, color = Colors.InnerFill, y = -28 },
    { width = 224, color = Colors.Purple, y = -44 },
}
-- Chip widths as [desktop, phone].
-- Chip widths as [desktop, phone]. Arcade is about 1 em per glyph: at 26 px "BATTLE PASS  --" wraps to two lines.
-- Phone widths (logical, = effective / 0.55) hold "COINS --", "GEMS --" and "BATTLE PASS --" on one line at 14 px.
-- Coins / Gems: ShopArt icon (2x desktop, 3x phone) + number. Widths fit "999,999" (7 glyphs at 16 px / 26 px, Arcade about 1 em) with the icon; Battle keeps its title.
local CHIP_WIDTH = { Coins = { 164, 260 }, Gems = { 164, 260 }, Battle = { 210, 200 } }
local CHIP_ORDER = { 'Coins', 'Gems', 'Battle' }
local CHIP_TITLE = { Coins = 'COINS', Gems = 'GEMS', Battle = 'TIER' }
local CHIP_LINK = { Coins = 'SHOP', Gems = 'SHOP:Gems', Battle = 'BATTLE PASS' } -- a click on a chip opens this page
local DIM_TEXT = Colors.Grey
local TAB_DESKTOP = Vector2.new(124, 44)
local TAB_PHONE = Vector2.new(310, 60) -- phone tab height (26 px label); width per tab: PhoneTabW()
local TAB_GAP = 6
local TAB_MIN_W = 92 -- desktop tabs shrink to this (labels scale to fit, 9-16 px) before the nav switches to the scrolling row
local TAB_DESKTOP_MAX_W = 140 -- desktop tabs grow to this when the nav band has room

-- Largest TextSize from 16 down to 12 at which text fits width on one line; nil when none fits.
local function textFitSize(text: string, width: number): number?
    for size = 16, 12, -1 do
        local ok, v = pcall(function()
            return game:GetService('TextService'):GetTextSize(text, size, Enum.Font.Arcade, Vector2.new(9999, 100))
        end)
        if ok and v.X <= width then return size end
    end
    return nil
end
local CARD_DESKTOP_W = 300
local CARD_PHONE_W = 560
local PHONE_TEXT = 26 -- primary phone text, authored (renders 14.3 px at UIScale 0.55)
local PHONE_SECOND = 20 -- secondary phone text (renders 11 px)
local PHONE_NAV_W = 900 -- phone tab row width (ends left of the toast column, x 506 px); all six tabs fit (phoneTabW)
local PHONE_CHIP_H = 56
-- Text is NOT scaled by the GUI UIScale in this build: a label's effective px is its TextSize. Phone text is 14-16 px.
local FLOOR_PX = 14
local PHONE_TOP_RIGHT_W = 740 -- logical width of the phone chip row (right aligned)

-- Phone tab width: the measured label at 26 px plus the same padding on every tab, so all six tabs fill the row (nothing
-- to scroll). TextService measures unscaled text; PageKit.TextW does the same for the page tabs.
local function phoneTabW(name)
    local text = 0
    for _, label in ipairs(TABS) do text += PageKit.TextW(label, PHONE_TEXT) end
    local pad = math.max(24, math.floor((PHONE_NAV_W - TAB_GAP * (#TABS - 1) - text) / #TABS))
    return math.floor(PageKit.TextW(name, PHONE_TEXT) + pad)
end

local LobbyScreen = { Name = 'LobbyScreen' }

local function buildStars(parent)
    local stars = {}
    local rng = Random.new(7)
    for i = 1, 36 do
        local size = rng:NextInteger(1, 2) * 4
        local frame = UIKit.Frame({ Name = 'Star' .. i, Size = UDim2.fromOffset(size, size), Position = UDim2.fromScale(rng:NextNumber(), rng:NextNumber()), Color = (i % 3 == 0) and Colors.Gold or Colors.White, Transparency = 0.5, ZIndex = 1, Parent = parent })
        table.insert(stars, { frame = frame, phase = rng:NextNumber() * 6.28 })
    end
    return stars
end

-- Fallback logo (used only while LobbyFX.Logo is missing). Each letter: purple shadow, dark 8-way stroke, gold main.
local function buildLogo(parent)
    local logo = UIKit.Frame({ Name = 'Logo', Size = UDim2.fromOffset(LOGO_WIDTH, 120), Position = UDim2.new(0.5, 0, 0, 0), AnchorPoint = Vector2.new(0.5, 0), Transparency = 1, ZIndex = 5, Parent = parent })
    local pulse = Instance.new('UIScale')
    pulse.Parent = logo

    local total = 0
    for i = 1, #LOGO_TEXT do
        local ch = LOGO_TEXT:sub(i, i)
        total += (ch == ' ') and LOGO_SPACE or LOGO_CELL
    end

    local x = (LOGO_WIDTH - total) / 2
    local letters = {}
    for i = 1, #LOGO_TEXT do
        local ch = LOGO_TEXT:sub(i, i)
        local cell = (ch == ' ') and LOGO_SPACE or LOGO_CELL
        if ch ~= ' ' then
            local holder = UIKit.Frame({ Name = 'Letter' .. i, Size = UDim2.fromOffset(cell, 110), Position = UDim2.fromOffset(x, 6), Transparency = 1, ZIndex = 5, Parent = logo })
            local function layer(layerName, color, dx, dy, z)
                UIKit.TextLabel({ Name = layerName, Text = ch, TextColor = color, Size = UDim2.fromScale(1, 1), Position = UDim2.fromOffset(dx, dy), StrokeTransparency = 1, TextSize = 84, ZIndex = z, Parent = holder })
            end
            layer('Shadow', Colors.Purple, 4, 5, 1)
            for _, o in ipairs(STROKE_OFFSETS) do
                layer('Stroke', Colors.BorderDark, o[1], o[2], 2)
            end
            layer('Main', Colors.Gold, 0, 0, 3)
            table.insert(letters, { holder = holder, x = x, index = i })
        end
        x += cell
    end
    return logo, pulse, letters
end

-- "1234567" -> "1,234,567"
local function commas(n)
    local s = tostring(math.floor(n))
    local out = s:reverse():gsub('(%d%d%d)', '%1,')
    return (out:reverse():gsub('^,', ''))
end

-- Coins / Gems number: "1,250" up to 999,999, from 1,000,000 "1.25M" (trailing zeros dropped).
local function formatChip(value)
    value = math.floor(value)
    if value >= 1000000 then
        local s = (string.format('%.2f', value / 1000000):gsub('0+$', ''):gsub('%.$', ''))
        return s .. 'M'
    end
    return commas(value)
end

-- Coin / Gem chip. nil -> "--" dimmed. With the ShopArt icon the chip shows the number alone; without it, "TITLE 1,250".
-- A rise counts up over 0.4 s and bounces the icon; a fall or a first value is set at once.
local function setCountChip(chip, title, value)
    local function text(n)
        return chip.Icon and formatChip(n) or (title .. ' ' .. formatChip(n))
    end
    chip.Token = (chip.Token or 0) + 1
    if type(value) ~= 'number' then
        chip.Shown = nil
        chip.Label.Text = chip.Icon and '--' or (title .. ' --')
        chip.Label.TextColor3 = DIM_TEXT
        return
    end
    chip.Label.TextColor3 = Colors.Gold
    local from = chip.Shown or value
    chip.Shown = value
    if from >= value then
        chip.Label.Text = text(value)
        return
    end
    local token = chip.Token
    if chip.Bounce then chip.Bounce() end
    task.spawn(function()
        for i = 1, 8 do
            if chip.Token ~= token then return end
            chip.Label.Text = text(from + (value - from) * i / 8)
            task.wait(0.05)
        end
        if chip.Token == token then chip.Label.Text = text(value) end
    end)
end

-- ShopArt (Sprites.ShopArt) is optional: a missing module keeps the text-only chips.
local function shopArtModule()
    local ok, mod = pcall(function() return require(ReplicatedStorage.PixelRoyale.Sprites.ShopArt) end)
    if ok then return mod end
    return nil
end

-- Phone = PreferredInput Touch and short side of the viewport under the threshold (ARCHITECTURE 29).
function LobbyScreen:_isPhoneLayout()
    if UserInputService.PreferredInput ~= Enum.PreferredInput.Touch then return false end
    local vp = UIKit.Viewport()
    return math.min(vp.X, vp.Y) < Layout.PhoneShortSide
end

function LobbyScreen:_isGamepad()
    return UserInputService.PreferredInput == Enum.PreferredInput.Gamepad
end

-- Lobby component mount: pcall(require(module).new, slot, registry). Missing or failing modules return nil.
function LobbyScreen:_mount(folder, name, slot)
    local module = folder and folder:FindFirstChild(name)
    if not module or not module:IsA('ModuleScript') then return nil end
    local okRequire, Comp = pcall(require, module)
    if not okRequire or type(Comp) ~= 'table' then
        warn('[PixelRoyale] lobby component ' .. name .. ' failed to load: ' .. tostring(Comp))
        return nil
    end
    local okNew, obj = pcall(Comp.new, slot, self.Registry)
    if not okNew or type(obj) ~= 'table' then
        warn('[PixelRoyale] lobby component ' .. name .. ' failed to build: ' .. tostring(obj))
        return nil
    end
    return obj
end

function LobbyScreen:_setComponentsActive(value)
    for name, comp in pairs(self.Comps) do
        if comp.SetActive then
            -- The locker covers the hero, news and party panels: they pause while it is open.
            local active = value
            if self.Page ~= nil and name ~= 'Background' then active = false end
            local ok, err = pcall(comp.SetActive, comp, active)
            if not ok then warn('[PixelRoyale] ' .. name .. ':SetActive failed: ' .. tostring(err)) end
        end
    end
end

-- Gamepad navigation: tabs chain left/right and drop to the mode row; modes chain and link to PLAY.
function LobbyScreen:_wireNavigation()
    local tabFaces = {}
    for _, tab in ipairs(self.Tabs) do table.insert(tabFaces, UIKit.Face(tab.button)) end
    local modeFaces = {}
    for i, mode in ipairs(MODES) do modeFaces[i] = UIKit.Face(self.ModeButtons[mode]) end
    local playFace = UIKit.Face(self.PlayButton)
    local tabPlay = tabFaces[1]

    for i, face in ipairs(tabFaces) do
        if tabFaces[i + 1] then face.NextSelectionRight = tabFaces[i + 1] end
        if tabFaces[i - 1] then face.NextSelectionLeft = tabFaces[i - 1] end
        face.NextSelectionDown = modeFaces[1]
    end
    for i, face in ipairs(modeFaces) do
        if modeFaces[i + 1] then face.NextSelectionRight = modeFaces[i + 1] end
        if modeFaces[i - 1] then face.NextSelectionLeft = modeFaces[i - 1] end
        face.NextSelectionUp = tabPlay
        face.NextSelectionDown = playFace
    end
    playFace.NextSelectionUp = modeFaces[2]
end

-- Positions every slot and top-bar piece for the desktop or phone layout (ARCHITECTURE 30).
function LobbyScreen:_applyLayout()
    local phone = self.Phone
    local s = self.Slots
    if phone then
        -- Phone (lobby Root is 1364 x 589 logical at UIScale 0.55). Every primary label is 26 px authored (14.3 px
        -- rendered), secondary 20 (11 px). Rows: top bar y 8 (card, chips), tabs y 96 (scrolling), logo row y 196
        -- (PARTY / NEWS left, logo centre), content y 282-580 (hero left, mode / PLAY / status right).
        self.Card.Size = UDim2.fromOffset(CARD_PHONE_W, 80)
        self.Card.Position = UDim2.fromOffset(12, 8)
        self.Avatar.Size = UDim2.fromOffset(56, 56)
        self.Avatar.Position = UDim2.fromOffset(8, 12)
        self.CardName.Position = UDim2.fromOffset(74, 4)
        self.CardName.TextTruncate = Enum.TextTruncate.AtEnd
        self.LevelBadge.Size = UDim2.fromOffset(100, 30)
        self.LevelBadge.Position = UDim2.new(1, -110, 0, 44)
        self.XPBar.Size = UDim2.new(1, -194, 0, 30)
        self.XPBar.Position = UDim2.fromOffset(74, 44)
        self.TopRight.Size = UDim2.fromOffset(PHONE_TOP_RIGHT_W, 80)
        self.TopRight.Position = UDim2.new(1, -12, 0, 8)
        self.PartyButton.Size = UDim2.fromOffset(176, 56)
        self.NewsButton.Size = UDim2.fromOffset(176, 56)
        self.PartyButton.Position = UDim2.fromOffset(12, 196)
        self.NewsButton.Position = UDim2.fromOffset(196, 196)
        self.PartyButton.Parent = self.Root
        self.NewsButton.Parent = self.Root
        self.Nav.Size = UDim2.fromOffset(PHONE_NAV_W, 96)
        self.Nav.Position = UDim2.fromOffset(12 + PHONE_NAV_W / 2, 96)
        s.Logo.Size = UDim2.fromOffset(460, 60)
        s.Logo.Position = UDim2.new(0.5, 0, 0, 196)
        self.LogoBase = 0.5
        s.Hero.Size = UDim2.fromOffset(560, 312)
        s.Hero.Position = UDim2.fromOffset(12, 268)
        self.ModeRow.Size = UDim2.fromOffset(740, 60)
        self.ModeRow.Position = UDim2.fromOffset(600, 282)
        self.PlayButton.Size = UDim2.fromOffset(740, 90)
        self.PlayButton.Position = UDim2.fromOffset(600, 350)
        self.StatusPanel.Size = UDim2.fromOffset(740, 132)
        self.StatusPanel.Position = UDim2.fromOffset(600, 448)
        self.QueueLabel.Size = UDim2.new(1, -28, 0, 34)
        self.QueueLabel.Position = UDim2.fromOffset(14, 10)
        self.StatusLabel.Size = UDim2.new(1, -28, 0, 34)
        self.StatusLabel.Position = UDim2.fromOffset(14, 48)
        self.ModeLabel.Size = UDim2.new(1, -28, 0, 34)
        self.ModeLabel.Position = UDim2.fromOffset(14, 88)
        for _, host in pairs(self.Hosts) do
            host.Position = UDim2.fromOffset(0, 0)
            host.Size = UDim2.new(1, 0, 1, 0)
        end
        s.Party.Parent = self.OverlayContent.Party
        s.Party.Size = UDim2.new(1, -24, 1, -92)
        s.Party.Position = UDim2.fromOffset(12, 80)
        s.News.Parent = self.OverlayContent.News
        s.News.Size = UDim2.new(1, -24, 1, -92)
        s.News.Position = UDim2.fromOffset(12, 80)
    else
        self.Card.Size = UDim2.fromOffset(300, 56)
        self.Card.Position = UDim2.fromOffset(16, 8)
        self.Avatar.Size = UDim2.fromOffset(36, 36)
        self.Avatar.Position = UDim2.fromOffset(8, 10)
        self.CardName.Position = UDim2.fromOffset(54, 6)
        self.CardName.TextTruncate = Enum.TextTruncate.AtEnd
        self.LevelBadge.Size = UDim2.fromOffset(60, 20)
        self.LevelBadge.Position = UDim2.new(1, -68, 0, 6)
        self.XPBar.Size = UDim2.new(1, -66, 0, 16)
        self.XPBar.Position = UDim2.fromOffset(54, 30)
        self.TopRight.Size = UDim2.fromOffset(CHIP_WIDTH.Coins[1] + CHIP_WIDTH.Gems[1] + CHIP_WIDTH.Battle[1] + 2 * TAB_GAP, 56)
        self.TopRight.Position = UDim2.new(1, -16, 0, 8)
        self.PartyButton.Parent = nil
        self.NewsButton.Parent = nil
        self:_layoutDesktopNav()
        s.Logo.Size = UDim2.fromOffset(900, 120)
        s.Logo.Position = UDim2.new(0.5, 0, 0, 80)
        self.LogoBase = 1
        s.Hero.Size = UDim2.new(0.36, 0, 1, -436)
        s.Hero.Position = UDim2.new(0.03, 0, 0, 200)
        self.ModeRow.Size = UDim2.new(0.34, 0, 0, 72)
        self.ModeRow.Position = UDim2.new(0.62, 0, 0, 200)
        self.PlayButton.Size = UDim2.new(0.34, 0, 0, 130)
        self.PlayButton.Position = UDim2.new(0.62, 0, 0, 288)
        self.StatusPanel.Size = UDim2.new(0.34, 0, 0, 150)
        self.StatusPanel.Position = UDim2.new(0.62, 0, 0, 434)
        self.QueueLabel.Size = UDim2.new(1, -28, 0, 34)
        self.QueueLabel.Position = UDim2.fromOffset(14, 14)
        self.StatusLabel.Size = UDim2.new(1, -28, 0, 56)
        self.StatusLabel.Position = UDim2.fromOffset(14, 50)
        self.ModeLabel.Position = UDim2.new(0, 14, 1, -36)
        for _, host in pairs(self.Hosts) do
            host.Position = UDim2.fromOffset(16, 76)
            host.Size = UDim2.new(1, -32, 1, -92)
        end
        s.Party.Parent = self.Root
        s.Party.Size = UDim2.new(0.36, 0, 0, 204)
        s.Party.Position = UDim2.new(0.03, 0, 1, -220)
        s.News.Parent = self.Root
        s.News.Size = UDim2.new(0.34, 0, 0, 204)
        s.News.Position = UDim2.new(0.62, 0, 1, -220)
        self:_closeOverlay(false)
    end

    self:_layoutName()
    if self.LogoScale then self.LogoScale.Scale = self.LogoBase end
    -- Pin the scroll canvas height to the nav height; only X grows with the tabs (AutomaticCanvasSize X).
    self.Nav.CanvasSize = UDim2.fromOffset(0, phone and 96 or 56)
    local chipIndex = phone and 2 or 1
    for _, key in ipairs(CHIP_ORDER) do
        local chip = self.Chips[key]
        chip.Root.Size = UDim2.fromOffset(CHIP_WIDTH[key][chipIndex], phone and PHONE_CHIP_H or 44)
        self:_fixText(chip.Label, phone and PHONE_TEXT or 16)
        -- Phone chips never wrap: a wrapped "--" line would sit hidden under the chip.
        chip.Label.TextWrapped = not phone
        if chip.Icon then
            local k = phone and 3 or 2
            local px = chip.IconPx * k
            chip.Icon.Size = UDim2.fromOffset(px, px)
            chip.Label.Position = UDim2.fromOffset(px + 14, 0)
            chip.Label.Size = UDim2.new(1, -(px + 20), 1, 0)
            chip.Label.TextXAlignment = Enum.TextXAlignment.Left
        elseif chip.PassIcon then
            local px = phone and 56 or 30
            local x = px + (phone and 10 or 14)
            chip.PassIcon.Size = UDim2.fromOffset(px, px)
            chip.PassIcon.Position = UDim2.new(0, phone and 2 or 6, 0.5, -px / 2)
            chip.Label.Position = UDim2.fromOffset(x, phone and 2 or 1)
            chip.Label.Size = UDim2.new(1, -(x + 8), 1, phone and -16 or -12)
            chip.Label.TextXAlignment = Enum.TextXAlignment.Left
            chip.PassBar.Position = UDim2.new(0, x, 1, phone and -15 or -12)
            chip.PassBar.Size = UDim2.new(1, -(x + 10), 0, phone and 8 or 6)
        end
    end
    for _, tab in ipairs(self.Tabs) do
        local tabSize = phone and Vector2.new(phoneTabW(tab.name), TAB_PHONE.Y) or Vector2.new(self.DesktopTabW or TAB_DESKTOP.X, TAB_DESKTOP.Y)
        tab.button.Size = UDim2.fromOffset(tabSize.X, tabSize.Y)
        local face = UIKit.Face(tab.button)
        -- "!" mark in the tab's top-right corner. Phone: it sticks out 12 px above the tab (the nav has that room), clear of the label.
        local mark = tab.mark
        if mark then
            mark.Size = phone and UDim2.fromOffset(28, 28) or UDim2.fromOffset(18, 18)
            mark.Position = phone and UDim2.new(1, -24, 0, -12) or UDim2.new(1, -20, 0, 2)
            local text = mark:FindFirstChild('MarkText')
            if text then
                text.TextScaled = false
                text.TextSize = phone and PHONE_SECOND or 12
            end
        end
        if phone then
            self:_fixText(face, PHONE_TEXT)
            face.TextWrapped = false
            face.TextYAlignment = Enum.TextYAlignment.Center
        else
            face.TextYAlignment = Enum.TextYAlignment.Center
            -- Desktop tabs: one line, never wrapped. The size is measured for the tab width less 12 px (16 down to 12 px).
            -- BATTLE PASS becomes PASS only when it cannot fit at 12 px.
            face.TextWrapped = false
            local pad = face:FindFirstChildOfClass('UIPadding') or Instance.new('UIPadding', face)
            pad.PaddingLeft = UDim.new(0, 6)
            pad.PaddingRight = UDim.new(0, 6)
            local inner = tabSize.X - 12
            if tab.name == 'BATTLE PASS' then
                face.Text = (textFitSize('BATTLE PASS', inner) ~= nil) and 'BATTLE PASS' or 'PASS'
            end
            face.TextScaled = false
            face.TextSize = textFitSize(face.Text, inner) or 12
        end
    end
    -- Phone overlays take the full overlay width (news body and party rows stay readable).
    local panelSize = phone and UDim2.new(1, -16, 1, -16) or UDim2.new(0, 620, 1, -16)
    self.PartyOverlay.Panel.Size = panelSize
    self.NewsOverlay.Panel.Size = panelSize
    if not phone then
        self.PartyOverlay.Frame.Visible = false
        self.NewsOverlay.Frame.Visible = false
    end
    self:_fixText(self.CardName, phone and PHONE_TEXT or 18)
    self:_fixText(self.LevelLabel, phone and PHONE_TEXT or 16)
    self:_fixText(self.XPText, phone and PHONE_SECOND or 16)
    self:_fixText(UIKit.Face(self.PartyButton), phone and PHONE_TEXT or 20)
    self:_fixText(UIKit.Face(self.NewsButton), phone and PHONE_TEXT or 20)
    for _, mode in pairs(self.ModeButtons) do
        self:_fixText(UIKit.Face(mode), phone and PHONE_TEXT or 22)
    end
    -- Phone PLAY / CANCEL label: 56 px authored (30.8 px rendered); queue, status and mode lines 26 px.
    if phone then
        self:_fixText(UIKit.Face(self.PlayButton), 56)
        self:_fixText(self.AvatarInitial, PHONE_TEXT)
    end
    self:_fixText(self.QueueLabel, phone and PHONE_TEXT or 20)
    self:_fixText(self.StatusLabel, phone and PHONE_TEXT or 20)
    self:_fixText(self.ModeLabel, phone and PHONE_TEXT or 20)
    self:_applyTextFloor()
    -- Chip and status wording depends on self.Phone: refresh the text after every layout pass.
    if self.Root then self:Refresh() end
    self:_refreshCosmetics()
end

-- Event-driven layout (ARCHITECTURE 38): called from signals only (viewport, camera, input mode, GuiService).
-- Rebuilds only when the layout key (phone flag + viewport size) changes.
function LobbyScreen:_refreshPhone()
    local phone = self:_isPhoneLayout()
    local vp = UIKit.Viewport()
    -- The UIScale is part of the key: the nav band is computed in logical units, so a scale change must re-layout.
    local scale = self.Root and UIKit.ScaleOf(self.Root) or 1
    local key = (phone and 'P' or 'D') .. math.floor(vp.X) .. 'x' .. math.floor(vp.Y) .. 'S' .. string.format('%.3f', scale)
    if key == self.LayoutKey then return end
    self.LayoutKey = key
    self.Phone = phone
    self:_applyLayout()
end

function LobbyScreen:_onViewportChanged()
    self:_refreshPhone()
end

-- Logical (authored) width of the lobby: viewport px divided by the ScreenGui UIScale.
function LobbyScreen:_logicalWidth(): number
    return UIKit.Viewport().X / UIKit.ScaleOf(self.Root)
end

-- Desktop nav sits in the band between the player card and the currency chips (ARCHITECTURE 30).
-- Full row of up to 140 px tabs when the band allows it. Otherwise the tabs shrink to TAB_MIN_W. Below that, the nav keeps the
-- band width and scrolls (the phone row), with tabs at full width.
function LobbyScreen:_layoutDesktopNav()
    local chipsW = TAB_GAP * (#CHIP_ORDER - 1)
    for _, key in ipairs(CHIP_ORDER) do
        chipsW += CHIP_WIDTH[key][1]
    end
    local left = 16 + CARD_DESKTOP_W + 12
    local right = self:_logicalWidth() - 16 - chipsW - 12
    local band = math.max(0, math.floor(right - left))
    local gaps = TAB_GAP * (#TABS - 1)
    local fitted = math.floor((band - gaps) / #TABS)
    local tabW = TAB_DESKTOP.X
    local navW = band
    if fitted >= TAB_DESKTOP_MAX_W then
        -- Room to spare: tabs grow to TAB_DESKTOP_MAX_W and the nav is as wide as its tabs.
        tabW = TAB_DESKTOP_MAX_W
        navW = gaps + #TABS * tabW
    elseif fitted >= TAB_MIN_W then
        tabW = fitted
    end
    self.Nav.Size = UDim2.fromOffset(navW, 56)
    self.Nav.Position = UDim2.fromOffset(math.floor((left + right) / 2), 8)
    self.DesktopTabW = tabW
end

-- Lobby content text uses explicit sizes (TextScaled fits the box, not the constraint, and ignores the player's
-- text size: vault, Readable Text and UI Scale). Phone sizes are 26 px = 14 px after the 0.55 UIScale.
function LobbyScreen:_fixText(obj, size)
    obj.TextScaled = false
    obj.TextSize = size
end

-- Authored max of a size constraint. The text floor is applied on top of it (_applyTextFloor).
function LobbyScreen:_setMax(constraint, value)
    constraint:SetAttribute('PRMaxBase', value)
    constraint.MaxTextSize = math.max(value, FLOOR_PX)
end

-- Text floor (ARCHITECTURE 38): lobby text renders at least 14 px after UIScale. Every text constraint under the
-- root gets MinTextSize = ceil(14 / scale); its max is raised to the floor when the authored max sits below it.
-- Desktop tab labels scale to their tab, so the text floor leaves them alone.
local function isTabFace(face)
    return face.Parent ~= nil and string.sub(face.Parent.Name, 1, 4) == 'Tab_'
end

function LobbyScreen:_applyTextFloor()
    if not self.Root then return end
    local floor = FLOOR_PX
    for _, d in ipairs(self.Root:GetDescendants()) do
        if d:IsA('UITextSizeConstraint') and d.Parent and (d.Parent:IsA('TextLabel') or d.Parent:IsA('TextButton')) and not isTabFace(d.Parent) then
            if d:GetAttribute('PRMaxBase') == nil then
                d:SetAttribute('PRMaxBase', d.MaxTextSize)
            end
            d.MinTextSize = floor
            d.MaxTextSize = math.max(d:GetAttribute('PRMaxBase'), floor)
        end
    end
end

function LobbyScreen:_onInputChanged()
    self:_refreshPhone()
    if self.Shown and not self.Overlay and self:_isGamepad() and GuiService.SelectedObject == nil then
        self:_selectDefault()
    end
end

-- Top bar: player card and currency chips. Every value is read from an attribute; nil shows "--".
function LobbyScreen:_refreshTopBar(player)
    local name = player and player.Name or '?'
    self.CardName.Text = string.upper(name)
    self.AvatarInitial.Text = string.upper(string.sub(name, 1, 1))

    local level = player and player:GetAttribute('Level')
    if type(level) == 'number' then
        self.LevelLabel.Text = 'LV ' .. tostring(math.floor(level))
        self.LevelLabel.TextColor3 = Colors.BorderDark
    else
        self.LevelLabel.Text = 'LV --'
        self.LevelLabel.TextColor3 = Colors.Grey
    end

    local xp = player and player:GetAttribute('XP')
    local xpNext = player and player:GetAttribute('XPToNext')
    local fraction = 0
    if type(xp) == 'number' and type(xpNext) == 'number' and xpNext > 0 then
        fraction = UIKit.Clamp(xp / xpNext, 0, 1)
        self.XPText.Text = string.format('XP %d / %d', math.floor(xp), math.floor(xpNext))
        self.XPText.TextColor3 = Colors.White
    else
        self.XPText.Text = 'XP -- / --'
        self.XPText.TextColor3 = Colors.Grey
    end
    if self.XPFraction ~= fraction then
        self.XPFraction = fraction
        UIKit.SetBar(self.XPFill, fraction, false)
    end

    setCountChip(self.Chips.Coins, CHIP_TITLE.Coins, player and player:GetAttribute('Coins'))
    setCountChip(self.Chips.Gems, CHIP_TITLE.Gems, player and player:GetAttribute('Gems'))
    self:_refreshPassChip(player)

    local vip = player ~= nil and player:GetAttribute('PR_Vip') == true
    self.CardName.TextColor3 = vip and Colors.Gold or Colors.White
    if self.VipTag.Visible ~= vip then
        self.VipTag.Visible = vip
        self:_layoutName()
    end
end

-- Player name and, for VIP owners, the VIP tag right of it (desktop: left of the LV badge).
function LobbyScreen:_layoutName()
    local phone, vip = self.Phone, self.VipTag.Visible
    local tagW, right, left = phone and 72 or 40, phone and 12 or 72, phone and 74 or 54
    self.CardName.Size = UDim2.new(1, -(left + right + (vip and tagW + 8 or 0)), 0, phone and 34 or 20)
    self.VipTag.Size = UDim2.fromOffset(tagW, phone and 30 or 18)
    self.VipTag.Position = UDim2.new(1, -(right + tagW), 0, phone and 6 or 7)
    self:_fixText(self.VipText, phone and PHONE_SECOND or 12)
end

-- Battle Pass chip: shield (gold with the premium track), "TIER 12" from PR_PassTier and the XP of the tier as a thin bar.
function LobbyScreen:_refreshPassChip(player)
    local chip = self.Chips.Battle
    local tier = player and player:GetAttribute('PR_PassTier')
    local known = type(tier) == 'number'
    chip.Label.Text = CHIP_TITLE.Battle .. ' ' .. (known and tostring(math.floor(tier)) or '--')
    chip.Label.TextColor3 = known and Colors.Gold or DIM_TEXT
    local progress = self.Registry and self.Registry.ProgressController
    local state = progress and progress.GetState and progress:GetState()
    local pass = type(state) == 'table' and state.pass or nil
    local fraction = 0
    if known and type(pass) == 'table' then
        if type(pass.need) ~= 'number' then
            fraction = 1
        elseif pass.need > 0 and type(pass.xp) == 'number' then
            fraction = UIKit.Clamp(pass.xp / pass.need, 0, 1)
        end
    end
    chip.PassFill.Size = UDim2.fromScale(fraction, 1)
    local premium = player ~= nil and player:GetAttribute('PR_PassPremium') == true
    local key = (premium and 'PassBadgePremium' or 'PassBadge') .. (self.Phone and 'P' or 'D')
    if chip.PassKey ~= key then
        chip.PassKey = key
        chip.PassTrove:Clean()
        PageKit.Icon(chip.PassIcon, premium and 'PassBadgePremium' or 'PassBadge', self.Phone and 56 or 30, chip.PassTrove, true)
    end
end

-- Red "!" on a tab while something waits there: a battle pass reward, a chest, a free gift in the shop.
function LobbyScreen:_refreshMarks()
    local registry = self.Registry or {}
    local waits = {}
    local progress = registry.ProgressController
    if progress and progress.Badges then
        local badges = progress:Badges()
        waits['BATTLE PASS'] = badges.pass > 0
        waits.QUESTS = badges.chests > 0
    end
    local shop = registry.ShopController
    local state = shop and shop.GetState and shop:GetState()
    if type(state) == 'table' and type(state.claims) == 'table' then
        for _, claim in pairs(state.claims) do
            if type(claim) == 'table' and claim.ready == true and claim.claimed ~= true then waits.SHOP = true end
        end
    end
    for _, tab in ipairs(self.Tabs) do
        if tab.mark then tab.mark.Visible = waits[tab.name] == true end
    end
end

-- Tab switch: the lobby content slides Layout.TabSlidePx and fades in over Layout.TabFadeTime.
function LobbyScreen:_slideContent()
    local content = self.Content
    if not content then return end
    content.Position = UDim2.fromOffset(0, Layout.TabSlidePx)
    content.GroupTransparency = 1
    UIKit.Tween(content, { Position = UDim2.fromOffset(0, 0), GroupTransparency = 0 }, Layout.TabFadeTime, Enum.EasingStyle.Quad)
end

function LobbyScreen:_onTab(name)
    if name == 'PLAY' then
        self:_setPage(nil)
        self:_slideContent()
        return
    end
    if name == 'LOCKER' or self.Pages[name] then
        self:_setPage(name)
        return
    end
    if self.Toasts and PAGE_MODULE[name] then self.Toasts:Show(string.upper(name) .. ' COULD NOT LOAD', 'bad') end
end

-- 'QUESTS', 'BATTLE PASS' or 'SHOP:Limited' (a shop tab): news cards, teasers and buttons of other pages use this.
function LobbyScreen:_openLink(link)
    if type(link) ~= 'string' then return end
    local name, target = link:match('^([^:]+):?(.*)$')
    if name == nil or self.Pages[name] == nil then return end
    if self.Overlay then self:_closeOverlay(false) end
    self:_setPage(name)
    if name == 'SHOP' and target ~= '' and type(self.Shop.OpenTab) == 'function' then self.Shop:OpenTab(target) end
end

function LobbyScreen:_openOverlay(name)
    if not self.Phone then return end
    local target = (name == 'Party') and self.PartyOverlay or self.NewsOverlay
    self.Overlay = name
    self.PartyOverlay.Frame.Visible = (name == 'Party')
    self.NewsOverlay.Frame.Visible = (name == 'News')
    if self:_isGamepad() then
        GuiService.SelectedObject = target.Close
    end
end

-- refocus: put gamepad selection back on the button that opened the overlay.
function LobbyScreen:_closeOverlay(refocus)
    local was = self.Overlay
    self.Overlay = nil
    if self.PartyOverlay then self.PartyOverlay.Frame.Visible = false end
    if self.NewsOverlay then self.NewsOverlay.Frame.Visible = false end
    if refocus and was and self:_isGamepad() then
        GuiService.SelectedObject = UIKit.Face(was == 'Party' and self.PartyButton or self.NewsButton)
    end
end

function LobbyScreen:_toggleOverlay(name)
    if self.Overlay == name then
        self:_closeOverlay(true)
    else
        self:_openOverlay(name)
    end
end

function LobbyScreen:_selectDefault()
    if not self.Shown or self.Overlay or not self:_isGamepad() then return end
    if self.Page ~= nil then
        local screen = self.Pages[self.Page]
        if screen then screen:Focus() end
        return
    end
    GuiService.SelectedObject = UIKit.Face(self.PlayButton)
end

-- Sprite set mounted centred in parent at integer scale k (SpriteRenderer, pixel-crisp). Nil when unavailable.
local function spriteRendererModule()
    local ok, mod = pcall(function() return require(ReplicatedStorage.PixelRoyale.Sprites.SpriteRenderer) end)
    if ok then return mod end
    return nil
end

local function cosmeticArtModule()
    local ok, mod = pcall(function() return require(ReplicatedStorage.PixelRoyale.Sprites.CosmeticArt) end)
    if ok then return mod end
    return nil
end

local function mountSet(parent, set, k)
    local renderer = spriteRendererModule()
    if not renderer or type(set) ~= 'table' then return nil end
    local box = UIKit.Frame({
        Name = 'CosmeticArt', Size = UDim2.fromOffset(set.width * k, set.height * k), AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5), Transparency = 1, ZIndex = parent.ZIndex + 1, Parent = parent,
    })
    local anim = (set.anims.idle and 'idle') or (set.anims.default and 'default') or next(set.anims)
    if not pcall(renderer.Mount, box, set, anim, 1) then
        box:Destroy()
        return nil
    end
    return box
end

-- LOCKER tab (ARCHITECTURE 45): the locker host replaces the PLAY content. Logo, hero, news and party hide;
-- the background, top bar and nav stay. PLAY returns the lobby content.
-- Phone locker page: the player card, chips and nav are hidden while it is open. Closing restores their exact
-- previous visibility (saved on open).
function LobbyScreen:_setPhoneChrome(show)
    local chrome = { self.Card, self.TopRight, self.Nav }
    if show then
        if self.ChromeSaved then
            for i, obj in ipairs(chrome) do obj.Visible = self.ChromeSaved[i] end
            self.ChromeSaved = nil
        end
    elseif not self.ChromeSaved then
        self.ChromeSaved = {}
        for i, obj in ipairs(chrome) do
            self.ChromeSaved[i] = obj.Visible
            obj.Visible = false
        end
    end
end

-- One page at a time: nil (PLAY) or a name of PAGES. Exactly one host is visible; the PLAY parts (content, logo,
-- hero, news, party) hide for either page. Tab highlight, component pause, mounted screens and focus all follow here.
-- Other code reads self.LockerOpen, which is kept equal to (page == 'LOCKER').
function LobbyScreen:_setPage(page)
    if self.Hosts[page or ''] == nil then page = nil end
    if self.Page == page then return end
    self.Page = page
    self.LockerOpen = page == 'LOCKER'
    local open = page ~= nil
    if open then self:_closeOverlay(false) end
    self.Content.Visible = not open
    self.Slots.Logo.Visible = not open
    self.Slots.Party.Visible = not open
    self.Slots.News.Visible = not open
    self.PartyButton.Visible = not open
    self.NewsButton.Visible = not open
    for name, host in pairs(self.Hosts) do host.Visible = name == page end
    self:_setPhoneChrome(not (open and self.Phone))
    self:_setTabSelected(page or 'PLAY')
    self:_setComponentsActive(self.Shown)
    self:_activatePages(self.Shown == true)
    local screen = page and self.Pages[page]
    if screen then
        screen:Focus()
    elseif page == nil then
        self:_selectDefault()
    end
end

-- Only the open page runs, and only while the lobby shows. The page that closes stops before the new one starts.
function LobbyScreen:_activatePages(shown)
    for name, screen in pairs(self.Pages) do
        if not (shown and name == self.Page) then screen:SetActive(false) end
    end
    local open = self.Page and self.Pages[self.Page]
    if shown and open then open:SetActive(true) end
end

function LobbyScreen:_setTabSelected(name)
    for _, tab in ipairs(self.Tabs) do
        local on = tab.name == name
        UIKit.SetButtonColor(tab.button, on and Colors.Gold or Colors.Purple)
        UIKit.Face(tab.button).TextColor3 = on and Colors.BorderDark or Colors.White
        -- Dark ink on the gold tab: the same-colour stroke merged with the glyphs (read as a doubled, offset label).
        UIKit.Face(tab.button).TextStrokeTransparency = on and 1 or 0
    end
end

-- Player card: the equipped Banner fills the card background (dimmed); the equipped ProfileIcon replaces the initial.
function LobbyScreen:_refreshCosmetics()
    local cc = self.Registry and self.Registry.CosmeticController
    local card = self.CardContent
    if not cc or not cc.GetEquipped or not card or not self.AvatarInitial then return end
    local okCfg, cfg = pcall(function() return require(ReplicatedStorage.PixelRoyale.Config.CosmeticConfig) end)
    if not okCfg then return end
    local art = cosmeticArtModule()

    if self.BannerArt then
        self.BannerArt:Destroy()
        self.BannerArt = nil
    end
    local bannerItem = cfg.Get(cc:GetEquipped('Banner'))
    if art and bannerItem then
        local size = UIKit.LogicalSize(card)
        local ok, set = pcall(art.BuildBanner, bannerItem.visual.key, math.floor(size.X), math.floor(size.Y))
        if ok and type(set) == 'table' then
            local frame = UIKit.Frame({ Name = 'BannerArt', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 7, Parent = card })
            mountSet(frame, set, 1)
            UIKit.Frame({ Name = 'BannerDim', Size = UDim2.fromScale(1, 1), Color = Colors.BorderDark, Transparency = 0.45, ZIndex = 9, Parent = frame })
            self.BannerArt = frame
        end
    end

    if self.AvatarArt then
        self.AvatarArt:Destroy()
        self.AvatarArt = nil
    end
    local iconItem = cfg.Get(cc:GetEquipped('ProfileIcon'))
    local key = iconItem and iconItem.visual.key or 'Initial'
    self.AvatarInitial.Visible = true
    if key ~= 'Initial' and art then
        local ok, set = pcall(art.BuildIcon, key)
        if ok and type(set) == 'table' then
            local px = math.floor(UIKit.LogicalSize(self.Avatar).X)
            local box = mountSet(self.Avatar, set, math.max(1, math.floor((px - 6) / set.width)))
            if box then
                self.AvatarArt = box
                self.AvatarInitial.Visible = false
            end
        end
    end
end

-- Coin / Gem icon: ShopArt.BuildIcon animated with SpriteAnimator (preload: the lobby sits inside a CanvasGroup, where
-- swapping single images blinks). Pixel size is set in _applyLayout; Bounce nudges it up for 0.1 s when a value rises.
function LobbyScreen:_addChipIcon(chip, parent, key)
    local art = shopArtModule()
    local sprites = UIKit.Sprites()
    local animatorModule = sprites and sprites.Animator
    if not art or not animatorModule then return end
    local okSet, set = pcall(art.BuildIcon, (key == 'Coins') and 'Coin' or 'Gem')
    if not okSet or type(set) ~= 'table' then return end
    local box = UIKit.Frame({ Name = 'Icon', Size = UDim2.fromOffset(set.width * 2, set.height * 2), AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 6, 0.5, 0), Transparency = 1, ZIndex = 3, Parent = parent })
    local okA, animator = pcall(animatorModule.new, box, set, { preload = true })
    if not okA or not animator then
        box:Destroy()
        return
    end
    pcall(function() animator:Play('default', set.fps and set.fps.default or 8) end)
    chip.Animator = animator
    chip.Icon = box
    chip.IconPx = set.width
    chip.Label.Text = '--'
    chip.Bounce = function()
        local base = UDim2.new(0, 6, 0.5, 0)
        UIKit.Tween(box, { Position = UDim2.new(0, 6, 0.5, -4) }, 0.1, Enum.EasingStyle.Quad)
        task.delay(0.1, function()
            if box.Parent then UIKit.Tween(box, { Position = base }, 0.15, Enum.EasingStyle.Quad) end
        end)
    end
end

function LobbyScreen:Init(registry, playerGui)
    self.Registry = registry
    self.Shown = false
    self.Phone = false
    self.LayoutDone = false
    self.Overlay = nil
    self.ModeButtons = {}
    self.Tabs = {}
    self.Chips = {}
    self.Stars = {}
    self.Slots = {}
    self.Comps = {}
    self.LogoBase = 1
    self.XPFraction = nil
    self.LockerOpen = false
    self.Page = nil -- nil (PLAY) or a name of PAGES; LockerOpen mirrors Page == 'LOCKER'
    self.Hosts = {} -- [page] = host frame
    self.Pages = {} -- [page] = mounted screen (filled in Start)

    -- Full-screen art gui: no safe-area inset and no UIScale, so the art reaches every edge. Enabled with the lobby.
    local art = UIKit.ScreenGui('PR_LobbyArt', playerGui, { FullScreen = true })
    art.DisplayOrder = 1
    art.Enabled = false
    self.ArtGui = art
    local artRoot = UIKit.Frame({ Name = 'ArtRoot', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 1, Parent = art })
    local backdrop = UIKit.Frame({ Name = 'Backdrop', Size = UDim2.fromScale(1, 1), Color = Colors.Backdrop, ZIndex = 1, Parent = artRoot })
    local gradient = Instance.new('UIGradient')
    gradient.Color = ColorSequence.new(Colors.BackdropLow, Colors.Backdrop)
    gradient.Rotation = 90
    gradient.Parent = backdrop
    self.StarLayer = UIKit.Frame({ Name = 'StarLayer', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 2, Parent = artRoot })
    self.Stars = buildStars(self.StarLayer)
    self.Slots.Background = UIKit.Frame({ Name = 'BackgroundSlot', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 3, Parent = artRoot })

    -- Interactive gui (CoreUISafeInsets).
    local gui = UIKit.ScreenGui('PR_Lobby', playerGui)
    gui.DisplayOrder = 10
    self.Gui = gui

    local root = Instance.new('CanvasGroup')
    root.Name = 'Root'
    root.BackgroundTransparency = 1
    root.BorderSizePixel = 0
    root.Size = UDim2.fromScale(1, 1)
    root.Visible = false
    root.Parent = gui
    self.Root = root

    -- Logo slot; the fallback logo lives here until LobbyFX.Logo mounts.
    self.Slots.Logo = UIKit.Frame({ Name = 'LogoSlot', Transparency = 1, AnchorPoint = Vector2.new(0.5, 0), ZIndex = 5, Parent = root })
    self.Logo, self.LogoScale, self.Letters = buildLogo(self.Slots.Logo)

    -- Top bar: player card (left), nav tabs (centre), chips (right; phone adds PARTY / NEWS buttons).
    local card, cardContent = UIKit.Panel({ Name = 'PlayerCard', Size = UDim2.fromOffset(300, 56), Position = UDim2.fromOffset(16, 8), ZIndex = 6, Parent = root })
    self.Card = card
    self.CardContent = cardContent
    self.Avatar = UIKit.Frame({ Name = 'Avatar', Color = Colors.Gold, ZIndex = 8, Parent = cardContent })
    UIKit.Stroke(self.Avatar, Colors.BorderDark, 2)
    self.AvatarInitial = UIKit.TextLabel({ Name = 'Initial', Size = UDim2.fromScale(1, 1), TextColor = Colors.BorderDark, StrokeTransparency = 1, MaxTextSize = 22, ZIndex = 9, Parent = self.Avatar })
    self.CardName = UIKit.TextLabel({ Name = 'CardName', XAlign = Enum.TextXAlignment.Left, MaxTextSize = 18, ZIndex = 8, Parent = cardContent })
    self.VipTag = UIKit.Frame({ Name = 'VipTag', Color = Colors.Gold, Visible = false, ZIndex = 8, Parent = cardContent })
    UIKit.Stroke(self.VipTag, Colors.BorderDark, 2)
    self.VipText = UIKit.TextLabel({ Name = 'VipText', Text = 'VIP', Size = UDim2.fromScale(1, 1), TextColor = Colors.BorderDark, StrokeTransparency = 1, MaxTextSize = 12, ZIndex = 9, Parent = self.VipTag })
    self.LevelBadge = UIKit.Frame({ Name = 'LevelBadge', Color = Colors.Gold, ZIndex = 8, Parent = cardContent })
    UIKit.Stroke(self.LevelBadge, Colors.BorderDark, 2)
    self.LevelLabel = UIKit.TextLabel({ Name = 'LevelText', Size = UDim2.fromScale(1, 1), TextColor = Colors.BorderDark, StrokeTransparency = 1, MaxTextSize = 16, ZIndex = 9, Parent = self.LevelBadge })
    local xpBar, xpFill = UIKit.Bar({ Name = 'XPBar', Color = Colors.Gold, Segments = 10, ZIndex = 8, Parent = cardContent })
    self.XPBar = xpBar
    self.XPFill = xpFill
    UIKit.SetBar(xpFill, 0, true) -- starts empty: it grows to the real value
    self.XPText = UIKit.TextLabel({ Name = 'XPText', Size = UDim2.fromScale(1, 1), MaxTextSize = 13, ZIndex = 14, Parent = xpBar })
    PageKit.Hit(card, function() self:_onTab('CAREER') end, nil, 20)

    self.TopRight = UIKit.Frame({ Name = 'TopRight', AnchorPoint = Vector2.new(1, 0), Transparency = 1, ZIndex = 6, Parent = root })
    local rightLayout = Instance.new('UIListLayout')
    rightLayout.FillDirection = Enum.FillDirection.Horizontal
    rightLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
    rightLayout.VerticalAlignment = Enum.VerticalAlignment.Center
    rightLayout.Padding = UDim.new(0, 6)
    rightLayout.SortOrder = Enum.SortOrder.LayoutOrder
    rightLayout.Parent = self.TopRight
    for i, key in ipairs(CHIP_ORDER) do
        local chipRoot, chipContent = UIKit.Panel({ Name = key .. 'Chip', Size = UDim2.fromOffset(CHIP_WIDTH[key][1], 44), ZIndex = 7, LayoutOrder = i, Parent = self.TopRight })
        local label = UIKit.TextLabel({ Name = 'Value', Text = CHIP_TITLE[key] .. ' --', TextColor = DIM_TEXT, Size = UDim2.new(1, -12, 1, 0), Position = UDim2.fromOffset(6, 0), MaxTextSize = 18, ZIndex = 2, Parent = chipContent })
        self.Chips[key] = { Root = chipRoot, Label = label }
        if key == 'Battle' then
            local chip = self.Chips.Battle
            chip.PassIcon = UIKit.Frame({ Name = 'PassIcon', Transparency = 1, ZIndex = 3, Parent = chipContent })
            chip.PassBar = UIKit.Frame({ Name = 'PassBar', Color = Colors.BorderDark, ZIndex = 3, Parent = chipContent })
            chip.PassFill = UIKit.Frame({ Name = 'Fill', Size = UDim2.fromScale(0, 1), Color = PageKit.XP, ZIndex = 4, Parent = chip.PassBar })
            chip.PassTrove = Trove.new()
        else
            self:_addChipIcon(self.Chips[key], chipContent, key)
        end
        PageKit.Hit(chipRoot, function() self:_openLink(CHIP_LINK[key]) end, nil, 20)
    end
    self.PartyButton = UIKit.Button({ Name = 'PartyButton', Size = UDim2.fromOffset(120, 80), Text = 'PARTY', TextSize = 22, Color = Colors.Purple, LayoutOrder = 4, ZIndex = 6 })
    self.NewsButton = UIKit.Button({ Name = 'NewsButton', Size = UDim2.fromOffset(120, 80), Text = 'NEWS', TextSize = 22, Color = Colors.Blue, LayoutOrder = 5, ZIndex = 6 })

    -- Nav tabs (horizontal scroll on phone; centred row on desktop).
    local nav = Instance.new('ScrollingFrame')
    nav.Name = 'Nav'
    nav.BackgroundTransparency = 1
    nav.BorderSizePixel = 0
    nav.ScrollBarThickness = 0
    nav.ScrollingDirection = Enum.ScrollingDirection.X
    nav.CanvasSize = UDim2.new(0, 0, 1, 0)
    nav.AutomaticCanvasSize = Enum.AutomaticSize.X
    nav.AnchorPoint = Vector2.new(0.5, 0)
    nav.ZIndex = 6
    nav.Parent = root
    local navLayout = Instance.new('UIListLayout')
    navLayout.FillDirection = Enum.FillDirection.Horizontal
    navLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
    navLayout.VerticalAlignment = Enum.VerticalAlignment.Center
    navLayout.Padding = UDim.new(0, 6)
    navLayout.SortOrder = Enum.SortOrder.LayoutOrder
    navLayout.Parent = nav
    self.Nav = nav
    for i, tabName in ipairs(TABS) do
        local isPlay = tabName == 'PLAY'
        local tab = UIKit.Button({ Name = 'Tab_' .. tabName, Size = UDim2.fromOffset(TAB_DESKTOP.X, TAB_DESKTOP.Y), Text = tabName, TextSize = 18, Color = isPlay and Colors.Gold or Colors.Purple, TextColor = isPlay and Colors.BorderDark or Colors.White, LayoutOrder = i, ZIndex = 6, Parent = nav })
        local mark = nil
        if not isPlay then
            mark = UIKit.Frame({ Name = 'Mark', Color = Colors.Red, Visible = false, ZIndex = 10, Parent = tab })
            UIKit.Stroke(mark, Colors.BorderDark, 2)
            UIKit.TextLabel({ Name = 'MarkText', Text = '!', Size = UDim2.fromScale(1, 1), MaxTextSize = 12, ZIndex = 11, Parent = mark })
        end
        table.insert(self.Tabs, { name = tabName, button = tab, mark = mark })
    end

    -- Content group (hero + mode / PLAY / status): slides and fades on tab switch.
    self.Content = Instance.new('CanvasGroup')
    self.Content.Name = 'Content'
    self.Content.BackgroundTransparency = 1
    self.Content.BorderSizePixel = 0
    self.Content.Size = UDim2.fromScale(1, 1)
    self.Content.ZIndex = 5
    self.Content.Parent = root

    -- One host per page, under the nav (positions in _applyLayout): LockerHost, ShopHost, BattlePassHost, QuestHost, CareerHost.
    for _, page in ipairs(PAGES) do
        self.Hosts[page] = UIKit.Frame({ Name = (PAGE_MODULE[page]:gsub('Screen', 'Host')), Transparency = 1, ZIndex = 6, Visible = false, Parent = root })
    end
    self.LockerHost, self.ShopHost = self.Hosts.LOCKER, self.Hosts.SHOP
    self.Slots.Hero = UIKit.Frame({ Name = 'HeroSlot', Transparency = 1, ZIndex = 5, Parent = self.Content })
    -- Fallback hero preview (used only while LobbyFX.HeroPreview is missing).
    local previewRoot, previewContent = UIKit.Panel({ Name = 'Preview', Size = UDim2.fromScale(1, 1), ZIndex = 5, Parent = self.Slots.Hero })
    self.LegacyHero = previewRoot
    UIKit.TextLabel({ Name = 'Title', Text = 'YOUR HERO', TextColor = Colors.Gold, Size = UDim2.new(1, -28, 0, 36), Position = UDim2.fromOffset(14, 12), MaxTextSize = 30, ZIndex = 6, Parent = previewContent })
    self.NameLabel = UIKit.TextLabel({ Name = 'HeroName', Size = UDim2.new(1, -28, 0, 28), Position = UDim2.fromOffset(14, 50), MaxTextSize = 22, ZIndex = 6, Parent = previewContent })
    for i, tier in ipairs(PODIUM) do
        UIKit.Frame({ Name = 'Tier' .. i, Size = UDim2.fromOffset(tier.width, 16), AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, tier.y), Color = tier.color, ZIndex = 6, Parent = previewContent })
    end
    self.Stage = UIKit.Frame({ Name = 'Stage', AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -60), Size = UDim2.fromOffset(168, 224), Transparency = 1, ZIndex = 7, Parent = previewContent })

    -- Right column: mode vote, PLAY, queue status.
    self.ModeRow = UIKit.Frame({ Name = 'Modes', Transparency = 1, ZIndex = 5, Parent = self.Content })
    local modeLayout = Instance.new('UIListLayout')
    modeLayout.FillDirection = Enum.FillDirection.Horizontal
    modeLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
    modeLayout.Padding = UDim.new(0, 10)
    modeLayout.SortOrder = Enum.SortOrder.LayoutOrder
    modeLayout.Parent = self.ModeRow
    for i, mode in ipairs(MODES) do
        self.ModeButtons[mode] = UIKit.Button({ Name = 'Mode_' .. mode, Size = UDim2.new(0.31, 0, 1, 0), Text = MODE_LABEL[mode], TextSize = 26, Color = Colors.Purple, LayoutOrder = i, ZIndex = 6, Parent = self.ModeRow })
    end
    self.PlayButton = UIKit.Button({ Name = 'PlayButton', Text = 'PLAY', TextSize = 64, Color = Colors.Green, ZIndex = 5, Parent = self.Content })

    local statusPanel, statusContent = UIKit.Panel({ Name = 'Status', ZIndex = 5, Parent = self.Content })
    self.StatusPanel = statusPanel
    self.QueueLabel = UIKit.TextLabel({ Name = 'Queue', Size = UDim2.new(1, -28, 0, 34), Position = UDim2.fromOffset(14, 14), MaxTextSize = 24, ZIndex = 6, Parent = statusContent })
    self.StatusLabel = UIKit.TextLabel({ Name = 'StatusText', Size = UDim2.new(1, -28, 0, 56), Position = UDim2.fromOffset(14, 50), TextColor = Colors.Gold, MaxTextSize = 24, ZIndex = 6, Parent = statusContent })
    self.StatusLabel.TextWrapped = true
    self.ModeLabel = UIKit.TextLabel({ Name = 'ModeText', Size = UDim2.new(1, -28, 0, 26), Position = UDim2.new(0, 14, 1, -36), MaxTextSize = 20, ZIndex = 6, Parent = statusContent })

    -- Named slots for the showcase components and party / news.
    self.Slots.Party = UIKit.Frame({ Name = 'PartySlot', Transparency = 1, ZIndex = 5, Parent = root })
    self.Slots.News = UIKit.Frame({ Name = 'NewsSlot', Transparency = 1, ZIndex = 5, Parent = root })
    -- Settings (UI.SettingsPanel, owner tools for now): full-size slot above the phone overlays.
    self.Slots.Settings = UIKit.Frame({ Name = 'SettingsSlot', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 45, Parent = root })

    -- Phone overlays: dim backdrop, panel, X close button.
    local function makeOverlay(name)
        local frame = UIKit.Frame({ Name = name, Size = UDim2.fromScale(1, 1), Color = Colors.Dim, Transparency = 0.35, ZIndex = 40, Visible = false, Parent = root })
        pcall(function() frame.Active = true end)
        local panelRoot, content = UIKit.Panel({ Name = 'Panel', Size = UDim2.new(0, 620, 1, -16), Position = UDim2.new(0.5, 0, 0, 8), AnchorPoint = Vector2.new(0.5, 0), ZIndex = 41, Parent = frame })
        local close = UIKit.Button({ Name = 'Close', Size = UDim2.fromOffset(64, 64), Position = UDim2.new(1, -76, 0, 8), Text = 'X', TextSize = 34, Color = Colors.Red, ZIndex = 44, Parent = content })
        return { Frame = frame, Panel = panelRoot, Content = content, Close = UIKit.Face(close) }
    end
    self.PartyOverlay = makeOverlay('PartyOverlay')
    self.NewsOverlay = makeOverlay('NewsOverlay')
    self.OverlayContent = { Party = self.PartyOverlay.Content, News = self.NewsOverlay.Content }
    self.PartyButtonFace = UIKit.Face(self.PartyButton)
    self.NewsButtonFace = UIKit.Face(self.NewsButton)

    self:_wireNavigation()
    self:_refreshPhone()
    UIKit.AssignSelectionImages(gui)
end

function LobbyScreen:Refresh()
    if not self.Root then return end
    local player = Players.LocalPlayer
    local queued = false
    local mode = 'Solo'
    if player then
        queued = player:GetAttribute('Queued') == true
        local vote = player:GetAttribute('ModeVote')
        if type(vote) == 'string' then mode = vote end
    end
    for _, m in ipairs(MODES) do
        local selected = (m == mode)
        UIKit.SetButtonColor(self.ModeButtons[m], selected and Colors.Gold or Colors.Purple)
        UIKit.Face(self.ModeButtons[m]).TextColor3 = selected and Colors.BorderDark or Colors.White
        UIKit.Face(self.ModeButtons[m]).TextStrokeTransparency = selected and 1 or 0
    end
    if queued then
        UIKit.SetButtonColor(self.PlayButton, Colors.Red)
        UIKit.Face(self.PlayButton).Text = 'CANCEL'
    else
        UIKit.SetButtonColor(self.PlayButton, Colors.Green)
        UIKit.Face(self.PlayButton).Text = 'PLAY'
    end
    self.ModeLabel.Text = 'MODE VOTE: ' .. (MODE_LABEL[mode] or 'SOLO')
    if player and self.NameLabel then self.NameLabel.Text = string.upper(player.Name) end
    self:_refreshTopBar(player)

    local phase = UIKit.GetState('Phase', 'Waiting')
    local queuedCount = math.floor(tonumber(UIKit.GetState('QueuedCount', 0)) or 0)
    local maxPlayers = math.floor(tonumber(UIKit.GetState('MaxPlayers', 24)) or 24)
    local minPlayers = math.floor(tonumber(UIKit.GetState('MinPlayers', 1)) or 1)
    local aliveCount = math.floor(tonumber(UIKit.GetState('AliveCount', 0)) or 0)
    self.QueueLabel.Text = string.format('PLAYERS IN QUEUE  %d / %d', queuedCount, maxPlayers)
    if phase == 'Countdown' then
        local endsAt = tonumber(UIKit.GetState('PhaseEndsAt', 0)) or 0
        local remain = math.max(0, math.ceil(endsAt - UIKit.ServerNow()))
        self.StatusLabel.Text = 'MATCH STARTS IN ' .. tostring(remain)
    elseif phase == 'InProgress' then
        -- Phone wording is shorter so the status line stays on one line at 26 px.
        if self.Phone then
            self.StatusLabel.Text = string.format('MATCH LIVE - %d ALIVE', aliveCount)
        else
            self.StatusLabel.Text = string.format('MATCH IN PROGRESS - %d ALIVE (YOU WILL JOIN THE NEXT ONE)', aliveCount)
        end
    else
        if self.Phone then
            self.StatusLabel.Text = string.format('WAITING (MIN %d)', minPlayers)
        else
            self.StatusLabel.Text = string.format('WAITING FOR PLAYERS (MIN %d)', minPlayers)
        end
    end
    -- The countdown text ticks once a second, only while the countdown phase runs (no other polling).
    if phase == 'Countdown' and not self.CountdownTicking then
        self.CountdownTicking = true
        task.spawn(function()
            while self.Shown and UIKit.GetState('Phase', 'Waiting') == 'Countdown' do
                task.wait(1)
                self:Refresh()
            end
            self.CountdownTicking = false
        end)
    end
end

-- Builds the fallback hero sprite from the SkinId attribute (falls back to Default). No-op once replaced.
function LobbyScreen:RebuildPreview()
    local player = Players.LocalPlayer
    local sprites = UIKit.Sprites()
    if not player or not sprites or not self.Stage then return end
    if self.Animator then
        pcall(function() self.Animator:Destroy() end)
        self.Animator = nil
    end
    local skin = player:GetAttribute('SkinId')
    if type(skin) ~= 'string' or skin == '' then skin = 'Default' end
    local okSet, set = pcall(sprites.Forge.BuildCharacter, skin)
    if not okSet or not set then
        okSet, set = pcall(sprites.Forge.BuildCharacter, 'Default')
    end
    if not okSet or not set then
        warn('[PixelRoyale] lobby preview: could not build character sprite')
        return
    end
    local okAnim, animator = pcall(sprites.Animator.new, self.Stage, set, { preload = true })
    if okAnim and animator then
        animator:Play('idle', set.fps and set.fps.idle or 3)
        self.Animator = animator
    else
        warn('[PixelRoyale] lobby preview: animator failed: ' .. tostring(animator))
    end
end

function LobbyScreen:SetVisible(value)
    if self.Shown == value then return end
    self.Shown = value
    UIKit.FadeSlide(self.Root, value)
    if self.ArtGui then self.ArtGui.Enabled = value end
    self:_setComponentsActive(value)
    self:_activatePages(value)
    if value then
        self:_refreshPhone()
        self:Refresh()
        self:_selectDefault()
    else
        self:_closeOverlay(false)
        local sel = GuiService.SelectedObject
        if sel and self.Gui and sel:IsDescendantOf(self.Gui) then
            GuiService.SelectedObject = nil
        end
    end
end

function LobbyScreen:Start()
    local player = Players.LocalPlayer
    local okToasts, toasts = pcall(require, script.Parent.Toasts)
    if okToasts then self.Toasts = toasts end

    -- Showcase components and party panel. Each is skipped when its module is missing.
    local fx = script.Parent:FindFirstChild('LobbyFX')
    self.Comps.Background = self:_mount(fx, 'Background', self.Slots.Background)
    self.Comps.Logo = self:_mount(fx, 'Logo', self.Slots.Logo)
    self.Comps.HeroPreview = self:_mount(fx, 'HeroPreview', self.Slots.Hero)
    self.Comps.NewsPanel = self:_mount(fx, 'NewsPanel', self.Slots.News)
    self.Comps.PartyPanel = self:_mount(script.Parent, 'PartyPanel', self.Slots.Party)
    self.Comps.Settings = self:_mount(script.Parent, 'SettingsPanel', self.Slots.Settings)

    -- LOCKER tab content (UI.LockerScreen, its CosmeticController is set in the registry at Priority 45).
    self.Locker = self:_mount(script.Parent, 'LockerScreen', self.LockerHost)
    -- SHOP tab (ARCHITECTURE 55): a missing ShopScreen keeps the old SHOP toast.
    self.Shop = self:_mount(script.Parent, 'ShopScreen', self.ShopHost)
    if self.Locker then
        self.Locker.OnBack = function() self:_onTab('PLAY') end
        self.Locker.OnOpenShop = function(itemId)
            if self.Shop then
                self:_setPage('SHOP')
                self.Shop:SelectItem(itemId)
            end
        end
    end
    if self.Shop then
        self.Shop.OnBack = function() self:_onTab('PLAY') end
        self.Shop.OnViewLocker = function(itemId)
            self:_setPage('LOCKER')
            if self.Locker then self.Locker:SelectItem(itemId) end
        end
    end
    self.Pages.LOCKER, self.Pages.SHOP = self.Locker, self.Shop
    -- BATTLE PASS, QUESTS and CAREER (PageKit pages).
    for _, page in ipairs({ 'BATTLE PASS', 'QUESTS', 'CAREER' }) do
        local screen = self:_mount(script.Parent, PAGE_MODULE[page], self.Hosts[page])
        self.Pages[page] = screen
        if screen then
            screen.OnBack = function() self:_onTab('PLAY') end
            screen.OnOpenShop = function(tabId) self:_openLink('SHOP:' .. tostring(tabId or '')) end
            screen.OnViewLocker = function(itemId)
                self:_setPage('LOCKER')
                if self.Locker and type(itemId) == 'string' then self.Locker:SelectItem(itemId) end
            end
        end
    end
    if self.Shop then self.Shop.OnOpenPass = function() self:_openLink('BATTLE PASS') end end
    if self.Comps.NewsPanel then self.Comps.NewsPanel.OnPick = function(link) self:_openLink(link) end end
    local progress = self.Registry and self.Registry.ProgressController
    if progress and progress.Changed then
        progress.Changed:Connect(function()
            self:_refreshPassChip(player)
            self:_refreshMarks()
        end)
    end
    local shopController = self.Registry and self.Registry.ShopController
    if shopController and shopController.Changed then shopController.Changed:Connect(function() self:_refreshMarks() end) end
    self:_refreshMarks()
    self:_setTabSelected('PLAY')
    local cc = self.Registry and self.Registry.CosmeticController
    if cc and cc.Changed then
        cc.Changed:Connect(function() self:_refreshCosmetics() end)
    end
    self:_refreshCosmetics()

    -- Replace the fallbacks only when their replacement mounted; otherwise the lobby keeps the old look.
    if self.Comps.Logo and self.Logo then
        self.Logo:Destroy()
        self.Logo = nil
        self.LogoScale = nil
        self.Letters = nil
    end
    if self.Comps.HeroPreview and self.LegacyHero then
        if self.Animator then pcall(function() self.Animator:Destroy() end) end
        self.Animator = nil
        self.LegacyHero:Destroy()
        self.LegacyHero = nil
        self.Stage = nil
        self.NameLabel = nil
    end
    if self.Comps.Background then self.StarLayer.Visible = false end
    if not self.Comps.HeroPreview then self:RebuildPreview() end

    for _, tab in ipairs(self.Tabs) do
        local name = tab.name
        UIKit.Face(tab.button).Activated:Connect(function()
            self:_onTab(name)
        end)
    end

    -- Studio-only test hook (phone tests without clicks). Never created outside Studio.
    -- OpenLobbyTab(name) runs the same _onTab as the tab button; LockerSelect(itemId) opens the locker and selects an item.
    if RunService:IsStudio() and player then
        local pg = player:FindFirstChildOfClass('PlayerGui') or player:WaitForChild('PlayerGui')
        local dev = pg:FindFirstChild('PR_DevClient') or Instance.new('Folder')
        dev.Name = 'PR_DevClient'
        dev.Parent = pg
        local openTab = Instance.new('BindableEvent')
        openTab.Name = 'OpenLobbyTab'
        openTab.Parent = dev
        openTab.Event:Connect(function(tabName)
            if type(tabName) ~= 'string' then return end
            self:_onTab(string.upper(tabName))
        end)
        local lockerSelect = Instance.new('BindableEvent')
        lockerSelect.Name = 'LockerSelect'
        lockerSelect.Parent = dev
        lockerSelect.Event:Connect(function(itemId)
            if type(itemId) ~= 'string' or self.Locker == nil then return end
            if self.Page ~= 'LOCKER' then self:_onTab('LOCKER') end
            self.Locker:SelectItem(itemId)
        end)
    end

    for _, mode in ipairs(MODES) do
        UIKit.Face(self.ModeButtons[mode]).Activated:Connect(function()
            local ev = UIKit.RemoteEvent('RequestModeVote')
            if ev then ev:FireServer(mode) end
        end)
    end

    UIKit.Face(self.PlayButton).Activated:Connect(function()
        local ev = UIKit.RemoteEvent('RequestQueue')
        if ev and player then ev:FireServer(player:GetAttribute('Queued') ~= true) end
    end)

    -- Studio-only: LockerBack runs the same BACK handler as the locker's BACK button.
    if RunService:IsStudio() and player then
        local devGui = player:FindFirstChildOfClass('PlayerGui')
        local dev = devGui and devGui:FindFirstChild('PR_DevClient')
        if dev then
            local lockerBack = Instance.new('BindableEvent')
            lockerBack.Name = 'LockerBack'
            lockerBack.Parent = dev
            lockerBack.Event:Connect(function()
                if self.Locker then self.Locker:Back() end
            end)
        end
    end

    -- Phone overlay buttons and close buttons.
    self.PartyButtonFace.Activated:Connect(function() self:_toggleOverlay('Party') end)
    self.NewsButtonFace.Activated:Connect(function() self:_toggleOverlay('News') end)
    self.PartyOverlay.Close.Activated:Connect(function() self:_closeOverlay(true) end)
    self.NewsOverlay.Close.Activated:Connect(function() self:_closeOverlay(true) end)

    -- ToggleQueue keybind from InputController (ActionBegan signal carries the action name).
    local input = self.Registry and self.Registry.InputController
    if input and input.ActionBegan then
        input.ActionBegan:Connect(function(action)
            if action ~= 'ToggleQueue' or not self.Shown or not player then return end
            if player:GetAttribute('Alive') == true then return end
            local ev = UIKit.RemoteEvent('RequestQueue')
            if ev then ev:FireServer(player:GetAttribute('Queued') ~= true) end
        end)
    end

    -- Gamepad ButtonB closes an open overlay; input mode changes re-run the layout.
    UserInputService.InputBegan:Connect(function(keyInput)
        if PageKit.ModalOpen() then return end -- a reward panel or chest over the page takes the button (PageKit pages check it too)
        if keyInput.KeyCode == Enum.KeyCode.ButtonB and self.Overlay then
            self:_closeOverlay(true)
        elseif keyInput.KeyCode == Enum.KeyCode.ButtonB and self.Page == 'SHOP' and self.Shop then
            -- ShopScreen.Back closes an open purchase dialog first, then calls OnBack (PLAY).
            self.Shop:Back()
        elseif keyInput.KeyCode == Enum.KeyCode.ButtonB and self.Page == 'LOCKER' then
            self:_onTab('PLAY')
        end
    end)
    UserInputService:GetPropertyChangedSignal('PreferredInput'):Connect(function()
        self:_onInputChanged()
    end)

    -- Layout and round state are signals, not polls: camera viewport (and camera swaps), the GUI display size,
    -- and the State folder attributes.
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
        if self.CameraConn then
            self.CameraConn:Disconnect()
            self.CameraConn = nil
        end
        return true
    end
    local function bindCamera()
        if self.CameraConn then
            self.CameraConn:Disconnect()
            self.CameraConn = nil
        end
        local camera = workspace.CurrentCamera
        if camera then
            self.CameraConn = camera:GetPropertyChangedSignal('ViewportSize'):Connect(function()
                if unmounted() then
                    return
                end
                self:_onViewportChanged()
            end)
        end
        self:_onViewportChanged()
    end
    bindCamera()
    local probe = UIKit.OnViewport(function()
        if unmounted() then return end
        self:_onViewportChanged()
    end)
    if probe then table.insert(viewportConns, probe) end
    table.insert(viewportConns, workspace:GetPropertyChangedSignal('CurrentCamera'):Connect(function()
        if unmounted() then
            return
        end
        bindCamera()
    end))
    -- UIKit updates the UIScale on its own camera signal; re-layout whenever that scale changes.
    local scaleObj = self.Gui and self.Gui:FindFirstChild('PRScale')
    if scaleObj then
        table.insert(viewportConns, scaleObj:GetPropertyChangedSignal('Scale'):Connect(function()
            if unmounted() then
                return
            end
            self:_onViewportChanged()
        end))
    end
    pcall(function()
        table.insert(viewportConns, GuiService:GetPropertyChangedSignal('ViewportDisplaySize'):Connect(function()
            if unmounted() then
                return
            end
            self:_onViewportChanged()
        end))
    end)
    local function hookState(folder)
        folder.AttributeChanged:Connect(function()
            self:Refresh()
        end)
    end
    local pr = ReplicatedStorage:WaitForChild('PixelRoyale', 10)
    if pr then
        local function watchState(child)
            if child.Name == 'State' then
                hookState(child)
                self:Refresh()
            end
        end
        pr.ChildAdded:Connect(watchState)
        local existing = pr:FindFirstChild('State')
        if existing then watchState(existing) end
    end
    self:_applyTextFloor()

    if player then
        player.AttributeChanged:Connect(function(name)
            if name == 'SkinId' then self:RebuildPreview() end
            self:Refresh()
        end)
    end
    self:_setComponentsActive(self.Shown)
    self:Refresh()

    RunService.RenderStepped:Connect(function()
        if not self.Shown then return end
        local t = os.clock()
        if self.Letters then
            for _, letter in ipairs(self.Letters) do
                letter.holder.Position = UDim2.fromOffset(letter.x, 6 + math.sin(t * 3 + letter.index * 0.6) * 6)
            end
        end
        if self.LogoScale then
            self.LogoScale.Scale = self.LogoBase * (1 + 0.03 * math.sin(t * 2))
        end
        if self.StarLayer.Visible then
            for _, star in ipairs(self.Stars) do
                star.frame.BackgroundTransparency = 0.2 + 0.6 * (0.5 + 0.5 * math.sin(t * 2 + star.phase))
            end
        end
    end)
end

return LobbyScreen
