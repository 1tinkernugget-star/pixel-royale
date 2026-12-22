-- EndScreen: result panel on MatchEvent YouPlaced (gold victory banner or red elimination banner plus stats).
local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')

local Theme = require(script.Parent.Theme)
local UIKit = require(script.Parent.UIKit)
local Colors = Theme.Colors

-- Shared module lookup (ReplicatedStorage.PixelRoyale.<folder>.<name>); nil while missing, never errors.
local function sharedModule(folder, name)
    local ok, mod = pcall(function()
        return require(ReplicatedStorage.PixelRoyale[folder][name])
    end)
    if ok and type(mod) == 'table' then
        return mod
    end
    return nil
end

-- Visual key of the local player's equipped cosmetic in a category (Cos_<category> through the catalog).
local function equippedKey(catalog, categoryId, fallback)
    local player = Players.LocalPlayer
    local id = player and player:GetAttribute('Cos_' .. categoryId)
    local item = catalog and catalog.Get(id)
    if item and item.category == categoryId and item.visual and type(item.visual.key) == 'string' then
        return item.visual.key
    end
    return fallback
end

-- "1250" -> "1,250" (MatchReward coins).
local function coinText(n)
    local s = tostring(math.floor(n))
    local r = s:reverse():gsub('(%d%d%d)', '%1,')
    return (r:reverse():gsub('^,', ''))
end

-- A MatchReward or Match older than this (seconds, either side of YouPlaced) is not shown with the result.
local REWARD_WINDOW = 5
local PageKit = require(script.Parent.PageKit)
local NUM_MAX = 1e9 -- larger numbers from the server are ignored
local COUNT_TIME = 0.5 -- a number counts up from 0 over this many seconds when its row appears
local PART_W = 446 -- width of the parts line of a right row (logical px)
local MAX_LEVEL = 500
local BIG_W, BIG_H, SMALL_W, SMALL_H = 1000, 500, 560, 430
local ROW_Y0, ROW_STEP, ROW_H = 156, 68, 62

-- Whole number from the server (nil for a non-number, NaN, negative or huge value).
local function wholeOf(v)
    local n = tonumber(v)
    if not n or n ~= n or n < 0 or n >= NUM_MAX then return nil end
    return math.floor(n)
end

local EndScreen = { Name = 'EndScreen' }

