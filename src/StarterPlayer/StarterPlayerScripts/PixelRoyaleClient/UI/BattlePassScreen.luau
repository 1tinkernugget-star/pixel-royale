-- BattlePassScreen (ARCHITECTURE 67b, PASS-UI): the season's battle pass page. It only draws ProgressController's state and calls
-- its Claim / ClaimAll / BuyPass; the server decides every tier, claim and balance. Tier columns are virtualised: only the columns
-- in view plus 2 on each side exist.
local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local RunService = game:GetService('RunService')
local TweenService = game:GetService('TweenService')
local UserInputService = game:GetService('UserInputService')

local PageKit = require(script.Parent.PageKit)
local UIKit = require(script.Parent.UIKit)
local Theme = require(script.Parent.Theme)
local Trove = require(ReplicatedStorage.PixelRoyale.Util.Trove)
local BattlePassConfig = require(ReplicatedStorage.PixelRoyale.Config.BattlePassConfig)
local ShopConfig = require(ReplicatedStorage.PixelRoyale.Config.ShopConfig)

local Colors = Theme.Colors
local Page = PageKit.Class('BattlePassScreen')

local TIERS = BattlePassConfig.Tiers
local RAIL_H = 44
local RAIL_GAP = 6
local CARD_PAD = 5
local CARD_COIN = Color3.fromRGB(70, 52, 20)
local CARD_GEM = Color3.fromRGB(16, 56, 72)
local CHIP_BOOST = Color3.fromRGB(47, 150, 70)
local PULSE_ON = Color3.fromRGB(255, 244, 190)

-- Optional modules: nil while they are not in the place.
local function optional(getter)
	local ok, mod = pcall(getter)
	if ok then return mod end
	return nil
end
local function ui(name: string)
	return optional(function() return require(script.Parent[name]) end)
end
local function sprites(name: string)
	return optional(function() return require(ReplicatedStorage.PixelRoyale.Sprites[name]) end)
end

local function balance(name: string): number
	local p = Players.LocalPlayer
	local v = p and p:GetAttribute(name)
	return if type(v) == 'number' then v else 0
end

-- pair = { container, face } from PageKit.Button. Text keeps at least minSize; the button is greyed when not enabled.
local function setBtn(pair, text: string, enabled: boolean, size: number, minSize: number)
	local container, face = pair[1], pair[2]
	face.Text = text
	face.TextSize = PageKit.Fit(text, size, minSize, container.Size.X.Offset - 20)
	UIKit.SetButtonDisabled(container, not enabled)
end

local function keyOf(set): string
	local out = {}
	for t = 1, TIERS do
		if set[t] then table.insert(out, tostring(t)) end
	end
	return table.concat(out, ',')
end

local function secondsLeft(ctl): number?
	if ctl == nil or type(ctl.SeasonLeft) ~= 'function' then return nil end
	local ok, v = pcall(ctl.SeasonLeft, ctl)
	return if ok and type(v) == 'number' then v else nil
end

local function reasonOf(ctl)
	if ctl == nil or type(ctl.GetReason) ~= 'function' then return nil end
	local ok, r = pcall(ctl.GetReason, ctl)
	return if ok then r else nil
end

function Page:Build()
	local G = self.G
	local Body = self.Body
	self.Cols = {}
	self.Pending = {}
	self.PulseSet = {}
	self.PulsePhase = -1
	self.WinFirst, self.WinLast = 1, 0
	self.ScrollAt = 0
	self.Claimed = { Free = {}, Premium = {} }
	self.Tier, self.Premium = 1, false
	self.IconTrove = Trove.new()
	self.OverlayTrove = Trove.new()
	self.HiTrove = Trove.new()
	self.Trove:Add(self.IconTrove)
	self.Trove:Add(self.OverlayTrove)
	self.Trove:Add(self.HiTrove)
	self.Trove:Add(function()
		if self.Preview then
			pcall(self.Preview.Destroy)
			self.Preview = nil
		end
	end)
	self.Trove:Add(RunService.Heartbeat:Connect(function() self:_tick() end))
	self.Trove:Add(UserInputService.InputChanged:Connect(function(input) self:_wheel(input) end))

	-- Top band: tier shield, tier, XP bar, chips, and the three buttons.
	local band, bandC = UIKit.Panel({ Name = 'Band', Size = UDim2.fromOffset(10, 10), ZIndex = 8, Parent = Body })
	self.Band, self.BandC = band, bandC
	self.ShieldHolder = UIKit.Frame({ Name = 'Shield', Size = UDim2.fromOffset(92, 92), Transparency = 1, ZIndex = 10, Parent = bandC })
	self.ShieldTrove = Trove.new()
	self.Trove:Add(self.ShieldTrove)
	self.ShieldNum = PageKit.Label(self.ShieldHolder, { name = 'ShieldNum', text = '', size = G.big, w = 92, h = 92, align = 'Center', z = 40 })
	self.TierLbl = PageKit.Label(bandC, { name = 'TierLbl', text = '', size = G.big, w = 400, h = 40, z = 10 })
	self.XPRoot, self.XPFill, self.XPText = PageKit.Bar(bandC, { name = 'XP', w = 300, h = 22, value = 0, text = '', size = G.small, z = 10, color = PageKit.XP, segments = 12 })
	self.ChipBoost = UIKit.Frame({ Name = 'ChipBoost', Color = CHIP_BOOST, ZIndex = 10, Parent = bandC })
	UIKit.Stroke(self.ChipBoost, Colors.BorderDark, 2)
	self.ChipBoostText = PageKit.Label(self.ChipBoost, { name = 'Text', text = '', size = G.small, w = 200, h = 24, align = 'Center', z = 12 })
	self.ChipFinal = UIKit.Frame({ Name = 'ChipFinal', Color = Colors.Gold, ZIndex = 10, Parent = bandC })
	UIKit.Stroke(self.ChipFinal, Colors.BorderDark, 2)
	self.ChipFinalText = PageKit.Label(self.ChipFinal, { name = 'Text', text = '', size = G.small, color = Colors.BorderDark, w = 200, h = 24, align = 'Center', z = 12 })
	self.ClaimAllBtn = { PageKit.Button(bandC, { name = 'ClaimAll', w = 250, h = G.btnH, text = 'CLAIM ALL', size = G.primary, color = Colors.Gold, textColor = Colors.BorderDark, z = 12, trove = self.Trove, onPress = function() self:_claimAll() end }) }
	self.PremBtn = { PageKit.Button(bandC, { name = 'Premium', w = 250, h = G.btnH, text = 'GET PREMIUM', size = G.primary, color = Colors.Purple, z = 12, trove = self.Trove, onPress = function() self:_openPremium() end }) }
	self.TiersBtn = { PageKit.Button(bandC, { name = 'Tiers', w = 210, h = G.btnH, text = 'BUY TIERS', size = G.primary, color = Colors.Blue, z = 12, trove = self.Trove, onPress = function() self:_openTiers() end }) }

	-- Row heads at the left of the track.
	self.HeadFree = self:_head('HeadFree', 'FREE')
	self.HeadRail = self:_head('HeadRail', 'TIER')
	self.HeadPrem = self:_head('HeadPrem', 'PREMIUM')
	self.HeadLock = UIKit.Frame({ Name = 'Lock', Transparency = 1, ZIndex = 9, Parent = self.HeadPrem })
	PageKit.Icon(self.HeadLock, 'Lock', 24, self.Trove, true)

	-- Track: 100 columns in a sideways ScrollingFrame, only the visible ones exist.
	self.Track = PageKit.Scroll(Body, 'Track', { dir = 'X', stack = false, bar = 8, z = 6 })
	self.Selector = UIKit.Frame({ Name = 'Selector', Transparency = 1, ZIndex = 30, Parent = self.Track })
	UIKit.Stroke(self.Selector, Colors.Gold, 3)
	self.Trove:Add(self.Track:GetPropertyChangedSignal('CanvasPosition'):Connect(function()
		self.ScrollAt = os.clock()
		self:_sync()
	end))

	-- Detail panel at the right.
	local detail, detailC = UIKit.Panel({ Name = 'Detail', Size = UDim2.fromOffset(10, 10), ZIndex = 8, Parent = Body })
	self.Detail, self.DetailC = detail, detailC
	self.Stage = UIKit.Frame({ Name = 'Stage', Color = Colors.InnerFill, ZIndex = 10, Parent = detailC })
	UIKit.Stroke(self.Stage, Colors.BorderDark, 3)
	self.CoinHolder = UIKit.Frame({ Name = 'Coin', Transparency = 1, ZIndex = 12, Parent = detailC })
	self.DName = PageKit.Label(detailC, { name = 'Name', text = '', size = G.primary, w = 200, h = 30, z = 10 })
	self.DStrip = UIKit.Frame({ Name = 'Strip', Color = Colors.Purple, ZIndex = 10, Parent = detailC })
	self.DStripText = PageKit.Label(self.DStrip, { name = 'Text', text = '', size = G.small, color = Colors.BorderDark, w = 200, h = 24, align = 'Center', z = 12 })
	self.DDesc = PageKit.Label(detailC, { name = 'Desc', text = '', size = G.body, wrap = true, w = 200, h = 40, z = 10 })
	self.DTier = PageKit.Label(detailC, { name = 'Tier', text = '', size = G.small, color = Colors.Gold, w = 200, h = 24, z = 10 })
	self.DBtn = { PageKit.Button(detailC, { name = 'Action', w = 200, h = G.btnH, text = '', size = G.primary, color = Colors.Gold, textColor = Colors.BorderDark, z = 12, trove = self.Trove, onPress = function()
		if self.DetailAction then self.DetailAction() end
	end }) }

	self.HiHolder = UIKit.Frame({ Name = 'Highlights', Transparency = 1, ZIndex = 8, Parent = Body })
	self.Msg = PageKit.Label(Body, { name = 'Msg', text = '', size = G.big, wrap = true, align = 'Center', w = 300, h = 80, z = 8 })
	self.Msg.Visible = false
	self:_makePreview()

	self:Dev('PassScroll', function(t) if tonumber(t) then self:_scrollTo(math.floor(tonumber(t))) end end)
	self:Dev('PassSelect', function(track, t)
		if (track == 'Free' or track == 'Premium') and tonumber(t) then
			self:_select(track, math.floor(tonumber(t)))
			self:_scrollTo(math.floor(tonumber(t)))
		end
	end)
	self:Dev('PassClaim', function() if self.DetailAction then self.DetailAction() end end)
	self:Dev('PassClaimAll', function() self:_claimAll() end)
	self:Dev('PassPremium', function() self:_openPremium() end)
	self:Dev('PassTiers', function(n) self:_openTiers(tonumber(n)) end)
	self:Dev('PassGem', function() if self.GemPress then self.GemPress() end end)
	self:Dev('PassConfirm', function() if self.DialogPress then self.DialogPress() end end)
	self:Dev('PassClose', function() self:CloseOverlay() end)
