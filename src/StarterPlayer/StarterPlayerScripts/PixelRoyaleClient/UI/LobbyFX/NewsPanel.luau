-- LobbyFX.NewsPanel (ARCHITECTURE section 31): rotating news cards from Config.NewsConfig.
-- Component interface (section 29): NewsPanel.new(parent, registry), obj:SetActive(bool), obj:Destroy().
-- obj.OnPick(link) is set by the lobby after new(): a card with a link is clickable (the card area only) and shows "OPEN >".
-- Auto-rotates every 6 s. A manual < or > press flips the card and pauses rotation for 10 s.
-- Cards slide in from the side (Quad Out, 0.22 s); the pixel page dots show the position.
-- Card art: a SpriteForge icon (icon), a ShopArt icon (shopIcon) or reward art (reward), drawn at the largest whole scale that fits.
-- timer: a live gold line under the title, refreshed once per second while active, for the visible card only.
-- timer "limited" cards are shown only while a limited bundle is on sale (checked each time a card is about to show).
-- The Heartbeat connection, the timers and all tweens exist only while active.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local UIKit = require(script.Parent.Parent.UIKit)
local Theme = require(script.Parent.Parent.Theme)
local PageKit = require(script.Parent.Parent.PageKit)
local Trove = require(ReplicatedStorage.PixelRoyale.Util.Trove)
local ShopConfig = require(ReplicatedStorage.PixelRoyale.Config.ShopConfig)
local Colors = Theme.Colors

local ROTATE_SECONDS = 6
local MANUAL_PAUSE = 10
local SLIDE_TIME = 0.22
local CONTROL_H = 44
local ACCENTS = { Gold = Colors.BorderGold, Purple = Colors.Purple, Blue = Colors.Blue, Green = Colors.Green }
local TIMER_WORST = "FIRST ONE LEAVES IN 99:59:59"

local NewsPanel = {}
NewsPanel.__index = NewsPanel

local function loadCards()
	local ok, cards = pcall(function()
		return require(ReplicatedStorage.PixelRoyale.Config.NewsConfig)
	end)
	if ok and type(cards) == "table" and #cards > 0 then
		return cards
	end
	return { { id = "none", title = "NO NEWS RIGHT NOW", body = "Check back after your next match.", accent = "Gold" } }
end

-- Text sizes for the desktop panel or the phone overlay (ARCHITECTURE 38a on phone).
local function sizesFor(phone: boolean)
	if phone then
		local P = UIKit.PhoneText
		return { titleMax = P.Primary, titleMin = P.Secondary, bodyMax = P.Secondary, bodyMin = P.Secondary,
			timerMax = P.Secondary, timerMin = P.Secondary, hint = P.Secondary }
	end
	return { titleMax = 24, titleMin = 12, bodyMax = 18, bodyMin = 12, timerMax = 14, timerMin = 12, hint = 14 }
end

local function progressReady(pc): boolean
	return pc ~= nil and pc:GetState() ~= nil
end

-- Clock of the progress calendar: ProgressController:Now() once its state is in, the server clock before that.
local function clockOf(pc): number
	if progressReady(pc) then
		return pc:Now()
	end
	return workspace:GetServerTimeNow()
end

-- Seconds until the soonest-ending limited bundle on sale now, and its name; nil when none is on sale.
local function limitedLeft(pc): (number?, string?)
	local now = clockOf(pc)
	local best, bestName = nil, nil
	for _, p in ipairs(ShopConfig.Products) do
		if p.kind == "limited" and ShopConfig.InWindow(p, now) then
			local _, to = ShopConfig.Window(p)
			if to and (best == nil or to < best) then
				best, bestName = to, p.name
			end
		end
	end
	if best == nil then
		return nil, nil
	end
	return math.max(0, best - now), bestName
end