function EndScreen:Init(registry, playerGui)
    self.Registry = registry
    self.Shown = false
    self.Victory = false
    self.Token = 0
    self.StatValues = {}
    self.StatRows = {}
    self.Match = nil      -- newest ProgressEvent Match { xp, passXp, xpParts, level, boosted, finalWeek, at }
    self.MatchShown = false
    self.Big = false      -- big layout (1000 x 500) when the coin row or the match rows show
    self.LevelUp = false
    self.LevelAtStart = nil -- Level attribute when the player last came alive (start of the match)
    self.AttrConns = {}
    self.CountJobs = {}
    self.CountToken = 0
    self.CountLoop = false
    self.CoinShown = false
    self.Reward = nil     -- newest MatchReward { coins, parts, at }
    self.ResultAt = nil   -- os.clock() when the current result was shown

    local gui = UIKit.ScreenGui('PR_End', playerGui)
    gui.DisplayOrder = 40 -- ARCHITECTURE 38 ladder
    self.Gui = gui
    local root = Instance.new('CanvasGroup')
    root.Name = 'Root'
    root.BackgroundTransparency = 1
    root.BorderSizePixel = 0
    root.Size = UDim2.fromScale(1, 1)
    root.Visible = false
    root.Parent = gui
    self.Root = root

    -- The dark layer reaches past the safe area (notch strips, top bar). Root clips, so the layer sits beside it and
    -- follows its fade.
    gui.ClipToDeviceSafeArea = false
    root.ZIndex = 2
    local dim = UIKit.Frame({ Name = 'Dim', Position = UDim2.fromOffset(-400, -300), Size = UDim2.new(1, 800, 1, 600), Color = Colors.BorderDark, Transparency = 0.35, ZIndex = 1, Visible = false, Parent = gui })
    local function followRoot()
        dim.Visible = root.Visible
        dim.BackgroundTransparency = 1 - (1 - root.GroupTransparency) * 0.65
    end
    root:GetPropertyChangedSignal('Visible'):Connect(followRoot)
    root:GetPropertyChangedSignal('GroupTransparency'):Connect(followRoot)

    local panel, content = UIKit.Panel({ Name = 'EndPanel', AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(560, 470), ZIndex = 3, Parent = root })
    self.Panel = panel
    self.SparkleLayer = UIKit.Frame({ Name = 'Sparkles', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 7, Parent = panel })

    self.Banner = UIKit.Frame({ Name = 'Banner', AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 16), Size = UDim2.new(1, -40, 0, 96), Color = Colors.Red, ZIndex = 6, Parent = content })
    UIKit.Stroke(self.Banner, Colors.BorderDark, 3)
    self.BannerText = UIKit.TextLabel({ Name = 'BannerText', Text = '', Size = UDim2.fromScale(1, 1), MaxTextSize = 58, ZIndex = 7, Parent = self.Banner })
    self.SubLabel = UIKit.TextLabel({ Name = 'Sub', Text = '', Size = UDim2.new(1, -40, 0, 30), Position = UDim2.fromOffset(20, 120), TextColor = Colors.Gold, MaxTextSize = 24, ZIndex = 6, Parent = content })

    -- Victory effect layer: inside the panel body under the content (Inner), so the effect never covers the text.
    self.VictoryLayer = UIKit.Frame({ Name = 'VictoryFx', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 4, Parent = panel:FindFirstChild('Body') })
    -- Equipped Banner pattern behind the result banner text; a dark veil keeps the text readable.
    self.BannerPattern = UIKit.Frame({ Name = 'BannerPattern', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 6, Parent = self.Banner })
    UIKit.Frame({ Name = 'BannerVeil', Size = UDim2.fromScale(1, 1), Color = Colors.BorderDark, Transparency = 0.5, ZIndex = 6, Parent = self.Banner })

    local statNames = { 'PLACEMENT', 'ELIMINATIONS', 'TIME SURVIVED' }
    for i, statName in ipairs(statNames) do
        local row = UIKit.Frame({ Name = 'Row' .. i, Position = UDim2.fromOffset(20, 160 + (i - 1) * 50), Size = UDim2.new(1, -40, 0, 40), Color = Colors.BorderDark, Transparency = 0.35, ZIndex = 5, Parent = content })
        UIKit.TextLabel({ Name = 'Key', Text = statName, Size = UDim2.new(0.6, -12, 1, 0), Position = UDim2.fromOffset(12, 0), XAlign = Enum.TextXAlignment.Left, TextColor = Colors.Gold, MaxTextSize = 22, ZIndex = 6, Parent = row })
        self.StatValues[i] = UIKit.TextLabel({ Name = 'Value', Text = '', Size = UDim2.new(0.4, -12, 1, 0), Position = UDim2.new(0.6, 0, 0, 0), XAlign = Enum.TextXAlignment.Right, MaxTextSize = 24, ZIndex = 6, Parent = row })
        self.StatRows[i] = row
    end

    -- Right column (ARCHITECTURE 55 and the match result): PIXEL COINS from WalletEvent "MatchReward", ACCOUNT XP and
    -- BATTLE PASS XP from ProgressEvent "Match". A row is hidden until its data arrives; the rows below move up.
    self.CoinRowObj = self:_makeRow(content, 'CoinRow', 'PIXEL COINS')
    self.XpRowObj = self:_makeRow(content, 'XpRow', 'ACCOUNT XP')
    self.PassRowObj = self:_makeRow(content, 'PassRow', 'BATTLE PASS XP')
    self.CoinRow = self.CoinRowObj.row
    self.CoinValue = self.CoinRowObj.value
    self.CoinParts = self.CoinRowObj.parts
    -- Level bar under the rows (shown with ACCOUNT XP): text and fill come from _refreshLevelBar.
    self.LevelBar, self.LevelFill, self.LevelText = PageKit.Bar(content, { name = 'LevelBar', x = 20, y = 364, w = 960, h = 28, text = '', size = 14, color = PageKit.XP, segments = 10, z = 6 })
    self.LevelBar.Visible = false

    self.SpectateButton = UIKit.Button({ Name = 'SpectateButton', Size = UDim2.fromOffset(230, 60), Position = UDim2.new(0.5, -244, 0, 370), Text = 'SPECTATE', TextSize = 26, Color = Colors.Purple, ZIndex = 6, Parent = content })
    self.LobbyButton = UIKit.Button({ Name = 'LobbyButton', Size = UDim2.fromOffset(230, 60), Position = UDim2.new(0.5, 14, 0, 370), Text = 'BACK TO LOBBY', TextSize = 22, Color = Colors.Green, ZIndex = 6, Parent = content })

    -- Level when the player last came alive (start of the match): the LEVEL UP check compares with it.
    local lp = Players.LocalPlayer
    if lp then
        local function remember()
            if lp:GetAttribute('Alive') == true then self.LevelAtStart = lp:GetAttribute('Level') end
        end
        lp:GetAttributeChangedSignal('Alive'):Connect(remember)
        remember()
    end
    self:_applyLayout()