end

function Page:_head(name: string, text: string)
	local f = UIKit.Frame({ Name = name, Color = Colors.InnerFill, ZIndex = 7, Parent = self.Body })
	UIKit.Stroke(f, Colors.BorderDark, 2)
	PageKit.Label(f, { name = 'Text', text = text, size = self.G.small, w = 100, h = 30, align = 'Center', z = 9 })
	return f
end

function Page:_makePreview()
	local L = ui('LockerScreen')
	if L and type(L.NewPreview) == 'function' then
		local ok, pv = pcall(L.NewPreview, self.Stage, self.Registry.CosmeticController)
		if ok then self.Preview = pv end
	end
end

-- Mouse wheel over the track scrolls it sideways.
function Page:_wheel(input)
	if not self.Active or self.Cfg == nil or self.Track == nil then return end
	if input.UserInputType ~= Enum.UserInputType.MouseWheel then return end
	local track = self.Track
	local m = UserInputService:GetMouseLocation()
	local p, s = track.AbsolutePosition, track.AbsoluteSize
	if m.X < p.X or m.X > p.X + s.X or m.Y < p.Y or m.Y > p.Y + s.Y then return end
	local cp = track.CanvasPosition
	track.CanvasPosition = Vector2.new(cp.X - input.Position.Z * self.ColW * 0.5, 0)
	self.ScrollAt = os.clock()
end

