-- ProgressToasts (client screen, ARCHITECTURE 67a): progress moments on screen. ScreenGui PR_Progress (DisplayOrder 35).
-- UIController mounts it like the other screens: Init(registry, playerGui), Start(), SetVisible(bool).
-- API:
--   ProgressToasts:Banner(kind, payload)  kinds "LevelUp" { level, rewards } | "TierUp" { tier, from } |
--                                         "Achievement" { id, step, rewards } | "PremiumUnlocked" {}
--                                         one at a time from a queue, top centre (520 x 120, phone 620 x 130).
--                                         Waits in a match (InMatch and Alive): deferred until the lobby or the end screen.
--   ProgressToasts:ShowRewards(title, granted, opts?) -> handle { Close() } | nil (queued behind an open panel)
--                                         opts.onClose(). Centred panel over a dim overlay: the only thing here that blocks clicks.
--                                         Up to 10 cards (9 + "+N MORE"). Coins and gems merged into one card each.
--                                         Closes with NICE! or ButtonA / ButtonB. Empty list = nothing shown.
--   ProgressToasts:Fx(name, parent, opts?) -> PixelFx handle; names "LevelUp", "TierUp", "Claim", "Ray" (specs in .Fx).
--   ProgressToasts:Compact(text, style, seconds)  -> PageKit.Toast (the Toasts stack).
--   ProgressToasts:IsInMatch() -> bool.
-- Reacts to ProgressController.Event: Quest, QuestBonus, Bonus (compact), Level, Tier, Achievement, Premium (banners),
-- Settled (ShowRewards "SEASON n REWARDS"). Match and tier banners say what happened; no rewards are invented.
-- Test hooks: self.Hold (banner hold seconds, 2.0), self.ShownLog (banner kinds in show order), self.InMatchFn().
-- Studio dev events (PlayerGui.PR_DevClient): ProgBanner(kind), ProgRewards(json).
local Players = game:GetService('Players')
local HttpService = game:GetService('HttpService')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local UserInputService = game:GetService('UserInputService')
local RunService = game:GetService('RunService')

local Theme = require(script.Parent.Theme)
local UIKit = require(script.Parent.UIKit)
local PageKit = require(script.Parent.PageKit)
local PixelFx = require(script.Parent.PixelFx)
local Trove = require(ReplicatedStorage.PixelRoyale.Util.Trove)
local ProgressConfig = require(ReplicatedStorage.PixelRoyale.Config.ProgressConfig)
local AudioCue = require(ReplicatedStorage.PixelRoyale.AudioCue)

local Colors = Theme.Colors
local FRAME = 1 / 60
local HOLD = 2.0
local IN_FRAMES = 8
local OUT_FRAMES = 15
local OVERSHOOT_PX = 6
local REWARD_STEP = 4 * FRAME
local COUNT_TIME = 0.6
local MAX_CARDS = 10
local GOLD = Color3.fromRGB(255, 213, 74)
local GOLD_L = Color3.fromRGB(255, 240, 170)
local VIOLET = Color3.fromRGB(150, 100, 255)
local VIOLET_L = Color3.fromRGB(200, 170, 255)
local WHITE = Color3.fromRGB(255, 255, 255)
local WHITE_GOLD = Color3.fromRGB(255, 250, 220)

-- Tests can force the phone layout (ForcePhone = true/false); nil = ask UIKit.
local function isPhoneMode(self)
	if self.ForcePhone ~= nil then return self.ForcePhone == true end
	return UIKit.IsPhone()
end

local ProgressToasts = { Name = 'ProgressToasts' }

