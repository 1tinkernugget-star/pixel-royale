-- ShopScreen (client; ARCHITECTURE 54-55, layout v2 section 57, 67d). The ITEM SHOP: TODAY, LIMITED, BUNDLES, COLLECTIONS, SEASON, PASSES, GEMS, FREE, HISTORY.
-- Shows what ShopController says and nothing else: prices, ownership, balances and claims come from the server.
-- Every coin or gem purchase asks first (confirm dialog). A success toast and effects only after the server's ok.
-- API: ShopScreen.new(parent, registry, options?) -> obj; obj:SetActive(bool), Focus(), Destroy(), Back(), OpenTab(tabId),
--      SelectItem(itemId); fields OnBack (function or nil) and OnViewLocker (function(itemId) or nil).
-- options.phone = true forces the phone layout (tests). Side effects only in new/SetActive, so require is safe in Edit.
-- Look: the locker's panels, rail, cards, badges and previews (LockerScreen). Prices are always icon + number.
local GuiService = game:GetService('GuiService')
local TextService = game:GetService('TextService')
local UserInputService = game:GetService('UserInputService')
local RunService = game:GetService('RunService')
local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')

local UIKit = require(script.Parent.UIKit)
local PageKit = require(script.Parent.PageKit)
local Theme = require(script.Parent.Theme)
local Trove = require(ReplicatedStorage.PixelRoyale.Util.Trove)
local ShopConfig = require(ReplicatedStorage.PixelRoyale.Config.ShopConfig)
local EconomyConfig = require(ReplicatedStorage.PixelRoyale.Config.EconomyConfig)
local CosmeticConfig = require(ReplicatedStorage.PixelRoyale.Config.CosmeticConfig)

local Colors = Theme.Colors
local ShopScreen = {}
ShopScreen.__index = ShopScreen

local GEM_COLOR = Color3.fromRGB(96, 226, 255)
local DAY = 86400
local DESKTOP = { W = 1280, H = 720 }
local PHONE = { W = 1364, H = 589 }
-- Desktop = the locker's measures (rail 220, detail 300, chips 38 high, gaps 12). Phone = 38a text rules.
local DESK_G = {
	headerH = 52, top = 64, railW = 220, detailW = 300, gap = 12, cardGap = 12,
	title = 28, primary = 20, body = 16, small = 16, strip = 26, btnH = 52, tabH = 38, tabBtnH = 38,
	actionH = 120, priceH = 32, sec = 34, featH = 236,
}
local PHONE_G = {
	headerH = 88, top = 184, tabY = 96, tabH = 80, tabBtnH = 80, detailW = 500, artW = 180, gap = 8, cardGap = 10,
	title = 26, primary = 26, body = 20, small = 20, strip = 30, btnH = 80, priceH = 32, sec = 44, featH = 240,
	actionH = 176,
}
local DETAIL_TABS = { Today = true, Limited = true, Bundles = true, Collections = true, Season = true }
-- Tabs with a countdown row above the list (phone). Other phone tabs start the list at the top.
local COUNT_TABS = { Today = true, Bundles = true, Season = true }
local TABS = {
	{ id = 'Today', label = 'TODAY' },
	{ id = 'Limited', label = 'LIMITED' },
	{ id = 'Bundles', label = 'BUNDLES' },
	{ id = 'Collections', label = 'COLLECTIONS' },
	{ id = 'Season', label = 'SEASON' },
	{ id = 'Passes', label = 'PASSES' },
	{ id = 'Gems', label = 'GEMS' },
	{ id = 'Free', label = 'FREE' },
	{ id = 'History', label = 'HISTORY' },
}
local TAB_INDEX = {}
local FIND_TAB = {}
for i, t in ipairs(TABS) do
	TAB_INDEX[t.id] = i
	FIND_TAB[string.lower(t.id)] = t.id
end

local CATEGORY_LABEL = {
	PlayerSkin = 'PLAYER SKIN', BlasterSkin = 'BLASTER SKIN', PickaxeSkin = 'PICKAXE SKIN',
	WoodWall = 'WOOD WALL', BrickWall = 'BRICK WALL', MetalWall = 'METAL WALL', Emote = 'EMOTE',
	ElimEffect = 'ELIM EFFECT', Banner = 'BANNER', ProfileIcon = 'PROFILE ICON', VictoryEffect = 'VICTORY EFFECT',
}
local CLAIM_ART = {
	Daily = { key = 'GiftDaily', letter = 'D', color = Colors.Gold },
	Weekly = { key = 'GiftWeekly', letter = 'W', color = Colors.Purple },
	Welcome = { key = 'GiftWelcome', letter = '!', color = Colors.Red },
}
-- LIMITED cards: two strong colours per theme (solid pixel stripes, no gradient). Passes: border colour per pass.
local LIMITED_THEME = {
	fire = { main = Color3.fromRGB(200, 52, 52), accent = Color3.fromRGB(255, 150, 40) },
	neon = { main = Color3.fromRGB(190, 52, 186), accent = Color3.fromRGB(60, 230, 255) },
	spirit = { main = Color3.fromRGB(112, 70, 220), accent = Color3.fromRGB(90, 170, 255) },
	arcade = { main = Color3.fromRGB(36, 140, 104), accent = Color3.fromRGB(255, 213, 74) },
}
local PASS_COLOR = { gold = Colors.Gold, purple = Colors.Purple, orange = Colors.Orange, blue = Colors.Blue, cyan = GEM_COLOR }

---------------------------------------------------------------------------
-- Module and text helpers
---------------------------------------------------------------------------

local cache = {}

-- Requires lazily; failures are not cached, so a module that appears later is picked up.
local function optional(key, getter)
	if cache[key] == nil then
		local ok, mod = pcall(getter)
		if ok and mod ~= nil then cache[key] = mod end
	end
	return cache[key]
end

local function sprites(name: string)
	return optional('Sprites.' .. name, function() return require(ReplicatedStorage.PixelRoyale.Sprites[name]) end)
end

local function lockerLib()
	return optional('LockerScreen', function() return require(script.Parent.LockerScreen) end)
end

local function shopLib()
	return optional('ShopController', function() return require(script.Parent.Parent.Controllers.ShopController) end)
end

local function pixelFxLib()
	return optional('PixelFx', function() return require(script.Parent.PixelFx) end)
end

local function toastLib()
	return optional('Toasts', function() return require(script.Parent.Toasts) end)
end

local function toast(text: string, style: string, cue: string?)
	local T = toastLib()
	if T and type(T.Show) == 'function' then
		pcall(T.Show, T, text, style, 3, cue)
	end
end

local function commas(n: any): string
	local lib = shopLib()
	if lib then return lib.Commas(n) end
	return tostring(math.floor(tonumber(n) or 0))
end

local function fmt(seconds: any): string
	local lib = shopLib()
	if lib then return lib.FormatCountdown(seconds) end
	return '--'
end

-- Logical-to-real text scale (0.55 on the phone, the PRScale UIScale). Set by _layout.
local TEXT_SCALE = 1