function Page:Layout()
	local G, W, H, BodyH, phone = self.G, self.W, self.H, self.BodyH, self.Phone
	local pad = G.pad
	self.BandH = if phone then 102 else 116
	self.HeadW = if phone then 130 else 120
	self.DetailW = if phone then 380 else 300
	self.ShowHi = (not phone) and BodyH >= 560
	local hiH = if self.ShowHi then 72 else 0
	local top = self.BandH + G.gap
	local regionH = BodyH - top - (if self.ShowHi then hiH + G.gap + 4 else 0)
	self.CardH = math.max(60, math.floor((regionH - RAIL_H - 2 * RAIL_GAP) / 2))
	self.RailY = self.CardH + RAIL_GAP
	self.PremY = self.RailY + RAIL_H + RAIL_GAP
	self.TrackH = self.PremY + self.CardH
	self.ColW = if phone then 150 else 132
	self.TrackTop = top
	self.DetailX = W - pad - self.DetailW
	self.TrackX = self.HeadW + G.gap
	self.TrackW = self.DetailX - G.gap - self.TrackX
	self.HiY = BodyH - hiH - 4

	-- band
	PageKit.Box(self.Band, 0, 0, W, self.BandH)
	local btnY = math.floor((self.BandH - G.btnH) / 2)
	local tw = if phone then 230 else 210
	local pw = if phone then 270 else 250
	local tiersX = W - 24 - tw
	local premX = tiersX - 10 - pw
	local claimX = premX - 10 - pw
	PageKit.Box(self.TiersBtn[1], tiersX, btnY, tw, G.btnH)
	PageKit.Box(self.PremBtn[1], premX, btnY, pw, G.btnH)
	PageKit.Box(self.ClaimAllBtn[1], claimX, btnY, pw, G.btnH)
	PageKit.Box(self.ShieldHolder, 14, math.floor((self.BandH - 92) / 2), 92, 92)
	PageKit.Box(self.ShieldNum, 0, 0, 92, 92)
	PageKit.Box(self.TierLbl, 122, if phone then 4 else 8, math.max(200, claimX - 140), G.big + 14)
	PageKit.Box(self.XPRoot, 122, if phone then 44 else 50, math.max(160, claimX - 122 - 24), 22)
	self.ChipY = if phone then 70 else 82
	self.ChipH = if phone then 24 else 26

	-- heads
	PageKit.Box(self.HeadFree, 0, top, self.HeadW - 6, self.CardH)
	PageKit.Box(self.HeadRail, 0, top + self.RailY, self.HeadW - 6, RAIL_H)
	PageKit.Box(self.HeadPrem, 0, top + self.PremY, self.HeadW - 6, self.CardH)
	PageKit.Box(self.HeadLock, math.floor((self.HeadW - 6 - 24) / 2), 10, 24, 24)
	for _, head in ipairs({ self.HeadFree, self.HeadRail, self.HeadPrem }) do
		local text = head:FindFirstChild('Text')
		if text then PageKit.Box(text, 0, 0, self.HeadW - 6, head.Size.Y.Offset) end
	end

	-- track
	PageKit.Box(self.Track, self.TrackX, top, self.TrackW, self.TrackH)
	self.Track.CanvasSize = UDim2.fromOffset(TIERS * self.ColW, self.TrackH)

	-- detail panel
	local DW = self.DetailW - 12
	PageKit.Box(self.Detail, self.DetailX, top, self.DetailW, self.TrackH)
	local dBtnY = self.TrackH - 16 - G.btnH
	local S
	if phone then
		S = math.min(140, dBtnY - 100)
		PageKit.Box(self.Stage, 8, 8, S, S)
		PageKit.Box(self.CoinHolder, 8, 8, S, S)
		-- Name and tier right of the stage, rarity strip and description across the panel under it.
		local tx, tww = S + 18, DW - S - 26
		PageKit.Box(self.DName, tx, 8, tww, 66)
		PageKit.Box(self.DTier, tx, 84, tww, 48)
		PageKit.Box(self.DStrip, 8, S + 14, DW - 16, 28)
		PageKit.Box(self.DDesc, 8, S + 46, DW - 16, math.max(20, dBtnY - S - 52))
	else
		S = math.min(DW - 16, dBtnY - 170)
		local sx = math.floor((DW - S) / 2)
		PageKit.Box(self.Stage, sx, 8, S, S)
		PageKit.Box(self.CoinHolder, sx, 8, S, S)
		PageKit.Box(self.DName, 8, S + 16, DW - 16, 30)
		PageKit.Box(self.DStrip, 8, S + 50, DW - 16, 24)
		PageKit.Box(self.DDesc, 8, S + 80, DW - 16, 42)
		PageKit.Box(self.DTier, 8, S + 126, DW - 16, 24)
	end
	PageKit.Box(self.DBtn[1], 8, dBtnY, DW - 16, G.btnH)
	PageKit.Box(self.DStripText, 0, 0, self.DStrip.Size.X.Offset, self.DStrip.Size.Y.Offset)
	self.DName.TextWrapped = phone
	self.DTier.TextWrapped = phone
	for _, label in ipairs({ self.DName, self.DDesc, self.DTier }) do label.TextYAlignment = if phone then Enum.TextYAlignment.Top else Enum.TextYAlignment.Center end
	self.StageS = S

	PageKit.Box(self.HiHolder, self.TrackX, self.HiY, self.TrackW, hiH)
	PageKit.Box(self.Msg, 60, math.floor(BodyH / 2) - 60, W - 120, 120)

	self.VisKey = nil
	self:_clearCols()
	self:_clearHighlights()
end

function Page:_setVisible(show: boolean)
	for _, obj in ipairs({ self.Band, self.Track, self.HeadFree, self.HeadRail, self.HeadPrem, self.Detail, self.HiHolder }) do
		obj.Visible = show
	end
	self.Msg.Visible = not show
	if not show then
		self:_clearCols()
		self:_clearHighlights()
		self.VisKey = nil
	end
end

function Page:_showMessage(text: string)
	self:CloseOverlay()
	self.Cfg = nil
	self:_setVisible(false)
	self.Msg.Text = text
	self.Msg.TextSize = self.G.big
	self.Sub.Text = ''
end

function Page:Render()
	self:_hook()
	local ctl = self.Registry.ProgressController
	self:SetTitle('BATTLE PASS')
	local state = nil
	local status = 'loading'
	if ctl ~= nil then
		local ok, s = pcall(ctl.GetState, ctl)
		if ok then state = s end
		local ok2, st = pcall(ctl.GetStatus, ctl)
		if ok2 and type(st) == 'string' then status = st end
	end
	if type(state) ~= 'table' then
		local text = 'LOADING THE BATTLE PASS...'
		if status == 'failed' then text = PageKit.Reason(reasonOf(ctl)) end
		self:_showMessage(text)
		return
	end
	local pass = state.pass
	local cfg = if type(pass) == 'table' then BattlePassConfig.GetPass(pass.index) else nil
	if cfg == nil then
		self:_showMessage('THE NEXT BATTLE PASS IS NOT OUT YET')
		return
	end
	self:_showPass(ctl, state, pass, cfg)
end

function Page:_seasonText(ctl, cfg)
	local left = secondsLeft(ctl)
	local index = if self.Season and type(self.Season.index) == 'number' then self.Season.index else cfg.index
	local ends = if left then 'ENDS IN ' .. PageKit.Countdown(left) else 'ENDS IN --'
	return string.format('SEASON %d: %s   %s', index, cfg.name, ends)
end

function Page:_showPass(ctl, state, pass, cfg)
	self:_setVisible(true)
	self.Msg.Visible = false
	self.Cfg = cfg
	self.Pass = pass
	self.Season = state.season
	self.Tier = math.clamp(math.floor(tonumber(pass.tier) or 1), 1, TIERS)
	self.Premium = pass.premium == true
	self.Claimed = { Free = {}, Premium = {} }
	for _, track in ipairs({ 'Free', 'Premium' }) do
		local list = if type(pass.claimed) == 'table' and type(pass.claimed[track]) == 'table' then pass.claimed[track] else {}
		for _, t in ipairs(list) do
			if type(t) == 'number' then self.Claimed[track][math.floor(t)] = true end
		end
	end
	local n = 0
	for t = 1, TIERS do
		if self:_isClaimable('Free', t) then n += 1 end
		if self:_isClaimable('Premium', t) then n += 1 end
	end
	self.ClaimableCount = n

	-- Everything the columns draw. XP changes do not touch the cards.
	local key = table.concat({ tostring(pass.index), tostring(self.Tier), tostring(self.Premium), keyOf(self.Claimed.Free), keyOf(self.Claimed.Premium), tostring(self.W), tostring(self.H), tostring(self.Phone) }, '|')
	if key ~= self.VisKey then
		self.VisKey = key
		self:_clearCols()
	end

	if self.PickOnOpen then
		self.PickOnOpen = false
		self:_pickTarget()
		self:_scrollTo(self.SelTier)
	end
	self.Sub.Text = self:_seasonText(ctl, cfg)
	self:Tick(self.Sub, function() return self:_seasonText(ctl, cfg) end)
	self:_renderBand(cfg)
	self:_renderHighlights()
	self:_renderDetail()
	self:_sync()
end

