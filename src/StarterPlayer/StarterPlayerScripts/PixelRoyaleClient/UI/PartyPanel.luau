-- PartyPanel (lobby component, ARCHITECTURE section 32): YOUR PARTY, FRIENDS HERE, FRIENDS ONLINE: n and an
-- INVITE FRIENDS button. Event-driven: Players.PlayerAdded/PlayerRemoving and the PartyId / Level attributes.
-- The only timer is the 60 s friends-online and invite refresh, and it only does work while the panel is active.
-- Module top level is side-effect free. Players.LocalPlayer is nil in Edit, so every local-player call is guarded.
local Players = game:GetService("Players")
local SocialService = game:GetService("SocialService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local UIKit = require(script.Parent.UIKit)
local Theme = require(script.Parent.Theme)
local Colors = Theme.Colors

local PartyPanel = {}
PartyPanel.__index = PartyPanel

local REFRESH_SECONDS = 60
local ROW_HEIGHT = 40
local INVITE_TEXT = "INVITE FRIENDS"
local UNAVAILABLE_TEXT = "INVITES UNAVAILABLE"
local ICON_W = 30 -- ProfileIcon square at the left of a player row (logical px)

local function displayName(player: Player): string
    local dn = player.DisplayName
    if typeof(dn) == "string" and dn ~= "" then
        return dn
    end
    return player.Name
end

local function levelText(player: Player): string
    local level = player:GetAttribute("Level")
    if typeof(level) == "number" then
        return "LV " .. tostring(math.floor(level))
    end
    return "LV --"
end

local function partyIdOf(player: Player): string
    local id = player:GetAttribute("PartyId")
    if typeof(id) == "string" then
        return id
    end
    return ""
end

-- Phone (UIKit.IsPhone): headers and buttons 26 px authored (14.3 px rendered), rows 20 (11 px). Desktop keeps the
-- TextScaled sizes it always had.
local function addHeader(list: Instance, text: string, order: number)
    local phone = UIKit.IsPhone()
    UIKit.TextLabel({
        Name = "Header",
        Text = text,
        TextColor = Colors.Gold,
        Size = UDim2.new(1, -8, 0, phone and 34 or 24),
        XAlign = Enum.TextXAlignment.Left,
        TextSize = phone and UIKit.PhoneText.Primary or nil,
        MinTextSize = UIKit.TextFloor(list), -- 14 px phone floor after UIScale (ARCHITECTURE 38)
        MaxTextSize = math.max(20, UIKit.TextFloor(list)),
        LayoutOrder = order,
        Parent = list,
    })
end

-- Lazy shared module lookup (ReplicatedStorage.PixelRoyale.<folder>.<name>). nil while missing, never errors.
local function sharedModule(folder: string, name: string): any
    local ok, mod = pcall(function()
        return require(ReplicatedStorage.PixelRoyale[folder][name])
    end)
    if ok and type(mod) == "table" then
        return mod
    end
    return nil
end

-- ProfileIcon key of a player in this server: Cos_ProfileIcon through the catalog, otherwise "Initial".
local function profileKey(player: Player): string
    local catalog = sharedModule("Config", "CosmeticConfig")
    local id = player:GetAttribute("Cos_ProfileIcon")
    local item = catalog and catalog.Get(id)
    if item and item.category == "ProfileIcon" and item.visual and type(item.visual.key) == "string" then
        return item.visual.key
    end
    return "Initial"
end

-- Icon at the left of a party / friend row: the ProfileIcon sprite at an integer scale, centred in an ICON_W square.
-- "Initial" also overlays the player's first letter. Sprite handles go into `handles` (destroyed on the next rebuild).
local function addIcon(row: Frame, player: Player, handles: { any })
    local holder = UIKit.Frame({
        Name = "ProfileIcon",
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 8, 0.5, 0),
        Size = UDim2.fromOffset(ICON_W, ICON_W),
        Color = Colors.BorderDark,
        ZIndex = row.ZIndex + 1,
        Parent = row,
    })
    local key = profileKey(player)
    local inner = UIKit.Frame({
        Name = "Art",
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(ICON_W - 6, ICON_W - 6),
        Transparency = 1,
        ZIndex = holder.ZIndex + 1,
        Parent = holder,
    })
    local arts = sharedModule("Sprites", "CosmeticArt")
    local renderer = sharedModule("Sprites", "SpriteRenderer")
    if arts and renderer and type(arts.BuildIcon) == "function" and type(renderer.Mount) == "function" then
        local okSet, set = pcall(arts.BuildIcon, key)
        if okSet and type(set) == "table" and set.width and set.height then
            local px = math.max(1, math.floor((ICON_W - 6) / math.max(set.width, set.height)))
            inner.Size = UDim2.fromOffset(set.width * px, set.height * px)
            local okMount, handle = pcall(renderer.Mount, inner, set, "default", 1)
            if okMount and handle then
                table.insert(handles, handle)
            end
        end
    end
    if key == "Initial" then
        UIKit.TextLabel({
            Name = "Letter",
            Text = string.upper(string.sub(displayName(player), 1, 1)),
            TextColor = Colors.White,
            Size = UDim2.fromScale(1, 1),
            MaxTextSize = 26,
            ZIndex = holder.ZIndex + 2,
            Parent = holder,
        })
    end