end

function EndScreen:Sparkle()
    for _ = 1, 12 do
        local size = math.random(6, 10)
        local sparkle = UIKit.Frame({ Name = 'Sparkle', Size = UDim2.fromOffset(size, size), Position = UDim2.fromScale(math.random() * 0.9 + 0.05, math.random() * 0.9 + 0.05), Color = Colors.Gold, ZIndex = 7, Parent = self.SparkleLayer })
        UIKit.Tween(sparkle, { Rotation = 180, BackgroundTransparency = 1, Size = UDim2.fromOffset(2, 2) }, 0.9)
        task.delay(1, function()
            if sparkle.Parent then sparkle:Destroy() end
        end)
    end
end

-- Victory extras: looping sparkles and a bouncing banner, both stop when the token changes.
function EndScreen:Celebrate(token)
    task.spawn(function()
        while self.Shown and self.Token == token do
            self:Sparkle()
            task.wait(0.35)
        end
    end)
    task.spawn(function()
        local up = true
        while self.Shown and self.Token == token do
            UIKit.Tween(self.Banner, { Position = UDim2.new(0.5, 0, 0, up and 8 or 16) }, 0.35, Enum.EasingStyle.Sine)
            up = not up
            task.wait(0.4)
        end
    end)
end

function EndScreen:_clearBanner()
    local handle = self.BannerHandle
    self.BannerHandle = nil
    if handle then
        pcall(function()
            handle:Destroy()
        end)
    end
end

-- Equipped Banner pattern (CosmeticArt.BuildBanner) behind the result banner text. Default banner when unset.
function EndScreen:_mountBanner()
    self:_clearBanner()
    local arts = sharedModule('Sprites', 'CosmeticArt')
    local renderer = sharedModule('Sprites', 'SpriteRenderer')
    local catalog = sharedModule('Config', 'CosmeticConfig')
    if not (arts and renderer and catalog and type(arts.BuildBanner) == 'function' and type(renderer.Mount) == 'function') then
        return
    end
    local key = equippedKey(catalog, 'Banner', 'NightSky')
    local okSet, set = pcall(arts.BuildBanner, key, 104, 18)
    if not okSet or type(set) ~= 'table' then
        return
    end
    local okMount, handle = pcall(renderer.Mount, self.BannerPattern, set, 'default', 1)
    if okMount and handle then
        self.BannerHandle = handle
    end
end

function EndScreen:_stopVictoryFx()
    local handle = self.VictoryHandle
    self.VictoryHandle = nil
    if handle then
        pcall(function()
            handle:Stop()
        end)
    end
end

-- Equipped victory effect (PixelFx, looping) inside the result panel until the panel hides.
function EndScreen:_startVictoryFx()
    self:_stopVictoryFx()
    local arts = sharedModule('Sprites', 'CosmeticArt')
    local catalog = sharedModule('Config', 'CosmeticConfig')
    local okFx, fx = pcall(function()
        return require(script.Parent.PixelFx)
    end)
    if not okFx or type(fx) ~= 'table' or type(fx.Play) ~= 'function' or not (arts and catalog) then
        return
    end
    if type(arts.VictoryEffects) ~= 'table' then
        return
    end
    local key = equippedKey(catalog, 'VictoryEffect', 'GoldRain')
    local spec = arts.VictoryEffects[key] or arts.VictoryEffects.GoldRain
    if spec == nil then
        return
    end
    local ok, handle = pcall(fx.Play, self.VictoryLayer, spec, { loop = true })
    if ok and handle then
        self.VictoryHandle = handle
    end