-- Draws a SpriteForge item icon centred in a square holder, at the sprite's own aspect ratio. The art goes into trove.
local function mountIcon(holder, iconId, rarity, trove)
	local pr = ReplicatedStorage:FindFirstChild("PixelRoyale")
	if not pr then return end
	local okForge, forge = pcall(require, pr.Sprites.SpriteForge)
	local okRender, renderer = pcall(require, pr.Sprites.SpriteRenderer)
	if not okForge or not okRender then return end
	local okSet, set = pcall(forge.BuildItem, iconId, rarity or "Common")
	if not okSet or type(set) ~= "table" then return end
	local inner = UIKit.Frame({ Name = "Art", Size = UDim2.fromScale(0.8, 0.8), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Transparency = 1, ZIndex = 7, Parent = holder })
	trove:Add(inner)
	local ratio = Instance.new("UIAspectRatioConstraint")
	ratio.AspectRatio = set.width / set.height
	ratio.AspectType = Enum.AspectType.FitWithinMaxSize
	ratio.Parent = inner
	renderer.Mount(inner, set, "default", 1)
end

function NewsPanel.new(parent, registry)
	local self = setmetatable({}, NewsPanel)
	self.Registry = registry or {}
	self.Trove = Trove.new()
	self.dotTrove = Trove.new()
	self.t = 0
	self.index = 1
	self.nextAt = ROTATE_SECONDS
	self.nextTick = 1
	self.conn = nil
	self.conns = {}
	self.tweens = {}
	self.pages = {}
	self.dots = {}
	self.dotSig = ""
	self.cards = loadCards()
	self.OnPick = nil

	local panel, content = UIKit.Panel({ Name = "NewsPanel", Size = UDim2.fromScale(1, 1), Accent = Colors.BorderGold, ZIndex = 5, Parent = parent })
	self.Root = panel

	local area = UIKit.Frame({ Name = "CardArea", Size = UDim2.new(1, -24, 1, -(CONTROL_H + 24)), Position = UDim2.fromOffset(12, 12), Transparency = 1, ZIndex = 6, Parent = content })
	area.ClipsDescendants = true
	self.Area = area

	for i, card in ipairs(self.cards) do
		local accent = ACCENTS[card.accent] or Colors.BorderGold
		local hasArt = type(card.icon) == "string" or type(card.shopIcon) == "string" or type(card.reward) == "table"
		local page = UIKit.Frame({ Name = "Card" .. i, Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 6, Visible = false, Parent = area })
		local record = { index = i, card = card, frame = page, accent = accent, artPx = 0, artTrove = Trove.new() }
		self.Trove:Add(function() record.artTrove:Destroy() end)
		local textX = hasArt and 0.3 or 0
		if hasArt then
			local holder = UIKit.Frame({ Name = "Icon", Size = UDim2.new(0.26, 0, 0.9, 0), AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 10, 0.5, 0), Color = Colors.InnerFill, ZIndex = 6, Parent = page })
			UIKit.Stroke(holder, accent, 2)
			local ratio = Instance.new("UIAspectRatioConstraint")
			ratio.AspectRatio = 1
			ratio.AspectType = Enum.AspectType.FitWithinMaxSize
			ratio.Parent = holder
			record.holder = holder
			table.insert(self.conns, holder:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
				self:_mountArt(record)
			end))
		end
		local text = UIKit.Frame({ Name = "Text", Size = UDim2.new(1 - textX, hasArt and -8 or 0, 1, 0), Position = UDim2.new(textX, hasArt and 8 or 0, 0, 0), Transparency = 1, ZIndex = 6, Parent = page })
		record.text = text
		local titleColor = accent:Lerp(Colors.White, 0.35)
		record.title = UIKit.TextLabel({ Name = "Title", Text = card.title or "", TextColor = titleColor, XAlign = Enum.TextXAlignment.Left, TextWrapped = true, TextSize = 20, ZIndex = 6, Parent = text })
		record.body = UIKit.TextLabel({ Name = "Body", Text = card.body or "", XAlign = Enum.TextXAlignment.Left, YAlign = Enum.TextYAlignment.Top, TextWrapped = true, TextSize = 18, ZIndex = 6, Parent = text })
		if card.timer ~= nil then
			record.timer = UIKit.TextLabel({ Name = "Timer", Text = "", TextColor = Colors.Gold, XAlign = Enum.TextXAlignment.Left, TextSize = 14, ZIndex = 6, Parent = text })
		end
		if card.link ~= nil then
			record.hint = UIKit.TextLabel({ Name = "Open", Text = "OPEN >", TextColor = Colors.Gold, XAlign = Enum.TextXAlignment.Right, YAlign = Enum.TextYAlignment.Bottom, TextSize = 14, ZIndex = 6, Parent = text })
			PageKit.Hit(page, function()
				if self.OnPick ~= nil then
					self.OnPick(card.link)
				end
			end, self.Trove, 14)
		end
		self.pages[i] = record
		table.insert(self.conns, text:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
			self:_fitPage(record)
		end))
		self:_fitPage(record)
		self:_mountArt(record)
	end

	-- Controls: < button, page dots, > button.
	local controls = UIKit.Frame({ Name = "Controls", Size = UDim2.new(1, -24, 0, CONTROL_H), Position = UDim2.new(0, 12, 1, -(CONTROL_H + 12)), Transparency = 1, ZIndex = 6, Parent = content })
	local prev, prevFace = UIKit.Button({ Name = "Prev", Size = UDim2.fromOffset(56, CONTROL_H), Text = "<", TextSize = 24, Color = Colors.Purple, ZIndex = 6, Parent = controls })
	local nextBtn, nextFace = UIKit.Button({ Name = "Next", Size = UDim2.fromOffset(56, CONTROL_H), Position = UDim2.new(1, -56, 0, 0), Text = ">", TextSize = 24, Color = Colors.Purple, ZIndex = 6, Parent = controls })
	local dotRow = UIKit.Frame({ Name = "Dots", Size = UDim2.new(1, -140, 1, 0), Position = UDim2.fromOffset(70, 0), Transparency = 1, ZIndex = 6, Parent = controls })
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.Padding = UDim.new(0, 10)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = dotRow
	self.dotRow = dotRow

	local function step(dir)
		if #self.cards < 2 then return end
		local nxt = self:_nextAvailable(self.index, dir)
		if nxt then
			self:_show(nxt, dir)
		end
		self.nextAt = self.t + MANUAL_PAUSE
	end
	table.insert(self.conns, prevFace.Activated:Connect(function() step(-1) end))
	table.insert(self.conns, nextFace.Activated:Connect(function() step(1) end))
	self.Prev = prev
	self.Next = nextBtn

	self.index = self:_nextAvailable(0, 1) or 1
	self:_refreshDots()
	self:_applyState(self.index)
	UIKit.AssignSelectionImages(panel)
	return self