function Page:_renderBand(cfg)
	local G = self.G
	local pass = self.Pass
	local tier = self.Tier
	self.TierLbl.Text = 'TIER ' .. tier .. ' / ' .. TIERS
	self.TierLbl.TextSize = G.big

	local shieldKey = if self.Premium then 'PassBadgePremium' else 'PassBadge'
	if self.ShieldKey ~= shieldKey then
		self.ShieldKey = shieldKey
		self.ShieldTrove:Clean()
		PageKit.Icon(self.ShieldHolder, shieldKey, 92, self.ShieldTrove, true)
	end
	self.ShieldNum.Text = tostring(tier)

	local bonus = BattlePassConfig.Bonus
	local value, xpText
	if tier >= TIERS or type(pass.need) ~= 'number' then
		local xp = math.max(0, math.floor(tonumber(pass.xp) or 0)) % bonus.xp
		value = xp / bonus.xp
		xpText = 'BONUS ' .. PageKit.Commas(xp) .. ' / ' .. PageKit.Commas(bonus.xp) .. ' XP, ' .. PageKit.Commas(bonus.coins) .. ' COINS EACH'
	else
		local xp = math.max(0, tonumber(pass.xp) or 0)
		value = xp / math.max(1, pass.need)
		xpText = PageKit.Commas(xp) .. ' / ' .. PageKit.Commas(pass.need) .. ' XP'
	end
	UIKit.SetBar(self.XPFill, math.clamp(value, 0, 1), true)
	self.XPText.Text = xpText
	self.XPText.TextSize = PageKit.Fit(xpText, G.small, G.small, self.XPRoot.Size.X.Offset - 12)

	local x = 122
	local boost = pass.boosted == true
	self.ChipBoost.Visible = boost
	if boost then
		local text = '+' .. BattlePassConfig.BoostPercent .. '% BATTLE BOOST'
		local w = PageKit.TextW(text, G.small) + 24
		PageKit.Box(self.ChipBoost, x, self.ChipY, w, self.ChipH)
		PageKit.Box(self.ChipBoostText, 0, 0, w, self.ChipH)
		self.ChipBoostText.Text = text
		x += w + 8
	end
	local final = self.Season ~= nil and self.Season.finalWeek == true
	self.ChipFinal.Visible = final
	if final then
		local mult = BattlePassConfig.FinalWeek.multiplier
		local text = if mult == 2 then 'FINAL WEEK: DOUBLE XP' else 'FINAL WEEK: ' .. mult .. 'X XP'
		local w = PageKit.TextW(text, G.small) + 24
		PageKit.Box(self.ChipFinal, x, self.ChipY, w, self.ChipH)
		PageKit.Box(self.ChipFinalText, 0, 0, w, self.ChipH)
		self.ChipFinalText.Text = text
	end

	setBtn(self.ClaimAllBtn, 'CLAIM ALL (' .. self.ClaimableCount .. ')', self.ClaimableCount > 0, G.primary, G.small)
	if self.Premium then
		setBtn(self.PremBtn, 'PREMIUM ACTIVE', false, G.primary, G.small)
	else
		setBtn(self.PremBtn, 'GET PREMIUM', true, G.primary, G.small)
	end
	self.TiersBtn[1].Visible = tier < TIERS
	setBtn(self.TiersBtn, 'BUY TIERS', true, G.primary, G.small)
	self.HeadLock.Visible = not self.Premium
end

function Page:_renderDetail()
	local G = self.G
	if self.SelTrack == nil or self.SelTier == nil then
		self.SelTrack, self.SelTier = 'Free', self.Tier
	end
	local track, t = self.SelTrack, self.SelTier
	local reward, reached, claimed, locked, claimable = self:_cell(track, t)
	local info = if reward then PageKit.RewardInfo(reward) else nil
	local item = if info then info.item else nil
	self:_placeSelector()
	local key = track .. t
	if key ~= self.PreviewKey then
		self.PreviewKey = key
		self:_showPreview(reward, info)
	end

	self.DName.Text = if info then info.name else 'NO REWARD ON THIS TIER'
	self.DName.TextSize = if self.Phone then 22 else PageKit.Fit(self.DName.Text, G.primary, G.tiny, self.DName.Size.X.Offset)
	self.DStrip.Visible = info ~= nil
	if info then
		self.DStrip.BackgroundColor3 = info.color
		self.DStripText.Text = info.sub
		self.DStripText.TextSize = PageKit.Fit(info.sub, G.small, 12, self.DStrip.Size.X.Offset - 8)
	end
	self.DDesc.Text = if item then (item.desc or '') else ''
	self.DTier.Text = 'TIER ' .. t .. '  ' .. (if track == 'Premium' then 'PREMIUM' else 'FREE')

	local text, enabled, action = 'NO REWARD HERE', false, nil
	if reward == nil then
		text = 'NO REWARD HERE'
	elseif claimed then
		if item then
			text, enabled = 'EQUIP', true
			action = function() self:_equip(item) end
		else
			text = 'CLAIMED'
		end
	elseif not reached then
		text = 'REACH TIER ' .. t
	elseif locked then
		text, enabled = 'GET PREMIUM', true
		action = function() self:_openPremium() end
	elseif claimable then
		text, enabled = 'CLAIM', true
		action = function() self:_claim(track, t) end
	else
		text = 'CLAIMED'
	end
	self.DetailAction = action
	setBtn(self.DBtn, text, enabled, G.primary, G.small)
end

-- Highlights strip (desktop only): one card per BattlePassConfig highlight tier; a click scrolls there and selects it.
function Page:_renderHighlights()
	if not self.ShowHi or self.Cfg == nil then
		self:_clearHighlights()
		return
	end
	local key = tostring(self.Pass.index) .. ':' .. self.W .. ':' .. self.H
	if key == self.HiKey then return end
	self.HiKey = key
	self.HiTrove:Clean()
	local G = self.G
	local marks = self.Cfg.highlights
	local count = #marks
	local gap = 8
	local w = math.floor((self.TrackW - gap * (count - 1)) / count)
	for i, t in ipairs(marks) do
		local track = if BattlePassConfig.RewardAt(self.Cfg, 'Premium', t) then 'Premium' else 'Free'
		local reward = BattlePassConfig.RewardAt(self.Cfg, track, t)
		local x = (i - 1) * (w + gap)
		local card = UIKit.Frame({ Name = 'Hi' .. t, Color = Colors.InnerFill, ZIndex = 9, Parent = self.HiHolder })
		PageKit.Box(card, x, 0, w, 72)
		UIKit.Stroke(card, Colors.BorderDark, 2)
		self.HiTrove:Add(card)
		if reward then
			local info = PageKit.RewardInfo(reward)
			local art = UIKit.Frame({ Name = 'Art', Transparency = 1, ZIndex = 10, Parent = card })
			PageKit.Box(art, 4, 8, 56, 56)
			PageKit.RewardArt(art, reward, 52, 52, self.HiTrove, true)
			PageKit.Label(card, { name = 'Tier', text = 'TIER ' .. t, size = G.small, color = Colors.Gold, x = 68, y = 4, w = w - 74, h = 24, z = 11 })
			PageKit.Label(card, { name = 'Name', text = info.short, size = G.small, wrap = true, x = 68, y = 28, w = w - 74, h = 40, valign = 'Top', z = 11 })
		end
		PageKit.Hit(card, function()
			self:_select(track, t)
			self:_scrollTo(t)
		end, self.HiTrove, 20)
	end
end

function Page:_clearHighlights()
	self.HiTrove:Clean()
	self.HiKey = nil
end

-- Stage preview: items use LockerScreen's preview; coins and gems draw their icon in CoinHolder.
function Page:_showPreview(reward, info)
	self.IconTrove:Clean()
	if self.Preview == nil then self:_makePreview() end
	local item = if info then info.item else nil
	if item and self.Preview then
		self.CoinHolder.Visible = false
		pcall(self.Preview.Show, item)
	else
		if self.Preview then pcall(self.Preview.Clear) end
		self.CoinHolder.Visible = reward ~= nil
		if reward then
			local px = math.floor((self.StageS or 120) * 0.7)
			PageKit.RewardArt(self.CoinHolder, reward, px, px, self.IconTrove, false)
		end
	end