end

-- Re-evaluates lobby/HUD visibility after the end panel opens or closes.
function EndScreen:_refreshLobby()
    local ui = self.Registry and self.Registry.UIController
    if ui and ui.Refresh then
        local ok, err = pcall(ui.Refresh, ui)
        if not ok then warn('[PixelRoyale] EndScreen refresh failed: ' .. tostring(err)) end
    end
end

-- True when at least one OTHER player is Alive and has a character with a HumanoidRootPart.
function EndScreen:_hasOtherAlive()
    local me = Players.LocalPlayer
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= me and p:GetAttribute('Alive') == true then
            local character = p.Character
            if character and character:FindFirstChild('HumanoidRootPart') then
                return true
            end
        end
    end
    return false
 end

-- Phone and desktop text sizes of the right rows and the level bar (phone 20, desktop 14). ForcePhone is for the Edit tests.
function EndScreen:_phone()
    if self.ForcePhone ~= nil then return self.ForcePhone end
    return UIKit.IsPhone()
end

function EndScreen:_partSize()
    return self:_phone() and 20 or 14
end

-- One right-column row: key (gold) and value on the upper line (34 px), the small parts line under it (22 px).
function EndScreen:_makeRow(parent, name, keyText)
    local row = UIKit.Frame({ Name = name, Position = UDim2.fromOffset(510, ROW_Y0), Size = UDim2.fromOffset(470, ROW_H), Color = Colors.BorderDark, Transparency = 0.35, Visible = false, ZIndex = 5, Parent = parent })
    local key = UIKit.TextLabel({ Name = 'Key', Text = keyText, Size = UDim2.new(0.6, -12, 0, 34), Position = UDim2.fromOffset(12, 3), XAlign = Enum.TextXAlignment.Left, TextColor = Colors.Gold, MaxTextSize = 22, ZIndex = 6, Parent = row })
    local value = UIKit.TextLabel({ Name = 'Value', Text = '', Size = UDim2.new(0.4, -12, 0, 34), Position = UDim2.new(0.6, 0, 0, 3), XAlign = Enum.TextXAlignment.Right, MaxTextSize = 24, ZIndex = 6, Parent = row })
    local parts = UIKit.TextLabel({ Name = 'Parts', Text = '', Size = UDim2.new(1, -24, 0, 22), Position = UDim2.fromOffset(12, 37), XAlign = Enum.TextXAlignment.Left, TextColor = Colors.White, TextSize = 14, ZIndex = 6, Parent = row })
    parts.Visible = false
    return { row = row, key = key, value = value, parts = parts, shown = false }
end

-- Parts joined with two spaces. The last parts are left out until the line fits PART_W (no cut words); one part is shrunk.
-- Returns the text and the size to draw it at.
function EndScreen:_partsText(list, size)
    local items = {}
    for _, s in ipairs(list or {}) do table.insert(items, s) end
    local text = table.concat(items, '  ')
    while #items > 1 and PageKit.TextW(text, size) > PART_W do
        table.remove(items)
        text = table.concat(items, '  ')
    end
    return text, PageKit.Fit(text, size, 10, PART_W)
end

-- Sets one right row. Without parts the key and value are centred in the row.
function EndScreen:_fillRow(r, valueText, text, size)
    local has = text ~= ''
    r.value.Text = valueText
    r.parts.Text = text
    r.parts.TextSize = size
    r.parts.Visible = has
    local y = has and 3 or 14
    r.key.Position = UDim2.fromOffset(12, y)
    r.value.Position = UDim2.new(0.6, 0, 0, y)
end

-- Shows SPECTATE only when showSpectate; otherwise BACK TO LOBBY is centred.
-- Buttons sit under the rows (408) in the big layout and under the stats (322) in the small one.
function EndScreen:_layoutButtons(showSpectate)
    self.SpectateButton.Visible = showSpectate
    local y = self.Big and 408 or 322
    if showSpectate then
        self.SpectateButton.Position = UDim2.new(0.5, -244, 0, y)
        self.LobbyButton.Position = UDim2.new(0.5, 14, 0, y)
    else
        self.LobbyButton.Position = UDim2.new(0.5, -115, 0, y)
    end