-- Text width/height in logical px (Arcade). Measured at the size it is drawn (size x TEXT_SCALE): the phone render
-- is slightly wider than GetTextSize at the authored size, so wraps must be measured at the drawn size.
-- Falls back to a one-em-per-glyph estimate.
local function measure(text: string, size: number, width: number): Vector2
	local s = TEXT_SCALE
	local ok, v = pcall(function()
		return TextService:GetTextSize(text, size * s, Enum.Font.Arcade, Vector2.new(width * s, 10000))
	end)
	if ok and typeof(v) == 'Vector2' then return Vector2.new(v.X / s, v.Y / s) end
	local per = math.max(1, math.floor(width / size))
	local lines = math.max(1, math.ceil(#text / per))
	return Vector2.new(math.min(#text * size, width), lines * size * 1.2)
end

-- Height of a wrapped text block (the measured height, no extra slack).
local function textH(text: string, size: number, width: number): number
	return math.ceil(measure(text, size, width).Y)
end

-- Largest size (down to minSize) at which one line of text fits width.
local function fit(text: string, maxSize: number, minSize: number, width: number): number
	local size = maxSize
	while size > minSize and measure(text, size, 10000).X > width do
		size -= 1
	end
	return size
end

local function setBox(obj: GuiObject, x: number, y: number, w: number, h: number)
	obj.Position = UDim2.fromOffset(x, y)
	obj.Size = UDim2.fromOffset(w, h)
end

local function letterSquare(parent: GuiObject, px: number, letter: string, color: Color3): Frame
	local box = UIKit.Frame({
		Name = 'Letter', Size = UDim2.fromOffset(px, px), AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5), Color = color or Colors.Gold, ZIndex = parent.ZIndex + 1, Parent = parent,
	})
	UIKit.Stroke(box, Colors.BorderDark, 3)
	UIKit.TextLabel({
		Name = 'Glyph', Text = letter or '?', TextColor = Colors.BorderDark, StrokeTransparency = 1,
		TextSize = math.max(12, math.floor(px * 0.5)), Size = UDim2.fromScale(1, 1), ZIndex = box.ZIndex + 1, Parent = box,
	})
	return box
end

-- Shop icon from Sprites.ShopArt (animated with preload, integer scale), or a letter square when the art is not there.
-- The animator is cleaned through trove.
local function mountIcon(parent: GuiObject, key: string, px: number, letter: string, color: Color3, trove, still: boolean?)
	local art = sprites('ShopArt')
	local animatorLib = sprites('SpriteAnimator')
	local set = nil
	if art and type(art.BuildIcon) == 'function' and animatorLib then
		local ok, s = pcall(art.BuildIcon, key)
		if ok and type(s) == 'table' then set = s end
	end
	if set == nil then
		return letterSquare(parent, px, letter, color)
	end
	local k = math.max(1, math.floor(px / math.max(set.width, set.height)))
	local box = UIKit.Frame({
		Name = 'Icon', Size = UDim2.fromOffset(set.width * k, set.height * k), AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5), Transparency = 1, ZIndex = parent.ZIndex + 1, Parent = parent,
	})
	local ok, animator = pcall(animatorLib.new, box, set, { preload = true })
	if ok and animator then
		if trove then trove:Add(function() pcall(animator.Destroy, animator) end) end
		-- still: fps 0 holds frame 1 (SpriteAnimator._step returns early at fps <= 0).
		pcall(animator.Play, animator, 'default', still and 0 or ((set.fps and set.fps.default) or 6))
	end
	return box
end

local function curIcon(parent: GuiObject, cur: string, px: number, trove, still: boolean?)
	if cur == 'Gems' then
		return mountIcon(parent, 'Gem', px, 'G', GEM_COLOR, trove, still)
	end
	return mountIcon(parent, 'Coin', px, 'C', Colors.Gold, trove, still)
end

-- Card art: the locker's card renderer when it is there, else a letter square.
local function mountArt(parent: GuiObject, item, w: number, h: number)
	-- Banners are name plates: at most 36 % of the box width, centred vertically in the box.
	if item and item.category == 'Banner' and h > w * 0.36 then
		local strip = math.floor(w * 0.36)
		local plate = UIKit.Frame({ Name = 'BannerStrip', Size = UDim2.fromOffset(w, strip), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Transparency = 1, ZIndex = parent.ZIndex + 1, Parent = parent })
		return mountArt(plate, item, w, strip)
	end
	local lock = lockerLib()
	if lock and type(lock.MountCardArt) == 'function' then
		local ok = pcall(lock.MountCardArt, parent, item, w, h)
		if ok then return end
	end
	local style = CosmeticConfig.RarityStyle[item.rarity] or CosmeticConfig.RarityStyle.Common
	letterSquare(parent, math.floor(math.min(w, h) * 0.7), string.sub(item.name or '?', 1, 1), style and style.color or Colors.Grey)
end

-- Which rotation list sells the item right now: 'daily' (featured or daily), 'season', or nil.
local function saleSection(st, id: string): string?
	if st == nil then return nil end
	if table.find(st.featured or {}, id) or table.find(st.daily or {}, id) then return 'daily' end
	if table.find(st.seasonal or {}, id) then return 'season' end
	return nil
end

-- 'BACK IN nD' for an item that is not on sale.
local function backInText(id: string, now: number): string
	local nextAt = ShopConfig.NextSale(id, now)
	if nextAt == nil then return 'NOT IN THE SHOP' end
	local days = math.max(1, math.ceil((nextAt - now) / DAY))
	return 'BACK IN ' .. days .. 'D'
end

local function historyWhat(e): string
	local id = tostring(e.id or '')
	if e.k == 'buy' then
		local item = CosmeticConfig.Get(id)
		return 'BOUGHT ' .. ((item and item.name) or id)
	elseif e.k == 'bundle' then
		local b = ShopConfig.GetBundle(id)
		return 'BOUGHT ' .. ((b and b.name) or id)
	elseif e.k == 'claim' then
		return (EconomyConfig.Claims[id] and EconomyConfig.Claims[id].label) or 'FREE GIFT'
	elseif e.k == 'robux' then
		local p = ShopConfig.GetProduct(id)
		return 'BOUGHT ' .. ((p and p.name) or 'ROYALE GEMS')
	elseif e.k == 'quest' then
		return 'QUEST REWARD'
	elseif e.k == 'level' then
		return 'LEVEL REWARD'
	elseif e.k == 'pass' then
		return 'BATTLE PASS'
	elseif e.k == 'tiers' then
		return 'BATTLE PASS TIERS'
	elseif e.k == 'chest' then
		return (id ~= '' and string.upper(id) .. ' CHEST') or 'CHEST'
	elseif e.k == 'achievement' then
		return 'ACHIEVEMENT'
	elseif e.k == 'owner' then
		return 'OWNER GRANT'
	end
	return string.upper(tostring(e.k or 'EVENT'))
end

-- Ownership of a game pass (state.passes[key]); the VIP fallback reads the older state.vip.
local function passOwned(st, key: string): boolean
	local p = st and type(st.passes) == 'table' and st.passes[key] or nil
	if type(p) == 'table' then return p.owned == true end
	return key == 'Vip' and st ~= nil and type(st.vip) == 'table' and st.vip.owned == true
end

-- state.products entry by key (limited, starter, pass, tiers), or nil.
local function productState(st, key: string)
	for _, p in ipairs(st and st.products or {}) do
		if p.key == key then return p end
	end
	return nil
end

-- Limited bundles on sale at `now` (ShopConfig.InWindow), in config order.
local function limitedList(now: number)
	local out = {}
	for _, p in ipairs(ShopConfig.Products) do
		if p.kind == 'limited' and ShopConfig.InWindow(p, now) then table.insert(out, p) end
	end
	return out
end

-- The limited bundle that holds an item, or nil.
local function limitedOf(itemId: string)
	for _, p in ipairs(ShopConfig.Products) do
		if p.kind == 'limited' and table.find(p.grant.items, itemId) then return p end
	end
	return nil
end

-- Seconds a limited bundle stays on sale (its window end on the shop clock).
local function leavesLeft(p, now: number): number
	local _, to = ShopConfig.Window(p)
	return math.max(0, (to or now) - now)
end

-- Gems and item count line of a limited bundle: only what the config gives.
local function limitedContents(p): string
	return string.format('%d COSMETICS + %s ROYALE GEMS', #p.grant.items, commas(p.grant.gems))
end

-- Perk lines come as "+25% ..." or plain text: never print "+ +".
local function perkText(perk: string): string
	if string.sub(perk, 1, 1) == '+' then return perk end
	return perk
end

---------------------------------------------------------------------------
-- Construction
---------------------------------------------------------------------------

function ShopScreen.new(parent, registry, options)
	local self = setmetatable({}, ShopScreen)
	options = options or {}
	self.Registry = registry or {}
	self.PhoneOverride = options.phone
	self.Active = false
	self.Tab = 'Today'
	self.Selected = nil
	self.Order = 0
	self.Ticks = {}
	self.DetailTicks = {}
	self.TickToken = 0
	self.Dialog = nil
	self.DialogBusy = false
	self.Conns = {}
	self.TabButtons = {}
	self.PriceButtons = {}
	self.DevConns = {}
	self.DevEvents = {}
	self.RobuxBtns = {} -- 'kind|key' -> { container, press } of the Robux buttons on screen (dev hook ShopRobux)
	self.OnOpenPass = nil -- set by LobbyScreen: opens the battle pass (TODAY teaser)
	self.Trove = Trove.new()
	self.ChipTrove = Trove.new()
	self.DetailTrove = Trove.new()
	self.BundleTrove = Trove.new()
	self.PreviewTrove = Trove.new()
	self.DialogTrove = Trove.new()
	self.Root = UIKit.Frame({ Name = 'ShopRoot', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 5, Parent = parent })
	self.Root.Visible = false
	self:_build()
	self:_wire()
	self:_devHook(nil)
	self:_layout()
	return self
end

function ShopScreen:_isPhone(): boolean
	if self.PhoneOverride ~= nil then return self.PhoneOverride == true end
	return UIKit.IsPhone()
end

function ShopScreen:_ctl()
	return self.Registry and self.Registry.ShopController or nil
end

function ShopScreen:_cc()
	return self.Registry and self.Registry.CosmeticController or nil
end

function ShopScreen:_state()
	local ctl = self:_ctl()
	if ctl == nil then return nil end
	return ctl:GetState()
end

function ShopScreen:_now(): number
	local ctl = self:_ctl()
	return ctl and ctl:Now() or 0
end

function ShopScreen:_balance(currency: string): number
	local st = self:_state()
	return (st and st.wallet and st.wallet[currency]) or 0
end

function ShopScreen:_order(): number
	self.Order += 1
	return self.Order
end

function ShopScreen:_statusText(): string
	local ctl = self:_ctl()
	if ctl == nil then return 'THE SHOP IS NOT AVAILABLE RIGHT NOW' end
	if ctl:GetStatus() == 'loading' then return 'LOADING THE SHOP...' end
	return ShopConfig.ReasonText[ctl:GetReason() or ''] or 'THE SHOP IS NOT AVAILABLE RIGHT NOW'
end

-- Scrolling list: vertical stack with padding (the card grids and text rows go inside).
function ShopScreen:_scroll(name: string, parent: GuiObject): ScrollingFrame
	local sf = Instance.new('ScrollingFrame')
	sf.Name = name
	sf.BackgroundTransparency = 1
	sf.BorderSizePixel = 0
	sf.ScrollBarThickness = 8
	sf.ScrollBarImageColor3 = Colors.BorderGold
	sf.CanvasSize = UDim2.new()
	sf.AutomaticCanvasSize = Enum.AutomaticSize.Y
	sf.ClipsDescendants = true
	sf.ZIndex = 6
	sf.Parent = parent
	local pad = Instance.new('UIPadding')
	pad.PaddingLeft = UDim.new(0, 8)
	pad.PaddingRight = UDim.new(0, 8)
	pad.PaddingTop = UDim.new(0, 8)
	pad.PaddingBottom = UDim.new(0, 12)
	pad.Parent = sf
	local list = Instance.new('UIListLayout')
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 10)
	list.Parent = sf
	return sf
end

-- Header chip (phone only): icon, value. Icons live in ChipTrove, so tab renders do not destroy them.
function ShopScreen:_chip(name: string, cur: string)
	local color = cur == 'Gems' and GEM_COLOR or Colors.Gold
	local box = UIKit.Frame({ Name = name, Color = Colors.InnerFill, ZIndex = 7, Parent = self.Header })
	UIKit.Stroke(box, color, 3)
	local icon = curIcon(box, cur, 48, self.ChipTrove)
	icon.AnchorPoint = Vector2.new(0, 0.5)
	icon.Position = UDim2.new(0, 8, 0.5, 0)
	local value = UIKit.TextLabel({
		Name = 'Value', Text = '--', TextColor = Colors.White, XAlign = Enum.TextXAlignment.Right, TextSize = 26,
		Size = UDim2.new(1, -70, 1, 0), Position = UDim2.fromOffset(64, 0), ZIndex = 8, Parent = box,
	})
	return box, value
end

function ShopScreen:_build()
	local root = self.Root

	self.Header = UIKit.Frame({ Name = 'Header', Color = Colors.PanelFill, ZIndex = 6, Parent = root })
	self.BackContainer, self.BackFace = UIKit.Button({
		Name = 'Back', Size = UDim2.fromOffset(140, 80), Text = 'BACK', TextSize = 26, Color = Colors.Blue, ZIndex = 7, Parent = self.Header,
	})
	self.Title = UIKit.TextLabel({
		Name = 'Title', Text = 'ITEM SHOP', TextColor = Colors.Gold, XAlign = Enum.TextXAlignment.Left, TextSize = 28,
		Size = UDim2.fromOffset(240, 52), ZIndex = 7, Parent = self.Header,
	})
	-- Countdown of the open tab: header on desktop, first row of the content on phone (see _layout).
	self.CountLabel = UIKit.TextLabel({
		Name = 'Countdown', Text = '', TextColor = Colors.Gold, XAlign = Enum.TextXAlignment.Left, TextSize = 20,
		Size = UDim2.fromOffset(300, 52), ZIndex = 7, Parent = self.Header,
	})
	self.Badge = UIKit.Frame({ Name = 'SaveBadge', Color = Colors.Grey, ZIndex = 7, Parent = self.Header })
	self.Badge.Visible = false
	self.BadgeText = UIKit.TextLabel({
		Name = 'Text', Text = '', TextColor = Colors.BorderDark, StrokeTransparency = 1, TextSize = 16,
		Size = UDim2.fromScale(1, 1), ZIndex = 8, Parent = self.Badge,
	})
	self.CoinChip, self.CoinText = self:_chip('CoinChip', 'Coins')
	self.GemChip, self.GemText = self:_chip('GemChip', 'Gems')

	-- Phone tab chips (horizontal scroll row under the header).
	self.TabHost = Instance.new('ScrollingFrame')
	self.TabHost.Name = 'TabHost'
	self.TabHost.BackgroundTransparency = 1
	self.TabHost.BorderSizePixel = 0
	self.TabHost.ScrollBarThickness = 6
	self.TabHost.ScrollBarImageColor3 = Colors.BorderGold
	self.TabHost.CanvasSize = UDim2.new()
	self.TabHost.ZIndex = 6
	self.TabHost.Parent = root
	self.TabList = Instance.new('UIListLayout')
	self.TabList.SortOrder = Enum.SortOrder.LayoutOrder
	self.TabList.Padding = UDim.new(0, 8)
	self.TabList.Parent = self.TabHost

	-- Desktop rail (the locker's category rail): a panel with vertical tab buttons.
	self.RailPanel, self.RailContent = UIKit.Panel({ Name = 'RailPanel', ZIndex = 4, Parent = root })
	self.RailList = Instance.new('UIListLayout')
	self.RailList.SortOrder = Enum.SortOrder.LayoutOrder
	self.RailList.Padding = UDim.new(0, 6)
	self.RailList.Parent = self.RailContent
	local railPad = Instance.new('UIPadding')
	railPad.PaddingTop = UDim.new(0, 8)
	railPad.PaddingLeft = UDim.new(0, 8)
	railPad.Parent = self.RailContent

	for i, tab in ipairs(TABS) do
		local container, face = UIKit.Button({
			Name = 'Tab_' .. tab.id, Size = UDim2.fromOffset(200, 38), Text = tab.label, TextSize = 16,
			Color = Colors.Purple, LayoutOrder = i, ZIndex = 7, Parent = self.RailContent,
		})
		local ready = UIKit.Frame({ Name = 'Ready', Size = UDim2.fromOffset(18, 18), Position = UDim2.new(1, -24, 0.5, -9), Color = Colors.Red, ZIndex = 9, Visible = false, Parent = container })
		local glyph = UIKit.TextLabel({ Name = 'Glyph', Text = '!', TextColor = Colors.White, TextSize = 14, Size = UDim2.fromScale(1, 1), ZIndex = 10, Parent = ready })
		UIKit.Stroke(ready, Colors.BorderDark, 2)
		table.insert(self.TabButtons, { id = tab.id, label = tab.label, container = container, face = face, ready = ready, glyph = glyph })
		table.insert(self.Conns, face.Activated:Connect(function() self:OpenTab(tab.id) end))
	end

	-- Content panel: the tab's cards, rows and tables.
	self.ContentPanel, self.ContentArea = UIKit.Panel({ Name = 'ContentPanel', ZIndex = 4, Parent = root })
	self.Scroll = self:_scroll('Scroll', self.ContentArea)

	-- Detail panel: stage (preview), info rows, fixed buy buttons.
	self.DetailPanel, self.DetailArea = UIKit.Panel({ Name = 'DetailPanel', ZIndex = 4, Parent = root })
	self.PreviewHost = UIKit.Frame({ Name = 'PreviewHost', Color = Colors.BorderDark, Transparency = 0.2, ZIndex = 7, Parent = self.DetailArea })
	self.PreviewHost.ClipsDescendants = true
	self.BundleHost = UIKit.Frame({ Name = 'BundleHost', Color = Colors.BorderDark, Transparency = 0.2, ZIndex = 7, Parent = self.DetailArea })
	self.BundleHost.ClipsDescendants = true
	self.BundleHost.Visible = false
	self.DetailScroll = self:_scroll('DetailScroll', self.DetailArea)
	self.DetailScroll.ScrollBarThickness = 6
	self.DetailScroll:FindFirstChildOfClass('UIListLayout').Padding = UDim.new(0, 8)
	self.ActionBar = UIKit.Frame({ Name = 'ActionBar', Transparency = 1, ZIndex = 7, Parent = self.DetailArea })
	local alist = Instance.new('UIListLayout')
	alist.SortOrder = Enum.SortOrder.LayoutOrder
	alist.Padding = UDim.new(0, 8)
	alist.Parent = self.ActionBar

	local lock = lockerLib()
	local cc = self:_cc()
	if lock and type(lock.NewPreview) == 'function' and cc then
		local ok, pv = pcall(lock.NewPreview, self.PreviewHost, cc)
		if ok and type(pv) == 'table' then self.Preview = pv end
	end

	-- Purchase confirmation (ARCHITECTURE 54: every coin or gem purchase asks first).
	self.Overlay = UIKit.Frame({ Name = 'Overlay', Color = Colors.Shadow, Transparency = 0.45, Size = UDim2.fromScale(1, 1), ZIndex = 40, Parent = root })
	self.Overlay.Active = true
	self.Overlay.Visible = false
	local dlg, content = UIKit.Panel({
		Name = 'Dialog', Size = UDim2.fromOffset(540, 430), AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5), ZIndex = 41, Parent = self.Overlay,
	})
	self.DialogRoot = dlg
	self.DialogContent = content
	self.DlgName = UIKit.TextLabel({
		Name = 'DlgName', Text = '', TextColor = Colors.Gold, TextSize = 24,
		Size = UDim2.fromOffset(500, 36), Position = UDim2.fromOffset(20, 14), ZIndex = 46, Parent = content,
	})
	self.DlgArt = UIKit.Frame({ Name = 'DlgArt', Size = UDim2.fromOffset(120, 120), Position = UDim2.fromOffset(210, 58), Color = Colors.InnerFill, ZIndex = 46, Parent = content })
	UIKit.Stroke(self.DlgArt, Colors.BorderDark, 3)
	self.BuyContainer, self.BuyFace = UIKit.Button({
		Name = 'Buy', Size = UDim2.fromOffset(220, 52), Position = UDim2.fromOffset(40, 330), Text = 'BUY',
		TextSize = 24, Color = Colors.Green, ZIndex = 46, Parent = content,
	})
	self.CancelContainer, self.CancelFace = UIKit.Button({
		Name = 'Cancel', Size = UDim2.fromOffset(220, 52), Position = UDim2.fromOffset(280, 330), Text = 'CANCEL',
		TextSize = 24, Color = Colors.Blue, ZIndex = 46, Parent = content,
	})
	self.EquipContainer, self.EquipFace = UIKit.Button({
		Name = 'Equip', Size = UDim2.fromOffset(220, 52), Position = UDim2.fromOffset(40, 330), Text = 'EQUIP NOW',
		TextSize = 24, Color = Colors.Purple, ZIndex = 46, Parent = content,
	})
	self.CloseContainer, self.CloseFace = UIKit.Button({
		Name = 'Close', Size = UDim2.fromOffset(220, 52), Position = UDim2.fromOffset(280, 330), Text = 'CLOSE',
		TextSize = 24, Color = Colors.Blue, ZIndex = 46, Parent = content,
	})
	self.EquipContainer.Visible = false
	self.CloseContainer.Visible = false
end

-- Gem pack delivered (server event via ShopController.GemsBought): burst at the gem chip (phone) or the shop.
function ShopScreen:_gemBurst()
	if self.Root == nil or not self.Active then return end
	local fx = pixelFxLib()
	local art = sprites('ShopArt')
	local spec = art and type(art.Fx) == 'table' and art.Fx.GemBurst or nil
	local target = (self.GemChip and self.GemChip.Visible) and self.GemChip or self.Root
	if fx and type(fx.Play) == 'function' and spec then
		pcall(fx.Play, target, spec, { pixel = 3, zIndex = 60 })
	end
end

function ShopScreen:_wire()
	local function on(conn)
		table.insert(self.Conns, conn)
	end
	on(self.Root:GetPropertyChangedSignal('AbsoluteSize'):Connect(function() self:_layout() end))
	on(self.BackFace.Activated:Connect(function() self:Back() end))
	local ctl = self:_ctl()
	if ctl and ctl.Changed then
		on(ctl.Changed:Connect(function() self:_onChanged() end))
	end
	if ctl and ctl.GemsBought then
		on(ctl.GemsBought:Connect(function() self:_gemBurst() end))
	end
	if ctl and ctl.ProductBought then
		on(ctl.ProductBought:Connect(function(payload) self:_productBought(payload) end))
	end
	on(self.BuyFace.Activated:Connect(function() self:_confirmBuy() end))
	on(self.CancelFace.Activated:Connect(function() self:_closeDialog() end))
	on(self.EquipFace.Activated:Connect(function() self:_equipNow() end))
	on(self.CloseFace.Activated:Connect(function() self:_closeDialog() end))
end

---------------------------------------------------------------------------
-- Layout (logical px; desktop 1280x720 or the real host size, phone 1364x589)
---------------------------------------------------------------------------

function ShopScreen:_layout()
	if self.Root == nil then return end
	TEXT_SCALE = UIKit.ScaleOf(self.Root)
	local phone = self:_isPhone()
	local ls = UIKit.LogicalSize(self.Root)
	local W = ls.X > 100 and ls.X or (phone and PHONE.W or DESKTOP.W)
	local H = ls.Y > 100 and ls.Y or (phone and PHONE.H or DESKTOP.H)
	local G = phone and PHONE_G or DESK_G
	local hasDetail = DETAIL_TABS[self.Tab] == true
	local key = string.format('%s%dx%dx%s', phone and 'P' or 'D', W, H, tostring(hasDetail))
	local changed = key ~= self.LayKey
	self.LayKey = key
	self.Phone = phone
	self.G = G
	self.W, self.H = W, H
	local detailW = hasDetail and G.detailW or 0

	if phone then
		self.Header.Size = UDim2.new(1, 0, 0, G.headerH)
		self.Header.Position = UDim2.fromOffset(0, 0)
		setBox(self.BackContainer, 8, 4, 140, 80)
		self.BackContainer.Visible = true
		self.Title.TextSize = G.title
		self.Title.Position = UDim2.fromOffset(160, 0)
		self.Title.Size = UDim2.fromOffset(220, G.headerH)
		self.CountLabel.Parent = self.ContentArea
		self.CountLabel.TextSize = G.small
		self.CountLabel.TextYAlignment = Enum.TextYAlignment.Center
		self.CountLabel.Position = UDim2.fromOffset(10, 4)
		self.CountLabel.Size = UDim2.new(1, -20, 0, 30)
		setBox(self.Badge, 420, 20, 320, 48)
		self.BadgeText.TextSize = G.primary
		setBox(self.GemChip, W - 258, 12, 250, 64)
		setBox(self.CoinChip, W - 516, 12, 250, 64)
		self.CoinChip.Visible = true
		self.GemChip.Visible = true
		self.TabHost.Visible = true
		self.TabHost.Position = UDim2.fromOffset(8, G.tabY)
		self.TabHost.Size = UDim2.fromOffset(W - 16, G.tabH)
		self.TabHost.ScrollingDirection = Enum.ScrollingDirection.X
		self.TabHost.AutomaticCanvasSize = Enum.AutomaticSize.X
		self.TabList.FillDirection = Enum.FillDirection.Horizontal
		for _, t in ipairs(self.TabButtons) do
			t.container.Parent = self.TabHost
			-- FREE is 40 px wider so its label clears the "!" marker (see _sizeReady).
			local extra = (t.id == 'Free') and 40 or 0
			setBox(t.container, 0, 0, math.ceil(measure(t.label, G.primary, 10000).X) + 40 + extra, G.tabBtnH)
			t.face.TextSize = G.primary
			t.face.TextScaled = false
		end
		for _, t in ipairs(self.TabButtons) do self:_sizeReady(t, true) end
		self.RailPanel.Visible = false
		self.ContentPanel.Position = UDim2.fromOffset(8, G.top)
		self.ContentPanel.Size = UDim2.fromOffset(W - 16 - (hasDetail and (detailW + 8) or 0), H - G.top - 8)
		local head = COUNT_TABS[self.Tab] and 40 or 0
		self.Scroll.Position = UDim2.fromOffset(0, head)
		self.Scroll.Size = UDim2.new(1, 0, 1, -head)
		self.DetailPanel.Position = UDim2.fromOffset(W - 8 - detailW, G.top)
		self.DetailPanel.Size = UDim2.fromOffset(detailW, H - G.top - 8)
		self.ContentW = W - 16 - (hasDetail and (detailW + 8) or 0)
		self.ContentH = H - G.top - 8
	else
		self.Header.Size = UDim2.new(1, 0, 0, G.headerH)
		self.Header.Position = UDim2.fromOffset(0, 0)
		self.BackContainer.Visible = false
		self.TabHost.Visible = false
		self.CoinChip.Visible = false
		self.GemChip.Visible = false
		self.Title.TextSize = G.title
		self.Title.Position = UDim2.fromOffset(12, 0)
		self.Title.Size = UDim2.fromOffset(240, G.headerH)
		self.CountLabel.Parent = self.Header
		self.CountLabel.TextSize = G.primary
		self.CountLabel.TextYAlignment = Enum.TextYAlignment.Center
		self.CountLabel.Position = UDim2.fromOffset(262, 0)
		self.CountLabel.Size = UDim2.fromOffset(math.max(200, W - 262 - 400), G.headerH)
		setBox(self.Badge, W - 392, 10, 380, 32)
		self.BadgeText.TextSize = 16
		self.RailPanel.Visible = true
		self.RailPanel.Position = UDim2.fromOffset(0, G.top)
		self.RailPanel.Size = UDim2.fromOffset(G.railW, H - G.top)
		self.RailList.FillDirection = Enum.FillDirection.Vertical
		for _, t in ipairs(self.TabButtons) do
			t.container.Parent = self.RailContent
			t.container.Size = UDim2.fromOffset(G.railW - 16, G.tabH)
			t.face.TextSize = 16
			t.face.TextScaled = false
		end
		for _, t in ipairs(self.TabButtons) do self:_sizeReady(t, false) end
		local contentX = G.railW + G.gap
		local cw = W - contentX - (hasDetail and (detailW + G.gap) or 0) - 8
		self.ContentPanel.Position = UDim2.fromOffset(contentX, G.top)
		self.ContentPanel.Size = UDim2.fromOffset(cw, H - G.top)
		self.Scroll.Position = UDim2.fromOffset(0, 0)
		self.Scroll.Size = UDim2.fromScale(1, 1)
		self.DetailPanel.Position = UDim2.fromOffset(W - detailW - 8, G.top)
		self.DetailPanel.Size = UDim2.fromOffset(detailW, H - G.top)
		self.ContentW = cw
		self.ContentH = H - G.top
	end
	self.DetailW = detailW
	self.DetailH = phone and (H - G.top - 8) or (H - G.top)
	self.DetailPanel.Visible = hasDetail
	self.ContentPanel.Visible = true
	-- Usable width of a scrolling list: panel inner width less the scrollbar (8) and the list padding (16).
	self.GridW = self.ContentW - 34
	self.Phone = phone

	self:_placeDetail(self.Selected and self.Selected.kind or nil)
	if changed and self.Active then self:Render() end
end

-- Detail panel geometry. kind = "bundle" stacks the bundle slots over the info rows; items show a square stage
-- (desktop, stacked) or a stage beside the text (phone).
function ShopScreen:_placeDetail(kind)
	local G = self.G or DESK_G
	if self.DetailW == nil or self.DetailW <= 0 then return end
	local inner = self.DetailW - 10
	local innerH = self.DetailH - 10
	local actionH = if self.Tab == 'Limited' then G.btnH else G.actionH -- limited items have one button (Robux), the others up to two
	local stageRect, infoRect
	if self.Phone then
		if kind == 'bundle' then
			stageRect = { 8, 8, inner - 16, 200 }
			infoRect = { 8, 216, inner - 16, innerH - 216 - actionH - 16 }
		else
			stageRect = { 8, 8, PHONE_G.artW, innerH - actionH - 16 }
			infoRect = { PHONE_G.artW + 16, 8, inner - PHONE_G.artW - 24, innerH - actionH - 16 }
		end
	else
		local sw = self.DetailW - 26
		local sh = (kind == 'bundle') and 170 or math.min(sw, innerH - actionH - 150)
		stageRect = { 8, 8, sw, sh }
		infoRect = { 8, 16 + sh, sw, innerH - (16 + sh) - actionH - 16 }
	end
	setBox(self.PreviewHost, stageRect[1], stageRect[2], stageRect[3], stageRect[4])
	setBox(self.BundleHost, stageRect[1], stageRect[2], stageRect[3], stageRect[4])
	setBox(self.DetailScroll, infoRect[1], infoRect[2], infoRect[3], infoRect[4])
	-- Phone bundle with no room under the stage: the panel keeps only the art and the buttons (no text rows).
	self.DetailScroll.Visible = not (self.Phone and kind == 'bundle' and infoRect[4] < 40)
	self.InfoW = infoRect[3] - 22
	self.ActionBar.Position = UDim2.fromOffset(8, innerH - actionH - 8)
	self.ActionBar.Size = UDim2.fromOffset(inner - 16, actionH)
end

function ShopScreen:_onChanged()
	if self.Root == nil then return end
	if self.Active then
		self:Render()
		-- Late data: the shop was open before its state arrived, so select the first entry now.
		if self.Selected == nil then self:_selectFirst() end
	else
		self:_renderHeader()
	end
end

---------------------------------------------------------------------------
-- Rendering: header, tabs, tab content, detail panel
---------------------------------------------------------------------------

function ShopScreen:Render()
	if self.Root == nil then return end
	self.Order = 0
	self.RobuxBtns = {}
	self:_renderHeader()
	self:_renderTabs()
	self:_renderTab()
	self:_renderDetail()
	UIKit.AssignSelectionImages(self.Root)
end

function ShopScreen:_renderHeader()
	local st = self:_state()
	self.CoinText.Text = st and commas(st.wallet and st.wallet.Coins) or '--'
	self.GemText.Text = st and commas(st.wallet and st.wallet.Gems) or '--'
	local mode = st and st.saveMode or nil
	local phone = self.Phone == true
	if mode == 'studio' then
		self.BadgeText.Text = phone and 'STUDIO - NOT SAVED' or 'STUDIO TEST - NOT SAVED'
		self.BadgeText.TextColor3 = Colors.BorderDark
		self.Badge.BackgroundColor3 = Colors.Orange
		self.Badge.Visible = true
	elseif mode == 'off' then
		self.BadgeText.Text = 'NOT SAVING THIS VISIT'
		self.BadgeText.TextColor3 = Colors.White
		self.Badge.BackgroundColor3 = Colors.Red
		self.Badge.Visible = true
	else
		self.Badge.Visible = false
	end
end

-- Claim ready (FREE carries a red "!"): any gift that can be claimed now.
function ShopScreen:_claimReady(): boolean
	local st = self:_state()
	if st == nil or type(st.claims) ~= 'table' then return false end
	for _, kind in ipairs({ 'Daily', 'Weekly', 'Welcome' }) do
		local c = st.claims[kind]
		if type(c) == 'table' and c.ready == true and c.claimed ~= true then return true end
	end
	return false
end

-- Rail or phone tab marker: the red square and its white "!" follow the layout (desktop 18 px / 14, phone 28 / 20).
function ShopScreen:_sizeReady(t, phone: boolean)
	local sz = phone and 28 or 18
	t.ready.Size = UDim2.fromOffset(sz, sz)
	t.ready.Position = UDim2.new(1, -(sz + 6), 0.5, -math.floor(sz / 2))
	t.glyph.TextSize = phone and 20 or 14
	-- Phone FREE: the label stops 36 px short of the right edge, clear of its marker.
	local pad = t.face:FindFirstChild('MarkerPad')
	if phone and t.id == 'Free' then
		if pad == nil then
			pad = Instance.new('UIPadding')
			pad.Name = 'MarkerPad'
			pad.Parent = t.face
		end
		pad.PaddingRight = UDim.new(0, 36)
	elseif pad then
		pad:Destroy()
	end
end

function ShopScreen:_renderTabs()
	for _, t in ipairs(self.TabButtons) do
		local on = (t.id == self.Tab)
		UIKit.SetButtonColor(t.container, on and Colors.Gold or Colors.Purple)
		t.face.TextColor3 = on and Colors.BorderDark or ((t.id == 'Limited') and Colors.Gold or Colors.White)
		t.face.TextStrokeTransparency = on and 1 or 0
		t.ready.Visible = (t.id == 'Free') and self:_claimReady()
	end
end

function ShopScreen:_renderTab()
	self.Trove:Clean()
	self.Ticks = {}
	self.CountLabel.Text = ''
	local st = self:_state()
	if st == nil then
		self:_message(self:_statusText())
		return
	end
	local render = self['_tab' .. self.Tab]
	if render then render(self, st) end
end

function ShopScreen:_message(text: string)
	local label = UIKit.TextLabel({
		Name = 'Message', Text = text, TextWrapped = true, TextColor = Colors.White, TextSize = self.G.primary,
		Size = UDim2.new(1, 0, 0, textH(text, self.G.primary, self.GridW)), LayoutOrder = self:_order(), ZIndex = 7, Parent = self.Scroll,
	})
	self.Trove:Add(label)
end

-- Countdown of the open tab, ticking once per second while visible.
function ShopScreen:_countdown(prefix: string, kind: string)
	local ctl = self:_ctl()
	local label = self.CountLabel
	local function text()
		return prefix .. fmt(ctl and ctl:SecondsLeft(kind) or 0)
	end
	label.Text = text()
	table.insert(self.Ticks, { obj = label, fn = text })
end

-- Section title (gold) across the list.
function ShopScreen:_section(text: string)
	local G = self.G
	local label = UIKit.TextLabel({
		Name = 'Section', Text = text, TextColor = Colors.Gold, XAlign = Enum.TextXAlignment.Left, TextSize = G.primary,
		Size = UDim2.new(1, 0, 0, G.sec), LayoutOrder = self:_order(), ZIndex = 7, Parent = self.Scroll,
	})
	self.Trove:Add(label)
end

function ShopScreen:_note(text: string)
	local G = self.G
	local label = UIKit.TextLabel({
		Name = 'Note', Text = text, TextWrapped = true, TextColor = Colors.White, XAlign = Enum.TextXAlignment.Left, TextSize = G.body,
		Size = UDim2.new(1, 0, 0, textH(text, G.body, self.GridW)), LayoutOrder = self:_order(), ZIndex = 7, Parent = self.Scroll,
	})
	self.Trove:Add(label)
end

-- Width of one column when cols cards share the list width.
function ShopScreen:_cellW(cols: number): number
	cols = math.max(1, cols)
	return math.floor((self.GridW - self.G.cardGap * (cols - 1)) / cols)
end

-- Grid of equal cards that share the list width: cols columns of cardH height.
function ShopScreen:_grid(cols: number, cardH: number): Frame
	local gap = self.G.cardGap
	cols = math.max(1, cols)
	local cw = self:_cellW(cols)
	local f = UIKit.Frame({ Name = 'Grid', Size = UDim2.new(1, 0, 0, 0), Transparency = 1, LayoutOrder = self:_order(), ZIndex = 7, Parent = self.Scroll })
	f.AutomaticSize = Enum.AutomaticSize.Y
	local g = Instance.new('UIGridLayout')
	g.CellSize = UDim2.fromOffset(cw, cardH)
	g.CellPadding = UDim2.fromOffset(gap, gap)
	g.FillDirection = Enum.FillDirection.Horizontal
	g.FillDirectionMaxCells = cols
	g.SortOrder = Enum.SortOrder.LayoutOrder
	g.Parent = f
	self.Trove:Add(f)
	return f
end

function ShopScreen:_hit(rf: GuiObject, onPress)
	local hit = Instance.new('TextButton')
	hit.Name = 'Hit'
	hit.BackgroundTransparency = 1
	hit.BorderSizePixel = 0
	hit.Text = ''
	hit.AutoButtonColor = false
	hit.Size = UDim2.fromScale(1, 1)
	hit.ZIndex = 12
	hit.Selectable = true
	hit.Parent = rf
	self.Trove:Add(hit)
	self.Trove:Add(hit.Activated:Connect(onPress))
end

function ShopScreen:_markSelected(rf: GuiObject, kind: string, id: string)
	if self.Selected and self.Selected.kind == kind and self.Selected.id == id then
		UIKit.Stroke(rf, Colors.Gold, 4)
	end
end

-- Price line: icon + number (never the word COINS or GEMS alone). centreW centres the line in that width.
function ShopScreen:_priceLine(parent: GuiObject, cur: string, amount: number, x: number, y: number, ts: number, z: number, centreW: number?, trove: any?): (Frame, number)
	-- Price line: icon + number (never the word COINS or GEMS alone). centreW centres the line in that width.
	-- trove (default self.Trove) cleans the row and its icon.
	local owner = trove or self.Trove
	local numText = commas(amount)
	local textW = math.ceil(measure(numText, ts, 10000).X) + 4
	local total = 32 + 8 + textW
	local left = x
	if centreW then left = math.floor((centreW - total) / 2) end
	local row = UIKit.Frame({ Name = 'Price_' .. cur, Size = UDim2.fromOffset(total, 32), Position = UDim2.fromOffset(left, y), Transparency = 1, ZIndex = z, Parent = parent })
	owner:Add(row)
	local icon = curIcon(row, cur, 32, owner, true)
	icon.AnchorPoint = Vector2.new(0, 0.5)
	icon.Position = UDim2.new(0, 0, 0.5, 0)
	UIKit.TextLabel({
		Name = 'Amount', Text = numText, TextColor = cur == 'Gems' and GEM_COLOR or Colors.Gold, XAlign = Enum.TextXAlignment.Left,
		TextSize = ts, Size = UDim2.new(0, textW, 1, 0), Position = UDim2.fromOffset(40, 0), ZIndex = z + 1, Parent = row,
	})
	return row, total
end

-- Plain pixel button with explicit geometry; the text fits its width (smaller size when needed, never an ellipsis).
function ShopScreen:_btn(parent: GuiObject, name: string, x: number, y: number, w: number, h: number, text: string, color: Color3, opts)
	opts = opts or {}
	local container, face = UIKit.Button({
		Name = name, Size = UDim2.fromOffset(w, h), Position = UDim2.fromOffset(x, y), Text = text, Color = color,
		Disabled = opts.disabled == true, ZIndex = opts.z or 8, Parent = parent,
	})
	face.TextScaled = false
	face.TextSize = fit(text, opts.ts or self.G.primary, 12, w - 20)
	local trove = opts.trove or self.Trove
	trove:Add(container)
	if opts.onPress and not opts.disabled then
		trove:Add(face.Activated:Connect(opts.onPress))
	end
	return container, face
end

-- One item card. Compact: art on top, name, two price lines. wide: art left, text right (FEATURED).
-- Width of one price line (icon + number), as _priceLine lays it out.
local function priceWidth(amount: number, ts: number): number
	return 32 + 8 + math.ceil(measure(commas(amount), ts, 10000).X) + 4
end

-- Compact cards: art height as a share of the card width (the same for every compact card).
local COMPACT_ART = 0.55

-- One item card. Compact: art on top, name, price row(s). wide: FEATURED card, art left and text right.
function ShopScreen:_itemCard(parent: GuiObject, item, cw: number, ch: number, st, now: number, wide: boolean?, nameHMin: number?)
	local G = self.G
	local ctl = self:_ctl()
	local style = CosmeticConfig.RarityStyle[item.rarity] or CosmeticConfig.RarityStyle.Common
	local rf = UIKit.RarityFrame({
		Name = 'Card_' .. item.id, Rarity = item.rarity, Size = UDim2.fromOffset(cw, ch), Label = true,
		LabelSize = G.small, StripHeight = G.strip, ZIndex = 3, LayoutOrder = self:_order(), Parent = parent,
	})
	self.Trove:Add(rf)
	local inner = rf:FindFirstChild('Inner')
	local owned = ctl ~= nil and ctl:IsOwned(item.id)
	local sec = saleSection(st, item.id)
	local shown = string.upper(item.name or item.id)
	local innerW = cw - 2 * ((style.border or 2) + 1)
	local artW, artH, artX, textX, textW
	if wide then
		artW = self.Phone and math.min(180, ch - G.strip - 16) or 220
		artH = ch - G.strip - 16
		artX = 8
		textX = artX + artW + 20
		textW = innerW - textX - 10
	else
		artH = math.floor(cw * COMPACT_ART)
		artW = innerW - 16
		artX = math.floor((innerW - artW) / 2)
		textX = 8
		textW = innerW - 16
	end
	local artBox = UIKit.Frame({ Name = 'Art', Size = UDim2.fromOffset(artW, artH), Position = UDim2.fromOffset(artX, 8), Transparency = 1, ZIndex = 8, Parent = inner })
	artBox.ClipsDescendants = true
	mountArt(artBox, item, artW, artH)
	if owned then
		local tw = math.ceil(measure('OWNED', G.small, 10000).X) + 16
		if wide then
			-- Wide cards: the ribbon sits in the card's top right corner, not over the art.
			local rib = UIKit.Frame({ Name = 'Owned', Size = UDim2.fromOffset(tw, 26), Position = UDim2.new(1, -(tw + 6), 0, 6), Color = Colors.Green, ZIndex = 12, Parent = rf })
			UIKit.TextLabel({ Name = 'Text', Text = 'OWNED', TextColor = Colors.White, TextSize = G.small, Size = UDim2.fromScale(1, 1), ZIndex = 13, Parent = rib })
		else
			local rib = UIKit.Frame({ Name = 'Owned', Size = UDim2.fromOffset(tw, 26), Position = UDim2.fromOffset(artW - tw - 4, 4), Color = Colors.Green, ZIndex = 12, Parent = artBox })
			UIKit.TextLabel({ Name = 'Text', Text = 'OWNED', TextColor = Colors.White, TextSize = G.small, Size = UDim2.fromScale(1, 1), ZIndex = 13, Parent = rib })
		end
	end

	local y = wide and 8 or (8 + artH + 8)
	local nameSize = wide and (self.Phone and G.primary or 22) or G.small
	local nameH = textH(shown, nameSize, textW)
	if nameHMin and not wide then nameH = math.max(nameH, nameHMin) end
	UIKit.TextLabel({
		Name = 'Name', Text = shown, TextColor = Colors.White, TextWrapped = true, TextSize = nameSize,
		XAlign = wide and Enum.TextXAlignment.Left or Enum.TextXAlignment.Center,
		Size = UDim2.fromOffset(textW, nameH), Position = UDim2.fromOffset(textX, y), ZIndex = 9, Parent = inner,
	})
	y += nameH + 4
	if wide then
		UIKit.TextLabel({
			Name = 'Rarity', Text = (style.label or item.rarity) .. '  -  ' .. (CATEGORY_LABEL[item.category] or item.category),
			TextColor = style.color or Colors.White, XAlign = Enum.TextXAlignment.Left, TextSize = G.small,
			Size = UDim2.fromOffset(textW, 24), Position = UDim2.fromOffset(textX, y), ZIndex = 9, Parent = inner,
		})
		y += 30
		if item.desc and item.desc ~= '' then
			local dh = textH(item.desc, G.small, textW)
			UIKit.TextLabel({
				Name = 'Desc', Text = item.desc, TextColor = Colors.White, TextWrapped = true, TextSize = G.small,
				XAlign = Enum.TextXAlignment.Left, YAlign = Enum.TextYAlignment.Top,
				Size = UDim2.fromOffset(textW, dh), Position = UDim2.fromOffset(textX, y), ZIndex = 9, Parent = inner,
			})
			y += dh + 6
		end
	end

	-- Wide: one price row at the foot of the text column, level with the bottom of the art.
	local rowY = wide and (8 + artH - 32) or y
	if sec then
		local p = ShopConfig.PriceOf(item.id) or { Coins = 0, Gems = 0 }
		if wide then
			local _, tc = self:_priceLine(inner, 'Coins', p.Coins, textX, rowY, 20, 9)
			self:_priceLine(inner, 'Gems', p.Gems, textX + tc + 28, rowY, 20, 9)
		elseif priceWidth(p.Coins, G.small) + 12 + priceWidth(p.Gems, G.small) <= innerW - 16 then
			-- Both prices on one row, centred in the card.
			local tc = priceWidth(p.Coins, G.small)
			local left = math.floor((innerW - (tc + 12 + priceWidth(p.Gems, G.small))) / 2)
			self:_priceLine(inner, 'Coins', p.Coins, left, y, G.small, 9)
			self:_priceLine(inner, 'Gems', p.Gems, left + tc + 12, y, G.small, 9)
		else
			self:_priceLine(inner, 'Coins', p.Coins, 0, y, G.small, 9, innerW)
			self:_priceLine(inner, 'Gems', p.Gems, 0, y + 36, G.small, 9, innerW)
		end
	elseif owned then
		UIKit.TextLabel({
			Name = 'Owned', Text = 'OWNED', TextColor = Colors.Green, XAlign = wide and Enum.TextXAlignment.Left or Enum.TextXAlignment.Center,
			TextSize = G.small, Size = UDim2.fromOffset(textW, 26), Position = UDim2.fromOffset(textX, rowY), ZIndex = 9, Parent = inner,
		})
	else
		UIKit.TextLabel({
			Name = 'Back', Text = backInText(item.id, now), TextColor = Colors.White, XAlign = wide and Enum.TextXAlignment.Left or Enum.TextXAlignment.Center,
			TextSize = G.small, Size = UDim2.fromOffset(textW, 26), Position = UDim2.fromOffset(textX, rowY), ZIndex = 9, Parent = inner,
		})
	end
	self:_markSelected(rf, 'item', item.id)
	self:_hit(rf, function() self:SelectItem(item.id) end)
	return rf
end

-- Card height for compact item cards of a list: art (62 % of width), tallest name, two price lines, strip.
-- Compact card height for a list of cards, and the name height they all share (one name height per row).
-- Two price rows, or one when every item's prices fit on one row (then the card is shorter).
function ShopScreen:_compactH(items, cw: number): (number, number)
	local G = self.G
	local nameH = 0
	local oneRow = true
	for _, item in ipairs(items) do
		local style = CosmeticConfig.RarityStyle[item.rarity] or CosmeticConfig.RarityStyle.Common
		-- The card's name width (_itemCard): inner width less the 16 px text inset.
		local nameW = cw - 2 * ((style.border or 2) + 1) - 16
		nameH = math.max(nameH, textH(string.upper(item.name or item.id), G.small, nameW))
		local p = ShopConfig.PriceOf(item.id)
		if p and priceWidth(p.Coins, G.small) + 12 + priceWidth(p.Gems, G.small) > cw - 26 then oneRow = false end
	end
	local priceBlock = oneRow and 36 or 72
	return 8 + math.floor(cw * COMPACT_ART) + 8 + nameH + 4 + priceBlock + G.strip + 8, nameH
end

function ShopScreen:_itemGrid(ids, st, now: number, cols: number)
	local items = {}
	for _, id in ipairs(ids or {}) do
		local item = CosmeticConfig.Get(id)
		if item then table.insert(items, item) end
	end
	if #items == 0 then return end
	local cw = self:_cellW(cols)
	local ch, nameH = self:_compactH(items, cw)
	local grid = self:_grid(cols, ch)
	for _, item in ipairs(items) do
		self:_itemCard(grid, item, cw, ch, st, now, false, nameH)
	end
end

function ShopScreen:_featured(ids, st, now: number)
	local items = {}
	for _, id in ipairs(ids or {}) do
		local item = CosmeticConfig.Get(id)
		if item then table.insert(items, item) end
	end
	if #items == 0 then
		self:_note('NOTHING IN THIS SECTION YET')
		return
	end
	local cols = self.Phone and 1 or 2
	local cw = self:_cellW(cols)
	local grid = self:_grid(cols, self.G.featH)
	for _, item in ipairs(items) do
		self:_itemCard(grid, item, cw, self.G.featH, st, now, true)
	end
end

function ShopScreen:_tabToday(st)
	self:_countdown('NEW ITEMS IN ', 'daily')
	local now = self:_now()
	self:_section('FEATURED')
	self:_featured(st.featured, st, now)
	self:_section('DAILY')
	if #(st.daily or {}) == 0 then
		self:_note('NOTHING IN THIS SECTION YET')
		return
	end
	local cols = self.Phone and 3 or (self.GridW >= 900 and 6 or 3)
	self:_itemGrid(st.daily, st, now, cols)
	self:_passTeaser()
end

-- Bundle body rows: text rows and price lines, shared by the card and the detail panel.
-- Bundle rows. mode 'card': name, kind and rarity, description, both price rows (label and prices on one row each), owned note.
-- mode 'detail': no description on desktop (it is on the card); BOUGHT ONE BY ONE and BUNDLE PRICE each with its price row.
function ShopScreen:_bundleRows(bundle, st, w: number, mode: string)
	local ctl = self:_ctl()
	local G = self.G
	local style = CosmeticConfig.RarityStyle[bundle.rarity] or CosmeticConfig.RarityStyle.Common
	local card = mode == 'card'
	local rows = {}
	local function text(t: string, ts: number, color: Color3)
		table.insert(rows, { kind = 'text', text = t, ts = ts, color = color, h = textH(t, ts, w) })
	end
	local function priceRows(label: string, list, ts: number)
		if card then
			table.insert(rows, { kind = 'pair', label = label, prices = list, ts = ts, h = G.priceH })
		else
			text(label, G.body, Colors.Gold)
			table.insert(rows, { kind = 'pair', prices = list, ts = ts, h = G.priceH })
		end
	end
	text(string.upper(bundle.name), G.primary, Colors.Gold)
	text(string.upper((bundle.kind or '') .. '  -  ' .. (style.label or bundle.rarity)), G.body, style.color or Colors.White)
	if card and bundle.desc and bundle.desc ~= '' then
		text(bundle.desc, G.body, Colors.White)
	end
	local owned, ownedCount = {}, 0
	for _, id in ipairs(bundle.items) do
		if ctl ~= nil and ctl:IsOwned(id) then
			owned[id] = true
			ownedCount += 1
		end
	end
	local quote = ShopConfig.BundleQuote(bundle.id, owned)
	if quote == nil or quote.price == nil then
		text('YOU OWN ALL OF THIS BUNDLE', G.body, Colors.Green)
		return rows
	end
	priceRows('BOUGHT ONE BY ONE', { { cur = 'Coins', amount = quote.full.Coins }, { cur = 'Gems', amount = quote.full.Gems } }, 20)
	priceRows('BUNDLE PRICE', { { cur = 'Coins', amount = quote.price.Coins }, { cur = 'Gems', amount = quote.price.Gems } }, 22)
	if ownedCount > 0 then
		text('ONLY THE ITEMS YOU DO NOT OWN ARE COUNTED', G.body, Colors.White)
	end
	return rows
end

-- Rows of text / price lines inside a parent with a list layout.
-- Text rows and price rows inside parent (a list layout). Every label and price line goes into trove (default self.Trove).
function ShopScreen:_rowsInto(parent: GuiObject, rows, w: number, trove: any?)
	local tr = trove or self.Trove
	local G = self.G
	for i, row in ipairs(rows) do
		if row.kind == 'text' then
			local label = UIKit.TextLabel({
				Name = 'Line' .. i, Text = row.text, TextColor = row.color, TextWrapped = true, TextSize = row.ts,
				XAlign = Enum.TextXAlignment.Left, Size = UDim2.new(1, 0, 0, row.h), LayoutOrder = self:_order(), ZIndex = 9, Parent = parent,
			})
			tr:Add(label)
		else
			local line = UIKit.Frame({ Name = 'PriceRow' .. i, Size = UDim2.new(1, 0, 0, row.h), Transparency = 1, LayoutOrder = self:_order(), ZIndex = 9, Parent = parent })
			tr:Add(line)
			local x = 0
			if row.label then
				local lw = math.ceil(measure(row.label, G.body, 10000).X) + 8
				local lab = UIKit.TextLabel({
					Name = 'PairLabel', Text = row.label, TextColor = Colors.Gold, XAlign = Enum.TextXAlignment.Left, TextSize = G.body,
					Size = UDim2.fromOffset(lw, row.h), ZIndex = 9, Parent = line,
				})
				tr:Add(lab)
				x = lw + 12
			end
			for _, p in ipairs(row.prices) do
				local _, total = self:_priceLine(line, p.cur, p.amount, x, 0, row.ts, 9, nil, tr)
				x += total + 16
			end
		end
	end
end

function ShopScreen:_rowsHeight(rows): number
	local h = 0
	for _, row in ipairs(rows) do h += row.h + 4 end
	return h
end

function ShopScreen:_tabBundles(st)
	self:_countdown('NEW BUNDLES IN ', 'weekly')
	local list = {}
	for _, bid in ipairs(st.bundles or {}) do
		local b = ShopConfig.GetBundle(bid)
		if b then table.insert(list, b) end
	end
	if #list == 0 then
		self:_note('NO BUNDLES THIS WEEK')
		return
	end
	local cols = self.Phone and 1 or 2
	local cw = self:_cellW(cols)
	-- Desktop: art cells 190 high, so the two cards use the panel's height.
	local artH = self.Phone and 120 or 190
	local maxH = 0
	local rowsList = {}
	for i, b in ipairs(list) do
		local rows = self:_bundleRows(b, st, cw - 24, 'card')
		rowsList[i] = rows
		local nameH = 0
		local slotW = math.floor((cw - 16 - 12) / math.max(1, #b.items))
		for _, id in ipairs(b.items) do
			local item = CosmeticConfig.Get(id)
			if item then nameH = math.max(nameH, textH(string.upper(item.name), self.G.small, slotW - 8)) end
		end
		local total = 8 + artH + 4 + nameH + 10 + self:_rowsHeight(rows) + 8 + self.G.strip + 8
		maxH = math.max(maxH, total)
	end
	local grid = self:_grid(cols, maxH)
	for i, b in ipairs(list) do
		self:_bundleCard(grid, b, cw, maxH, rowsList[i], artH)
	end
end

function ShopScreen:_bundleCard(parent: GuiObject, bundle, cw: number, ch: number, rows, artH: number)
	local G = self.G
	local rf = UIKit.RarityFrame({
		Name = 'Bundle_' .. bundle.id, Rarity = bundle.rarity, Size = UDim2.fromOffset(cw, ch), Label = true,
		LabelSize = G.small, StripHeight = G.strip, ZIndex = 3, LayoutOrder = self:_order(), Parent = parent,
	})
	self.Trove:Add(rf)
	local inner = rf:FindFirstChild('Inner')
	local ctl = self:_ctl()
	local count = math.max(1, #bundle.items)
	local slotW = math.floor((cw - 16 - 6 * (count - 1)) / count)
	local nameH = 0
	for i, id in ipairs(bundle.items) do
		local item = CosmeticConfig.Get(id)
		local x = 8 + (i - 1) * (slotW + 6)
		if item then nameH = math.max(nameH, textH(string.upper(item.name), G.small, slotW - 4)) end
		local slot = UIKit.Frame({ Name = 'Art' .. i, Size = UDim2.fromOffset(slotW, artH), Position = UDim2.fromOffset(x, 8), Color = Colors.InnerFill, ZIndex = 8, Parent = inner })
		slot.ClipsDescendants = true
		if item then
			mountArt(slot, item, slotW - 10, artH - 10)
		end
		if ctl and ctl:IsOwned(id) then
			local tag = UIKit.Frame({ Name = 'Owned' .. i, Size = UDim2.fromOffset(64, 20), Position = UDim2.fromOffset(x + slotW - 68, 4), Color = Colors.Green, ZIndex = 12, Parent = inner })
			UIKit.TextLabel({ Name = 'Text', Text = 'OWNED', TextColor = Colors.White, TextSize = 12, Size = UDim2.fromScale(1, 1), ZIndex = 13, Parent = tag })
		end
	end
	for i, id in ipairs(bundle.items) do
		local item = CosmeticConfig.Get(id)
		if item then
			UIKit.TextLabel({
				Name = 'SlotName' .. i, Text = string.upper(item.name), TextColor = Colors.White, TextWrapped = true, TextSize = G.small,
				Size = UDim2.fromOffset(slotW, nameH), Position = UDim2.fromOffset(8 + (i - 1) * (slotW + 6), 8 + artH + 4), ZIndex = 9, Parent = inner,
			})
		end
	end
	local bodyY = 8 + artH + 4 + nameH + 10
	local body = UIKit.Frame({ Name = 'Body', Size = UDim2.new(1, -16, 0, ch - bodyY - G.strip - 8), Position = UDim2.fromOffset(8, bodyY), Transparency = 1, ZIndex = 8, Parent = inner })
	local list = Instance.new('UIListLayout')
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 4)
	list.Parent = body
	self:_rowsInto(body, rows, cw - 24, self.Trove)
	self:_markSelected(rf, 'bundle', bundle.id)
	self:_hit(rf, function() self:SelectItem(bundle.id) end)
end

-- Collections: each group is a block (header, then its cards in rows). Blocks sit left to right on a shelf, 24 px
-- apart, while they fit; otherwise the next shelf starts. Phone keeps one group under the other.
function ShopScreen:_collectionBlocks(groups, cw: number, avail: number)
	local gap = self.G.cardGap
	local blocks = {}
	for _, g in ipairs(groups) do
		local ch, nh = self:_compactH(g.items, cw)
		local cols = math.max(1, math.min(#g.items, math.floor((avail + gap) / (cw + gap))))
		local rows = math.ceil(#g.items / cols)
		local w = cols * cw + (cols - 1) * gap
		local h = self.G.sec + rows * ch + math.max(0, rows - 1) * gap
		table.insert(blocks, { group = g, ch = ch, nh = nh, cols = cols, w = w, h = h })
	end
	local shelves = {}
	local shelf = nil
	for _, b in ipairs(blocks) do
		if shelf and shelf.w + 24 + b.w <= avail then
			shelf.w += 24 + b.w
			table.insert(shelf.blocks, b)
		else
			shelf = { w = b.w, blocks = { b } }
			table.insert(shelves, shelf)
		end
	end
	return shelves
end

-- The card width (150 to 190) that leaves the least empty width across the shelves; a tie takes the wider card.
function ShopScreen:_pickShelves(groups, avail: number)
	local best, bestWaste = nil, math.huge
	for cw = 190, 150, -1 do
		local shelves = self:_collectionBlocks(groups, cw, avail)
		local waste = 0
		for _, s in ipairs(shelves) do
			waste += avail - s.w
		end
		if waste < bestWaste then
			best, bestWaste = { cw = cw, shelves = shelves }, waste
		end
	end
	return best
end

function ShopScreen:_tabCollections(st)
	local ctl = self:_ctl()
	local now = self:_now()
	local G = self.G
	local groups = {}
	for _, group in ipairs(ShopConfig.Groups) do
		local items = {}
		for _, cat in ipairs(group.categories) do
			for _, item in ipairs(CosmeticConfig.ItemsIn(cat)) do
				if ShopConfig.PriceOf(item.id) ~= nil then table.insert(items, item) end
			end
		end
		local have = 0
		for _, item in ipairs(items) do
			if ctl and ctl:IsOwned(item.id) then have += 1 end
		end
		table.insert(groups, { label = group.label .. '   ' .. have .. ' / ' .. #items .. ' OWNED', items = items })
	end
	if self.Phone then
		for _, g in ipairs(groups) do
			self:_section(g.label)
			if #g.items > 0 then
				local cols = math.max(1, math.floor((self.GridW + G.cardGap) / (150 + G.cardGap)))
				local cw = self:_cellW(cols)
				local ch, nh = self:_compactH(g.items, cw)
				local grid = self:_grid(cols, ch)
				for _, item in ipairs(g.items) do
					self:_itemCard(grid, item, cw, ch, st, now, false, nh)
				end
			end
		end
		return
	end
	local pick = self:_pickShelves(groups, self.GridW)
	for _, shelf in ipairs(pick.shelves) do
		local shelfH = 0
		for _, b in ipairs(shelf.blocks) do
			shelfH = math.max(shelfH, b.h)
		end
		local frame = UIKit.Frame({ Name = 'Shelf', Size = UDim2.new(1, 0, 0, shelfH), Transparency = 1, LayoutOrder = self:_order(), ZIndex = 7, Parent = self.Scroll })
		self.Trove:Add(frame)
		local x = 0
		for _, b in ipairs(shelf.blocks) do
			local header = UIKit.TextLabel({
				Name = 'Section', Text = b.group.label, TextColor = Colors.Gold, XAlign = Enum.TextXAlignment.Left,
				TextSize = fit(b.group.label, G.primary, 12, b.w), Size = UDim2.fromOffset(b.w, G.sec), Position = UDim2.fromOffset(x, 0), ZIndex = 7, Parent = frame,
			})
			self.Trove:Add(header)
			for i, item in ipairs(b.group.items) do
				local rf = self:_itemCard(frame, item, pick.cw, b.ch, st, now, false, b.nh)
				local col = (i - 1) % b.cols
				local row = (i - 1) // b.cols
				rf.Position = UDim2.fromOffset(x + col * (pick.cw + G.cardGap), G.sec + row * (b.ch + G.cardGap))
			end
			x += b.w + 24
		end
	end
end

function ShopScreen:_tabSeason(st)
	local season = st.season or {}
	self:_countdown('SEASON ENDS IN ', 'season')
	self:_section(string.format('SEASON %d  -  %s', season.index or 1, season.name or ''))
	self:_itemGrid(st.seasonal, st, self:_now(), self.Phone and 2 or 4)
	self:_note('SEASON ITEMS CAN RETURN IN A LATER SEASON')
end

-- Robux button: live price from GetRobuxPrice; COMING SOON / PRICE UNAVAILABLE stay disabled and never prompt.
function ShopScreen:_robuxButton(parent: GuiObject, x: number, y: number, w: number, h: number, kind: string, key: string)
	local text, disabled = self:_robuxLabel(kind, key)
	local container, face = self:_btn(parent, 'Robux', x, y, w, h, text, Colors.Green, {
		disabled = disabled, onPress = function() self:_robuxPrompt(kind, key) end,
	})
	self.RobuxBtns[kind .. '|' .. key] = { container = container, press = function() self:_robuxPrompt(kind, key) end }
	return container, face
end

function ShopScreen:_tabGems(st)
	local G = self.G
	local ctl = self:_ctl()
	self:_section('ROYALE GEMS')
	local cols = 4
	local cw = self:_cellW(cols)
	local px = math.min(128, cw - 40)
	local nameH = 0
	for _, pack in ipairs(ShopConfig.Packs) do
		nameH = math.max(nameH, textH(string.upper(pack.name), G.small, cw - 20))
	end
	-- Value line under each pack, from the live prices only: "31% MORE GEMS PER ROBUX" against the smallest pack.
	-- Hidden for the smallest pack, when any price is missing, and below 1 %.
	local perRobux, allKnown = {}, true
	for _, pack in ipairs(ShopConfig.Packs) do
		local status, price = 'soon', nil
		if ctl then status, price = ctl:GetRobuxPrice('pack', pack.key) end
		if status == 'price' and type(price) == 'number' and price > 0 then
			perRobux[pack.key] = pack.gems / price
		else
			allKnown = false
		end
	end
	local smallest = nil
	for _, pack in ipairs(ShopConfig.Packs) do
		if smallest == nil or pack.gems < smallest.gems then smallest = pack end
	end
	local base = (smallest and perRobux[smallest.key]) or nil
	local ch = 8 + px + 10 + 40 + nameH + 2 + 22 + 6 + G.btnH + 14
	local grid = self:_grid(cols, ch)
	for _, pack in ipairs(ShopConfig.Packs) do
		local panel, content = UIKit.Panel({ Name = 'Pack_' .. pack.key, Size = UDim2.fromOffset(cw, ch), LayoutOrder = self:_order(), ZIndex = 3, Parent = grid })
		self.Trove:Add(panel)
		local icon = UIKit.Frame({ Name = 'IconArea', Size = UDim2.fromOffset(px, px), Position = UDim2.fromOffset(math.floor((cw - 10 - px) / 2), 8), Transparency = 1, ZIndex = 8, Parent = content })
		mountIcon(icon, pack.icon, px, 'G', GEM_COLOR, self.Trove)
		local y = 8 + px + 10
		self:_priceLine(content, 'Gems', pack.gems, 0, y, G.primary, 9, cw - 10)
		UIKit.TextLabel({
			Name = 'PackName', Text = string.upper(pack.name), TextColor = Colors.White, TextWrapped = true, TextSize = G.small,
			Size = UDim2.fromOffset(cw - 20, nameH), Position = UDim2.fromOffset(8, y + 40), ZIndex = 8, Parent = content,
		})
		if allKnown and base and pack.key ~= smallest.key then
			local pct = math.floor((perRobux[pack.key] / base - 1) * 100)
			if pct >= 1 then
				UIKit.TextLabel({
					Name = 'Value', Text = string.format('%d%% MORE GEMS PER ROBUX', pct), TextColor = Colors.Gold, TextSize = G.small,
					Size = UDim2.fromOffset(cw - 20, 22), Position = UDim2.fromOffset(8, y + 40 + nameH + 2), ZIndex = 8, Parent = content,
				})
			end
		end
		self:_robuxButton(content, 16, y + 40 + nameH + 30, cw - 10 - 32, G.btnH, 'pack', pack.key)
	end
	-- VIP and the other passes live on the PASSES tab.
	local holder = UIKit.Frame({ Name = 'SeePasses', Size = UDim2.new(1, 0, 0, G.btnH), Transparency = 1, LayoutOrder = self:_order(), ZIndex = 7, Parent = self.Scroll })
	self.Trove:Add(holder)
	self:_btn(holder, 'Passes', 0, 0, self.GridW - 10, G.btnH, 'ROYALE GEMS EVERY WEEK: SEE PASSES', Colors.Purple, {
		onPress = function() self:OpenTab('Passes') end,
	})
end

function ShopScreen:_claimCard(kind: string, st, cw: number, ch: number)
	local G = self.G
	local ctl = self:_ctl()
	local cfg = EconomyConfig.Claims[kind]
	local art = CLAIM_ART[kind]
	local owns = cfg.pass ~= nil and passOwned(st, cfg.pass)
	local amount = (owns and cfg.vipAmount) or cfg.amount
	local panel, content = UIKit.Panel({ Name = 'Claim_' .. kind, Size = UDim2.fromOffset(cw, ch), LayoutOrder = self:_order(), ZIndex = 3, Parent = self.Grid })
	self.Trove:Add(panel)
	local artPx = 120
	local icon = UIKit.Frame({ Name = 'IconArea', Size = UDim2.fromOffset(artPx, artPx), Position = UDim2.fromOffset(math.floor((cw - 10 - artPx) / 2), 10), Transparency = 1, ZIndex = 8, Parent = content })
	mountIcon(icon, art.key, artPx, art.letter, art.color, self.Trove)
	local y = 10 + artPx + 10
	UIKit.TextLabel({ Name = 'Title', Text = cfg.label, TextColor = Colors.White, TextSize = G.primary, Size = UDim2.fromOffset(cw - 20, 30), Position = UDim2.fromOffset(10, y), ZIndex = 8, Parent = content })
	y += 38
	self:_priceLine(content, cfg.currency, amount, 0, y, G.primary, 9, cw - 10)
	y += 34
	if cfg.pass then
		-- The pass that raises this gift, with its amount (EconomyConfig.Claims[kind].pass / vipAmount).
		local pass = ShopConfig.GetPass(cfg.pass)
		UIKit.TextLabel({
			Name = 'Pass', Text = ((pass and pass.name) or cfg.pass) .. ': ' .. commas(cfg.vipAmount), TextColor = Colors.White,
			TextSize = G.small, Size = UDim2.fromOffset(cw - 20, 22), Position = UDim2.fromOffset(10, y), ZIndex = 8, Parent = content,
		})
		y += 24
	end
	y += 10
	local claim = (st.claims and st.claims[kind]) or {}
	local bw = cw - 10 - 32
	if claim.claimed == true then
		self:_btn(content, 'Claimed', 16, y, bw, G.btnH, 'CLAIMED', Colors.Grey, { disabled = true })
	elseif claim.ready == true then
		self:_btn(content, 'Claim', 16, y, bw, G.btnH, 'CLAIM', Colors.Green, { onPress = function() self:_claim(kind) end })
	else
		local text = 'READY IN ' .. fmt(ctl and ctl:ClaimSecondsLeft(kind) or 0)
		local _, face = self:_btn(content, 'Wait', 16, y, bw, G.btnH, text, Colors.Grey, { disabled = true })
		table.insert(self.Ticks, {
			obj = face,
			fn = function() return 'READY IN ' .. fmt(ctl and ctl:ClaimSecondsLeft(kind) or 0) end,
		})
	end
end

function ShopScreen:_claim(kind: string)
	local ctl = self:_ctl()
	if ctl == nil or ctl:IsBusy() or EconomyConfig.Claims[kind] == nil then return end
	local st = self:_state()
	local claim = st and st.claims and st.claims[kind]
	if claim == nil or claim.ready ~= true or claim.claimed == true then return end
	task.spawn(function()
		local res = ctl:Claim(kind)
		if res and res.ok then
			toast(EconomyConfig.Claims[kind].label .. ' CLAIMED', 'good')
		elseif res and res.reason == 'BUSY' then
			-- a request is already running; nothing to show
		else
			toast(ShopConfig.ReasonText[(res and res.reason) or 'BAD_REQUEST'] or ShopConfig.ReasonText.BAD_REQUEST, 'bad')
		end
	end)
end

function ShopScreen:_tabFree(st)
	self:_section('FREE GIFTS')
	local cols = 3
	local cw = self:_cellW(cols)
	local ch = 10 + 120 + 10 + 38 + 44 + 24 + self.G.btnH + (self.Phone and 12 or 18)
	self.Grid = self:_grid(cols, ch)
	for _, kind in ipairs(EconomyConfig.ClaimOrder) do
		self:_claimCard(kind, st, cw, ch)
	end
end

-- One history row: date, what, signed amount with icon (green when plus), balance after with icon.
function ShopScreen:_historyRow(e, index: number)
	local G = self.G
	local a = tonumber(e.a) or 0
	local sign = (a > 0 and '+') or (a < 0 and '-') or ''
	local dateW = self.Phone and 170 or 150
	local amtW = self.Phone and 230 or 210
	local balW = self.Phone and 200 or 190
	local whatW = self.GridW - dateW - amtW - balW - 16
	local when = string.upper(os.date('!%d %b %H:%M', tonumber(e.t) or 0))
	local what = string.upper(historyWhat(e))
	local h = math.max(44, textH(what, G.body, whatW), textH(when, G.body, dateW))
	local row = UIKit.Frame({
		Name = 'Row' .. index, Size = UDim2.new(1, 0, 0, h), Color = index % 2 == 0 and Colors.InnerFill or Colors.PanelFill,
		LayoutOrder = self:_order(), ZIndex = 7, Parent = self.Scroll,
	})
	self.Trove:Add(row)
	local cur = e.c == 'Gems' and 'Gems' or 'Coins'
	UIKit.TextLabel({ Name = 'Date', Text = when, TextColor = Colors.White, XAlign = Enum.TextXAlignment.Left, TextSize = G.body, Size = UDim2.fromOffset(dateW, h), Position = UDim2.fromOffset(8, 0), ZIndex = 8, Parent = row })
	UIKit.TextLabel({ Name = 'What', Text = what, TextColor = Colors.White, TextWrapped = true, XAlign = Enum.TextXAlignment.Left, TextSize = G.body, Size = UDim2.fromOffset(whatW, h), Position = UDim2.fromOffset(dateW + 8, 0), ZIndex = 8, Parent = row })
	local ax = dateW + whatW + 16
	local icon = curIcon(row, cur, 32, self.Trove, true)
	icon.AnchorPoint = Vector2.new(0, 0.5)
	icon.Position = UDim2.new(0, ax, 0.5, 0)
	UIKit.TextLabel({
		Name = 'Amount', Text = sign .. commas(math.abs(a)), TextColor = (a > 0) and Colors.HealthGreen or Colors.White, XAlign = Enum.TextXAlignment.Left,
		TextSize = G.body, Size = UDim2.fromOffset(amtW - 40, h), Position = UDim2.fromOffset(ax + 40, 0), ZIndex = 8, Parent = row,
	})
	local bx = ax + amtW
	local bicon = curIcon(row, cur, 32, self.Trove, true)
	bicon.AnchorPoint = Vector2.new(0, 0.5)
	bicon.Position = UDim2.new(0, bx, 0.5, 0)
	UIKit.TextLabel({ Name = 'Balance', Text = commas(e.b), TextColor = Colors.White, XAlign = Enum.TextXAlignment.Left, TextSize = G.body, Size = UDim2.fromOffset(balW - 40, h), Position = UDim2.fromOffset(bx + 40, 0), ZIndex = 8, Parent = row })
end

-- Robux button state: text, disabled and the status from GetRobuxPrice (the same rules for every Robux button).
function ShopScreen:_robuxLabel(kind: string, key: string): (string, boolean, string)
	local ctl = self:_ctl()
	local status, price = 'loading', nil
	if ctl then status, price = ctl:GetRobuxPrice(kind, key) end
	if status == 'price' then return commas(price) .. ' ROBUX', false, status end
	if status == 'soon' then return 'COMING SOON', true, status end
	if status == 'failed' then return 'PRICE UNAVAILABLE', true, status end
	return 'LOADING...', true, status
end

-- Opens the Roblox prompt. A refusal says why (never a silent failure).
function ShopScreen:_robuxPrompt(kind: string, key: string)
	local c = self:_ctl()
	if c == nil then return end
	local res = c:PromptRobux(kind, key)
	if not (res and res.ok) then
		toast(ShopConfig.ReasonText[(res and res.reason) or 'PROMPT_FAILED'] or ShopConfig.ReasonText.PROMPT_FAILED, 'bad')
	end
end

-- Owned here: the shop's owned list, or the locker's (limited and pass items are not in the shop's owned list).
function ShopScreen:_owns(id: string): boolean
	local ctl = self:_ctl()
	if ctl and ctl:IsOwned(id) then return true end
	local cc = self:_cc()
	if cc and type(cc.IsOwned) == 'function' then
		local ok, res = pcall(cc.IsOwned, cc, id)
		return ok and res == true
	end
	return false
end

-- Green OWNED ribbon at (px, py) inside parent.
local function ownedRibbon(parent: GuiObject, px: number, py: number, w: number, ts: number)
	local rib = UIKit.Frame({ Name = 'Owned', Size = UDim2.fromOffset(w, 22), Position = UDim2.fromOffset(px, py), Color = Colors.Green, ZIndex = 12, Parent = parent })
	UIKit.TextLabel({ Name = 'Text', Text = 'OWNED', TextColor = Colors.White, TextSize = ts, Size = UDim2.fromScale(1, 1), ZIndex = 13, Parent = rib })
	return rib
end

-- Items of a pass (config ids that exist in the catalog).
local function passItems(pass): { any }
	local list = {}
	for _, id in ipairs(pass.items or {}) do
		local it = CosmeticConfig.Get(id)
		if it then table.insert(list, it) end
	end
	return list
end

-- LIMITED: height of one card at width cw. Rows: head, skin stage, 3 x 2 item cells, contents, description, countdown, button.
function ShopScreen:_limitedH(p, cw: number): number
	local G = self.G
	local head = self.Phone and 84 or 60
	local stageH = self.Phone and 150 or 128
	local cellH = self.Phone and 84 or 70
	local contentsH = math.max(24, textH(limitedContents(p), G.small, cw - 56))
	local descH = textH(p.desc or '', G.small, cw - 16)
	return head + 8 + stageH + 8 + 2 * cellH + 6 + 8 + contentsH + 6 + descH + 6 + 22 + 8 + G.btnH + 10
end

-- LIMITED: one bundle card. Coloured head (two solid colours), the skin animated through LockerScreen.NewPreview, the six
-- other items as art cells, the contents line with the gem icon, the description, the live countdown and one green Robux button.
function ShopScreen:_limitedCard(parent: GuiObject, p, cw: number, ch: number, st)
	local G = self.G
	local th = LIMITED_THEME[p.theme] or LIMITED_THEME.neon
	local items = {}
	for _, id in ipairs(p.grant.items) do
		local it = CosmeticConfig.Get(id)
		if it then table.insert(items, it) end
	end
	local skin = items[1]
	local head = self.Phone and 84 or 60
	local stageH = self.Phone and 150 or 128
	local cellH = self.Phone and 84 or 70
	local frame = UIKit.Frame({ Name = 'Limited_' .. p.key, Size = UDim2.fromOffset(cw, ch), Color = Colors.InnerFill, LayoutOrder = self:_order(), ZIndex = 3, Parent = parent })
	UIKit.Stroke(frame, th.accent, 4)
	self.Trove:Add(frame)

	local headF = UIKit.Frame({ Name = 'Head', Size = UDim2.new(1, 0, 0, head), Color = th.main, ZIndex = 5, Parent = frame })
	UIKit.Frame({ Name = 'Stripe', Size = UDim2.new(1, 0, 0, 6), Position = UDim2.new(0, 0, 1, -6), Color = th.accent, ZIndex = 6, Parent = headF })
	local nameText = string.upper(p.name)
	local nameSize = fit(nameText, G.primary, 12, cw - 16)
	UIKit.TextLabel({ Name = 'Name', Text = nameText, TextColor = Colors.White, XAlign = Enum.TextXAlignment.Left, TextSize = nameSize, Size = UDim2.new(1, -16, 0, nameSize + 6), Position = UDim2.fromOffset(8, 4), ZIndex = 6, Parent = headF })
	UIKit.TextLabel({ Name = 'Tag', Text = p.tag or 'LIMITED BUNDLE', TextColor = Colors.Gold, XAlign = Enum.TextXAlignment.Left, TextSize = G.small, Size = UDim2.new(1, -16, 0, 20), Position = UDim2.fromOffset(8, head - 28), ZIndex = 6, Parent = headF })

	-- Skin stage: the animated preview (same builders as the locker); a static card art if the preview is not there.
	local stageY = head + 8
	local stage = UIKit.Frame({ Name = 'Stage', Size = UDim2.fromOffset(cw - 16, stageH), Position = UDim2.fromOffset(8, stageY), Color = Colors.BorderDark, Transparency = 0.2, ZIndex = 5, Parent = frame })
	stage.ClipsDescendants = true
	local shown = false
	local lock = lockerLib()
	local cc = self:_cc()
	if skin and lock and type(lock.NewPreview) == 'function' and cc then
		local ok, pv = pcall(lock.NewPreview, stage, cc)
		if ok and type(pv) == 'table' then
			self.Trove:Add(function() pcall(pv.Destroy) end)
			local okShow, res = pcall(pv.Show, skin)
			shown = okShow and res == true
		end
	end
	if skin and not shown then mountArt(stage, skin, cw - 24, stageH - 8) end
	if skin and self:_owns(skin.id) then ownedRibbon(stage, cw - 16 - 76, 6, 70, 14) end
	if skin then self:_hit(stage, function() self:SelectItem(skin.id) end) end

	-- The six other items as art cells, 3 x 2.
	local cellW = math.floor((cw - 16 - 16) / 3)
	for i = 2, #items do
		local it = items[i]
		local k = i - 2
		local cell = UIKit.Frame({
			Name = 'Cell' .. i, Size = UDim2.fromOffset(cellW, cellH), Position = UDim2.fromOffset(8 + (k % 3) * (cellW + 8), stageY + stageH + 8 + (k // 3) * (cellH + 6)),
			Color = Colors.PanelFill, ZIndex = 6, Parent = frame,
		})
		cell.ClipsDescendants = true
		local style = CosmeticConfig.RarityStyle[it.rarity] or CosmeticConfig.RarityStyle.Common
		UIKit.Stroke(cell, style.color or Colors.White, 3)
		mountArt(cell, it, cellW - 4, cellH - 6) -- a blaster (39 px) needs 78 px for double size
		if self:_owns(it.id) then ownedRibbon(cell, cellW - 58, 3, 54, 12) end
		self:_markSelected(cell, 'item', it.id)
		self:_hit(cell, function() self:SelectItem(it.id) end)
	end

	-- Contents (only what the config gives), the description, the countdown, the button.
	local cy = stageY + stageH + 8 + 2 * cellH + 6 + 8
	local contentsText = limitedContents(p)
	local contentsH = math.max(24, textH(contentsText, G.small, cw - 56))
	local gemIcon = curIcon(frame, 'Gems', 24, self.Trove, true)
	gemIcon.AnchorPoint = Vector2.new(0, 0)
	gemIcon.Position = UDim2.fromOffset(8, cy)
	UIKit.TextLabel({
		Name = 'Contents', Text = contentsText, TextColor = Colors.White, TextWrapped = true, XAlign = Enum.TextXAlignment.Left,
		TextSize = G.small, Size = UDim2.fromOffset(cw - 56, contentsH), Position = UDim2.fromOffset(40, cy), ZIndex = 8, Parent = frame,
	})
	local dy = cy + contentsH + 6
	local descH = textH(p.desc or '', G.small, cw - 16)
	UIKit.TextLabel({
		Name = 'Desc', Text = p.desc or '', TextColor = Colors.White, TextWrapped = true, XAlign = Enum.TextXAlignment.Left,
		TextSize = G.small, Size = UDim2.fromOffset(cw - 16, descH), Position = UDim2.fromOffset(8, dy), ZIndex = 8, Parent = frame,
	})
	local leaves = UIKit.TextLabel({
		Name = 'Leaves', Text = '', TextColor = Colors.Gold, XAlign = Enum.TextXAlignment.Left, TextSize = G.small,
		Size = UDim2.fromOffset(cw - 16, 22), Position = UDim2.fromOffset(8, dy + descH + 6), ZIndex = 8, Parent = frame,
	})
	local function leavesText(): string
		return 'LEAVES IN ' .. fmt(leavesLeft(p, self:_now()))
	end
	leaves.Text = leavesText()
	table.insert(self.Ticks, { obj = leaves, fn = leavesText })

	local by = ch - 10 - G.btnH
	local ps = productState(st, p.key)
	if ps and ps.owned == true then
		local o = UIKit.TextLabel({ Name = 'Owned', Text = 'OWNED', TextColor = Colors.Green, TextSize = G.primary, Size = UDim2.fromOffset(cw - 16, G.btnH), Position = UDim2.fromOffset(8, by), ZIndex = 8, Parent = frame })
		self.Trove:Add(o)
	else
		self:_robuxButton(frame, 8, by, cw - 16, G.btnH, 'product', p.key)
	end
end

-- LIMITED tab: every bundle on sale now (ShopConfig.InWindow), then the STARTER PACK strip. Nothing on sale: a line, no invented text.
function ShopScreen:_tabLimited(st)
	local list = limitedList(self:_now())
	local cols = self.Phone and 1 or 3
	local cw = self:_cellW(cols)
	if #list == 0 then
		self:_note('NO LIMITED BUNDLES RIGHT NOW')
	else
		local ch = 0
		for _, p in ipairs(list) do ch = math.max(ch, self:_limitedH(p, cw)) end
		local grid = self:_grid(cols, ch)
		for _, p in ipairs(list) do self:_limitedCard(grid, p, cw, ch, st) end
	end
	local starter = ShopConfig.GetProduct('StarterPack')
	if starter then self:_starterStrip(starter, st) end
end

-- STARTER PACK: full-width strip (its items as art, the one-per-player tag, the contents line, one Robux button or OWNED).
function ShopScreen:_starterStrip(p, st)
	local G = self.G
	local btnW = 240
	local arts = {}
	for _, id in ipairs(p.grant.items) do
		local it = CosmeticConfig.Get(id)
		if it then table.insert(arts, it) end
	end
	local sq = 92 -- a large skin (44 px) at double size
	local textX = 10 + #arts * (sq + 8) + 8
	local textW = self.GridW - textX - btnW - 36
	local contentsText = limitedContents(p)
	local descH = textH(p.desc or '', G.small, textW)
	local contentsH = textH(contentsText, G.small, textW)
	local h = math.max(self.Phone and 140 or 112, 10 + G.primary + 6 + (G.small + 4) + descH + 6 + contentsH + 10)
	local panel, content = UIKit.Panel({ Name = 'Starter', Size = UDim2.fromOffset(self.GridW, h), LayoutOrder = self:_order(), ZIndex = 3, Parent = self.Scroll })
	self.Trove:Add(panel)
	local x = 10
	for _, it in ipairs(arts) do
		local cell = UIKit.Frame({ Name = 'Art', Size = UDim2.fromOffset(sq, sq), Position = UDim2.fromOffset(x, math.floor((h - 10 - sq) / 2)), Color = Colors.InnerFill, ZIndex = 8, Parent = content })
		cell.ClipsDescendants = true
		mountArt(cell, it, sq - 2, sq - 2)
		x += sq + 8
	end
	local y = 10
	UIKit.TextLabel({ Name = 'Title', Text = string.upper(p.name), TextColor = Colors.Gold, XAlign = Enum.TextXAlignment.Left, TextSize = G.primary, Size = UDim2.fromOffset(textW, G.primary + 6), Position = UDim2.fromOffset(textX, y), ZIndex = 8, Parent = content })
	y += G.primary + 6
	UIKit.TextLabel({ Name = 'Tag', Text = p.tag or '', TextColor = Colors.White, XAlign = Enum.TextXAlignment.Left, TextSize = G.small, Size = UDim2.fromOffset(textW, G.small + 4), Position = UDim2.fromOffset(textX, y), ZIndex = 8, Parent = content })
	y += G.small + 4
	UIKit.TextLabel({ Name = 'Desc', Text = p.desc or '', TextColor = Colors.White, TextWrapped = true, XAlign = Enum.TextXAlignment.Left, TextSize = G.small, Size = UDim2.fromOffset(textW, descH), Position = UDim2.fromOffset(textX, y), ZIndex = 8, Parent = content })
	y += descH + 6
	UIKit.TextLabel({ Name = 'Contents', Text = contentsText, TextColor = Colors.White, TextWrapped = true, XAlign = Enum.TextXAlignment.Left, TextSize = G.small, Size = UDim2.fromOffset(textW, contentsH), Position = UDim2.fromOffset(textX, y), ZIndex = 8, Parent = content })
	local bx = self.GridW - 10 - btnW - 16
	local by = math.floor((h - G.btnH) / 2)
	local ps = productState(st, p.key)
	if ps and ps.owned == true then
		UIKit.TextLabel({ Name = 'Owned', Text = 'OWNED', TextColor = Colors.Green, TextSize = G.primary, Size = UDim2.fromOffset(btnW, G.btnH), Position = UDim2.fromOffset(bx, by), ZIndex = 8, Parent = content })
	else
		self:_robuxButton(content, bx, by, btnW, G.btnH, 'product', p.key)
	end
end

-- Pass card height at width cw. wide = the price sits on the right; otherwise it sits under the perks.
function ShopScreen:_passH(pass, cw: number, wide: boolean): number
	local G = self.G
	local btnW = self.Phone and 240 or 230
	local textW = wide and (cw - 124 - btnW - 40) or (cw - 124 - 12)
	local h = 12 + textH(string.upper(pass.name), G.primary, textW) + 6
	for _, perk in ipairs(pass.perks) do
		h += math.max(textH(perk, G.body, textW - 28), 20) + 6
	end
	if #passItems(pass) > 0 then h += 4 + 96 + 10 end
	if wide then return math.max(h, 140) + 12 end
	return h + 10 + G.btnH + 12
end

-- PASSES: one pass card. Big icon, name, perks with green checks, the items it gives as art cells, the price (or OWNED).
function ShopScreen:_passCard(parent: GuiObject, pass, cw: number, ch: number, st, wide: boolean)
	local G = self.G
	local btnW = self.Phone and 240 or 230
	local col = PASS_COLOR[pass.color] or Colors.Purple
	local frame = UIKit.Frame({ Name = 'Pass_' .. pass.key, Size = UDim2.fromOffset(cw, ch), Color = Colors.InnerFill, LayoutOrder = self:_order(), ZIndex = 3, Parent = parent })
	UIKit.Stroke(frame, col, 4)
	self.Trove:Add(frame)
	local iconBox = mountIcon(frame, pass.icon, 96, string.sub(pass.name, 1, 1), col, self.Trove)
	iconBox.AnchorPoint = Vector2.new(0, 0)
	iconBox.Position = UDim2.fromOffset(12, 12)
	local tx = 124
	local textW = wide and (cw - tx - btnW - 40) or (cw - tx - 12)
	local nameText = string.upper(pass.name)
	local nameH = textH(nameText, G.primary, textW)
	UIKit.TextLabel({
		Name = 'Title', Text = nameText, TextColor = (pass.key == ShopConfig.Vip.key) and Colors.Gold or Colors.White, TextWrapped = true,
		XAlign = Enum.TextXAlignment.Left, TextSize = G.primary, Size = UDim2.fromOffset(textW, nameH), Position = UDim2.fromOffset(tx, 12), ZIndex = 8, Parent = frame,
	})
	local y = 12 + nameH + 6
	for i, perk in ipairs(pass.perks) do
		local h = textH(perk, G.body, textW - 28)
		local tick = mountIcon(frame, 'Check', 20, 'V', Colors.Green, self.Trove)
		tick.AnchorPoint = Vector2.new(0, 0)
		tick.Position = UDim2.fromOffset(tx, y + 2)
		UIKit.TextLabel({
			Name = 'Perk' .. i, Text = perk, TextColor = Colors.White, TextWrapped = true, XAlign = Enum.TextXAlignment.Left,
			TextSize = G.body, Size = UDim2.fromOffset(textW - 28, h), Position = UDim2.fromOffset(tx + 28, y), ZIndex = 8, Parent = frame,
		})
		y += math.max(h, 20) + 6
	end
	local items = passItems(pass)
	if #items > 0 then
		local cs = 96
		y += 4
		for i, it in ipairs(items) do
			local cell = UIKit.Frame({ Name = 'Item' .. i, Size = UDim2.fromOffset(cs, cs), Position = UDim2.fromOffset(tx + (i - 1) * (cs + 8), y), Color = Colors.PanelFill, ZIndex = 8, Parent = frame })
			cell.ClipsDescendants = true
			local style = CosmeticConfig.RarityStyle[it.rarity] or CosmeticConfig.RarityStyle.Common
			UIKit.Stroke(cell, style.color or Colors.White, 2)
			mountArt(cell, it, cs - 4, cs - 4)
			if self:_owns(it.id) then ownedRibbon(cell, cs - 50, 2, 46, 11) end
		end
		y += cs + 10
	end

	local bw, bx, by
	if wide then
		bw, bx, by = btnW, cw - btnW - 16, math.floor((ch - G.btnH) / 2)
	else
		bw, bx, by = cw - 24, 12, ch - 12 - G.btnH
	end
	if passOwned(st, pass.key) then
		local o = UIKit.TextLabel({ Name = 'Owned', Text = 'OWNED', TextColor = Colors.Green, TextSize = G.primary, Size = UDim2.fromOffset(bw, G.btnH), Position = UDim2.fromOffset(bx, by), ZIndex = 8, Parent = frame })
		self.Trove:Add(o)
	else
		local ps = st.passes and st.passes[pass.key] or nil
		if type(ps) == 'table' and ps.known == false then
			self:_btn(frame, 'Checking', bx, by, bw, G.btnH, 'CHECKING...', Colors.Grey, { disabled = true })
		else
			self:_robuxButton(frame, bx, by, bw, G.btnH, 'pass', pass.key)
		end
	end
end

-- PASSES tab: the VIP pass first and wider, then the other passes (two columns on desktop, one on phone).
function ShopScreen:_tabPasses(st)
	self:_note('PASSES ARE YOURS FOREVER. NONE OF THEM GIVES AN ADVANTAGE IN A MATCH.')
	local vip = ShopConfig.Vip
	local others = {}
	for _, pass in ipairs(ShopConfig.Passes) do
		if pass.key ~= vip.key then table.insert(others, pass) end
	end
	self:_passCard(self.Scroll, vip, self.GridW, self:_passH(vip, self.GridW, true), st, true)
	local cols = self.Phone and 1 or 2
	local cw = self:_cellW(cols)
	local wide = self.Phone == true
	for first = 1, #others, cols do -- one grid per row, so a row is only as high as its own cards
		local ch = 0
		for i = first, math.min(#others, first + cols - 1) do ch = math.max(ch, self:_passH(others[i], cw, wide)) end
		local grid = self:_grid(cols, ch)
		for i = first, math.min(#others, first + cols - 1) do self:_passCard(grid, others[i], cw, ch, st, wide) end
	end
end

-- Battle pass teaser at the end of TODAY: only when the progress state has a pass (nil or no ProgressController: nothing).
function ShopScreen:_passTeaser()
	local G = self.G
	local pc = self.Registry and self.Registry.ProgressController or nil
	local ps = nil
	if pc and type(pc.GetState) == 'function' then ps = pc:GetState() end
	local pass = type(ps) == 'table' and ps.pass or nil
	if type(pass) ~= 'table' then return end
	local season = type(ps.season) == 'table' and ps.season or {}
	local h = 96
	local panel, content = UIKit.Panel({ Name = 'PassTeaser', Size = UDim2.fromOffset(self.GridW, h), LayoutOrder = self:_order(), ZIndex = 3, Parent = self.Scroll })
	self.Trove:Add(panel)
	local badge = UIKit.Frame({ Name = 'Badge', Size = UDim2.fromOffset(72, 72), Position = UDim2.fromOffset(12, 12), Transparency = 1, ZIndex = 8, Parent = content })
	mountIcon(badge, 'PassBadge', 72, 'P', Colors.Gold, self.Trove, true)
	local textX = 12 + 72 + 16
	local btnW = self.Phone and 200 or 180
	local textW = self.GridW - textX - btnW - 32
	local title = string.upper((season.name or 'SEASON') .. ' BATTLE PASS')
	local titleSize = fit(title, G.primary, 12, textW)
	UIKit.TextLabel({ Name = 'Title', Text = title, TextColor = Colors.Gold, XAlign = Enum.TextXAlignment.Left, TextSize = titleSize, Size = UDim2.fromOffset(textW, titleSize + 6), Position = UDim2.fromOffset(textX, 16), ZIndex = 8, Parent = content })
	local tier = tonumber(pass.tier) or 0
	local total = tonumber(pass.total) or 100
	UIKit.TextLabel({ Name = 'Tier', Text = string.format('TIER %d / %d', tier, total), TextColor = Colors.White, XAlign = Enum.TextXAlignment.Left, TextSize = G.body, Size = UDim2.fromOffset(textW, 24), Position = UDim2.fromOffset(textX, 16 + titleSize + 14), ZIndex = 8, Parent = content })
	self:_btn(content, 'View', self.GridW - 10 - btnW - 16, math.floor((h - 10 - G.btnH) / 2), btnW, G.btnH, 'VIEW', Colors.Purple, {
		onPress = function() if self.OnOpenPass then self.OnOpenPass() end end,
	})
end

-- LIMITED detail panel: the animated skin (preview above), its bundle line, the countdown and the one Robux button.
function ShopScreen:_detailLimited(st, item, p)
	local G = self.G
	local style = CosmeticConfig.RarityStyle[item.rarity] or CosmeticConfig.RarityStyle.Common
	self:_dLine(string.upper(item.name), G.primary + 2, Colors.Gold)
	self:_dLine((style.label or item.rarity) .. '  -  ' .. (CATEGORY_LABEL[item.category] or item.category), G.body, style.color)
	if item.desc and item.desc ~= '' then self:_dLine(item.desc, G.body, Colors.White) end
	self:_dLine('PART OF THE ' .. string.upper(p.name) .. ' BUNDLE', G.body, Colors.Gold)
	local label = self:_dLine('LEAVES IN ' .. fmt(leavesLeft(p, self:_now())), G.body, Colors.Gold)
	table.insert(self.DetailTicks, {
		obj = label,
		fn = function() return 'LEAVES IN ' .. fmt(leavesLeft(p, self:_now())) end,
	})
	local text, disabled = self:_robuxLabel('product', p.key)
	local ps = productState(st, p.key)
	if ps and ps.owned == true then text, disabled = 'OWNED', true end
	local container
	container = self:_dButton(text, Colors.Green, function()
		if not self:_disabled(container) then self:_robuxPrompt('product', p.key) end
	end, disabled)
	self.RobuxBtns['product|' .. p.key] = { container = container, press = function() self:_robuxPrompt('product', p.key) end }
end

-- ProductBought (WalletEvent, after the save): the rewards panel when ProgressToasts is there, else a toast.
-- Pass tiers and the premium track have their own banners (ProgressEvent), so a product without items and gems shows nothing here.
function ShopScreen:_productBought(payload)
	if type(payload) ~= 'table' then return end
	local name = string.upper(tostring(payload.name or 'PURCHASE'))
	if payload.duplicate == true then
		-- The receipt gave the replacement instead (ShopConfig dupGems): say so.
		local gems = math.floor(tonumber(payload.gems) or 0)
		toast(name .. ' WAS YOURS ALREADY' .. (if gems > 0 then ': +' .. PageKit.Commas(gems) .. ' ROYALE GEMS INSTEAD' else ''), 'good')
		return
	end
	local pt = optional('ProgressToasts', function() return require(script.Parent.ProgressToasts) end)
	if pt and type(pt.ShowRewards) == 'function' then
		local rewards = {}
		for _, id in ipairs(payload.items or {}) do table.insert(rewards, { kind = 'item', id = id }) end
		if (tonumber(payload.gems) or 0) > 0 then table.insert(rewards, { kind = 'gems', amount = payload.gems }) end
		if pcall(pt.ShowRewards, pt, name, rewards) then return end
	end
	toast(name .. ' UNLOCKED', 'good')
end

function ShopScreen:_tabHistory(st)
	self:_section('HISTORY')
	local rows = st.history or {}
	if #rows == 0 then
		self:_note('NOTHING YET - CLAIM YOUR FREE GIFTS')
		return
	end
	for i, e in ipairs(rows) do
		self:_historyRow(e, i)
	end
end

---------------------------------------------------------------------------
-- Detail panel (right side; on phone the same panel, stage beside the text)
---------------------------------------------------------------------------

function ShopScreen:_renderDetail()
	self.DetailTrove:Clean()
	self.DetailTicks = {}
	self.PriceButtons = {}
	if not DETAIL_TABS[self.Tab] then
		self:_showPreview(nil)
		return
	end
	local st = self:_state()
	local kind = self.Selected and self.Selected.kind or nil
	self:_placeDetail(kind)
	if st == nil or self.Selected == nil then
		self:_showPreview(nil)
		self:_dLine(st == nil and self:_statusText() or 'PICK AN ITEM OR BUNDLE TO SEE IT HERE', self.G.body, Colors.White)
		return
	end
	if self.Selected.kind == 'bundle' then
		local b = ShopConfig.GetBundle(self.Selected.id)
		if b then self:_detailBundle(st, b) end
	else
		local item = CosmeticConfig.Get(self.Selected.id)
		if item then self:_detailItem(st, item) end
	end
end

function ShopScreen:_dLine(text: string, ts: number, color: Color3?): TextLabel
	local label = UIKit.TextLabel({
		Name = 'Line', Text = text, TextColor = color or Colors.White, TextWrapped = true, TextSize = ts or self.G.body,
		XAlign = Enum.TextXAlignment.Left, Size = UDim2.new(1, 0, 0, textH(text, ts or self.G.body, self.InfoW or 200)),
		LayoutOrder = self:_order(), ZIndex = 7, Parent = self.DetailScroll,
	})
	self.DetailTrove:Add(label)
	return label
end

function ShopScreen:_dButton(text: string, color: Color3, onPress, disabled: boolean?): (Frame, TextButton)
	local container, face = UIKit.Button({
		Name = 'Action', Size = UDim2.new(1, 0, 0, self.G.btnH), Text = text, Color = color, Disabled = disabled == true,
		LayoutOrder = self:_order(), ZIndex = 8, Parent = self.ActionBar,
	})
	face.TextScaled = false
	face.TextSize = fit(text, self.G.primary, 12, self.ActionBar.Size.X.Offset - 20)
	self.DetailTrove:Add(container)
	if onPress then
		self.DetailTrove:Add(face.Activated:Connect(onPress))
	end
	return container, face
end

function ShopScreen:_disabled(container: GuiObject): boolean
	return container:GetAttribute('Disabled') == true
end

-- The one path from a price button (or the ShopBuy dev event) to the confirm dialog.
function ShopScreen:_pressPrice(kind: string, id: string, cur: string, price: number)
	local balance = self:_balance(cur)
	if balance < price then return end
	self:_openDialog(kind, id, cur, price)
end

-- Coins and gems buttons in the fixed action bar: icon + number; short of the price: grey 'NEED n MORE'.
function ShopScreen:_priceButtons(st, kind: string, id: string, prices)
	for _, cur in ipairs({ 'Coins', 'Gems' }) do
		local price = prices[cur]
		local balance = (st.wallet and st.wallet[cur]) or 0
		local short = balance < price
		local color = (cur == 'Gems') and Colors.Blue or Colors.Gold
		local text = short and ('NEED ' .. commas(price - balance) .. ' MORE') or commas(price)
		local container, face = UIKit.Button({
			Name = 'Price_' .. cur, Size = UDim2.new(1, 0, 0, self.G.btnH), Text = '', Color = color, Disabled = short,
			LayoutOrder = self:_order(), ZIndex = 8, Parent = self.ActionBar,
		})
		self.DetailTrove:Add(container)
		local press = function() self:_pressPrice(kind, id, cur, price) end
		self.PriceButtons[cur] = { container = container, press = press }
		local w = self.ActionBar.Size.X.Offset
		if short then
			face.TextScaled = false
			face.TextSize = fit(text, self.G.primary, 12, w - 20)
			face.Text = text
			face.TextColor3 = Colors.White
		else
			local icon = curIcon(face, cur, 32, self.DetailTrove, true)
			icon.AnchorPoint = Vector2.new(0, 0.5)
			icon.Position = UDim2.new(0, 14, 0.5, 0)
			UIKit.TextLabel({
				Name = 'Amount', Text = text, TextColor = (cur == 'Gems') and Colors.White or Colors.BorderDark, StrokeTransparency = (cur == 'Gems') and 0 or 1,
				XAlign = Enum.TextXAlignment.Left, TextSize = fit(text, self.G.primary, 12, w - 80),
				Size = UDim2.new(1, -64, 1, 0), Position = UDim2.fromOffset(60, 0), ZIndex = 9, Parent = face,
			})
		end
		self.DetailTrove:Add(face.Activated:Connect(function()
			if not self:_disabled(container) then press() end
		end))
	end
end

function ShopScreen:_showPreview(item)
	self.BundleTrove:Clean()
	self.BundleHost.Visible = false
	self.PreviewHost.Visible = item ~= nil
	if item == nil then
		if self.Preview then pcall(self.Preview.Clear) end
		self.PreviewTrove:Clean()
		return
	end
	if self.Preview then
		local ok = pcall(self.Preview.Show, item)
		if ok then return end
	end
	self.PreviewTrove:Clean()
	local box = UIKit.Frame({ Name = 'Fallback', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 8, Parent = self.PreviewHost })
	self.PreviewTrove:Add(box)
	mountArt(box, item, self.PreviewHost.Size.X.Offset - 16, self.PreviewHost.Size.Y.Offset - 16)
end

-- Bundle stage: every item large, each with its name under it and an OWNED tag where owned.
function ShopScreen:_showBundleArt(bundle)
	self.PreviewTrove:Clean()
	self.PreviewHost.Visible = false
	self.BundleHost.Visible = true
	self.BundleTrove:Clean()
	local W = self.BundleHost.Size.X.Offset
	local H = self.BundleHost.Size.Y.Offset
	local count = math.max(1, #bundle.items)
	local slotW = math.floor((W - 16 - 8 * (count - 1)) / count)
	local nameH = 36
	local artH = H - nameH - 16
	local ctl = self:_ctl()
	for i, id in ipairs(bundle.items) do
		local item = CosmeticConfig.Get(id)
		if item then
			local x = 8 + (i - 1) * (slotW + 8)
			local slot = UIKit.Frame({ Name = 'Slot' .. i, Size = UDim2.fromOffset(slotW, artH), Position = UDim2.fromOffset(x, 8), Color = Colors.InnerFill, ZIndex = 8, Parent = self.BundleHost })
			slot.ClipsDescendants = true
			self.BundleTrove:Add(slot)
			mountArt(slot, item, slotW - 10, artH - 10)
			local nameLabel = UIKit.TextLabel({
				Name = 'SlotName' .. i, Text = string.upper(item.name), TextColor = Colors.White, TextWrapped = true, TextSize = self.G.small,
				Size = UDim2.fromOffset(slotW, nameH), Position = UDim2.fromOffset(x, artH + 14), ZIndex = 8, Parent = self.BundleHost,
			})
			self.BundleTrove:Add(nameLabel)
			if ctl and ctl:IsOwned(id) then
				local tag = UIKit.Frame({ Name = 'Owned' .. i, Size = UDim2.fromOffset(70, 22), Position = UDim2.fromOffset(x + slotW - 76, 12), Color = Colors.Green, ZIndex = 12, Parent = self.BundleHost })
				self.BundleTrove:Add(tag)
				UIKit.TextLabel({ Name = 'Text', Text = 'OWNED', TextColor = Colors.White, TextSize = 14, Size = UDim2.fromScale(1, 1), ZIndex = 13, Parent = tag })
			end
		end
	end
end

function ShopScreen:_detailItem(st, item)
	self:_showPreview(item)
	local lim = limitedOf(item.id)
	if lim and ShopConfig.InWindow(lim, self:_now()) then
		self:_detailLimited(st, item, lim)
		return
	end
	local ctl = self:_ctl()
	local style = CosmeticConfig.RarityStyle[item.rarity] or CosmeticConfig.RarityStyle.Common
	self:_dLine(string.upper(item.name), self.G.primary + 2, Colors.Gold)
	self:_dLine((style.label or item.rarity) .. '  -  ' .. (CATEGORY_LABEL[item.category] or item.category), self.G.body, style.color)
	if item.desc and item.desc ~= '' then self:_dLine(item.desc, self.G.body, Colors.White) end
	if ctl and ctl:IsOwned(item.id) then
		self:_dLine('YOU OWN THIS', self.G.body, Colors.Green)
		self:_dButton('VIEW IN LOCKER', Colors.Purple, function()
			if self.OnViewLocker then self.OnViewLocker(item.id) end
		end)
		return
	end
	local sec = saleSection(st, item.id)
	if sec == nil then
		self:_dButton(backInText(item.id, self:_now()), Colors.Grey, nil, true)
		return
	end
	local kind = (sec == 'season') and 'season' or 'daily'
	local label = self:_dLine((UIKit.IsPhone() and 'LEAVES IN ' or 'LEAVES THE SHOP IN ') .. fmt(ctl:SecondsLeft(kind)), self.G.body, Colors.Gold)
	table.insert(self.DetailTicks, {
		obj = label,
		fn = function() return (UIKit.IsPhone() and 'LEAVES IN ' or 'LEAVES THE SHOP IN ') .. fmt(ctl:SecondsLeft(kind)) end,
	})
	local price = ShopConfig.PriceOf(item.id)
	if price then self:_priceButtons(st, 'item', item.id, price) end
end

function ShopScreen:_detailBundle(st, b)
	self:_showBundleArt(b)
	local ctl = self:_ctl()
	self:_rowsInto(self.DetailScroll, self:_bundleRows(b, st, self.InfoW, 'detail'), self.InfoW, self.DetailTrove)
	if table.find(st.bundles or {}, b.id) == nil then
		self:_dButton(backInText(b.id, self:_now()), Colors.Grey, nil, true)
		return
	end
	local label = self:_dLine((UIKit.IsPhone() and 'LEAVES IN ' or 'LEAVES THE SHOP IN ') .. fmt(ctl:SecondsLeft('weekly')), self.G.body, Colors.Gold)
	table.insert(self.DetailTicks, {
		obj = label,
		fn = function() return (UIKit.IsPhone() and 'LEAVES IN ' or 'LEAVES THE SHOP IN ') .. fmt(ctl:SecondsLeft('weekly')) end,
	})
	local owned = {}
	for _, id in ipairs(b.items) do
		if ctl:IsOwned(id) then owned[id] = true end
	end
	local quote = ShopConfig.BundleQuote(b.id, owned)
	if quote == nil or quote.price == nil then
		self:_dButton('OWNED', Colors.Green, nil, true)
		return
	end
	self:_priceButtons(st, 'bundle', b.id, quote.price)
end

---------------------------------------------------------------------------
-- Purchase dialog
---------------------------------------------------------------------------

-- One dialog row: label left, icon + number right.
function ShopScreen:_dialogRow(index: number, label: string, cur: string?, amount: number?, color: Color3?)
	local y = 190 + (index - 1) * 40
	local row = UIKit.Frame({ Name = 'Row' .. index, Size = UDim2.fromOffset(460, 34), Position = UDim2.fromOffset(40, y), Transparency = 1, ZIndex = 46, Parent = self.DialogContent })
	self.DialogTrove:Add(row)
	UIKit.TextLabel({ Name = 'Label', Text = label, TextColor = Colors.White, XAlign = Enum.TextXAlignment.Left, TextSize = 20, Size = UDim2.fromOffset(200, 34), ZIndex = 47, Parent = row })
	if cur then
		local icon = curIcon(row, cur, 32, self.DialogTrove, true)
		icon.AnchorPoint = Vector2.new(1, 0.5)
		icon.Position = UDim2.new(1, 0, 0.5, 0)
		UIKit.TextLabel({
			Name = 'Value', Text = commas(amount), TextColor = color or Colors.White, XAlign = Enum.TextXAlignment.Right, TextSize = 20,
			Size = UDim2.new(1, -44, 1, 0), ZIndex = 47, Parent = row,
		})
	end
	return row
end

function ShopScreen:_openDialog(kind: string, id: string, currency: string, price: number)
	local ctl = self:_ctl()
	if ctl == nil or ctl:IsBusy() then return end
	local item = (kind == 'item') and CosmeticConfig.Get(id) or nil
	local bundle = (kind == 'bundle') and ShopConfig.GetBundle(id) or nil
	local name = string.upper((item and item.name) or (bundle and bundle.name) or id)
	local balance = self:_balance(currency)
	self.Dialog = { kind = kind, id = id, currency = currency, price = price, name = name, item = item, done = false }
	self.DialogTrove:Clean()
	local holder = UIKit.Frame({ Name = 'ArtBox', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 47, Parent = self.DlgArt })
	self.DialogTrove:Add(holder)
	if item then
		mountArt(holder, item, 104, 104)
	else
		mountIcon(holder, 'Bundle', 96, 'B', Colors.Purple, self.DialogTrove)
	end
	self.DlgName.Text = name
	self.DlgPrice = self:_dialogRow(1, 'PRICE', currency, price, currency == 'Gems' and GEM_COLOR or Colors.Gold)
	self.DlgBalance = self:_dialogRow(2, 'YOU HAVE', currency, balance)
	self.DlgAfter = self:_dialogRow(3, 'AFTER', currency, balance - price)
	self:_showDialogState(false)
	UIKit.SetButtonDisabled(self.BuyContainer, balance < price)
	self.BuyFace.Text = balance < price and 'NOT ENOUGH' or 'BUY'
	self.Overlay.Visible = true
	if UserInputService.PreferredInput == Enum.PreferredInput.Gamepad then
		GuiService.SelectedObject = self.CancelFace
	end
end

function ShopScreen:_showDialogState(done: boolean)
	local canEquip = done and self.Dialog ~= nil and self.Dialog.kind == 'item'
	self.BuyContainer.Visible = not done
	self.CancelContainer.Visible = not done
	self.EquipContainer.Visible = canEquip == true
	self.CloseContainer.Visible = done
	if canEquip then
		self.EquipContainer.Position = UDim2.fromOffset(40, 330)
		self.CloseContainer.Position = UDim2.fromOffset(280, 330)
	else
		self.CloseContainer.Position = UDim2.fromOffset(150, 330)
	end
end

function ShopScreen:_closeDialog()
	if self.Dialog == nil and not self.Overlay.Visible then return end
	self.Dialog = nil
	self.DialogTrove:Clean()
	self.Overlay.Visible = false
	local sel = GuiService.SelectedObject
	if sel and self.Overlay:IsAncestorOf(sel) then GuiService.SelectedObject = nil end
end

-- One request at a time; the button is disabled while it runs. Success (server ok) is the only trigger for the toast
-- and the unlock effect. A refusal closes the dialog and says why.
function ShopScreen:_confirmBuy()
	local d = self.Dialog
	local ctl = self:_ctl()
	if d == nil or d.done or self.DialogBusy or ctl == nil or self:_disabled(self.BuyContainer) then return end
	self.DialogBusy = true
	UIKit.SetButtonDisabled(self.BuyContainer, true)
	self.BuyFace.Text = 'BUYING...'
	task.spawn(function()
		local res = ctl:Buy(d.kind, d.id, d.currency, d.price)
		self.DialogBusy = false
		if res and res.ok then
			toast(d.name .. ' UNLOCKED', 'good', 'UiPurchase')
			if self.Dialog == d then
				d.done = true
				self.DlgPrice.Visible = false
				self.DlgAfter.Visible = false
				self.DlgName.Text = d.name .. ' UNLOCKED'
				self:_showDialogState(true)
				self:_playUnlockFx()
			end
		elseif res and res.reason == 'BUSY' then
			-- another request is in flight and settles the dialog itself; nothing to show
		else
			self:_closeDialog()
			local reason = (res and res.reason) or 'BAD_REQUEST'
			toast(ShopConfig.ReasonText[reason] or ShopConfig.ReasonText.BAD_REQUEST, 'bad')
		end
	end)
end

function ShopScreen:_playUnlockFx()
	local art = sprites('ShopArt')
	local fx = pixelFxLib()
	local spec = art and type(art.Fx) == 'table' and art.Fx.Unlock or nil
	if spec == nil or fx == nil or type(fx.Play) ~= 'function' then return end
	local ok, handle = pcall(fx.Play, self.DlgArt, spec, { loop = false })
	if ok and handle then
		self.DialogTrove:Add(function() pcall(handle.Stop, handle) end)
	end
end

function ShopScreen:_equipNow()
	local d = self.Dialog
	local cc = self:_cc()
	if d and d.item and cc and type(cc.Equip) == 'function' then
		pcall(cc.Equip, cc, d.item.category, d.item.id)
	end
	self:_closeDialog()
end

---------------------------------------------------------------------------
-- Tabs, ticks, activation, cleanup
---------------------------------------------------------------------------

function ShopScreen:OpenTab(tabId: string)
	local id = FIND_TAB[string.lower(tostring(tabId))]
	if id == nil then return end
	-- Switching the shop tab closes the purchase dialog.
	self:_closeDialog()
	self.Tab = id
	if self.Scroll then self.Scroll.CanvasPosition = Vector2.zero end
	self:_layout()
	self:Render()
	self:_scrollChipIntoView()
	self:_selectFirst()
end

-- Phone tab row: keep the selected chip fully visible when the row scrolls.
function ShopScreen:_scrollChipIntoView()
	if not self.Phone or self.TabHost == nil then return end
	for _, t in ipairs(self.TabButtons) do
		if t.id == self.Tab then
			local host = self.TabHost
			local left = t.container.AbsolutePosition.X - host.AbsolutePosition.X + host.CanvasPosition.X
			local right = left + t.container.AbsoluteSize.X
			local x = host.CanvasPosition.X
			if left < x then x = left - 8 elseif right > x + host.AbsoluteSize.X then x = right - host.AbsoluteSize.X + 8 end
			local maxX = math.max(0, host.AbsoluteCanvasSize.X - host.AbsoluteSize.X)
			host.CanvasPosition = Vector2.new(math.clamp(x, 0, maxX), 0)
			return
		end
	end
end

-- Opening TODAY, BUNDLES, COLLECTIONS or SEASON selects its first entry, so the detail panel is never empty.
function ShopScreen:_selectFirst()
	if not DETAIL_TABS[self.Tab] then return end
	local st = self:_state()
	if st == nil then return end
	local first = nil
	if self.Tab == 'Today' then
		first = (st.featured and st.featured[1]) or (st.daily and st.daily[1])
	elseif self.Tab == 'Bundles' then
		first = st.bundles and st.bundles[1]
	elseif self.Tab == 'Collections' then
		for _, group in ipairs(ShopConfig.Groups) do
			for _, cat in ipairs(group.categories) do
				local list = CosmeticConfig.ItemsIn(cat)
				local pick = nil
				for _, it in ipairs(list) do
					if ShopConfig.PriceOf(it.id) ~= nil then pick = it.id break end
				end
				if pick then
					first = pick
					break
				end
			end
			if first then break end
		end
	elseif self.Tab == 'Season' then
		first = st.seasonal and st.seasonal[1]
	elseif self.Tab == 'Limited' then
		local list = limitedList(self:_now())
		if list[1] then first = list[1].grant.items[1] end
	end
	if first == nil then return end
	if self.Selected and self.Selected.id == first then return end
	self.Selected = (ShopConfig.GetBundle(first) and { kind = 'bundle', id = first }) or { kind = 'item', id = first }
	self:Render()
end

function ShopScreen:SelectItem(itemId: string)
	if type(itemId) ~= 'string' then return end
	if CosmeticConfig.Get(itemId) then
		self.Selected = { kind = 'item', id = itemId }
	elseif ShopConfig.GetBundle(itemId) then
		self.Selected = { kind = 'bundle', id = itemId }
	else
		return
	end
	self:Render()
end

function ShopScreen:Back()
	if self.Overlay.Visible then
		self:_closeDialog()
	elseif self.OnBack then
		self.OnBack()
	end
end

function ShopScreen:_stepTab(dir: number)
	local index = TAB_INDEX[self.Tab] or 1
	local nextIndex = (index - 1 + dir) % #TABS + 1
	self:OpenTab(TABS[nextIndex].id)
	self:_selectDefault()
end

function ShopScreen:_selectDefault()
	if not self.Active or self.Root == nil then return end
	if UserInputService.PreferredInput ~= Enum.PreferredInput.Gamepad then return end
	local target = self.CancelFace
	if not self.Overlay.Visible then
		local index = TAB_INDEX[self.Tab] or 1
		target = self.TabButtons[index] and self.TabButtons[index].face
	end
	if target then GuiService.SelectedObject = target end
end

function ShopScreen:Focus()
	self:_selectDefault()
end

function ShopScreen:_runTicks()
	for _, list in ipairs({ self.Ticks, self.DetailTicks }) do
		for _, entry in ipairs(list) do
			if entry.obj.Parent ~= nil then
				entry.obj.Text = entry.fn()
			end
		end
	end
end

-- One loop per activation, stopped by SetActive(false). Once per second; nothing per frame.
function ShopScreen:_startTicks()
	self.TickToken += 1
	local token = self.TickToken
	task.spawn(function()
		while self.Active and self.TickToken == token do
			self:_runTicks()
			task.wait(1)
		end
	end)
end

function ShopScreen:SetActive(active)
	active = active == true
	if active == self.Active then return end
	self.Active = active
	if self.InputConn then
		self.InputConn:Disconnect()
		self.InputConn = nil
	end
	self.TickToken += 1
	if self.Root == nil then return end
	self.Root.Visible = active
	if active then
		self:_layout()
		self:Render()
		self:_selectFirst()
		self.InputConn = UserInputService.InputBegan:Connect(function(input, processed)
			if processed or not self.Active or PageKit.ModalOpen() then return end
			if input.KeyCode == Enum.KeyCode.ButtonB then
				self:Back()
			elseif input.KeyCode == Enum.KeyCode.ButtonL1 then
				self:_stepTab(-1)
			elseif input.KeyCode == Enum.KeyCode.ButtonR1 then
				self:_stepTab(1)
			end
		end)
		-- Every open asks the server again.
		local ctl = self:_ctl()
		if ctl then ctl:Refresh() end
		self:_startTicks()
		self:_selectDefault()
	else
		self:_closeDialog()
		self:_showPreview(nil)
		local sel = GuiService.SelectedObject
		if sel and self.Root:IsAncestorOf(sel) then GuiService.SelectedObject = nil end
	end
end

-- Studio-only test hooks in PlayerGui.PR_DevClient (same pattern as LobbyScreen). Each event runs the same
-- handler as the real control, including its disabled and busy checks. Nothing is created outside Studio.
function ShopScreen:_devHook(container)
	if container == nil then
		if not RunService:IsStudio() then return end
		local player = Players.LocalPlayer
		container = player and (player:FindFirstChildOfClass('PlayerGui') or player:WaitForChild('PlayerGui', 5))
	end
	if container == nil then return end
	local dev = container:FindFirstChild('PR_DevClient')
	if dev == nil then
		dev = Instance.new('Folder')
		dev.Name = 'PR_DevClient'
		dev.Parent = container
	end
	local function bind(name: string, fn)
		local old = dev:FindFirstChild(name)
		if old then old:Destroy() end
		local ev = Instance.new('BindableEvent')
		ev.Name = name
		ev.Parent = dev
		table.insert(self.DevEvents, ev)
		table.insert(self.DevConns, ev.Event:Connect(function(arg)
			if self.Active and self.Root ~= nil then fn(arg) end
		end))
	end
	bind('ShopTab', function(tabId)
		if type(tabId) == 'string' then self:OpenTab(tabId) end
	end)
	bind('ShopSelect', function(id)
		if type(id) == 'string' then self:SelectItem(id) end
	end)
	bind('ShopBuy', function(cur)
		local key = nil
		if type(cur) == 'string' then
			if string.lower(cur) == 'coins' then key = 'Coins' elseif string.lower(cur) == 'gems' then key = 'Gems' end
		end
		local b = key and self.PriceButtons[key]
		if b and not self:_disabled(b.container) then b.press() end
	end)
	bind('ShopRobux', function(arg)
		-- arg = "pack|GemsS" or "product|BundleDragon" or "pass|Vip": the same handler as the button, disabled check included.
		if type(arg) ~= 'string' then return end
		local b = self.RobuxBtns[arg]
		if b and not self:_disabled(b.container) then b.press() end
	end)
	bind('ShopConfirm', function() self:_confirmBuy() end)
	bind('ShopCancel', function() self:_closeDialog() end)
	bind('ShopClaim', function(kind)
		if type(kind) ~= 'string' then return end
		for k in pairs(EconomyConfig.Claims) do
			if string.lower(k) == string.lower(kind) then self:_claim(k) return end
		end
	end)
end

function ShopScreen:Destroy()
	self:SetActive(false)
	for _, c in ipairs(self.DevConns) do c:Disconnect() end
	self.DevConns = {}
	for _, ev in ipairs(self.DevEvents) do ev:Destroy() end
	self.DevEvents = {}
	for _, c in ipairs(self.Conns) do c:Disconnect() end
	self.Conns = {}
	self.Trove:Destroy()
	self.ChipTrove:Destroy()
	self.DetailTrove:Destroy()
	self.BundleTrove:Destroy()
	self.PreviewTrove:Destroy()
	self.DialogTrove:Destroy()
	if self.Preview then
		pcall(self.Preview.Destroy)
		self.Preview = nil
	end
	if self.Root then
		-- Selection outlines are parented to the ScreenGui, not to the root: remove them explicitly.
		for _, d in ipairs(self.Root:GetDescendants()) do
			if d:IsA('GuiButton') and d.SelectionImageObject then d.SelectionImageObject:Destroy() end
		end
		self.Root:Destroy()
		self.Root = nil
	end
	self.Registry = nil
end

return ShopScreen