end

-- Whether card i may show now. timer "limited" needs a limited bundle on sale.
function NewsPanel:_available(i: number): boolean
	local card = self.cards[i]
	if card == nil then return false end
	if card.timer == "limited" then
		return limitedLeft(self.Registry.ProgressController) ~= nil
	end
	return true
end

-- Next card that may show, from `from` in direction dir (wraps). from = 0 starts at card 1.
function NewsPanel:_nextAvailable(from: number, dir: number): number?
	local n = #self.cards
	local i = from
	for _ = 1, n do
		i = ((i - 1 + dir) % n) + 1
		if self:_available(i) then
			return i
		end
	end
	return nil
end

-- Pixel font sizes and the layout of the text column, in logical px. Title: top 30 %; timer line under it; body under that,
-- the OPEN hint row at the bottom. Sizes are the largest that fit, never below the floor (12 desktop, 20 phone).
function NewsPanel:_fitPage(record)
	local text = record.text
	local L = UIKit.LogicalSize(text)
	if text.AbsoluteSize.X <= 0 or L.X <= 0 or L.Y <= 0 then return end
	local phone = UIKit.IsPhone()
	local S = sizesFor(phone)
	local W, H = math.floor(L.X), math.floor(L.Y)
	local titleBox = math.floor(H * 0.3)
	local timerH = record.timer and (phone and 26 or 18) or 0
	local hintH = record.hint and (S.hint + 6) or 0
	local bodyTop = titleBox + timerH + 4
	local bodyH = math.max(1, H - bodyTop - hintH)

	local ts = S.titleMax
	while ts > S.titleMin and PageKit.TextH(record.card.title or "", ts, W) > titleBox do ts -= 1 end
	record.title.TextSize = ts
	record.title.Position = UDim2.fromOffset(0, 0)
	record.title.Size = UDim2.fromOffset(W, math.max(1, titleBox))

	local bs = S.bodyMax
	while bs > S.bodyMin and PageKit.TextH(record.card.body or "", bs, W) > bodyH do bs -= 1 end
	record.body.TextSize = bs
	record.body.Position = UDim2.fromOffset(0, bodyTop)
	record.body.Size = UDim2.fromOffset(W, bodyH)

	if record.timer then
		local tsz = S.timerMax
		while tsz > S.timerMin and PageKit.TextW(TIMER_WORST, tsz) > W do tsz -= 1 end
		record.timer.TextSize = tsz
		record.timer.Position = UDim2.fromOffset(0, titleBox)
		record.timer.Size = UDim2.fromOffset(W, timerH)
	end
	if record.hint then
		record.hint.TextSize = S.hint
		record.hint.Position = UDim2.fromOffset(0, H - hintH)
		record.hint.Size = UDim2.fromOffset(W, hintH)
	end

	if phone then
		for _, btn in ipairs({ self.Prev, self.Next }) do
			local face = btn and UIKit.Face(btn)
			if face and face.TextSize ~= UIKit.PhoneText.Primary then
				face.TextScaled = false
				face.TextSize = UIKit.PhoneText.Primary
			end
		end
	end