end

-- Shows or hides the PIXEL COINS row (reward nil = hidden). New coins count up from 0.
function EndScreen:_applyReward(reward)
    self.CoinShown = reward ~= nil
    self.CoinRowObj.shown = self.CoinShown
    if reward then
        local text, size = self:_partsText(reward.parts, self:_partSize())
        self:_fillRow(self.CoinRowObj, '+' .. coinText(reward.coins), text, size)
        self:_count(self.CoinValue, reward.coins, '+')
    end
    self:_applyLayout()
end

-- Panel size, stat rows, right rows (a hidden row leaves no gap), level bar and buttons for the data that is shown.
function EndScreen:_applyLayout()
    local big = self.CoinShown or self.MatchShown
    self.Big = big
    self.Panel.Size = big and UDim2.fromOffset(BIG_W, BIG_H) or UDim2.fromOffset(SMALL_W, SMALL_H)
    for i, row in ipairs(self.StatRows) do
        if big then
            row.Position = UDim2.fromOffset(20, ROW_Y0 + (i - 1) * ROW_STEP)
            row.Size = UDim2.fromOffset(470, ROW_H)
        else
            row.Position = UDim2.fromOffset(20, 160 + (i - 1) * 50)
            row.Size = UDim2.new(1, -40, 0, 40)
        end
    end
    local slot = 0
    for _, r in ipairs({ self.CoinRowObj, self.XpRowObj, self.PassRowObj }) do
        local visible = big and r.shown
        r.row.Visible = visible
        if visible then
            r.row.Position = UDim2.fromOffset(510, ROW_Y0 + slot * ROW_STEP)
            slot += 1
        end
    end
    self.LevelBar.Visible = big and self.MatchShown
    self:_layoutButtons(self.ShowSpectate == true)
end

-- The newest reward, if it arrived within the window before now.
function EndScreen:_rewardFor(now)
    local reward = self.Reward
    if reward and math.abs(now - reward.at) <= REWARD_WINDOW then return reward end
    return nil
end

-- MatchReward payload: { coins, lines = { { label, coins } }, vip }. Bad values are ignored; the newest one is kept.
function EndScreen:_onReward(payload)
    local coins = tonumber(payload.coins)
    if not coins or coins ~= coins or coins < 0 or coins == math.huge then return end
    local parts = {}
    if type(payload.lines) == 'table' then
        for i, line in ipairs(payload.lines) do
            if i > 6 then break end
            if type(line) == 'table' and type(line.label) == 'string' and tonumber(line.coins) then
                table.insert(parts, string.upper(string.sub(line.label, 1, 24)) .. ' ' .. coinText(tonumber(line.coins)))
            end
        end
    end
    self.Reward = { coins = math.floor(coins), parts = parts, at = os.clock() }
    if self.Shown and self.ResultAt and math.abs(self.Reward.at - self.ResultAt) <= REWARD_WINDOW then
        self:_applyReward(self.Reward)
    end
end

-- The newest Match, if it arrived within the window before now.
function EndScreen:_matchFor(now)
    local match = self.Match
    if match and math.abs(now - match.at) <= REWARD_WINDOW then return match end
    return nil
end

-- ProgressEvent "Match": { xp, passXp, lines = { { label, xp } }, level, boosted, finalWeek }. A bad number drops the message.
function EndScreen:_onMatch(payload)
    local xp, passXp = wholeOf(payload.xp), wholeOf(payload.passXp)
    if xp == nil or passXp == nil then return end
    local xpParts = {}
    if type(payload.lines) == 'table' then
        for i, line in ipairs(payload.lines) do
            if i > 6 then break end
            local lineXp = type(line) == 'table' and type(line.label) == 'string' and wholeOf(line.xp) or nil
            if lineXp ~= nil then
                table.insert(xpParts, string.upper(string.sub(line.label, 1, 24)) .. ' ' .. coinText(lineXp))
            end
        end
    end
    local level = wholeOf(payload.level)
    if level ~= nil and (level < 1 or level > MAX_LEVEL) then level = nil end
    self.Match = { xp = xp, passXp = passXp, xpParts = xpParts, level = level, boosted = payload.boosted == true, finalWeek = payload.finalWeek == true, at = os.clock() }
    if self.Shown and self.ResultAt and math.abs(self.Match.at - self.ResultAt) <= REWARD_WINDOW then
        self:_applyMatch(self.Match)
    end