end

function Page:_placeSelector()
	if self.Track == nil or self.ColW == nil then return end
	local t = self.SelTier or 1
	local y = if (self.SelTrack or 'Free') == 'Free' then 0 else self.PremY
	self.Selector.Position = UDim2.fromOffset((t - 1) * self.ColW + CARD_PAD - 3, y - 3)
	self.Selector.Size = UDim2.fromOffset(self.ColW - 2 * CARD_PAD + 6, self.CardH + 6)
end

function Page:_select(track: string, t: number)
	self.SelTrack, self.SelTier = track, t
	self:_renderDetail()
end

-- First claimable reward (lowest tier, Free before Premium), else the current tier.
function Page:_pickTarget()
	for t = 1, TIERS do
		if self:_isClaimable('Free', t) then
			self.SelTrack, self.SelTier = 'Free', t
			return
		end
		if self:_isClaimable('Premium', t) then
			self.SelTrack, self.SelTier = 'Premium', t
			return
		end
	end
	self.SelTrack, self.SelTier = 'Free', self.Tier
end

function Page:_scrollTo(t: number)
	if self.Track == nil or self.ColW == nil or self.TrackW == nil then return end
	local maxX = math.max(0, TIERS * self.ColW - self.TrackW)
	local x = math.clamp((t - 1) * self.ColW + self.ColW / 2 - self.TrackW / 2, 0, maxX)
	self.Track.CanvasPosition = Vector2.new(x, 0)
	self:_sync()
end

-- reward, reached, claimed, locked (Premium without the pass), claimable
function Page:_cell(track: string, t: number)
	local reward = BattlePassConfig.RewardAt(self.Cfg, track, t)
	local reached = t <= self.Tier
	local claimed = self.Claimed[track][t] == true
	local locked = track == 'Premium' and not self.Premium
	local claimable = reward ~= nil and reached and not claimed and not locked
	return reward, reached, claimed, locked, claimable
end

function Page:_isClaimable(track: string, t: number): boolean
	local _, _, _, _, c = self:_cell(track, t)
	return c == true
end

-- Keeps the columns in the window around the visible part of the track.
function Page:_sync()
	if self.Cfg == nil or self.TrackW == nil or self.Track == nil then return end
	local colW = self.ColW
	local cp = self.Track.CanvasPosition.X
	local first = math.max(1, math.floor(cp / colW) + 1 - 2)
	local last = math.min(TIERS, math.ceil((cp + self.TrackW) / colW) + 2)
	self.WinFirst, self.WinLast = first, last
	for t, rec in pairs(self.Cols) do
		if t < first or t > last then
			rec.trove:Clean()
			self.Cols[t] = nil
		end
	end
	local centre = math.floor((cp + self.TrackW / 2) / colW) + 1
	local pending = {}
	for t = first, last do
		if self.Cols[t] == nil then table.insert(pending, t) end
	end
	table.sort(pending, function(a, b) return math.abs(a - centre) < math.abs(b - centre) end)
	self.Pending = pending
end

-- One Heartbeat for the page: stepped pulse of the claimable borders and the column budget (2 per frame while scrolling).
function Page:_tick()
	if not self.Active or self.Cfg == nil then return end
	local phase = math.floor(os.clock() * 3) % 2
	if phase ~= self.PulsePhase then
		self.PulsePhase = phase
		local color = if phase == 0 then Colors.Gold else PULSE_ON
		for stroke in pairs(self.PulseSet) do
			if stroke.Parent ~= nil then stroke.Color = color end
		end
	end
	local budget = if os.clock() - self.ScrollAt < 0.25 then 2 else 10
	local built = 0
	while built < budget and #self.Pending > 0 do
		local t = table.remove(self.Pending, 1)
		if t >= self.WinFirst and t <= self.WinLast and self.Cols[t] == nil then
			self.Cols[t] = self:_buildColumn(t)
		end
		built += 1
	end
end

function Page:_clearCols()
	for _, rec in pairs(self.Cols or {}) do
		rec.trove:Clean()
	end
	self.Cols = {}
	self.Pending = {}
end

function Page:_buildColumn(t: number)
	local trove = Trove.new()
	local col = UIKit.Frame({ Name = 'Tier_' .. t, Size = UDim2.fromOffset(self.ColW, self.TrackH), Position = UDim2.fromOffset((t - 1) * self.ColW, 0), Transparency = 1, ZIndex = 2, Parent = self.Track })
	trove:Add(col)
	self:_card('Free', t, col, trove)
	self:_rail(t, col, trove)
	self:_card('Premium', t, col, trove)
	return { trove = trove, frame = col }
end

function Page:_badge(parent: GuiObject, w: number, key: string, px: number, trove, z: number)
	local holder = UIKit.Frame({ Name = 'Badge_' .. key, Size = UDim2.fromOffset(px + 4, px + 4), Position = UDim2.fromOffset(w - px - 8, 4), Transparency = 1, ZIndex = z, Parent = parent })
	trove:Add(holder)
	PageKit.Icon(holder, key, px, trove, true)
end

function Page:_card(track: string, t: number, col: Frame, trove)
	local G = self.G
	local reward, reached, claimed, locked, claimable = self:_cell(track, t)
	local w, h = self.ColW - 2 * CARD_PAD, self.CardH
	local y = if track == 'Free' then 0 else self.PremY
	if reward == nil then
		local slot = UIKit.Frame({ Name = 'Empty_' .. track, Size = UDim2.fromOffset(w, h), Position = UDim2.fromOffset(CARD_PAD, y), Color = Colors.BorderDark, Transparency = 0.5, ZIndex = 8, Parent = col })
		trove:Add(slot)
		return
	end
	local info = PageKit.RewardInfo(reward)
	local card
	if info.item then
		card = UIKit.RarityFrame({ Name = 'Card_' .. track, Rarity = info.rarity, Size = UDim2.fromOffset(w, h), Position = UDim2.fromOffset(CARD_PAD, y), ZIndex = 8, Parent = col })
	else
		card = UIKit.Frame({ Name = 'Card_' .. track, Size = UDim2.fromOffset(w, h), Position = UDim2.fromOffset(CARD_PAD, y), Color = if info.color == PageKit.GEM then CARD_GEM else CARD_COIN, ZIndex = 8, Parent = col })
		UIKit.Stroke(card, Colors.BorderDark, 3)
	end
	trove:Add(card)
	local body = card
	if info.item then body = card:FindFirstChild('Inner') or card end

	local nameH = 2 * G.small + 4
	local artH = h - nameH
	local side = math.min(w - 12, artH - 8)
	local art = UIKit.Frame({ Name = 'Art', Size = UDim2.fromOffset(w - 8, artH), Position = UDim2.fromOffset(4, 4), Transparency = 1, ZIndex = 12, Parent = body }) -- above the rarity pattern (11)
	PageKit.RewardArt(art, reward, side, side, trove, true)

	if claimable then
		local strip = UIKit.Frame({ Name = 'ClaimStrip', Size = UDim2.fromOffset(w - 8, nameH - 4), Position = UDim2.fromOffset(4, artH), Color = Colors.Gold, ZIndex = 13, Parent = body })
		trove:Add(strip)
		PageKit.Label(strip, { name = 'Text', text = 'CLAIM', size = G.small, color = Colors.BorderDark, w = w - 8, h = nameH - 4, align = 'Center', stroke = false, z = 12 })
	else
		PageKit.Label(body, { name = 'Name', text = info.short, size = G.small, wrap = true, color = if info.item then Colors.White else info.color, x = 2, y = artH, w = w - 4, h = nameH, align = 'Center', z = 13 })
	end

	if claimable then
		local st = Instance.new('UIStroke')
		st.Color = Colors.Gold
		st.Thickness = 3
		st.LineJoinMode = Enum.LineJoinMode.Miter
		st.Parent = card
		self.PulseSet[st] = true
		trove:Add(st)
		trove:Add(function() self.PulseSet[st] = nil end)
	end
	if claimed then
		local shade = UIKit.Frame({ Name = 'Claimed', Size = UDim2.fromOffset(w - 8, h - 8), Position = UDim2.fromOffset(4, 4), Color = Colors.BorderDark, Transparency = 0.45, ZIndex = 14, Parent = body })
		trove:Add(shade)
		self:_badge(body, w, 'Check', 22, trove, 16)
	elseif track == 'Premium' and not self.Premium then
		self:_badge(body, w, 'Lock', if reached then 22 else 16, trove, 16)
	end

	if self.PopKey == track .. t then
		self.PopKey = nil
		self:_pop(card, info, trove)
	end
	PageKit.Hit(card, function() self:_select(track, t) end, trove, 20)