end

local function addRow(list: Instance, leftText: string, rightText: string, color: Color3, order: number, player: Player?, handles: { any }?)
    local phone = UIKit.IsPhone()
    local levelW = phone and 110 or 84
    local iconW = if player then ICON_W + 8 else 0
    local row = UIKit.Frame({
        Name = "Row",
        Size = UDim2.new(1, -8, 0, ROW_HEIGHT),
        Color = Colors.InnerFill,
        LayoutOrder = order,
        Parent = list,
    })
    UIKit.Stroke(row, Colors.BorderDark, 2)
    if player and handles then
        addIcon(row, player, handles)
    end
    UIKit.TextLabel({
        Name = "Name",
        Text = leftText,
        TextColor = color,
        Size = UDim2.new(1, -(levelW + 16 + iconW), 1, -8),
        Position = UDim2.fromOffset(10 + iconW, 4),
        XAlign = Enum.TextXAlignment.Left,
        TextSize = phone and UIKit.PhoneText.Secondary or nil,
        MinTextSize = UIKit.TextFloor(list),
        MaxTextSize = math.max(22, UIKit.TextFloor(list)),
        Parent = row,
    })
    if rightText ~= "" then
        UIKit.TextLabel({
            Name = "Level",
            Text = rightText,
            TextColor = Colors.Gold,
            Size = UDim2.new(0, levelW, 1, -8),
            Position = UDim2.new(1, -(levelW + 8), 0, 4),
            XAlign = Enum.TextXAlignment.Right,
            TextSize = phone and UIKit.PhoneText.Secondary or nil,
            MinTextSize = UIKit.TextFloor(list),
            MaxTextSize = math.max(20, UIKit.TextFloor(list)),
            Parent = row,
        })
    end
    return row
end

function PartyPanel.new(parent: GuiObject, registry)
    local self = setmetatable({}, PartyPanel)
    self.registry = registry
    self.me = Players.LocalPlayer
    self.active = false
    self.destroyed = false
    self.dirty = true
    self.scheduled = false
    self.conns = {}
    self.playerConns = {}
    self.friendCache = {}
    self.friendPending = {}
    self.onlineCount = nil
    self.onlineLabel = nil
    self.onlineBusy = false
    self.lastRefreshAt = nil
    self.inviteAllowed = false
    self.iconHandles = {}

    local root, content = UIKit.Panel({ Name = "PartyPanel", Size = UDim2.fromScale(1, 1), Parent = parent })
    self.root = root

    local phone = UIKit.IsPhone()
    UIKit.TextLabel({
        Name = "Title",
        Text = "PARTY & FRIENDS",
        TextColor = Colors.Gold,
        Size = UDim2.new(1, -24, 0, phone and 34 or 28),
        Position = UDim2.fromOffset(12, 10),
        XAlign = Enum.TextXAlignment.Left,
        TextSize = phone and UIKit.PhoneText.Primary or nil,
        MinTextSize = UIKit.TextFloor(content),
        MaxTextSize = math.max(24, UIKit.TextFloor(content)),
        Parent = content,
    })

    local list = Instance.new("ScrollingFrame")
    list.Name = "List"
    list.BackgroundTransparency = 1
    list.BorderSizePixel = 0
    list.Position = UDim2.fromOffset(12, 46)
    list.Size = UDim2.new(1, -24, 1, -118)
    list.CanvasSize = UDim2.new(0, 0, 0, 0)
    list.AutomaticCanvasSize = Enum.AutomaticSize.Y
    list.ScrollingDirection = Enum.ScrollingDirection.Y
    list.ScrollBarThickness = 6
    list.ScrollBarImageColor3 = Colors.BorderGold
    list.ClipsDescendants = true
    list.ZIndex = content.ZIndex
    list.Parent = content
    local layout = Instance.new("UIListLayout")
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    layout.Padding = UDim.new(0, 6)
    layout.Parent = list
    self.list = list

    local inviteContainer, inviteFace = UIKit.Button({
        Name = "Invite",
        Size = UDim2.new(1, -24, 0, 48),
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.new(0, 12, 1, -12),
        Color = Colors.Green,
        Text = INVITE_TEXT,
        TextSize = math.max(22, UIKit.TextFloor(content)),
        MinTextSize = UIKit.TextFloor(content),
        ZIndex = content.ZIndex + 1,
        Parent = content,
    })
    self.inviteContainer = inviteContainer
    self.inviteFace = inviteFace
    if phone then
        -- Phone: 26 px label, explicit size (UIKit.Button uses TextScaled).
        inviteFace.TextScaled = false
        inviteFace.TextSize = UIKit.PhoneText.Primary
    end
    inviteFace.Activated:Connect(function()
        self:_invite()
    end)
    self:_setInviteAllowed(false)

    table.insert(self.conns, Players.PlayerAdded:Connect(function(player)
        self:_watch(player)
        self:_markDirty()
    end))
    table.insert(self.conns, Players.PlayerRemoving:Connect(function(player)
        self:_unwatch(player)
        self.friendCache[player.UserId] = nil
        self.friendPending[player.UserId] = nil
        self:_markDirty()
    end))
    for _, player in Players:GetPlayers() do
        self:_watch(player)
    end
    if self.me then
        self:_watch(self.me)
    end

    -- Only timer in the panel: the 60 s refresh, acted on only while active.
    task.spawn(function()
        while not self.destroyed do
            task.wait(REFRESH_SECONDS)
            if self.destroyed then
                break
            end
            if self.active then
                self:_refreshFriends()
            end
        end
    end)

    return self