end

-- Shows or hides ACCOUNT XP, BATTLE PASS XP and the level bar (match nil = hidden). New numbers count up from 0.
function EndScreen:_applyMatch(match)
    self.MatchShown = match ~= nil
    self.XpRowObj.shown = self.MatchShown
    self.PassRowObj.shown = self.MatchShown
    if match then
        local size = self:_partSize()
        local xpText, xpSize = self:_partsText(match.xpParts, size)
        self:_fillRow(self.XpRowObj, '+' .. coinText(match.xp), xpText, xpSize)
        local bp = {}
        if match.boosted then table.insert(bp, '+50% BATTLE BOOST') end
        if match.finalWeek then table.insert(bp, 'FINAL WEEK: DOUBLE XP') end
        local passText, passSize = self:_partsText(bp, size)
        self:_fillRow(self.PassRowObj, '+' .. coinText(match.passXp), passText, passSize)
        self.LevelUp = match.level ~= nil and self.LevelAtStart ~= nil and match.level > self.LevelAtStart
        self:_count(self.XpRowObj.value, match.xp, '+')
        self:_count(self.PassRowObj.value, match.passXp, '+')
        self:_connectLevel()
    else
        self.LevelUp = false
        self:_disconnectLevel()
    end
    self:_applyLayout()
    self:_refreshLevelBar()
end

-- Counts a number up from 0 over COUNT_TIME. One loop serves all jobs; Hide clears the jobs and bumps CountToken.
function EndScreen:_count(label, value, prefix)
    table.insert(self.CountJobs, { label = label, value = value, prefix = prefix, start = os.clock() })
    if self.CountLoop then return end
    self.CountLoop = true
    local token = self.CountToken
    task.spawn(function()
        while self.CountToken == token and #self.CountJobs > 0 do
            local now = os.clock()
            for i = #self.CountJobs, 1, -1 do
                local job = self.CountJobs[i]
                local a = math.min(1, (now - job.start) / COUNT_TIME)
                if job.label.Parent ~= nil then
                    job.label.Text = job.prefix .. coinText(math.floor(job.value * a + 0.5))
                end
                if a >= 1 then table.remove(self.CountJobs, i) end
            end
            task.wait()
        end
        if self.CountToken == token then self.CountLoop = false end
    end)
end

-- Level bar: "LEVEL 12   340 / 900 XP" ("LEVEL 500  MAX" at the top), "LEVEL UP!  " in front after a level gain.
-- Fill = XP / XPToNext, read from the player's attributes.
function EndScreen:_refreshLevelBar()
    if not self.MatchShown then return end
    local lp = Players.LocalPlayer
    local level = lp and lp:GetAttribute('Level')
    local xp = lp and lp:GetAttribute('XP')
    local toNext = lp and lp:GetAttribute('XPToNext')
    level = type(level) == 'number' and math.floor(level) or 1
    xp = type(xp) == 'number' and math.floor(xp) or 0
    toNext = type(toNext) == 'number' and math.floor(toNext) or 0
    local maxed = level >= MAX_LEVEL or toNext <= 0
    local text
    if maxed then
        text = 'LEVEL ' .. level .. '  MAX'
    else
        text = 'LEVEL ' .. level .. '   ' .. xp .. ' / ' .. toNext .. ' XP'
    end
    if self.LevelUp then text = 'LEVEL UP!  ' .. text end
    self.LevelText.Text = text
    self.LevelText.TextSize = self:_partSize()
    UIKit.SetBar(self.LevelFill, maxed and 1 or xp / toNext, true)
end

-- One set of attribute listeners while the match rows show; Hide removes them.
function EndScreen:_connectLevel()
    if #self.AttrConns > 0 then return end
    local lp = Players.LocalPlayer
    if lp == nil then return end
    for _, name in ipairs({ 'Level', 'XP', 'XPToNext' }) do
        table.insert(self.AttrConns, lp:GetAttributeChangedSignal(name):Connect(function()
            self:_refreshLevelBar()
        end))
    end