end

-- Draws the card art in its holder at the largest whole scale that fits (called when the holder size changes).
function NewsPanel:_mountArt(record)
	local holder = record.holder
	if holder == nil or holder.Parent == nil then return end
	local L = UIKit.LogicalSize(holder)
	local px = math.floor(math.min(L.X, L.Y)) - 12
	if px < 8 or px == record.artPx then return end
	record.artPx = px
	record.artTrove:Clean()
	local card = record.card
	if type(card.icon) == "string" then
		mountIcon(holder, card.icon, card.iconRarity, record.artTrove)
	elseif type(card.shopIcon) == "string" then
		PageKit.Icon(holder, card.shopIcon, px, record.artTrove, true)
	elseif type(card.reward) == "table" then
		PageKit.RewardArt(holder, card.reward, px, px, record.artTrove, true)
	end
end

-- Dots for the cards that may show now; rebuilt only when that set changes.
function NewsPanel:_refreshDots()
	local list = {}
	for i = 1, #self.cards do
		if self:_available(i) then
			table.insert(list, i)
		end
	end
	local sig = table.concat(list, ",")
	if sig ~= self.dotSig then
		self.dotSig = sig
		self.dotTrove:Clean()
		self.dots = {}
		for _, i in ipairs(list) do
			local dot = UIKit.Frame({ Name = "Dot" .. i, Size = UDim2.fromOffset(12, 12), Color = Colors.Grey, ZIndex = 7, LayoutOrder = i, Parent = self.dotRow })
			self.dotTrove:Add(dot)
			self.dots[i] = dot
		end
	end
	self:_paintDots(self.index)
end

function NewsPanel:_paintDots(index: number)
	for i, dot in pairs(self.dots) do
		dot.BackgroundColor3 = (i == index) and Colors.Gold or Colors.Grey
	end
end

-- Sets the page, dots and accent without animating (used at start and when inactive).
function NewsPanel:_applyState(index)
	for i, page in ipairs(self.pages) do
		page.frame.Position = UDim2.fromScale(0, 0)
		page.frame.Visible = (i == index)
	end
	self:_paintDots(index)
	local page = self.pages[index]
	if page then
		UIKit.SetPanelAccent(self.Root, page.accent)
	end
end