-- PixelFx specs in ProgressToasts.Specs (effect pixels, seconds). Each has at most 40 particles and lasts under 1.2 s (checked by the tests).
ProgressToasts.Specs = {
	LevelUp = { duration = 1.0, bursts = {
		{ t = 0, count = 16, shape = 'square', size = { 2, 3 }, colors = { GOLD, GOLD_L }, speed = { 40, 90 }, angle = { 0, 360 }, gravity = 60, life = { 0.5, 0.8 }, from = 'center' },
		{ t = 0.1, count = 10, shape = 'star', size = { 2, 3 }, colors = { WHITE_GOLD, GOLD }, speed = { 30, 70 }, angle = { 0, 360 }, gravity = 30, life = { 0.5, 0.75 }, from = 'center' },
	} },
	TierUp = { duration = 1.0, bursts = {
		{ t = 0, count = 14, shape = 'square', size = { 2, 3 }, colors = { VIOLET, VIOLET_L }, speed = { 40, 90 }, angle = { 0, 360 }, gravity = 50, life = { 0.5, 0.8 }, from = 'center' },
		{ t = 0.1, count = 10, shape = 'star', size = { 2, 3 }, colors = { GOLD, GOLD_L }, speed = { 30, 70 }, angle = { 0, 360 }, gravity = 30, life = { 0.5, 0.75 }, from = 'center' },
	} },
	Claim = { duration = 0.8, bursts = {
		{ t = 0, count = 12, shape = 'star', size = { 2, 2 }, colors = { WHITE }, speed = { 30, 60 }, angle = { 0, 360 }, gravity = 20, life = { 0.4, 0.6 }, from = 'center' },
		{ t = 0.05, count = 12, shape = 'square', size = { 1, 2 }, colors = { GOLD, GOLD_L }, speed = { 30, 70 }, angle = { 0, 360 }, gravity = 40, life = { 0.4, 0.6 }, from = 'center' },
	} },
	Ray = { duration = 0.3, bursts = {
		{ t = 0, count = 12, shape = 'square', size = { 1, 1 }, colors = { WHITE_GOLD }, speed = { 90, 130 }, angle = { 0, 360 }, gravity = 0, life = { 0.2, 0.3 }, from = 'center' },
	} },
}

---------------------------------------------------------------------------
-- Text
---------------------------------------------------------------------------

local function rewardNames(rewards, max: number): string
	local parts = {}
	if type(rewards) ~= 'table' then return '' end
	for i, r in ipairs(rewards) do
		if i > max then break end
		if type(r) == 'table' then table.insert(parts, PageKit.RewardInfo(r).name) end
	end
	return table.concat(parts, '  +  ')
end

-- Head, main and sub lines and the rewards to draw for a banner kind.
local function bannerText(kind: string, payload)
	if kind == 'LevelUp' then
		return 'LEVEL UP', 'LEVEL ' .. PageKit.Commas(payload.level or 1), rewardNames(payload.rewards, 2), Colors.Gold, 'LevelUp'
	elseif kind == 'TierUp' then
		local tier = math.floor(tonumber(payload.tier) or 1)
		local from = math.floor(tonumber(payload.from) or 0)
		local main = 'TIER ' .. tostring(tier)
		if tier - from > 1 then main = 'TIER ' .. tostring(from) .. ' -> ' .. tostring(tier) end
		return 'BATTLE PASS', main, 'CLAIM IT IN THE BATTLE PASS', Colors.Purple, 'TierUp'
	elseif kind == 'Achievement' then
		local ach = ProgressConfig.GetAchievement(payload.id)
		local name = ach and ach.name or 'ACHIEVEMENT'
		local sub = ''
		if ach then
			local step = math.floor(tonumber(payload.step) or 1)
			local goal = ach.steps[step] and ach.steps[step].goal or 0
			if ach.unit then goal = math.floor(goal / ach.unit) end
			sub = ProgressConfig.GoalText(ach, goal, PageKit.Commas(goal)) .. '  -  STEP ' .. tostring(step)
		end
		return 'ACHIEVEMENT', name, sub, Colors.Green, 'LevelUp'
	end
	return 'BATTLE PASS', 'PREMIUM UNLOCKED', 'THE PREMIUM TRACK IS YOURS THIS SEASON', Colors.Gold, 'Claim'
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------