end

function PartyPanel:_watch(player: Player)
    if self.playerConns[player] then
        return
    end
    local conns = {}
    table.insert(conns, player:GetAttributeChangedSignal("PartyId"):Connect(function()
        self:_markDirty()
    end))
    table.insert(conns, player:GetAttributeChangedSignal("Cos_ProfileIcon"):Connect(function()
        self:_markDirty()
    end))
    table.insert(conns, player:GetAttributeChangedSignal("Level"):Connect(function()
        self:_markDirty()
    end))
    self.playerConns[player] = conns
end

function PartyPanel:_unwatch(player: Player)
    local conns = self.playerConns[player]
    if conns then
        for _, c in conns do
            c:Disconnect()
        end
    end
    self.playerConns[player] = nil
end

-- Coalesces many events into one rebuild per frame, and only while the panel is active.
function PartyPanel:_markDirty()
    if self.destroyed then
        return
    end
    self.dirty = true
    if self.active and not self.scheduled then
        self.scheduled = true
        task.defer(function()
            self.scheduled = false
            if self.dirty and self.active and not self.destroyed then
                self:_rebuild()
            end
        end)
    end
end

-- Cached per userId. Returns true/false once known, nil while the IsFriendsWith call is pending.
function PartyPanel:_friendOf(player: Player): boolean?
    local uid = player.UserId
    local cached = self.friendCache[uid]
    if cached ~= nil then
        return cached
    end
    if self.me and not self.friendPending[uid] then
        self.friendPending[uid] = true
        task.spawn(function()
            local ok, result = pcall(function()
                return self.me:IsFriendsWith(uid)
            end)
            self.friendPending[uid] = nil
            if self.destroyed then
                return
            end
            self.friendCache[uid] = (ok and result == true)
            self:_markDirty()
        end)
    end
    return nil
end

