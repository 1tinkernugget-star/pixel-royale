-- PageKit (client; ARCHITECTURE 67): what the full-page lobby screens share (BATTLE PASS, QUESTS, CAREER, chest opening).
-- Written once here so the pages look like siblings of the shop and the locker: header, text fitting, icons, reward art,
-- buttons, scrolling lists, a confirm dialog, the Robux button and the page life cycle.
-- Side-effect free at require time. Sizes are logical px (UIScale is applied by the ScreenGui).
--
--   local Page = PageKit.Class('BattlePassScreen')      -- Page.new(parent, registry, options?) -> obj
--   function Page:Build() end      -- once: create permanent parts under self.Body (use self.Trove)
--   function Page:Layout() end     -- when the size or the phone / desktop mode changed: self.W, self.BodyH, self.Phone, self.G
--   function Page:Render() end     -- draw from state; put everything into self.RenderTrove (already cleaned before the call)
--   function Page:OnOpen() end  function Page:OnClose() end  function Page:FocusTarget() return face end
--   function Page:OnKey(keyCode) return handled end                          -- gamepad L1 / R1 etc. while open
-- The base gives: SetActive(bool), Focus(), Back(), Destroy(), Refresh() (Render when open), Tick(label, fn), Dev(name, fn), fields OnBack,
-- OnOpenShop(tabId), OnViewLocker(itemId) set by LobbyScreen.
local GuiService = game:GetService('GuiService')
local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local RunService = game:GetService('RunService')
local TextService = game:GetService('TextService')
local UserInputService = game:GetService('UserInputService')

local UIKit = require(script.Parent.UIKit)
local Theme = require(script.Parent.Theme)
local Trove = require(ReplicatedStorage.PixelRoyale.Util.Trove)
local CosmeticConfig = require(ReplicatedStorage.PixelRoyale.Config.CosmeticConfig)
local ProgressConfig = require(ReplicatedStorage.PixelRoyale.Config.ProgressConfig)
local ShopConfig = require(ReplicatedStorage.PixelRoyale.Config.ShopConfig)

local Colors = Theme.Colors
local PageKit = {}

PageKit.GEM = Color3.fromRGB(96, 226, 255)
PageKit.COIN = Colors.Gold
PageKit.XP = Color3.fromRGB(150, 255, 110)
PageKit.Desk = {
	headerH = 52, gap = 12, pad = 12, title = 28, big = 26, primary = 20, body = 16, small = 16, tiny = 14, btnH = 48, minTap = 40,
}
PageKit.PhoneG = {
	headerH = 88, gap = 8, pad = 8, title = 26, big = 30, primary = 26, body = 20, small = 20, tiny = 20, btnH = 80, minTap = 80,
}

local textScale = 1
local cache = {}

local function optional(key: string, getter)
	if cache[key] == nil then
		local ok, mod = pcall(getter)
		if ok and mod ~= nil then cache[key] = mod end
	end
	return cache[key]
end

local function sprites(name: string)
	return optional('Sprites.' .. name, function() return require(ReplicatedStorage.PixelRoyale.Sprites[name]) end)
end

local function ui(name: string)
	return optional('UI.' .. name, function() return require(script.Parent[name]) end)
end

-- Windows over a page (reward panel, chest opening, odds): while one is open, pages and the lobby ignore gamepad keys. OpenModal returns the
-- function that ends it; it stays in force until the key press that closed the window has reached everybody.
local modals = 0
function PageKit.OpenModal(): () -> ()
	modals += 1
	local done = false
	return function()
		if done then return end
		done = true
		task.delay(0.1, function() modals -= 1 end)
	end
end

function PageKit.ModalOpen(): boolean
	return modals > 0
end

-- Gamepad focus for such a window: FocusIn selects its main button and returns the former selection, FocusOut gives it back.
-- Mouse and touch players never get a selection box.
function PageKit.FocusIn(container: Instance?)
	local before = GuiService.SelectedObject
	local button = container
	if button and not button:IsA('GuiButton') then button = button:FindFirstChildWhichIsA('GuiButton', true) end
	if button and (before ~= nil or UserInputService.PreferredInput == Enum.PreferredInput.Gamepad) then GuiService.SelectedObject = button :: any end
	return before
end

function PageKit.FocusOut(before: GuiObject?)
	if GuiService.SelectedObject == nil and before == nil then return end
	GuiService.SelectedObject = if before and before:IsDescendantOf(game) then before else nil
end

---------------------------------------------------------------------------
-- Text and numbers
---------------------------------------------------------------------------

function PageKit.Commas(n: any): string
	local s = tostring(math.floor(tonumber(n) or 0))
	local sign, digits = string.match(s, '^(%-?)(%d+)$')
	if not digits then return s end
	digits = string.reverse((string.gsub(string.reverse(digits), '(%d%d%d)', '%1,')))
	return sign .. (string.gsub(digits, '^,', ''))