end

function EndScreen:_disconnectLevel()
    for _, conn in ipairs(self.AttrConns) do conn:Disconnect() end
    self.AttrConns = {}
end

function EndScreen:ShowResult(data)
    local placement = math.floor(tonumber(data.placement) or 0)
    local total = math.floor(tonumber(data.total) or 0)
    local eliminations = math.floor(tonumber(data.eliminations) or 0)
    local survived = tonumber(data.survived) or 0
    local victory = data.victory == true
    self.Victory = victory
    self.Token += 1
    local token = self.Token

    if victory then
        self.Banner.BackgroundColor3 = Colors.Gold
        self.BannerText.Text = '#1 VICTORY!'
        self.SubLabel.Text = ''
    else
        self.Banner.BackgroundColor3 = Colors.Red
        self.BannerText.Text = 'ELIMINATED'
        if (tonumber(data.total) or 0) <= 1 then
            self.SubLabel.Text = 'PRACTICE MATCH'
        else
            self.SubLabel.Text = '#' .. tostring(placement) .. ' OF ' .. tostring(total)
        end
    end
    self.StatValues[1].Text = '#' .. tostring(placement)
    self.StatValues[2].Text = tostring(eliminations)
    self.StatValues[3].Text = UIKit.FormatTime(survived)

    local phase = UIKit.GetState('Phase', 'Waiting')
    self.ShowSpectate = (not victory) and phase == 'InProgress' and self:_hasOtherAlive()
    -- Reward and Match first seen before (or with) YouPlaced stay attached for 5 s; later ones are attached by _onReward / _onMatch.
    self.ResultAt = os.clock()
    self:_applyReward(self:_rewardFor(self.ResultAt))
    self:_applyMatch(self:_matchFor(self.ResultAt))

    self.Shown = true
    self:_mountBanner()
    if victory then
        self:_startVictoryFx()
    else
        self:_stopVictoryFx()
    end
    UIKit.FadeSlide(self.Root, true)
    UIKit.PopIn(self.Panel)
    if victory then self:Celebrate(token) end
    self:_refreshLobby()
end

function EndScreen:Hide()
    if not self.Shown then return end
    self.Shown = false
    self.Token += 1
    self.Reward = nil
    self.Match = nil
    self.ResultAt = nil
    self:_disconnectLevel() -- the rows keep their place while the panel fades out; ShowResult lays them out again
    self.CountToken += 1
    self.CountJobs = {}
    self.CountLoop = false
    self:_stopVictoryFx()
    self:_clearBanner()
    UIKit.FadeSlide(self.Root, false)
    self:_refreshLobby()
end

-- Called by UIController with the current phase; the panel closes when a new queue cycle starts.
function EndScreen:OnState(phase)
    if phase == 'Waiting' or phase == 'Countdown' then
        self:Hide()
    end
end

function EndScreen:Start()
    UIKit.Face(self.LobbyButton).Activated:Connect(function()
        local ev = UIKit.RemoteEvent('RequestReturnToLobby')
        if ev then ev:FireServer() end
        self:Hide()
    end)
    UIKit.Face(self.SpectateButton).Activated:Connect(function()
        self:Hide()
        local spectate = script.Parent:FindFirstChild('SpectateBar')
        if spectate then require(spectate):Open() end
    end)

    task.spawn(function()
        local ev = UIKit.RemoteEvent('WalletEvent')
        if ev then
            ev.OnClientEvent:Connect(function(kind, payload)
                if kind == 'MatchReward' and type(payload) == 'table' then self:_onReward(payload) end
            end)
        end
    end)

    task.spawn(function()
        local ev = UIKit.RemoteEvent('ProgressEvent')
        if ev then
            ev.OnClientEvent:Connect(function(kind, payload)
                if kind == 'Match' and type(payload) == 'table' then self:_onMatch(payload) end
            end)
        end
    end)

    task.spawn(function()
        local ev = UIKit.RemoteEvent('MatchEvent')
        if ev then
            ev.OnClientEvent:Connect(function(kind, data)
                if kind == 'YouPlaced' and type(data) == 'table' then
                    self:ShowResult(data)
                end
            end)
        end
    end)
end

return EndScreen