function NewsPanel:_cancelTweens()
	for _, tw in ipairs(self.tweens) do
		tw:Cancel()
	end
	self.tweens = {}
end

-- Slides to card `newIndex`: dir = 1 comes from the right, -1 from the left. Cards that may not show are refused.
function NewsPanel:_show(newIndex, dir)
	if newIndex == self.index or not self.pages[newIndex] then return end
	if not self:_available(newIndex) then return end
	self:_cancelTweens()
	local oldPage = self.pages[self.index]
	local newPage = self.pages[newIndex]
	for i, page in ipairs(self.pages) do
		if i ~= newIndex and i ~= self.index then
			page.frame.Visible = false
		end
	end
	if oldPage and oldPage.frame ~= newPage.frame then
		oldPage.frame.Position = UDim2.fromScale(0, 0)
		local out = UIKit.Tween(oldPage.frame, { Position = UDim2.fromScale(-dir, 0) }, SLIDE_TIME)
		table.insert(self.tweens, out)
		out.Completed:Connect(function(state)
			if state == Enum.PlaybackState.Completed and oldPage.frame.Parent then
				oldPage.frame.Visible = false
			end
		end)
	end
	newPage.frame.Visible = true
	newPage.frame.Position = UDim2.fromScale(dir, 0)
	table.insert(self.tweens, UIKit.Tween(newPage.frame, { Position = UDim2.fromScale(0, 0) }, SLIDE_TIME))
	self.index = newIndex
	self:_refreshDots()
	UIKit.SetPanelAccent(self.Root, newPage.accent)
	self:_updateTimer()
end

-- Live text of a card's timer line ("" when the progress state is not in yet).
function NewsPanel:_timerText(card): string
	local pc = self.Registry.ProgressController
	if not progressReady(pc) then return "" end
	if card.timer == "season" then
		return "ENDS IN " .. PageKit.Countdown(pc:SeasonLeft())
	elseif card.timer == "daily" then
		return "NEW QUESTS IN " .. PageKit.Countdown(pc:DailyLeft())
	elseif card.timer == "limited" then
		local left = limitedLeft(pc)
		if left then
			return "FIRST ONE LEAVES IN " .. PageKit.Countdown(left)
		end
	end
	return ""
end

function NewsPanel:_updateTimer()
	local page = self.pages[self.index]
	if page == nil or page.timer == nil then return end
	page.timer.Text = self:_timerText(page.card)
end

-- Once per second while active: dots, a limited card that just ended, the visible timer.
function NewsPanel:_tick()
	self:_refreshDots()
	if not self:_available(self.index) then
		local nxt = self:_nextAvailable(self.index, 1)
		if nxt then
			self:_show(nxt, 1)
		end
	end
	self:_updateTimer()
end

function NewsPanel:_update(dt)
	self.t += dt
	if #self.cards > 1 and self.t >= self.nextAt then
		self.nextAt = self.t + ROTATE_SECONDS
		local nxt = self:_nextAvailable(self.index, 1)
		if nxt then
			self:_show(nxt, 1)
		end
	end
	if self.t >= self.nextTick then
		self.nextTick = self.t + 1
		self:_tick()
	end
end

function NewsPanel:SetActive(active)
	active = active and true or false
	if active then
		if not self.conn then
			self.nextAt = self.t + ROTATE_SECONDS
			self.nextTick = self.t + 1
			self.conn = RunService.Heartbeat:Connect(function(dt)
				self:_update(dt)
			end)
			self:_tick()
		end
	else
		if self.conn then
			self.conn:Disconnect()
			self.conn = nil
		end
		self:_cancelTweens()
		self:_applyState(self.index)
	end
end

function NewsPanel:Destroy()
	self:SetActive(false)
	for _, c in ipairs(self.conns) do
		c:Disconnect()
	end
	self.conns = {}
	self.dotTrove:Destroy()
	self.Trove:Destroy()
	self.dots = {}
	if self.Root then
		self.Root:Destroy()
		self.Root = nil
	end
	self.Registry = {}
end

return NewsPanel