function ProgressToasts:Init(registry, playerGui)
	self.Registry = registry
	self.Trove = Trove.new()
	self.Queue = {}
	self.RewardQueue = {}
	self.Deferred = {}
	self.DeferredAchHidden = 0
	self.AchHidden = 0
	self.Playing = false
	self.RewardsOpen = nil
	self.ShownLog = {}
	self.Hold = HOLD
	self.InMatchFn = nil
	local gui = UIKit.ScreenGui('PR_Progress', playerGui)
	gui.DisplayOrder = 35
	self.Gui = gui
	self.Trove:Add(gui)
	self.Layer = UIKit.Frame({ Name = 'Layer', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 5, Parent = gui })

	local ctl = registry and registry.ProgressController
	if ctl and ctl.Event then
		self.Trove:Add(ctl.Event:Connect(function(kind, payload)
			self:_onEvent(kind, payload)
		end))
	end
	local player = Players.LocalPlayer
	if player then
		local function matchChanged()
			self:_matchChanged()
		end
		self.Trove:Add(player:GetAttributeChangedSignal('InMatch'):Connect(matchChanged))
		self.Trove:Add(player:GetAttributeChangedSignal('Alive'):Connect(matchChanged))
	end
	self:_bindDev()
end

function ProgressToasts:Start()
end

-- UIController hides the banner layer while a wipe covers the screen; open reward panels stay in their own overlay.
function ProgressToasts:SetVisible(visible: boolean)
	if self.Gui then self.Gui.Enabled = visible == true end
end

function ProgressToasts:IsInMatch(): boolean
	if self.InMatchFn then return self.InMatchFn() == true end
	local p = Players.LocalPlayer
	return p ~= nil and p:GetAttribute('InMatch') == true
end

function ProgressToasts:Compact(text: string, style: string?, seconds: number?)
	PageKit.Toast(text, style or 'info', seconds or 3)
end

function ProgressToasts:Fx(name: string, parent: GuiObject, opts)
	local spec = ProgressToasts.Specs[name]
	if spec == nil or typeof(parent) ~= 'Instance' or not parent:IsA('GuiObject') then return nil end
	opts = opts or {}
	local ok, handle = pcall(PixelFx.Play, parent, spec, { zIndex = opts.zIndex, pixel = opts.pixel })
	if ok then return handle end
	return nil
end

---------------------------------------------------------------------------
-- Queues
---------------------------------------------------------------------------

-- Banners and reward panels wait while the player is in a match (InMatch). Queued banners of one kind merge while they wait:
-- TierUp keeps the first from and takes the last tier; LevelUp takes the last level, joins the rewards and puts coins in one
-- entry. At most 2 achievements wait; the rest become one compact toast "+N MORE ACHIEVEMENTS" when the queue empties.
-- Waiting items come out RELEASE_DELAY seconds after the match ends (back in the lobby).
local RELEASE_DELAY = 0.8

local function copyRewards(list, into)
	into = into or {}
	for _, r in ipairs(list or {}) do
		if type(r) == 'table' then
			local coin = nil
			if r.kind == 'coins' then
				for _, e in ipairs(into) do
					if e.kind == 'coins' then coin = e end
				end
			end
			if coin then
				coin.n = (coin.n or 0) + (tonumber(r.n) or 0)
			else
				table.insert(into, table.clone(r))
			end
		end
	end
	return into
end

local function copyPayload(kind: string, p)
	p = type(p) == 'table' and p or {}
	if kind == 'TierUp' then return { tier = p.tier, from = p.from } end
	if kind == 'LevelUp' then return { level = p.level, rewards = copyRewards(p.rewards) } end
	return table.clone(p)
end