function PartyPanel:_rebuild()
    if self.destroyed then
        return
    end
    self.dirty = false
    for _, handle in self.iconHandles do
        pcall(function()
            handle:Destroy()
        end)
    end
    self.iconHandles = {}
    for _, child in self.list:GetChildren() do
        if not child:IsA("UIListLayout") then
            child:Destroy()
        end
    end
    self.onlineLabel = nil

    local order = 0
    local function nextOrder(): number
        order += 1
        return order
    end

    local me = self.me
    local players = Players:GetPlayers()

    -- YOUR PARTY (you first, then the other members of your party in this server)
    addHeader(self.list, "YOUR PARTY", nextOrder())
    local myParty = ""
    if me then
        myParty = partyIdOf(me)
    end
    if myParty == "" then
        addRow(self.list, "NOT IN A PARTY", "", Colors.Grey, nextOrder())
    else
        local members = {}
        if me then
            table.insert(members, me)
        end
        for _, player in players do
            if player ~= me and partyIdOf(player) == myParty then
                table.insert(members, player)
            end
        end
        for _, player in members do
            local name = displayName(player)
            if player == me then
                name = name .. " (you)"
            end
            addRow(self.list, name, levelText(player), Colors.White, nextOrder(), player, self.iconHandles)
        end
    end

    -- FRIENDS HERE
    addHeader(self.list, "FRIENDS HERE", nextOrder())
    local friendsHere = 0
    for _, player in players do
        if player ~= me and self:_friendOf(player) == true then
            friendsHere += 1
            addRow(self.list, displayName(player), levelText(player), Colors.Gold, nextOrder(), player, self.iconHandles)
        end
    end
    if friendsHere == 0 then
        addRow(self.list, "NO FRIENDS IN THIS SERVER", "", Colors.Grey, nextOrder())
    end

    -- FRIENDS ONLINE: n (value filled in by _refreshOnline)
    self.onlineLabel = UIKit.TextLabel({
        Name = "OnlineCount",
        Text = "FRIENDS ONLINE: " .. (self.onlineCount and tostring(self.onlineCount) or "--"),
        TextColor = Colors.Gold,
        Size = UDim2.new(1, -8, 0, UIKit.IsPhone() and 34 or 26),
        TextSize = UIKit.IsPhone() and UIKit.PhoneText.Primary or nil,
        XAlign = Enum.TextXAlignment.Left,
        MinTextSize = UIKit.TextFloor(self.list),
        MaxTextSize = math.max(20, UIKit.TextFloor(self.list)),
        LayoutOrder = nextOrder(),
        Parent = self.list,
    })
end

function PartyPanel:_refreshOnline()
    if self.destroyed or self.onlineBusy or not self.me then
        return
    end
    self.onlineBusy = true
    task.spawn(function()
        local ok, result = pcall(function()
            return self.me:GetFriendsOnline(200)
        end)
        self.onlineBusy = false
        if self.destroyed then
            return
        end
        if ok and typeof(result) == "table" then
            self.onlineCount = #result
        else
            self.onlineCount = nil
        end
        if self.onlineLabel then
            self.onlineLabel.Text = "FRIENDS ONLINE: " .. (self.onlineCount and tostring(self.onlineCount) or "--")
        end
    end)
end

function PartyPanel:_setInviteAllowed(allowed: boolean)
    self.inviteAllowed = allowed
    self.inviteFace.Text = allowed and INVITE_TEXT or UNAVAILABLE_TEXT
    UIKit.SetButtonDisabled(self.inviteContainer, not allowed)
end

function PartyPanel:_refreshInvite()
    if self.destroyed or not self.me then
        return
    end
    task.spawn(function()
        local ok, allowed = pcall(function()
            return SocialService:CanSendGameInviteAsync(self.me)
        end)
        if self.destroyed then
            return
        end
        self:_setInviteAllowed(ok and allowed == true)
    end)
end

function PartyPanel:_refreshFriends()
    if self.destroyed then
        return
    end
    self.lastRefreshAt = os.clock()
    self:_refreshOnline()
    self:_refreshInvite()
end

-- Re-checks invite permission at click time, then opens the invite prompt.
function PartyPanel:_invite()
    if self.destroyed or not self.me or not self.inviteAllowed then
        return
    end
    task.spawn(function()
        local ok, allowed = pcall(function()
            return SocialService:CanSendGameInviteAsync(self.me)
        end)
        if self.destroyed then
            return
        end
        if not (ok and allowed == true) then
            self:_setInviteAllowed(false)
            return
        end
        local promptOk, promptErr = pcall(function()
            SocialService:PromptGameInvite(self.me)
        end)
        if not promptOk then
            warn("[PixelRoyale] PromptGameInvite failed: " .. tostring(promptErr))
        end
    end)
end

-- Lobby component interface (ARCHITECTURE section 29).
function PartyPanel:SetActive(active: boolean)
    if self.destroyed then
        return
    end
    active = active == true
    if self.active == active then
        return
    end
    self.active = active
    if active then
        self:_rebuild()
        local stale = self.lastRefreshAt == nil or (os.clock() - self.lastRefreshAt) >= REFRESH_SECONDS
        if stale then
            self:_refreshFriends()
        end
    end
end

function PartyPanel:Destroy()
    if self.destroyed then
        return
    end
    self.destroyed = true
    self.active = false
    for _, handle in self.iconHandles or {} do
        pcall(function()
            handle:Destroy()
        end)
    end
    self.iconHandles = {}
    for _, c in self.conns do
        c:Disconnect()
    end
    self.conns = {}
    for player in self.playerConns do
        self:_unwatch(player)
    end
    self.playerConns = {}
    if self.root then
        self.root:Destroy()
    end
end

return PartyPanel