end

function Page:_rail(t: number, col: Frame, trove)
	local G = self.G
	local colW = self.ColW
	local y = self.RailY
	local lineY = y + (RAIL_H - 6) / 2
	local base = UIKit.Frame({ Name = 'RailBase', Size = UDim2.fromOffset(colW, 6), Position = UDim2.fromOffset(0, lineY), Color = Colors.BorderDark, ZIndex = 3, Parent = col })
	trove:Add(base)
	local filled = 0
	if t < self.Tier then
		filled = colW
	elseif t == self.Tier then
		filled = colW / 2
	end
	if filled > 0 then
		local fill = UIKit.Frame({ Name = 'RailFill', Size = UDim2.fromOffset(filled, 6), Position = UDim2.fromOffset(0, lineY), Color = Colors.Gold, ZIndex = 4, Parent = col })
		trove:Add(fill)
	end
	local cur = t == self.Tier
	local rim = t % 10 == 0
	local bw = if self.Phone then 60 else 46
	local bh = if cur then RAIL_H else RAIL_H - 8
	if cur then bw += 4 end
	local box = UIKit.Frame({ Name = 'Box_' .. t, Size = UDim2.fromOffset(bw, bh), Position = UDim2.fromOffset(math.floor((colW - bw) / 2), y + math.floor((RAIL_H - bh) / 2)), Color = if cur then Colors.Gold else Colors.InnerFill, ZIndex = 6, Parent = col })
	trove:Add(box)
	UIKit.Stroke(box, if rim then Colors.Gold else Colors.BorderDark, if rim then 3 else 2)
	local textColor = if cur then Colors.BorderDark elseif rim then Colors.Gold else Colors.White
	PageKit.Label(box, { name = 'Num', text = tostring(t), size = G.small, color = textColor, w = bw, h = bh, align = 'Center', z = 7 })
end

-- Claim burst: a stepped pop and the PixelFx burst of the reward.
function Page:_pop(card: GuiObject, info, trove)
	local scale = Instance.new('UIScale')
	scale.Scale = 0.94
	scale.Parent = card
	trove:Add(scale)
	local up = TweenService:Create(scale, TweenInfo.new(5 / 60, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 1.12 })
	local settle = TweenService:Create(scale, TweenInfo.new(6 / 60, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 1 })
	up:Play()
	task.delay(5 / 60, function()
		if scale.Parent ~= nil then settle:Play() end
	end)
	local art = sprites('ShopArt')
	local fx = ui('PixelFx')
	if art and art.Fx and fx and type(fx.Play) == 'function' then
		local spec = art.Fx.Unlock
		if not info.item then
			spec = if info.color == PageKit.GEM then art.Fx.GemBurst else art.Fx.CoinBurst
		end
		local ok, handle = pcall(fx.Play, card, spec, { pixel = 3, zIndex = 25 })
		if ok and handle then
			trove:Add(function() pcall(handle.Stop, handle) end)
		end
	end
end

function Page:_hook()
	if self.Hooked then return end
	local ctl = self.Registry.ProgressController
	if ctl == nil then return end
	self.Hooked = true
	if ctl.Changed then
		self.Trove:Add(ctl.Changed:Connect(function() self:Refresh() end))
	end
	if ctl.Event then
		self.Trove:Add(ctl.Event:Connect(function(kind)
			if kind == 'Premium' and self.OverlayKind == 'premium' then self:CloseOverlay() end
		end))
	end
end

-- Claims ------------------------------------------------------------------

function Page:_controller()
	local ctl = self.Registry.ProgressController
	if ctl == nil or type(ctl.Claim) ~= 'function' then
		PageKit.Toast('BATTLE PASS IS NOT READY', 'bad')
		return nil
	end
	return ctl
end

function Page:_claim(track: string, t: number)
	if self.Busy or self.Cfg == nil then return end
	local ctl = self:_controller()
	if ctl == nil then return end
	local reward = BattlePassConfig.RewardAt(self.Cfg, track, t)
	local info = if reward then PageKit.RewardInfo(reward) else nil
	self.PopKey = track .. t
	self.Busy = true
	local ok, res = pcall(ctl.Claim, ctl, track, t)
	self.Busy = false
	if ok and type(res) == 'table' and res.ok then
		if info then PageKit.Toast('CLAIMED: ' .. info.name, 'good') end
	else
		self.PopKey = nil
		PageKit.Toast(PageKit.Reason(if ok and type(res) == 'table' then res.reason else nil), 'bad')
	end
end

function Page:_claimAll()
	if self.Busy or self.Cfg == nil or (self.ClaimableCount or 0) <= 0 then return end
	local ctl = self:_controller()
	if ctl == nil then return end
	self.Busy = true
	UIKit.SetButtonDisabled(self.ClaimAllBtn[1], true)
	local ok, res = pcall(ctl.ClaimAll, ctl)
	self.Busy = false
	if ok and type(res) == 'table' and res.ok then
		local granted = if type(res.granted) == 'table' then res.granted else {}
		if #granted == 0 then
			PageKit.Toast('NOTHING LEFT TO CLAIM', 'info')
		else
			local PT = ui('ProgressToasts')
			if PT and type(PT.ShowRewards) == 'function' then
				pcall(PT.ShowRewards, PT, 'BATTLE PASS REWARDS', granted)
			end
		end
	else
		PageKit.Toast(PageKit.Reason(if ok and type(res) == 'table' then res.reason else nil), 'bad')
	end
	self:Refresh()
end

function Page:_equip(item)
	local cc = self.Registry.CosmeticController
	if cc == nil or type(cc.Equip) ~= 'function' then
		PageKit.Toast('LOCKER IS NOT READY', 'bad')
		return
	end
	local called, ok, reason = pcall(cc.Equip, cc, item.category, item.id)
	if called and ok then
		PageKit.Toast('EQUIPPED: ' .. string.upper(item.name or ''), 'good')
	elseif called and reason == 'EQUIPPED' then
		PageKit.Toast('ALREADY EQUIPPED', 'info')
	else
		PageKit.Toast('COULD NOT EQUIP - TRY AGAIN', 'bad')
	end
end