-- list = the queue or the deferred list. Achievements beyond 2 are counted, not stored.
function ProgressToasts:_addBanner(list, kind: string, payload)
	if kind == 'Achievement' then
		local n = 0
		for _, it in ipairs(list) do
			if it.kind == 'Achievement' then n += 1 end
		end
		if n >= 2 then
			if list == self.Deferred then self.DeferredAchHidden += 1 else self.AchHidden += 1 end
			return
		end
	end
	local p = type(payload) == 'table' and payload or {}
	if kind == 'TierUp' or kind == 'LevelUp' then
		for i = #list, 1, -1 do
			local it = list[i]
			if it.kind == kind then
				if kind == 'TierUp' then
					it.payload.tier = p.tier or it.payload.tier
				else
					it.payload.level = p.level or it.payload.level
					copyRewards(p.rewards, it.payload.rewards)
				end
				return
			end
		end
	end
	table.insert(list, { kind = kind, payload = copyPayload(kind, p) })
end

function ProgressToasts:_banner(kind: string, payload)
	if self:IsInMatch() then
		self:_addBanner(self.Deferred, kind, payload)
	else
		self:_addBanner(self.Queue, kind, payload)
		self:_pump()
	end
end

-- Settled and other reward lists: ShowRewards decides (waits in a match).
function ProgressToasts:_rewards(title: string, granted, opts)
	self:ShowRewards(title, granted, opts)
end

function ProgressToasts:_flushDeferred()
	if self:IsInMatch() or #self.Deferred == 0 then return end
	local list = self.Deferred
	self.Deferred = {}
	self.AchHidden += self.DeferredAchHidden
	self.DeferredAchHidden = 0
	for _, d in ipairs(list) do
		if d.kind == 'rewards' then
			table.insert(self.RewardQueue, { title = d.title, granted = d.granted, opts = d.opts })
		else
			self:_addBanner(self.Queue, d.kind, d.payload)
		end
	end
	self:_pump()
	self:_pumpRewards()
end

-- Entering a match moves the waiting items to the deferred list (order kept); leaving it releases them later.
function ProgressToasts:_matchChanged()
	if self:IsInMatch() then
		for _, it in ipairs(self.Queue) do table.insert(self.Deferred, it) end
		for _, it in ipairs(self.RewardQueue) do
			table.insert(self.Deferred, { kind = 'rewards', title = it.title, granted = it.granted, opts = it.opts })
		end
		self.Queue = {}
		self.RewardQueue = {}
		-- An open reward panel would cover the match. Its rewards are in the profile already.
		if self.RewardsOpen then self.RewardsOpen.close() end
		return
	end
	task.delay(RELEASE_DELAY, function()
		self:_flushDeferred()
	end)
end

function ProgressToasts:_pump()
	if self.Playing or self:IsInMatch() then return end
	if #self.Queue == 0 then
		if self.AchHidden > 0 then
			local n = self.AchHidden
			self.AchHidden = 0
			self:Compact('+' .. PageKit.Commas(n) .. ' MORE ACHIEVEMENTS', 'gold', 3)
		end
		return
	end
	local item = table.remove(self.Queue, 1)
	self.Playing = true
	task.spawn(function()
		local ok, err = pcall(self._playBanner, self, item.kind, item.payload)
		if not ok then warn('[PixelRoyale] ProgressToasts banner: ' .. tostring(err)) end
		self.Playing = false
		self:_pump()
	end)
end

function ProgressToasts:_pumpRewards()
	if self.RewardsOpen ~= nil or #self.RewardQueue == 0 or self:IsInMatch() then return end
	local item = table.remove(self.RewardQueue, 1)
	self:ShowRewards(item.title, item.granted, item.opts)
end