end

-- "3D 04H", "14:22:05", "9:07"
function PageKit.Countdown(seconds: any): string
	local s = math.max(0, math.floor(tonumber(seconds) or 0))
	if s >= 86400 then return string.format('%dD %02dH', s // 86400, (s % 86400) // 3600) end
	if s >= 3600 then return string.format('%d:%02d:%02d', s // 3600, (s % 3600) // 60, s % 60) end
	return string.format('%d:%02d', s // 60, s % 60)
end

-- "2H 14M", "35M 10S" for lifetime play time.
function PageKit.Duration(seconds: any): string
	local s = math.max(0, math.floor(tonumber(seconds) or 0))
	if s >= 3600 then return string.format('%sH %dM', PageKit.Commas(s // 3600), (s % 3600) // 60) end
	return string.format('%dM %dS', s // 60, s % 60)
end

-- Size in logical px of text drawn at size, wrapped at width (measured at the drawn size, so the phone is right too).
function PageKit.Measure(text: string, size: number, width: number?): Vector2
	local s = textScale
	local w = width or 10000
	local ok, v = pcall(function()
		return TextService:GetTextSize(text, size * s, Enum.Font.Arcade, Vector2.new(w * s, 10000))
	end)
	if ok and typeof(v) == 'Vector2' then return Vector2.new(v.X / s, v.Y / s) end
	local per = math.max(1, math.floor(w / size))
	return Vector2.new(math.min(#text * size, w), math.max(1, math.ceil(#text / per)) * size * 1.2)
end

function PageKit.TextH(text: string, size: number, width: number): number
	return math.ceil(PageKit.Measure(text, size, width).Y)
end

function PageKit.TextW(text: string, size: number): number
	return math.ceil(PageKit.Measure(text, size).X)
end

-- Largest size from maxSize down to minSize at which text fits width on one line.
function PageKit.Fit(text: string, maxSize: number, minSize: number, width: number): number
	local size = maxSize
	while size > minSize and PageKit.Measure(text, size).X > width do size -= 1 end
	return size
end

function PageKit.Toast(text: string, style: string?, seconds: number?)
	local T = ui('Toasts')
	if T and type(T.Show) == 'function' then pcall(T.Show, T, text, style or 'info', seconds or 3) end
end

-- Player-facing text for a server reason.
function PageKit.Reason(reason: any): string
	return ShopConfig.ReasonText[reason or ''] or ShopConfig.ReasonText.BAD_REQUEST
end

---------------------------------------------------------------------------
-- Small parts
---------------------------------------------------------------------------

function PageKit.Box(obj: GuiObject, x: number, y: number, w: number, h: number)
	obj.Position = UDim2.fromOffset(x, y)
	obj.Size = UDim2.fromOffset(w, h)
end

-- props: x, y, w, h, text, size, color, align ('Left' | 'Center' | 'Right'), wrap, z, name, fit (one line, shrinks down to this size), stroke (false = none; dark text has none by itself)
function PageKit.Label(parent: GuiObject, props): TextLabel
	local size = props.size or 16
	if props.fit and not props.wrap then size = PageKit.Fit(props.text or '', size, props.fit, props.w) end
	local label = UIKit.TextLabel({
		Name = props.name or 'Label', Text = props.text or '', TextSize = size, TextColor = props.color or Colors.White,
		TextWrapped = props.wrap == true, XAlign = Enum.TextXAlignment[props.align or 'Left'],
		YAlign = Enum.TextYAlignment[props.valign or 'Center'], StrokeTransparency = (props.stroke == false or (props.stroke == nil and props.color == Colors.BorderDark)) and 1 or 0,
		Position = UDim2.fromOffset(props.x or 0, props.y or 0), Size = UDim2.fromOffset(props.w or 200, props.h or 24),
		ZIndex = props.z or 8, LayoutOrder = props.order, Parent = parent,
	})
	label.TextWrapped = props.wrap == true -- TextScaled (set inside UIKit.TextLabel) had switched it on
	return label
end

-- props: x, y, w, h, text, color, size, z, name, disabled, onPress, trove, textColor, order. Returns container, face.
function PageKit.Button(parent: GuiObject, props): (Frame, TextButton)
	local container, face = UIKit.Button({
		Name = props.name or 'Button', Size = UDim2.fromOffset(props.w, props.h), Position = UDim2.fromOffset(props.x or 0, props.y or 0),
		Text = props.text or '', Color = props.color or Colors.Purple, Disabled = props.disabled == true, TextColor = props.textColor, Sound = props.sound,
		ZIndex = props.z or 8, LayoutOrder = props.order, Parent = parent,
	})
	face.TextScaled = false
	face.TextSize = PageKit.Fit(props.text or '', props.size or 20, 12, props.w - 20)
	if props.textColor == Colors.BorderDark then face.TextStrokeTransparency = 1 end
	if props.trove then props.trove:Add(container) end
	if props.onPress then
		local conn = face.Activated:Connect(function()
			if container:GetAttribute('Disabled') ~= true then props.onPress(container, face) end
		end)
		if props.trove then props.trove:Add(conn) end
	end
	return container, face
end

-- Invisible full-size button over a card, so the whole card is the tap target and gamepad-selectable.
-- sound: nil = UiClick on press, a cue name replaces it, false = silent.
function PageKit.Hit(parent: GuiObject, onPress, trove, z: number?, sound: any?): TextButton
	local hit = Instance.new('TextButton')
	hit.Name = 'Hit'
	hit.BackgroundTransparency = 1
	hit.BorderSizePixel = 0
	hit.Text = ''
	hit.AutoButtonColor = false
	hit.Size = UDim2.fromScale(1, 1)
	hit.ZIndex = z or 14
	hit.Selectable = true
	hit.Parent = parent
	local conn = hit.Activated:Connect(function(...)
		if sound ~= false then UIKit.Cue(if type(sound) == 'string' then sound else 'UiClick') end
		onPress(...)
	end)
	hit.MouseEnter:Connect(function()
		if sound ~= false and game:GetService('UserInputService').PreferredInput == Enum.PreferredInput.KeyboardAndMouse then UIKit.Cue('UiHover') end
	end)
	hit.SelectionGained:Connect(function()
		if sound ~= false then UIKit.Cue('UiHover') end
	end)
	if trove then trove:Add(conn) end
	return hit
end

-- Scrolling frame. dir 'Y' (default) gets a vertical stack (UIListLayout, padding gap); 'X' and stack = false stay free.
function PageKit.Scroll(parent: GuiObject, name: string, opts): ScrollingFrame
	opts = opts or {}
	local x = opts.dir == 'X'
	local sf = Instance.new('ScrollingFrame')
	sf.Name = name
	sf.BackgroundTransparency = 1
	sf.BorderSizePixel = 0
	sf.ScrollBarThickness = opts.bar or 8
	sf.ScrollBarImageColor3 = Colors.BorderGold
	sf.TopImage = sf.MidImage
	sf.BottomImage = sf.MidImage
	sf.CanvasSize = UDim2.new()
	sf.ScrollingDirection = x and Enum.ScrollingDirection.X or Enum.ScrollingDirection.Y
	sf.ClipsDescendants = true
	sf.Selectable = false
	sf.ZIndex = opts.z or 6
	if opts.stack ~= false then
		sf.AutomaticCanvasSize = x and Enum.AutomaticSize.X or Enum.AutomaticSize.Y
		local pad = Instance.new('UIPadding')
		pad.PaddingLeft = UDim.new(0, opts.pad or 8)
		pad.PaddingRight = UDim.new(0, opts.pad or 8)
		pad.PaddingTop = UDim.new(0, opts.pad or 8)
		pad.PaddingBottom = UDim.new(0, (opts.pad or 8) + 4)
		pad.Parent = sf
		local list = Instance.new('UIListLayout')
		list.SortOrder = Enum.SortOrder.LayoutOrder
		list.FillDirection = x and Enum.FillDirection.Horizontal or Enum.FillDirection.Vertical
		list.Padding = UDim.new(0, opts.gap or 10)
		list.Parent = sf
	end
	sf.Parent = parent
	return sf
end

-- Row of tab buttons. tabs = { { id, label, mark = bool } }; props: x, y, h, size, current, onPick(id), trove, z, pad, gap, maxW (shrinks the text to fit).
-- Returns { [id] = face }, total width. mark draws a red "!" (something to claim there).
function PageKit.TabRow(parent: GuiObject, tabs, props)
	local gap, pad = props.gap or 8, props.pad or 32
	local size = props.size or 20
	local markPx = if (props.h or 0) >= 60 then 28 else 20 -- the red "!" square
	local markW = markPx + 6
	local function total(sz)
		local w = gap * (#tabs - 1)
		for _, t in ipairs(tabs) do w += PageKit.TextW(t.label, sz) + pad + (t.mark and markW or 0) end
		return w
	end
	while props.maxW and size > 12 and total(size) > props.maxW do size -= 1 end
	local faces = {}
	local x = props.x or 0
	for _, t in ipairs(tabs) do
		local w = PageKit.TextW(t.label, size) + pad + (t.mark and markW or 0)
		local on = t.id == props.current
		local container, face = PageKit.Button(parent, {
			name = 'Tab_' .. t.id, x = x, y = props.y or 0, w = w, h = props.h, text = t.label, size = size, z = props.z or 8, trove = props.trove,
			color = on and Colors.Gold or Colors.Purple, textColor = on and Colors.BorderDark or Colors.White, onPress = function() props.onPick(t.id) end, sound = 'UiTab',
		})
		face.TextSize = size
		if t.mark then
			local inset = Instance.new('UIPadding')
			inset.PaddingRight = UDim.new(0, markW)
			inset.Parent = face
			local dot = UIKit.Frame({ Name = 'Mark', Size = UDim2.fromOffset(markPx, markPx), Position = UDim2.new(1, -(markPx + 8), 0.5, -markPx / 2), Color = Colors.Red, ZIndex = (props.z or 8) + 4, Parent = container })
			UIKit.Stroke(dot, Colors.BorderDark, 2)
			PageKit.Label(dot, { name = 'Glyph', text = '!', size = if markPx > 20 then 20 else 14, w = markPx, h = markPx, align = 'Center', z = (props.z or 8) + 5 })
		end
		faces[t.id] = face
		x += w + gap
	end
	return faces, x - gap - (props.x or 0)
end

-- Pixel progress bar with an optional text on top. Returns root, fill, label.
function PageKit.Bar(parent: GuiObject, props)
	local root, fill = UIKit.Bar({
		Name = props.name or 'Bar', Size = UDim2.fromOffset(props.w, props.h), Position = UDim2.fromOffset(props.x or 0, props.y or 0),
		Color = props.color or PageKit.XP, Segments = props.segments or 10, ZIndex = props.z or 8, Parent = parent,
	})
	UIKit.SetBar(fill, props.value or 0, true)
	local label = nil
	if props.text then
		label = PageKit.Label(root, { name = 'BarText', text = props.text, size = props.size or 14, w = props.w, h = props.h, align = 'Center', z = (props.z or 8) + 4 })
	end
	return root, fill, label
end

---------------------------------------------------------------------------
-- Icons and rewards
---------------------------------------------------------------------------

local function letterSquare(parent: GuiObject, px: number, letter: string, color: Color3): Frame
	local box = UIKit.Frame({
		Name = 'Letter', Size = UDim2.fromOffset(px, px), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
		Color = color, ZIndex = parent.ZIndex + 1, Parent = parent,
	})
	UIKit.Stroke(box, Colors.BorderDark, 3)
	UIKit.TextLabel({
		Name = 'Glyph', Text = letter, TextColor = Colors.BorderDark, StrokeTransparency = 1, TextSize = math.max(12, math.floor(px * 0.5)),
		Size = UDim2.fromScale(1, 1), ZIndex = box.ZIndex + 1, Parent = box,
	})
	return box
end

-- ShopArt icon centred in parent at a whole-number scale that fits px. still = true holds frame 1. Cleaned through trove.
function PageKit.Icon(parent: GuiObject, key: string, px: number, trove, still: boolean?): Frame
	local art = sprites('ShopArt')
	local animatorLib = sprites('SpriteAnimator')
	local set = nil
	if art and animatorLib then
		local ok, s = pcall(art.BuildIcon, key)
		if ok and type(s) == 'table' then set = s end
	end
	if set == nil then
		local box = letterSquare(parent, math.floor(px * 0.8), string.sub(key, 1, 1), Colors.Gold)
		if trove then trove:Add(box) end
		return box
	end
	local k = math.max(1, math.floor(px / math.max(set.width, set.height)))
	local box = UIKit.Frame({
		Name = 'Icon_' .. key, Size = UDim2.fromOffset(set.width * k, set.height * k), AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5), Transparency = 1, ZIndex = parent.ZIndex + 1, Parent = parent,
	})
	local ok, animator = pcall(animatorLib.new, box, set, { preload = true })
	if ok and animator then
		if trove then trove:Add(function() pcall(animator.Destroy, animator) end) end
		pcall(animator.Play, animator, 'default', still and 0 or ((set.fps and set.fps.default) or 6))
	end
	if trove then trove:Add(box) end
	return box
end

function PageKit.ItemArt(parent: GuiObject, item, w: number, h: number)
	if item == nil then return end
	if item.category == 'Banner' and h > w * 0.36 then
		local strip = math.floor(w * 0.36)
		local plate = UIKit.Frame({
			Name = 'BannerStrip', Size = UDim2.fromOffset(w, strip), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
			Transparency = 1, ZIndex = parent.ZIndex + 1, Parent = parent,
		})
		PageKit.ItemArt(plate, item, w, strip)
		return
	end
	local lock = ui('LockerScreen')
	if lock and type(lock.MountCardArt) == 'function' and pcall(lock.MountCardArt, parent, item, w, h) then return end
	local style = CosmeticConfig.RarityStyle[item.rarity] or CosmeticConfig.RarityStyle.Common
	letterSquare(parent, math.floor(math.min(w, h) * 0.7), string.sub(item.name or '?', 1, 1), style.color)
end

local CATEGORY = {
	PlayerSkin = 'PLAYER SKIN', BlasterSkin = 'BLASTER SKIN', PickaxeSkin = 'PICKAXE SKIN', WoodWall = 'WOOD WALL SKIN', BrickWall = 'BRICK WALL SKIN',
	MetalWall = 'METAL WALL SKIN', Emote = 'EMOTE', ElimEffect = 'ELIMINATION EFFECT', VictoryEffect = 'VICTORY EFFECT', Banner = 'BANNER',
	ProfileIcon = 'PROFILE ICON',
}

-- reward = { kind = 'item' | 'coins' | 'gems' | 'chest', id?, n? } (configs and the server's granted entries).
-- -> { name, short, sub, rarity?, color, item?, icon? }: name "50 PIXEL COINS", short "50", sub = what it is.
function PageKit.RewardInfo(reward)
	local kind, n = reward.kind, reward.n or reward.amount or 1
	if kind == 'item' then
		local item = CosmeticConfig.Get(reward.id)
		if item == nil then return { name = 'ITEM', short = 'ITEM', sub = '', color = Colors.Grey } end
		local style = CosmeticConfig.RarityStyle[item.rarity] or CosmeticConfig.RarityStyle.Common
		local name = string.upper(item.name)
		return { name = name, short = name, sub = style.label .. ' ' .. (CATEGORY[item.category] or ''), rarity = item.rarity, color = style.color, item = item }
	elseif kind == 'gems' then
		return { name = PageKit.Commas(n) .. ' ROYALE GEMS', short = PageKit.Commas(n), sub = 'PREMIUM CURRENCY', color = PageKit.GEM, icon = 'Gem' }
	elseif kind == 'chest' then
		local chest = ProgressConfig.Chests[reward.id or 'Pixel'] or ProgressConfig.Chests.Pixel
		return {
			name = (n > 1 and (n .. ' X ') or '') .. chest.name, short = chest.name, sub = 'FREE COSMETIC CHEST',
			color = chest.id == 'Royal' and Color3.fromRGB(255, 166, 60) or Color3.fromRGB(96, 160, 255), icon = chest.id == 'Royal' and 'ChestRoyal' or 'ChestPixel',
		}
	end
	return { name = PageKit.Commas(n) .. ' PIXEL COINS', short = PageKit.Commas(n), sub = 'SHOP CURRENCY', color = PageKit.COIN, icon = n >= 100 and 'CoinPile' or 'Coin' }
end

-- Draws a reward in parent (w x h). still = true holds animated icons on frame 1 (long lists).
function PageKit.RewardArt(parent: GuiObject, reward, w: number, h: number, trove, still: boolean?)
	local info = PageKit.RewardInfo(reward)
	if info.item then
		local box = UIKit.Frame({
			Name = 'Art', Size = UDim2.fromOffset(w, h), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Transparency = 1,
			ZIndex = parent.ZIndex + 1, Parent = parent,
		})
		if trove then trove:Add(box) end
		PageKit.ItemArt(box, info.item, w, h)
	elseif info.icon then
		PageKit.Icon(parent, info.icon, math.min(w, h), trove, still)
	end
end

-- Icon + number, e.g. (coin) 900. Returns the row and its width. opts: x, y, size, px, z, color, trove, prefix
function PageKit.Amount(parent: GuiObject, cur: string, amount: number | string, opts): (Frame, number)
	local size = opts.size or 20
	local px = opts.px or 32
	local text = (opts.prefix or '') .. (type(amount) == 'number' and PageKit.Commas(amount) or tostring(amount))
	local tw = PageKit.TextW(text, size) + 4
	local row = UIKit.Frame({
		Name = 'Amount_' .. cur, Size = UDim2.fromOffset(px + 6 + tw, px), Position = UDim2.fromOffset(opts.x or 0, opts.y or 0), Transparency = 1,
		ZIndex = opts.z or 8, Parent = parent,
	})
	if opts.trove then opts.trove:Add(row) end
	local slot = UIKit.Frame({ Name = 'Slot', Size = UDim2.fromOffset(px, px), Transparency = 1, ZIndex = row.ZIndex, Parent = row })
	PageKit.Icon(slot, cur == 'Gems' and 'Gem' or (cur == 'XP' and 'XP' or 'Coin'), px, opts.trove, true)
	PageKit.Label(row, {
		name = 'Value', text = text, size = size, x = px + 6, w = tw, h = px, z = row.ZIndex + 1,
		color = opts.color or (cur == 'Gems' and PageKit.GEM or (cur == 'XP' and PageKit.XP or PageKit.COIN)),
	})
	return row, px + 6 + tw
end

---------------------------------------------------------------------------
-- Page base
---------------------------------------------------------------------------

local Base = {}
Base.__index = Base

function PageKit.Class(name: string)
	local C = setmetatable({}, Base)
	C.__index = C
	C.PageName = name
	function C.new(parent: GuiObject, registry, options)
		local self = setmetatable({}, C)
		self:_construct(parent, registry, options)
		return self
	end
	return C
end

function Base:_construct(parent, registry, options)
	self.Registry = registry or {}
	self.Options = options or {}
	self.Active = false
	self.Ticks = {}
	self.TickToken = 0
	self.Trove = Trove.new()
	self.RenderTrove = Trove.new()
	self.DialogTrove = Trove.new()
	self.Root = UIKit.Frame({ Name = self.PageName, Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 5, Parent = parent })
	self.Root.Visible = false
	self.Header = UIKit.Frame({ Name = 'Header', Color = Colors.PanelFill, ZIndex = 6, Parent = self.Root })
	self.BackButton, self.BackFace = PageKit.Button(self.Header, {
		name = 'Back', x = 8, y = 4, w = 140, h = 80, text = 'BACK', size = 26, color = Colors.Blue, z = 7, trove = self.Trove, onPress = function() self:Back() end,
	})
	self.Title = PageKit.Label(self.Header, { name = 'Title', text = '', size = 28, color = Colors.Gold, w = 400, h = 52, z = 7 })
	-- One line right of the title (countdown, season); pages set self.Sub.Text or use self:Tick(self.Sub, fn).
	self.Sub = PageKit.Label(self.Header, { name = 'Sub', text = '', size = 20, color = Colors.White, w = 400, h = 52, z = 7 })
	self.Body = UIKit.Frame({ Name = 'Body', Transparency = 1, ZIndex = 5, Parent = self.Root })
	self:_measure()
	if self.Build then self:Build() end
	self:_relayout()
	self.Trove:Add(self.Root:GetPropertyChangedSignal('AbsoluteSize'):Connect(function()
		if self.Root == nil then return end
		if self:_measure() then
			self:_relayout()
			self:Refresh()
		end
	end))
end

-- Reads the host size and the phone / desktop mode. True when something changed.
function Base:_measure(): boolean
	textScale = UIKit.ScaleOf(self.Root)
	local phone = self.Options.phone
	if phone == nil then phone = UIKit.IsPhone() end
	local ls = UIKit.LogicalSize(self.Root)
	local W = ls.X > 100 and math.floor(ls.X) or (phone and 1364 or 1280)
	local H = ls.Y > 100 and math.floor(ls.Y) or (phone and 589 or 628)
	local changed = W ~= self.W or H ~= self.H or phone ~= self.Phone
	self.W, self.H, self.Phone = W, H, phone
	self.G = phone and PageKit.PhoneG or PageKit.Desk
	self.BodyY = self.G.headerH + self.G.gap
	self.BodyH = H - self.BodyY - (phone and 8 or 0)
	return changed
end

-- Sets the title and places the line next to it. Call it in Render.
function Base:SetTitle(text: string)
	self.Title.Text = text
	self.Title.TextSize = self.G.title
	local x = self.Phone and 160 or 12
	local w = PageKit.TextW(text, self.G.title) + 8
	PageKit.Box(self.Title, x, 0, w, self.G.headerH)
	PageKit.Box(self.Sub, x + w + 20, 0, math.max(100, self.W - (x + w + 20) - 12), self.G.headerH)
	self.Sub.TextSize = self.G.primary
end

function Base:_relayout()
	PageKit.Box(self.Header, 0, 0, self.W, self.G.headerH)
	self.BackButton.Visible = self.Phone
	PageKit.Box(self.Body, 0, self.BodyY, self.W, self.BodyH)
	self:SetTitle(self.Title.Text)
	if self.Layout then self:Layout() end
end

-- Redraws when open. Pages call it from ProgressController.Changed and after actions.
function Base:Refresh()
	if self.Root == nil or not self.Active then return end
	self.RenderTrove:Clean()
	self.Ticks = {}
	if self.Render then self:Render() end
	self:_runTicks()
	UIKit.AssignSelectionImages(self.Root)
end

-- label.Text = fn() now and once per second while the page is open (cleared by the next Refresh).
function Base:Tick(label, fn)
	table.insert(self.Ticks, { obj = label, fn = fn })
end

function Base:_runTicks()
	for _, t in ipairs(self.Ticks) do
		if t.obj.Parent ~= nil then t.obj.Text = t.fn() end
	end
end

function Base:SetActive(active)
	active = active == true
	if active == self.Active or self.Root == nil then return end
	self.Active = active
	self.TickToken += 1
	if self.KeyConn then
		self.KeyConn:Disconnect()
		self.KeyConn = nil
	end
	self.Root.Visible = active
	if active then
		self:_measure()
		self:_relayout()
		if self.OnOpen then self:OnOpen() end
		self:Refresh()
		self.KeyConn = UserInputService.InputBegan:Connect(function(input, processed)
			if processed or not self.Active or PageKit.ModalOpen() then return end
			if input.KeyCode == Enum.KeyCode.ButtonB then
				self:Back()
			elseif self.OnKey then
				self:OnKey(input.KeyCode)
			end
		end)
		local token = self.TickToken
		task.spawn(function()
			while self.Active and self.TickToken == token do
				task.wait(1)
				if self.Active and self.TickToken == token then self:_runTicks() end
			end
		end)
		self:Focus()
	else
		self:CloseConfirm()
		if self.OnClose then self:OnClose() end
		self.RenderTrove:Clean()
		self.Ticks = {}
		local sel = GuiService.SelectedObject
		if sel and self.Root:IsAncestorOf(sel) then GuiService.SelectedObject = nil end
	end
end

function Base:Focus()
	if not self.Active or UserInputService.PreferredInput ~= Enum.PreferredInput.Gamepad then return end
	local target = self.DialogFocus or (self.FocusTarget and self:FocusTarget())
	if target then GuiService.SelectedObject = target end
end

-- ButtonB and BACK: closes the dialog first, then leaves the page.
function Base:Back()
	if self.Dialog then
		self:CloseConfirm()
		return
	end
	if type(self.OnBack) == 'function' then self.OnBack() end
end

-- Confirm dialog, one at a time. spec = { title, art = function(slot, px, trove)?, note?, rows = { { label, cur?, amount, color? } }, ok = 'BUY', okColor?,
-- run = function() -> ok, text? } run may yield; the button is disabled meanwhile. ok -> the dialog closes; otherwise text is shown in red and the button comes back.
function Base:Confirm(spec)
	self:CloseConfirm()
	local G = self.G
	local trove = self.DialogTrove
	local w = math.min(self.W - 40, self.Phone and 760 or 560)
	local rowH = self.Phone and 44 or 38
	local artPx = spec.art and (self.Phone and 120 or 128) or 0
	local noteH = spec.note and (PageKit.TextH(spec.note, G.body, w - 60) + 10) or 0
	local rows = spec.rows or {}
	local top = 14 + 40
	local h = top + (artPx > 0 and artPx + 10 or 0) + noteH + #rows * rowH + 34 + G.btnH + 34
	local overlay = UIKit.Frame({ Name = 'Overlay', Color = Colors.Shadow, Transparency = 0.45, Size = UDim2.fromScale(1, 1), ZIndex = 40, Parent = self.Root })
	overlay.Active = true
	trove:Add(overlay)
	local panel, content = UIKit.Panel({
		Name = 'Dialog', Size = UDim2.fromOffset(w, h), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), ZIndex = 41, Parent = overlay,
	})
	UIKit.PopIn(panel)
	local inner = w - 10
	PageKit.Label(content, { name = 'DlgTitle', text = spec.title, size = G.big, fit = 14, color = Colors.Gold, x = 12, y = 12, w = inner - 24, h = 34, align = 'Center', z = 46 })
	local y = top
	if artPx > 0 then
		local slot = UIKit.Frame({ Name = 'Art', Size = UDim2.fromOffset(artPx, artPx), Position = UDim2.fromOffset(math.floor((inner - artPx) / 2), y), Color = Colors.InnerFill, ZIndex = 46, Parent = content })
		UIKit.Stroke(slot, Colors.BorderDark, 3)
		pcall(spec.art, slot, artPx - 8, trove)
		y += artPx + 10
	end
	if spec.note then
		PageKit.Label(content, { name = 'Note', text = spec.note, size = G.body, wrap = true, x = 24, y = y, w = w - 60, h = noteH - 10, align = 'Center', z = 46 })
		y += noteH
	end
	for i, row in ipairs(rows) do
		PageKit.Label(content, { name = 'RowLabel' .. i, text = row.label, size = G.primary, x = 30, y = y, w = math.floor(inner / 2), h = rowH, z = 46 })
		if row.cur then
			local r, rw = PageKit.Amount(content, row.cur, row.amount, { size = G.primary, px = 32, z = 46, trove = trove, color = row.color })
			r.Position = UDim2.fromOffset(inner - 30 - rw, y + math.floor((rowH - 32) / 2))
		else
			PageKit.Label(content, { name = 'RowValue' .. i, text = tostring(row.amount), size = G.primary, color = row.color, x = math.floor(inner / 2), y = y, w = math.floor(inner / 2) - 30, h = rowH, align = 'Right', z = 46 })
		end
		y += rowH
	end
	local err = PageKit.Label(content, { name = 'Error', text = '', size = G.small, color = Colors.Red, x = 20, y = y + 2, w = inner - 40, h = 26, align = 'Center', z = 46 })
	y += 34
	local bw = math.floor((inner - 60 - 20) / 2)
	local okButton, okFace
	local function press()
		if self.DialogBusy or okButton:GetAttribute('Disabled') == true then return end
		self.DialogBusy = true
		UIKit.SetButtonDisabled(okButton, true)
		err.Text = ''
		local dialog = self.Dialog
		local called, ok, text = pcall(spec.run)
		self.DialogBusy = false
		if not called then
			warn('[PixelRoyale] ' .. tostring(self.PageName) .. ' dialog: ' .. tostring(ok))
			ok, text = false, nil
		end
		if self.Dialog ~= dialog or dialog == nil then return end
		if ok then
			self:CloseConfirm()
		else
			local line = text or PageKit.Reason(nil)
			err.TextSize = PageKit.Fit(line, G.small, 12, inner - 40)
			err.Text = line
			UIKit.SetButtonDisabled(okButton, false)
		end
	end
	okButton, okFace = PageKit.Button(content, {
		name = 'Ok', x = 30, y = y, w = bw, h = G.btnH, text = spec.ok or 'OK', size = G.primary, color = spec.okColor or Colors.Green, z = 46, trove = trove,
		onPress = press,
	})
	local _, cancelFace = PageKit.Button(content, {
		name = 'Cancel', x = 30 + bw + 20, y = y, w = bw, h = G.btnH, text = 'CANCEL', size = G.primary, color = Colors.Blue, z = 46, trove = trove,
		onPress = function() self:CloseConfirm() end,
	})
	self.Dialog = overlay
	self.DialogOk = okFace
	self.DialogFocus = cancelFace
	self.DialogPress = press -- same handler as the button (dev events)
	self:Focus()
	return overlay
end

function Base:CloseConfirm()
	if self.Dialog == nil then return end
	self.Dialog = nil
	self.DialogOk = nil
	self.DialogFocus = nil
	self.DialogPress = nil
	self.DialogBusy = false
	self.DialogTrove:Clean()
	if self.Active then self:Focus() end
end

-- Robux button with the live price from Roblox. kind 'pack' | 'product' | 'pass'. Never a typed price: "COMING SOON" while there is no product id,
-- "PRICE UNAVAILABLE" when Roblox gives none. props as PageKit.Button (text is set here; prefix is written before the price).
function Base:RobuxButton(parent: GuiObject, kind: string, key: string, props)
	local ctl = self.Registry.ShopController
	local status, price = 'loading', nil
	if ctl then status, price = ctl:GetRobuxPrice(kind, key) end
	local text, disabled = 'LOADING...', true
	if status == 'price' then
		text, disabled = (props.prefix or '') .. PageKit.Commas(price) .. ' ROBUX', false
	elseif status == 'soon' then
		text = 'COMING SOON'
	elseif status == 'failed' then
		text = 'PRICE UNAVAILABLE'
	end
	local p = table.clone(props)
	p.text, p.disabled, p.color, p.name = text, disabled, props.color or Colors.Green, props.name or 'Robux'
	p.trove = props.trove or self.RenderTrove
	p.onPress = function()
		local c = self.Registry.ShopController
		if c == nil then return end
		local res = c:PromptRobux(kind, key)
		if not (res and res.ok) then PageKit.Toast(PageKit.Reason(res and res.reason or 'PROMPT_FAILED'), 'bad') end
	end
	return PageKit.Button(parent, p)
end

-- Studio-only test event in PlayerGui.PR_DevClient. fn runs only while the page is open (always = true: also while closed).
function Base:Dev(name: string, fn, always: boolean?)
	if not RunService:IsStudio() then return end
	local player = Players.LocalPlayer
	local pg = player and player:FindFirstChildOfClass('PlayerGui')
	if pg == nil then return end
	local dev = pg:FindFirstChild('PR_DevClient')
	if dev == nil then
		dev = Instance.new('Folder')
		dev.Name = 'PR_DevClient'
		dev.Parent = pg
	end
	local old = dev:FindFirstChild(name)
	if old then old:Destroy() end
	local ev = Instance.new('BindableEvent')
	ev.Name = name
	ev.Parent = dev
	self.Trove:Add(ev)
	self.Trove:Add(ev.Event:Connect(function(...)
		if self.Root ~= nil and (self.Active or always) then fn(...) end
	end))
end

function Base:Destroy()
	self:SetActive(false)
	self.RenderTrove:Destroy()
	self.DialogTrove:Destroy()
	self.Trove:Destroy()
	if self.Root then
		for _, d in ipairs(self.Root:GetDescendants()) do
			if d:IsA('GuiButton') and d.SelectionImageObject then d.SelectionImageObject:Destroy() end
		end
		self.Root:Destroy()
		self.Root = nil
	end
	self.Registry = {}
end

return PageKit