-- Overlays (premium panel, tier purchase) --------------------------------

function Page:CloseOverlay()
	if self.OverlayKind == nil then return end
	self.OverlayKind = nil
	self.GemPress = nil
	self.OverlayFocus = nil
	self.OverlayTrove:Clean()
	self:Focus()
end

-- Dim layer + panel with title and a CLOSE button. Returns content, width, height.
function Page:_overlayFrame(title: string, w: number, h: number)
	local G = self.G
	self.OverlayTrove:Clean()
	local dim = UIKit.Frame({ Name = 'OverlayDim', Color = Colors.Shadow, Transparency = 0.4, Size = UDim2.fromScale(1, 1), ZIndex = 30, Parent = self.Root })
	dim.Active = true
	self.OverlayTrove:Add(dim)
	local ow = math.min(w, self.W - 40)
	local oh = math.min(h, self.H - 16)
	local _, content = UIKit.Panel({ Name = 'Overlay', Size = UDim2.fromOffset(ow, oh), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), ZIndex = 31, Parent = dim })
	PageKit.Label(content, { name = 'OvTitle', text = title, size = G.big, fit = G.small, color = Colors.Gold, x = 12, y = 10, w = ow - 190, h = G.btnH, align = 'Left', z = 34 })
	PageKit.Button(content, { name = 'Close', x = ow - 12 - 160, y = 10, w = 160, h = G.btnH, text = 'CLOSE', size = G.primary, color = Colors.Blue, z = 36, trove = self.OverlayTrove, onPress = function() self:CloseOverlay() end })
	return content, ow, oh
end

function Page:_openPremium()
	if self.Cfg == nil or self.Premium or self.Busy then return end
	self:CloseOverlay()
	local G = self.G
	local cfg = self.Cfg
	self.OverlayKind = 'premium'
	local content, ow, oh = self:_overlayFrame('PREMIUM BATTLE PASS', 980, 560)
	local T = G.btnH + 14
	local leftW = math.floor((ow - 48) * 0.5)
	local rightX = leftW + 36
	local rightW = ow - rightX - 16
	local capH = 2 * G.small + 4
	local cellW = math.floor((leftW - 12) / 3) - 4
	local cellH = math.floor((oh - T - 16 - 6) / 2)
	for i, t in ipairs(cfg.highlights) do
		local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
		local cell = UIKit.Frame({ Name = 'Hi' .. i, Size = UDim2.fromOffset(cellW, cellH), Position = UDim2.fromOffset(12 + col * (cellW + 6), T + row * (cellH + 6)), Color = Colors.InnerFill, ZIndex = 34, Parent = content })
		UIKit.Stroke(cell, Colors.BorderDark, 2)
		self.OverlayTrove:Add(cell)
		local reward = BattlePassConfig.RewardAt(cfg, 'Premium', t)
		local art = UIKit.Frame({ Name = 'Art', Size = UDim2.fromOffset(cellW, cellH - capH), Transparency = 1, ZIndex = 35, Parent = cell })
		local info = if reward then PageKit.RewardInfo(reward) else nil
		if reward then PageKit.RewardArt(art, reward, cellW - 12, cellH - capH - 8, self.OverlayTrove, true) end
		PageKit.Label(cell, { name = 'Cap', text = if info then info.short else '', size = G.small, wrap = true, color = Colors.White, x = 2, y = cellH - capH, w = cellW - 4, h = capH, align = 'Center', z = 36 })
	end

	local y = T
	local function line(text: string, color, size)
		local hh = PageKit.TextH(text, size or G.primary, rightW)
		PageKit.Label(content, { name = 'Line', text = text, size = size or G.primary, wrap = true, color = color or Colors.White, x = rightX, y = y, w = rightW, h = hh + 4, z = 34 })
		y += hh + 10
	end
	local totals = BattlePassConfig.Totals(cfg, 'Premium')
	line(PageKit.Commas(totals.items) .. ' COSMETICS')
	line(PageKit.Commas(totals.coins) .. ' PIXEL COINS', PageKit.COIN)
	line(PageKit.Commas(totals.gems) .. ' ROYALE GEMS', PageKit.GEM)
	line('THE TIERS YOU REACHED (' .. self.Tier .. ') UNLOCK AT ONCE', Colors.White, G.body)
	if totals.gems > cfg.gems then
		line('PLAY ALL 100 TIERS AND YOU EARN MORE GEMS THAN IT COSTS', Colors.Gold, G.body)
	end

	local bh = G.btnH
	local bw = math.floor((rightW - 12) / 2)
	local yRow2 = oh - 16 - bh
	local capY = yRow2 - 36
	local yRow1 = capY - 14 - bh
	local price = cfg.gems
	local bal = balance('Gems')
	local short = bal < price
	local function gemPress()
		if short then
			if type(self.OnOpenShop) == 'function' then self.OnOpenShop('Gems') end
			return
		end
		self:Confirm({
			title = 'BUY PREMIUM BATTLE PASS',
			rows = {
				{ label = 'PRICE', cur = 'Gems', amount = price, color = PageKit.GEM },
				{ label = 'YOU HAVE', cur = 'Gems', amount = bal },
				{ label = 'AFTER', cur = 'Gems', amount = bal - price },
			},
			ok = 'BUY',
			run = function()
				local ctl = self.Registry.ProgressController
				local r = nil
				if ctl and type(ctl.BuyPass) == 'function' then r = ctl:BuyPass('premium', 1, price) end
				if type(r) == 'table' and r.ok then
					self:CloseOverlay()
					PageKit.Toast('PREMIUM BATTLE PASS UNLOCKED', 'gold')
					return true
				end
				return false, PageKit.Reason(if type(r) == 'table' then r.reason else nil)
			end,
		})
	end
	self.GemPress = gemPress
	local gemPair = { PageKit.Button(content, { name = 'Gem', x = rightX, y = yRow1, w = bw, h = bh, text = if short then 'NEED ' .. PageKit.Commas(price - bal) .. ' MORE' else 'BUY FOR ' .. PageKit.Commas(price) .. ' GEMS', size = G.primary, color = if short then Colors.Grey else Colors.Blue, z = 36, trove = self.OverlayTrove, onPress = function() gemPress() end }) }
	self.OverlayFocus = gemPair[2]
	self:RobuxButton(content, 'product', cfg.product, { name = 'PassRobux', x = rightX + bw + 12, y = yRow1, w = bw, h = bh, size = G.primary, z = 36, trove = self.OverlayTrove })
	-- The bigger product gives a fixed number of tiers on top: it is only offered while all of them are still ahead.
	local plus = ShopConfig.GetProduct(cfg.plusProduct)
	local plusTiers = plus and plus.grant and plus.grant.tiers and plus.grant.tiers.n or 0
	if plusTiers > 0 and self.Tier + plusTiers <= TIERS then
		PageKit.Label(content, { name = 'PlusCap', text = 'PREMIUM + ' .. plusTiers .. ' TIERS AT ONCE', size = G.primary, fit = G.tiny, color = Colors.Gold, x = rightX, y = capY, w = rightW, h = 30, z = 34 })
		self:RobuxButton(content, 'product', cfg.plusProduct, { name = 'PlusRobux', x = rightX, y = yRow2, w = rightW, h = bh, size = G.primary, z = 36, trove = self.OverlayTrove })
	end
end