-- Tier art: the reward of the reached tier (premium track when owned), else the next lower tier that has one.
-- Returns reward (or nil) and premium (bool). Nothing found = the pass badge.
function ProgressToasts:_tierReward(payload)
	local ctl = self.Registry and self.Registry.ProgressController
	local st = ctl and ctl.GetState and ctl:GetState() or nil
	local premium = type(st) == 'table' and type(st.pass) == 'table' and st.pass.premium == true
	local okB, BP = pcall(require, ReplicatedStorage.PixelRoyale.Config.BattlePassConfig)
	if not okB or type(BP) ~= 'table' then return nil, premium end
	local index = type(st) == 'table' and type(st.season) == 'table' and st.season.index or nil
	local okP, pass = pcall(function()
		return BP.GetPass(index or BP.SeasonAt(workspace:GetServerTimeNow()).index)
	end)
	if not okP or pass == nil then return nil, premium end
	local track = premium and 'Premium' or 'Free'
	local top = math.min(math.floor(tonumber(payload.tier) or 0), BP.Tiers)
	for t = top, 1, -1 do
		local okR, r = pcall(BP.RewardAt, pass, track, t)
		if okR and type(r) == 'table' then return r, premium end
	end
	return nil, premium
end

-- ProgressController.Event. Compact toasts are always allowed; banners and rewards follow the match rule.
function ProgressToasts:_onEvent(kind: string, payload)
	if type(payload) ~= 'table' then payload = {} end
	if kind == 'Quest' then
		local q = ProgressConfig.GetQuest(payload.id)
		local text = q and q.quest.text or 'QUEST'
		local xp = math.floor(tonumber(payload.xp) or 0)
		AudioCue.Play('UiQuest')
		self:Compact('QUEST DONE: ' .. text .. '  +' .. PageKit.Commas(xp) .. ' XP', 'gold', 3)
	elseif kind == 'QuestBonus' then
		local scope = payload.scope == 'weekly' and 'WEEKLY' or 'DAILY'
		self:Compact('ALL ' .. scope .. ' QUESTS DONE', 'gold', 3)
	elseif kind == 'Bonus' then
		local coins = math.floor(tonumber(payload.coins) or 0)
		if coins > 0 then
			AudioCue.Play('UiReward')
			self:Compact('+' .. PageKit.Commas(coins) .. ' PIXEL COINS', 'gold', 2.5)
		end
	elseif kind == 'Level' then
		self:_banner('LevelUp', payload)
	elseif kind == 'Tier' then
		self:_banner('TierUp', payload)
	elseif kind == 'Achievement' then
		self:_banner('Achievement', payload)
	elseif kind == 'Premium' then
		if (tonumber(payload.tiers) or 0) == 0 then self:_banner('PremiumUnlocked', payload) end
	elseif kind == 'Settled' then
		if type(payload.rewards) == 'table' and #payload.rewards > 0 then
			local season = math.floor(tonumber(payload.season) or 0)
			AudioCue.Play('UiReward')
				self:_rewards('SEASON ' .. tostring(season) .. ' REWARDS', payload.rewards, nil)
		end
	end
end

function ProgressToasts:_bindDev()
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
	local function hook(name: string, fn)
		local old = dev:FindFirstChild(name)
		if old then old:Destroy() end
		local ev = Instance.new('BindableEvent')
		ev.Name = name
		ev.Parent = dev
		self.Trove:Add(ev)
		self.Trove:Add(ev.Event:Connect(fn))
	end
	hook('ProgBanner', function(kind)
		if kind == 'LevelUp' or kind == 'TierUp' or kind == 'Achievement' or kind == 'PremiumUnlocked' then
			self:_banner(kind, { level = 12, tier = 13, from = 12, id = 'a_wins', step = 1, rewards = { { kind = 'coins', n = 50 } } })
		end
	end)
	hook('ProgRewards', function(json)
		local ok, granted = pcall(function() return HttpService:JSONDecode(tostring(json)) end)
		if ok and type(granted) == 'table' then self:ShowRewards('DEV REWARDS', granted, nil) end
	end)
end

-- Public banner entry (Studio dev events and pages).
function ProgressToasts:Banner(kind: string, payload)
	if kind ~= 'LevelUp' and kind ~= 'TierUp' and kind ~= 'Achievement' and kind ~= 'PremiumUnlocked' then return end
	self:_banner(kind, type(payload) == 'table' and payload or {})
end

-- One banner: slide in 8 frames with a 6 px overshoot, burst on landing, hold, slide out 15 frames.
-- Everything it makes is in one Trove, destroyed even when the timeline fails.
function ProgressToasts:_playBanner(kind: string, payload)
	table.insert(self.ShownLog, kind)
	local phone = isPhoneMode(self)
	local w, h = phone and 620 or 520, phone and 130 or 120
	local topY = phone and 80 or 16
	local hiddenY = -h - 20
	local head, main, sub, accent, fx = bannerText(kind, payload)
	local rewards = type(payload.rewards) == 'table' and payload.rewards or {}
	local badgeKey = nil
	if kind == 'TierUp' then
		local r, premium = self:_tierReward(payload)
		if r then rewards = { r } else badgeKey = premium and 'PassBadgePremium' or 'PassBadge' end
	end
	local trove = Trove.new()
	local root = UIKit.Frame({ Name = 'Banner', Size = UDim2.fromOffset(w, h), AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, hiddenY), Transparency = 1, ZIndex = 5, Parent = self.Layer })
	trove:Add(root)
	local _, content = UIKit.Panel({ Name = 'Panel', Size = UDim2.fromScale(1, 1), Accent = accent, ZIndex = 6, Parent = root })
	local artPx = 52
	local artCount = badgeKey and 1 or math.min(#rewards, 3)
	local artW = artCount * (artPx + 6)
	local mainW = w - 32 - (artCount > 0 and artW + 12 or 0)
	PageKit.Label(content, { name = 'Head', text = head, size = 18, fit = 14, color = Colors.Gold, x = 16, y = 8, w = w - 32, h = 26, align = 'Center', z = 8 })
	PageKit.Label(content, { name = 'Main', text = main, size = 34, fit = 18, color = Colors.White, x = 16, y = 36, w = mainW, h = 44, align = 'Center', z = 8 })
	PageKit.Label(content, { name = 'Sub', text = sub, size = 16, fit = 14, color = Colors.White, x = 16, y = h - 32, w = w - 32, h = 24, align = 'Center', z = 8 })
	for i = 1, artCount do
		local cell = UIKit.Frame({ Name = 'Art' .. i, Size = UDim2.fromOffset(artPx, artPx), Position = UDim2.fromOffset(w - 16 - artW + (i - 1) * (artPx + 6), 36), Color = Colors.InnerFill, ZIndex = 8, Parent = content })
		UIKit.Stroke(cell, Colors.BorderDark, 2)
		if badgeKey then PageKit.Icon(cell, badgeKey, 28, trove, true) else PageKit.RewardArt(cell, rewards[i], artPx - 8, artPx - 8, trove, true) end
	end
	local ok, err = pcall(function()
		local ray = self:Fx('Ray', root, { zIndex = 4 })
		if ray then trove:Add(function() ray:Stop() end) end
		UIKit.Tween(root, { Position = UDim2.new(0.5, 0, 0, topY + OVERSHOOT_PX) }, IN_FRAMES * FRAME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		task.wait(IN_FRAMES * FRAME)
		UIKit.Tween(root, { Position = UDim2.new(0.5, 0, 0, topY) }, 2 * FRAME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		task.wait(2 * FRAME)
		AudioCue.Play(kind == 'LevelUp' and 'UiLevelUp' or kind == 'Achievement' and 'UiAchievement' or 'UiTierUp')
			local burst = self:Fx(fx, root, { zIndex = 20 })
		if burst then trove:Add(function() burst:Stop() end) end
		task.wait(self.Hold)
		UIKit.Tween(root, { Position = UDim2.new(0.5, 0, 0, hiddenY) }, OUT_FRAMES * FRAME, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		task.wait(OUT_FRAMES * FRAME)
	end)
	trove:Destroy()
	if not ok then error(err, 0) end
end

---------------------------------------------------------------------------
-- Reward panel
---------------------------------------------------------------------------

-- Cards for a granted list: items and chests in order, then one coin card and one gem card. A duplicate item's coins count
-- in the coin card and its card says ALREADY OWNED. Unknown kinds are left out.
local function mergeRewards(granted)
	local cards, coins, gems = {}, 0, 0
	for _, g in ipairs(granted) do
		if type(g) == 'table' then
			local n = math.max(0, math.floor(tonumber(g.n or g.amount) or 1))
			if g.kind == 'coins' then
				coins += n
			elseif g.kind == 'gems' then
				gems += n
			elseif g.kind == 'item' or g.kind == 'chest' then
				local dup = 0
				if g.duplicate == true then dup = math.max(0, math.floor(tonumber(g.coins) or 0)) end
				coins += dup
				table.insert(cards, { reward = g, dup = dup })
			end
		end
	end
	if coins > 0 then table.insert(cards, { reward = { kind = 'coins', n = coins }, total = coins, counter = true }) end
	if gems > 0 then table.insert(cards, { reward = { kind = 'gems', n = gems }, total = gems, counter = true }) end
	return cards
end

-- Art 96 px on top, name, then two short lines (rarity / type).
local function buildCard(parent: GuiObject, entry, w: number, h: number, trove, phone: boolean)
	local card = UIKit.Frame({ Name = 'Card', Size = UDim2.fromOffset(w, h), Color = Colors.InnerFill, ZIndex = 62, Parent = parent })
	if entry.more then
		UIKit.Stroke(card, Colors.BorderGold, 3)
		PageKit.Label(card, { name = 'More', text = '+' .. PageKit.Commas(entry.more) .. ' MORE', size = 28, fit = 18, color = Colors.Gold, x = 6, y = 0, w = w - 12, h = h, align = 'Center', z = 64 })
		return card, nil
	end
	local info = PageKit.RewardInfo(entry.reward)
	UIKit.Stroke(card, info.color or Colors.BorderGold, 3)
	local holder = UIKit.Frame({ Name = 'ArtHolder', Size = UDim2.fromOffset(w - 16, 96), Position = UDim2.fromOffset(8, 10), Transparency = 1, ZIndex = 63, Parent = card })
	PageKit.RewardArt(holder, entry.reward, 96, 96, trove, true)
	local sub = info.sub
	if info.item then sub = string.gsub(sub, ' ', '\n', 1) end
	if (entry.dup or 0) > 0 then sub = 'ALREADY OWNED: +' .. PageKit.Commas(entry.dup) .. ' COINS' end
	local value = PageKit.Label(card, { name = 'Name', text = info.short, size = phone and 26 or 20, fit = phone and 18 or 14, color = info.color or Colors.White, x = 4, y = 110, w = w - 8, h = 30, align = 'Center', z = 64 })
	PageKit.Label(card, { name = 'Sub', text = sub, size = phone and 20 or 15, wrap = true, color = Colors.White, x = 4, y = 142, w = w - 8, h = h - 146, align = 'Center', valign = 'Top', z = 64 })
	if entry.counter then value.Text = '0' end
	return card, (entry.counter and value or nil)
end

-- Opens the panel for a merged list. Returns the handle, or nil when there is nothing to show.
function ProgressToasts:_openRewards(title: string, granted, opts)
	local cards = mergeRewards(granted)
	if #cards == 0 then
		self:_pumpRewards()
		return nil
	end
	local shown = cards
	if #cards > MAX_CARDS then
		shown = {}
		for i = 1, MAX_CARDS - 1 do shown[i] = cards[i] end
		shown[MAX_CARDS] = { more = #cards - (MAX_CARDS - 1) }
	end
	local phone = isPhoneMode(self)
	local cardW, cardH = phone and 236 or 196, phone and 190 or 184
	local gap, pad = 10, 24
	local perRow = math.min(5, #shown)
	local rows = math.ceil(#shown / perRow)
	local headH = phone and 54 or 64
	local btnW, btnH = phone and 300 or 220, phone and 80 or 60
	local pw = math.max(phone and 700 or 560, perRow * cardW + (perRow - 1) * gap + pad * 2)
	local ph = headH + rows * (cardH + gap) + btnH + 24
	local trove = Trove.new()
	local rec = { trove = trove, prev = nil, endModal = PageKit.OpenModal(), openedAt = os.clock() }
	self.RewardsOpen = rec
	local function close()
		if self.RewardsOpen ~= rec then return end
		self.RewardsOpen = nil
		trove:Destroy()
		PageKit.FocusOut(rec.prev)
		rec.endModal()
		if type(opts.onClose) == 'function' then pcall(opts.onClose) end
		self:_pumpRewards()
	end
	rec.close = close

	local overlay = UIKit.Frame({ Name = 'RewardsOverlay', Size = UDim2.fromScale(1, 1), Color = Colors.Shadow, Transparency = 0.45, ZIndex = 60, Parent = self.Gui })
	overlay.Active = true
	trove:Add(overlay)
	local panel, content = UIKit.Panel({ Name = 'RewardPanel', Size = UDim2.fromOffset(pw, ph), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), ZIndex = 61, Parent = overlay })
	UIKit.PopIn(panel)
	PageKit.Label(content, { name = 'Title', text = string.upper(title), size = phone and 34 or 32, fit = 18, color = Colors.Gold, x = 16, y = 8, w = pw - 32, h = headH - 14, align = 'Center', z = 63 })

	local counters = {}
	for i, entry in ipairs(shown) do
		local col = (i - 1) % perRow
		local row = (i - 1) // perRow
		local card, value = buildCard(content, entry, cardW, cardH, trove, phone)
		local inRow = math.min(perRow, #shown - row * perRow) -- a short last row stays centred
		local left = math.floor((pw - (inRow * cardW + (inRow - 1) * gap)) / 2)
		card.Position = UDim2.fromOffset(left + col * (cardW + gap), headH + row * (cardH + gap))
		card.Visible = false
		task.delay((i - 1) * REWARD_STEP, function()
			if self.RewardsOpen == rec and card.Parent ~= nil then
				card.Visible = true
				UIKit.PopIn(card)
			end
		end)
		if value and entry.total then table.insert(counters, { label = value, target = entry.total }) end
	end

	local nice = PageKit.Button(content, { name = 'Nice', x = math.floor((pw - btnW) / 2), y = ph - btnH - 20, w = btnW, h = btnH, text = 'NICE!', size = phone and 32 or 26, color = Colors.Green, z = 63, trove = trove, onPress = close })
	rec.prev = PageKit.FocusIn(nice)
	trove:Add(UserInputService.InputBegan:Connect(function(input, processed)
		-- ButtonA presses NICE! (it is selected). A key still down from the claim must not close the panel at once.
		if processed or os.clock() - rec.openedAt < 0.4 then return end
		if input.KeyCode == Enum.KeyCode.ButtonB or input.KeyCode == Enum.KeyCode.Escape then close() end
	end))

	if #counters > 0 then
		task.spawn(function()
			task.wait(0.15)
			local steps = 12
			for s = 1, steps do
				if self.RewardsOpen ~= rec then return end
				for _, c in ipairs(counters) do
					if c.label.Parent ~= nil then c.label.Text = PageKit.Commas(math.floor(c.target * s / steps)) end
				end
				task.wait(COUNT_TIME / steps)
			end
		end)
	end
	return { Close = close }
end

-- Shows a reward panel now, or queues it behind the one that is open. Waits in a match (InMatch).
-- Returns the handle or nil (waiting / queued / nothing to show).
function ProgressToasts:ShowRewards(title: string, granted, opts)
	if type(granted) ~= 'table' then return nil end
	opts = type(opts) == 'table' and opts or {}
	if self:IsInMatch() then
		table.insert(self.Deferred, { kind = 'rewards', title = title, granted = granted, opts = opts })
		return nil
	end
	if self.RewardsOpen ~= nil then
		table.insert(self.RewardQueue, { title = title, granted = granted, opts = opts })
		return nil
	end
	return self:_openRewards(tostring(title), granted, opts)
end

return ProgressToasts