function Page:_openTiers(amount: number?)
	if self.Cfg == nil or self.Tier >= TIERS or self.Busy then return end
	self:CloseOverlay()
	local G = self.G
	local cfg = self.Cfg
	local options = {}
	for _, k in ipairs({ 1, 5, 10, 25 }) do
		if self.Tier + k <= TIERS then table.insert(options, k) end
	end
	if #options == 0 then return end
	local n = amount or self.TierAmount or options[1]
	if table.find(options, n) == nil then n = options[1] end
	self.TierAmount = n
	self.OverlayKind = 'tiers'
	local content, ow, oh = self:_overlayFrame('BUY TIERS', 860, self.Phone and 520 or 450)
	local T = G.btnH + 14

	local x = 12
	for _, k in ipairs(options) do
		local on = k == n
		PageKit.Button(content, { name = 'Amount' .. k, x = x, y = T, w = 150, h = G.btnH, text = k .. (if k == 1 then ' TIER' else ' TIERS'), size = G.primary, color = if on then Colors.Gold else Colors.Purple, textColor = if on then Colors.BorderDark else Colors.White, z = 34, trove = self.OverlayTrove, onPress = function() self:_openTiers(k) end })
		x += 158
	end

	local to = self.Tier + n
	PageKit.Label(content, { name = 'Range', text = 'TIER ' .. self.Tier .. ' -> ' .. to, size = G.big, color = Colors.Gold, x = 12, y = T + G.btnH + 10, w = 300, h = G.big + 14, align = 'Left', z = 34 })

	-- Only what this player gets: the premium track counts when it is owned.
	local rewards = {}
	for t = self.Tier + 1, to do
		for _, track in ipairs({ 'Premium', 'Free' }) do
			local r = (track == 'Free' or self.Premium) and BattlePassConfig.RewardAt(cfg, track, t) or nil
			if r then table.insert(rewards, r) end
		end
	end
	PageKit.Label(content, { name = 'Tracks', text = if self.Premium then 'FREE AND PREMIUM REWARDS' else 'FREE REWARDS - PREMIUM ADDS MORE', size = G.small, fit = G.tiny, color = Colors.White, x = 320, y = T + G.btnH + 10, w = ow - 332, h = G.big + 14, align = 'Right', z = 34 })
	if #rewards == 0 then
		PageKit.Label(content, { name = 'None', text = 'NO FREE REWARD IN THESE TIERS', size = G.primary, fit = G.tiny, color = Colors.White, x = 12, y = T + G.btnH + G.big + 44, w = ow - 24, h = 36, z = 34 })
	end
	local cell = 66
	local rowY = T + G.btnH + G.big + 30
	local fitN = math.floor((ow - 24 - 120) / (cell + 6)) -- room for the "+n MORE" text
	for i, r in ipairs(rewards) do
		if i > fitN then break end
		local slot = UIKit.Frame({ Name = 'Reward' .. i, Size = UDim2.fromOffset(cell, cell), Position = UDim2.fromOffset(12 + (i - 1) * (cell + 6), rowY), Color = Colors.InnerFill, ZIndex = 34, Parent = content })
		UIKit.Stroke(slot, Colors.BorderDark, 2)
		self.OverlayTrove:Add(slot)
		PageKit.RewardArt(slot, r, cell - 12, cell - 12, self.OverlayTrove, true)
	end
	if #rewards > fitN then
		PageKit.Label(content, { name = 'More', text = '+' .. (#rewards - fitN) .. ' MORE', size = G.small, fit = G.tiny, color = Colors.White, x = 12 + fitN * (cell + 6), y = rowY + 20, w = 120, h = 28, z = 34 })
	end

	local price = n * BattlePassConfig.TierGems
	local bal = balance('Gems')
	local short = bal < price
	PageKit.Label(content, { name = 'Price', text = 'PRICE ' .. PageKit.Commas(price) .. ' ROYALE GEMS', size = G.small, color = Colors.GEM or PageKit.GEM, x = 12, y = rowY + cell + 10, w = ow - 24, h = 28, z = 34 })

	local bw = math.floor((ow - 36) / 2)
	local yRow2 = oh - 16 - G.btnH
	local function gemPress()
		if short then
			if type(self.OnOpenShop) == 'function' then self.OnOpenShop('Gems') end
			return
		end
		self:Confirm({
			title = 'BUY ' .. n .. (if n == 1 then ' TIER' else ' TIERS'),
			rows = {
				{ label = 'PRICE', cur = 'Gems', amount = price, color = PageKit.GEM },
				{ label = 'YOU HAVE', cur = 'Gems', amount = bal },
				{ label = 'AFTER', cur = 'Gems', amount = bal - price },
			},
			ok = 'BUY',
			run = function()
				local ctl = self.Registry.ProgressController
				local r = nil
				if ctl and type(ctl.BuyPass) == 'function' then r = ctl:BuyPass('tiers', n, price) end
				if type(r) == 'table' and r.ok then
					self:CloseOverlay()
					PageKit.Toast('TIERS UNLOCKED: ' .. n, 'gold')
					return true
				end
				return false, PageKit.Reason(if type(r) == 'table' then r.reason else nil)
			end,
		})
	end
	self.GemPress = gemPress
	local gemPair = { PageKit.Button(content, { name = 'Gem', x = 12, y = yRow2, w = bw, h = G.btnH, text = if short then 'NEED ' .. PageKit.Commas(price - bal) .. ' MORE' else 'BUY FOR ' .. PageKit.Commas(price) .. ' GEMS', size = G.primary, color = if short then Colors.Grey else Colors.Blue, z = 36, trove = self.OverlayTrove, onPress = function() gemPress() end }) }
	self.OverlayFocus = gemPair[2]
	if to - self.Tier >= 0 and self.Tier + 10 <= TIERS then
		PageKit.Label(content, { name = 'TiersCap', text = '10 TIERS', size = G.primary, color = Colors.Gold, x = 12 + bw + 12, y = yRow2 - 34, w = bw, h = 30, z = 34 })
		self:RobuxButton(content, 'product', cfg.tiersProduct, { name = 'TiersRobux', x = 12 + bw + 12, y = yRow2, w = bw, h = G.btnH, size = G.primary, z = 36, trove = self.OverlayTrove })
	end
end

-- Page life cycle -----------------------------------------------------------

function Page:OnOpen()
	self:_hook()
	self.PickOnOpen = true
end

function Page:OnClose()
	self:CloseOverlay()
	self:_clearCols()
	self:_clearHighlights()
	self.VisKey = nil
	self.PreviewKey = nil
	self.IconTrove:Clean()
	if self.Preview then pcall(self.Preview.Clear) end
end

function Page:OnKey(keyCode)
	if self.Cfg == nil or self.OverlayKind ~= nil then return false end
	if keyCode == Enum.KeyCode.ButtonR1 or keyCode == Enum.KeyCode.ButtonL1 then
		local step = if keyCode == Enum.KeyCode.ButtonR1 then 5 else -5
		local t = math.clamp((self.SelTier or self.Tier) + step, 1, TIERS)
		self:_select(self.SelTrack or 'Free', t)
		self:_scrollTo(t)
		return true
	end
	return false
end

function Page:Back()
	if self.Dialog == nil and self.OverlayKind ~= nil then
		self:CloseOverlay()
		return
	end
	getmetatable(Page).Back(self)
end

function Page:FocusTarget()
	if self.OverlayFocus then return self.OverlayFocus end
	if self.Cfg ~= nil and (self.ClaimableCount or 0) > 0 then return self.ClaimAllBtn[2] end
	return self.DBtn[2]
end

return Page
