-- QuestScreen (ARCHITECTURE 67c): the QUESTS page. Daily and weekly cards with their bonus strips, and the chests in hand.
-- Everything shown is read from ProgressController's state and ProgressConfig; the server decides. A missing value shows "--".
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local HttpService = game:GetService('HttpService')

local PageKit = require(script.Parent.PageKit)
local UIKit = require(script.Parent.UIKit)
local Theme = require(script.Parent.Theme)
local ProgressConfig = require(ReplicatedStorage.PixelRoyale.Config.ProgressConfig)
local BattlePassConfig = require(ReplicatedStorage.PixelRoyale.Config.BattlePassConfig)

local Colors = Theme.Colors
local Page = PageKit.Class('QuestScreen')

local PAD, GAP = 12, 12
local CHEST_ART = 140
local DIFFICULTY = { EASY = Colors.Green, MEDIUM = Colors.Blue, HARD = Colors.Red, WEEKLY = Colors.Purple }

local function headH(self)
	return self.Phone and 56 or 44
end

-- Calls a method of a controller when it exists; nil when it is missing or fails.
local function call(obj, method, ...)
	if type(obj) ~= 'table' or type(obj[method]) ~= 'function' then return nil end
	local ok, a = pcall(obj[method], obj, ...)
	if ok then return a end
	return nil
end

local function num(v)
	if type(v) == 'number' and v == v then return PageKit.Commas(v) end
	return '--'
end

local function timerText(seconds)
	if type(seconds) ~= 'number' then return '--' end
	return PageKit.Countdown(seconds)
end

-- Seconds left until endsAt: the controller's own counter first, then the state's clock.
local function secondsLeft(ctl, state, method, endsAt)
	local v = call(ctl, method)
	if type(v) == 'number' then return v end
	local now = call(ctl, 'Now') or (state and state.now)
	if type(endsAt) == 'number' and type(now) == 'number' then return endsAt - now end
	return nil
end

local function chipOf(parent, text, color, z, x, y, w, h, size)
	local box = UIKit.Frame({ Name = 'Chip', Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h), Color = color, ZIndex = z, Parent = parent })
	UIKit.Stroke(box, Colors.BorderDark, 2)
	PageKit.Label(box, { name = 'ChipText', text = text, size = size, fit = 12, w = w, h = h, align = 'Center', z = z + 1 })
	return box
end

-- "3 / 5", or minutes for time goals ("4 / 6 MIN").
local function progressText(stat, have, goal)
	if stat == 'TimeAlive' then
		local hv = type(have) == 'number' and math.floor(have / 60) or nil
		local gv = type(goal) == 'number' and math.floor(goal / 60) or nil
		return (hv and PageKit.Commas(hv) or '--') .. ' / ' .. (gv and PageKit.Commas(gv) or '--') .. ' MIN'
	end
	return num(have) .. ' / ' .. num(goal)
end

-- "+50 PIXEL COINS  +..." for a list of rewards; chests have no plus sign.
local function rewardsText(list)
	local parts = {}
	for _, r in ipairs(list or {}) do
		local info = PageKit.RewardInfo(r)
		if r.kind == 'chest' then
			table.insert(parts, info.name)
		else
			table.insert(parts, '+' .. info.name)
		end
	end
	return table.concat(parts, '  ')
end

-- Cards still to do first (the server's order), finished ones last.
local function sortedCards(list)
	local open, done = {}, {}
	for _, e in ipairs(type(list) == 'table' and list or {}) do
		if type(e) == 'table' and type(e.id) == 'string' then
			if e.done == true then
				table.insert(done, e)
			else
				table.insert(open, e)
			end
		end
	end
	for _, e in ipairs(done) do
		table.insert(open, e)
	end
	return open
end

local function doneCount(list)
	local n = 0
	for _, e in ipairs(list) do
		if e.done == true then n += 1 end
	end
	return n
end

-- ChestOpening is a sibling module written by PROG-CLIENT; nil until it exists.
local function chestOpening()
	local ok, mod = pcall(require, script.Parent.ChestOpening)
	if ok and type(mod) == 'table' then return mod end
	return nil
end

---------------------------------------------------------------------------
-- Life cycle
---------------------------------------------------------------------------

function Page:Build()
	self.Tab = 'DAILY'
	local ctl = self.Registry.ProgressController
	if type(ctl) == 'table' and ctl.Changed and type(ctl.Changed.Connect) == 'function' then
		self.Trove:Add(ctl.Changed:Connect(function() self:Refresh() end))
	end
	self:Dev('QuestTab', function(id)
		self.Tab = tostring(id)
		self:Refresh()
	end)
	self:Dev('QuestOpenChest', function(id) self:_openChest(tostring(id)) end)
	self:Dev('QuestOdds', function(id) self:_odds(tostring(id)) end)
end

function Page:OnClose()
	self.Key = nil
	local CO = chestOpening()
	if CO and CO.CloseCurrent then CO.CloseCurrent() end
end

-- Skips the redraw when nothing shown changed (ProgressSync arrives often). The per-second countdowns keep running.
function Page:Refresh()
	if self.Root == nil or not self.Active then return end
	local ctl = self.Registry.ProgressController
	local state = call(ctl, 'GetState')
	local data = { w = self.W or 0, h = self.H or 0, phone = self.Phone == true, tab = self.Tab, status = call(ctl, 'GetStatus') or 'none' }
	if type(state) == 'table' then
		data.quests = state.quests
		data.chests = state.chests
		data.boosted = type(state.pass) == 'table' and state.pass.boosted == true
	end
	local ok, key = pcall(HttpService.JSONEncode, HttpService, data)
	if not ok then key = tostring(math.random()) end
	if key == self.Key then return end
	self.Key = key
	getmetatable(Page).Refresh(self)
end

function Page:_openChest(id)
	local CO = chestOpening()
	if CO == nil or type(CO.Open) ~= 'function' then
		PageKit.Toast('CHESTS ARE NOT READY YET', 'bad')
		return
	end
	local ok, err = pcall(CO.Open, self.Registry, self.Root, id, function() self:Refresh() end)
	if not ok then
		warn('[PixelRoyale] QuestScreen chest open: ' .. tostring(err))
		PageKit.Toast('CHESTS ARE NOT READY YET', 'bad')
	end
end

function Page:_odds(id)
	local CO = chestOpening()
	if CO == nil or type(CO.Odds) ~= 'function' then
		PageKit.Toast('CHESTS ARE NOT READY YET', 'bad')
		return
	end
	local ok, err = pcall(CO.Odds, self.Registry, self.Root, id)
	if not ok then warn('[PixelRoyale] QuestScreen odds: ' .. tostring(err)) end
end

---------------------------------------------------------------------------
-- Parts
---------------------------------------------------------------------------

-- Panel with a coloured head strip. Returns content, inner width, inner height.
function Page:_panel(parent, x, y, w, h, title, headColor, dark, timerFn)
	local G = self.G
	local hh = headH(self)
	local _, content = UIKit.Panel({ Name = 'Panel_' .. title, Size = UDim2.fromOffset(w, h), Position = UDim2.fromOffset(x, y), ZIndex = 6, Parent = parent })
	local cw, ch = w - 6, h - 6
	local head = UIKit.Frame({ Name = 'Head', Size = UDim2.fromOffset(cw, hh), Color = headColor, ZIndex = 9, Parent = content })
	UIKit.Stroke(head, Colors.BorderDark, 2)
	local timerW = timerFn and (self.Phone and 300 or 240) or 0
	PageKit.Label(head, {
		name = 'HeadTitle', text = title, size = G.big, fit = G.small, color = dark and Colors.BorderDark or Colors.White,
		x = 14, y = 0, w = cw - 28 - timerW, h = hh, z = 10,
	})
	if timerFn then
		local timer = PageKit.Label(head, {
			name = 'Timer', text = '--', size = G.small, fit = 12, color = dark and Colors.BorderDark or Colors.White,
			x = cw - 14 - timerW, y = 0, w = timerW, h = hh, align = 'Right', z = 10,
		})
		self:Tick(timer, timerFn)
	end
	return content, cw, ch
end

-- Bonus strip at the bottom of a panel: text on a bar that fills with the cards done.
function Page:_bonus(parent, x, y, w, h, b)
	local G = self.G
	local strip = UIKit.Frame({ Name = 'Bonus', Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h), Color = Colors.InnerFill, ZIndex = 9, Parent = parent })
	UIKit.Stroke(strip, Colors.BorderDark, 2)
	local frac = math.clamp(b.frac or 0, 0, 1)
	UIKit.Frame({
		Name = 'Fill', Size = UDim2.new(frac, 0, 1, 0), Color = b.done and Colors.Gold or Colors.Purple, ZIndex = 10, Parent = strip,
	})
	PageKit.Label(strip, {
		name = 'BonusText', text = b.text, size = G.small, fit = G.tiny, color = b.done and Colors.BorderDark or Colors.White,
		x = 12, y = 0, w = w - 24, h = h, align = 'Center', z = 11,
	})
end

-- One quest card: difficulty chip, text, progress bar, reward line. Done cards get a green frame and a check.
function Page:_questCard(parent, entry, state, now, x, y, w, h, z)
	local G = self.G
	local phone = self.Phone
	local info = ProgressConfig.GetQuest(entry.id)
	local level = info and info.level or '--'
	local color = DIFFICULTY[level] or Colors.Grey
	local done = entry.done == true
	local stat = info and info.quest.stat or nil
	local have = entry.have
	local goal = type(entry.goal) == 'number' and entry.goal or (info and info.quest.goal) or nil

	local body = UIKit.Frame({ Name = 'Card_' .. entry.id, Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h), Color = Colors.InnerFill, ZIndex = z, Parent = parent })
	UIKit.Stroke(body, done and Colors.Green or Colors.BorderDark, done and 3 or 2)
	UIKit.Frame({ Name = 'Stripe', Size = UDim2.fromOffset(6, h), Color = color, ZIndex = z + 1, Parent = body })

	local x0 = 18
	local chipW, chipH = phone and 124 or 104, phone and 30 or 24
	local top = 10
	chipOf(body, level, color, z + 1, x0, top, chipW, chipH, G.small)

	local checkW = done and (phone and 36 or 28) or 0
	local textX = x0 + chipW + 12
	PageKit.Label(body, {
		name = 'Quest', text = info and info.quest.text or '--', size = G.body, fit = G.small,
		x = textX, y = top, w = math.max(20, w - textX - 12 - checkW), h = chipH, z = z + 1,
	})
	if done then
		local holder = UIKit.Frame({
			Name = 'CheckHolder', Position = UDim2.fromOffset(w - 12 - checkW, top + math.floor((chipH - checkW) / 2)),
			Size = UDim2.fromOffset(checkW, checkW), Transparency = 1, ZIndex = z + 2, Parent = body,
		})
		PageKit.Icon(holder, 'Check', checkW, self.RenderTrove)
	end

	local barY = top + chipH + 8
	local barH = phone and 30 or 24
	local frac = 0
	if type(have) == 'number' and type(goal) == 'number' and goal > 0 then frac = have / goal end
	PageKit.Bar(body, {
		name = 'Bar', x = x0, y = barY, w = w - x0 - 12, h = barH, value = frac, color = done and Colors.Green or color,
		text = progressText(stat, have, goal), size = G.small, z = z + 1,
	})

	local rowH = phone and 26 or 22
	local rowY = h - 10 - rowH
	local cx = x0
	if info then
		local _, wXp = PageKit.Amount(body, 'XP', info.xp, { x = cx, y = rowY, size = G.small, px = rowH, z = z + 1, trove = self.RenderTrove })
		cx += wXp + 14
		local boosted = type(state.pass) == 'table' and state.pass.boosted == true
		local passXp = BattlePassConfig.ScaleXP(info.xp, boosted, now)
		if passXp ~= info.xp then
			local text = '(' .. PageKit.Commas(passXp) .. ' PASS)'
			local tw = PageKit.TextW(text, G.small)
			PageKit.Label(body, { name = 'PassXp', text = text, size = G.small, color = Colors.Gold, x = cx, y = rowY, w = tw + 4, h = rowH, z = z + 1 })
			cx += tw + 14
		end
		PageKit.Amount(body, 'Coins', info.coins, { x = cx, y = rowY, size = G.small, px = rowH, z = z + 1, trove = self.RenderTrove })
	end
	if done then
		PageKit.Label(body, { name = 'Done', text = 'DONE', size = G.small, color = Colors.Green, x = w - 12 - 90, y = rowY, w = 90, h = rowH, align = 'Right', z = z + 1 })
	end
	return body
end

-- Cards in a scroll list: one column on desktop, two on the phone. Cards are at least minH tall.
function Page:_cardList(parent, list, x, y, w, h, draw, cols, minH)
	local gap = 8
	local n = #list
	local rows = math.max(1, math.ceil(n / cols))
	local cardW = math.floor((w - gap * (cols - 1)) / cols)
	local cardH = math.max(minH, math.floor((h - gap * rows) / rows))
	local total = rows * cardH + (rows - 1) * gap + gap
	local sf = PageKit.Scroll(parent, 'List', { stack = false, bar = 8, z = 7 })
	PageKit.Box(sf, x, y, w, h)
	sf.CanvasSize = UDim2.fromOffset(0, math.max(total, h))
	for i, entry in ipairs(list) do
		local col = (i - 1) % cols
		local row = math.floor((i - 1) / cols)
		draw(sf, entry, col * (cardW + gap), row * (cardH + gap) + gap // 2, cardW, cardH)
	end
	return sf
end

-- Quest panel: head, cards, bonus strip.
function Page:_questPanel(parent, x, y, w, h, spec)
	local phone = self.Phone
	local content, cw, ch = self:_panel(parent, x, y, w, h, spec.title, spec.head, spec.dark, spec.timer)
	local bonusH = phone and 56 or 48
	local listY = headH(self) + 8
	local listH = ch - listY - bonusH - 16
	self:_cardList(content, spec.list, 8, listY, cw - 16, listH, function(list, entry, cx, cy, cw2, ch2)
		self:_questCard(list, entry, spec.state, spec.now, cx, cy, cw2, ch2, 9)
	end, phone and 2 or 1, phone and 116 or 108)
	self:_bonus(content, 8, ch - bonusH - 8, cw - 16, bonusH, spec.bonus)
end

-- Height a chest card needs at width w (its "from" text wraps).
function Page:_chestMinH(w)
	local G = self.G
	local tw = w - (PAD + CHEST_ART + 14) - PAD
	local need = 0
	for _, id in ipairs(ProgressConfig.ChestOrder) do
		local c = ProgressConfig.Chests[id]
		if c then
			need = math.max(need, 2 * PAD + 82 + PageKit.TextH(c.from, G.small, tw) + G.btnH)
		end
	end
	return need
end

function Page:_chestCard(parent, id, count, x, y, w, h)
	local G = self.G
	local phone = self.Phone
	local chest = ProgressConfig.Chests[id]
	if chest == nil then return end
	local body = UIKit.Frame({ Name = 'Chest_' .. id, Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h), Color = Colors.InnerFill, ZIndex = 9, Parent = parent })
	UIKit.Stroke(body, Colors.BorderDark, 2)

	local slot = UIKit.Frame({ Name = 'Slot', Position = UDim2.fromOffset(PAD, PAD), Size = UDim2.fromOffset(CHEST_ART, CHEST_ART), Color = Colors.PanelFill, ZIndex = 10, Parent = body })
	UIKit.Stroke(slot, Colors.BorderDark, 3)
	PageKit.RewardArt(slot, { kind = 'chest', id = id, n = 1 }, CHEST_ART - 16, CHEST_ART - 16, self.RenderTrove)

	local tx = PAD + CHEST_ART + 14
	local tw = w - tx - PAD
	local have = type(count) == 'number' and count or nil
	PageKit.Label(body, { name = 'Name', text = chest.name, size = G.big, fit = G.small, color = Colors.Gold, x = tx, y = PAD, w = tw, h = 34, z = 10 })
	PageKit.Label(body, { name = 'Count', text = 'x' .. num(have), size = G.primary, color = Colors.White, x = tx, y = PAD + 38, w = tw, h = 32, z = 10 })
	PageKit.Label(body, {
		name = 'From', text = chest.from or '--', size = G.small, wrap = true, color = Colors.White,
		x = tx, y = PAD + 74, w = tw, h = PageKit.TextH(chest.from or '', G.small, tw), align = 'Left', valign = 'Top', z = 10,
	})

	local oddsW = phone and 150 or 128
	local btnY = h - PAD - G.btnH
	local openW = math.max(40, (w - PAD) - tx - oddsW - 10)
	PageKit.Button(body, {
		name = 'Open', x = tx, y = btnY, w = openW, h = G.btnH, text = 'OPEN', size = G.primary, color = Colors.Gold,
		textColor = Colors.BorderDark, disabled = not (have and have > 0), z = 10, trove = self.RenderTrove,
		onPress = function() self:_openChest(id) end,
	})
	PageKit.Button(body, {
		name = 'Odds', x = tx + openW + 10, y = btnY, w = oddsW, h = G.btnH, text = 'ODDS', size = G.primary, color = Colors.Blue,
		z = 10, trove = self.RenderTrove, onPress = function() self:_odds(id) end,
	})
end

-- Chests panel: one card per chest in ProgressConfig.ChestOrder.
function Page:_chestPanel(parent, x, y, w, h, chests)
	local content, cw, ch = self:_panel(parent, x, y, w, h, 'CHESTS', Colors.Gold, true, nil)
	local listY = headH(self) + 8
	local listH = ch - listY - 8
	local cols = self.Phone and 2 or 1
	self:_cardList(content, ProgressConfig.ChestOrder, 8, listY, cw - 16, listH, function(list, id, cx, cy, cw2, ch2)
		self:_chestCard(list, id, chests[id], cx, cy, cw2, ch2)
	end, cols, self:_chestMinH(math.floor((cw - 16 - 8 * (cols - 1)) / cols)))
end

---------------------------------------------------------------------------
-- Render
---------------------------------------------------------------------------

function Page:Render()
	local G = self.G
	local stage = UIKit.Frame({ Name = 'Stage', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 6, Parent = self.Body })
	self.RenderTrove:Add(stage)
	self:SetTitle('QUESTS')

	local ctl = self.Registry.ProgressController
	local state = call(ctl, 'GetState')
	if type(state) ~= 'table' then
		local failed = call(ctl, 'GetStatus') == 'failed'
		PageKit.Label(stage, {
			name = 'Status', text = failed and 'PROGRESS IS NOT AVAILABLE' or 'LOADING...', size = G.big, fit = G.small,
			color = failed and Colors.Red or Colors.White, x = 0, y = 0, w = self.W, h = self.BodyH, align = 'Center', z = 8,
		})
		return
	end

	local q = type(state.quests) == 'table' and state.quests or {}
	local chests = type(state.chests) == 'table' and state.chests or {}
	local now = call(ctl, 'Now') or state.now or 0
	local held = 0
	for _, id in ipairs(ProgressConfig.ChestOrder) do
		held += (tonumber(chests[id]) or 0)
	end

	local daily, weekly = sortedCards(q.daily), sortedCards(q.weekly)
	local dailyTotal, weeklyTotal = #ProgressConfig.Daily, ProgressConfig.Weekly.count
	local dDone, wDone = doneCount(daily), doneCount(weekly)

	local dailyTimer = function()
		return 'NEW DAILY QUESTS IN ' .. timerText(secondsLeft(ctl, state, 'DailyLeft', q.dailyEndsAt))
	end
	local weeklyTimer = function()
		return 'NEW IN ' .. timerText(secondsLeft(ctl, state, 'WeeklyLeft', q.weeklyEndsAt))
	end
	self:Tick(self.Sub, dailyTimer)

	local dailySpec = {
		title = 'DAILY', head = Colors.Blue, list = daily, state = state, now = now,
		bonus = {
			text = 'ALL ' .. dailyTotal .. ' DONE: ' .. rewardsText(ProgressConfig.DailyBonus) .. (q.dailyBonus == true and '  - PAID' or ''),
			frac = dDone / math.max(1, dailyTotal), done = dDone >= dailyTotal or q.dailyBonus == true,
		},
	}
	local weeklySpec = {
		title = 'WEEKLY', head = Colors.Purple, dark = false, timer = weeklyTimer, list = weekly, state = state, now = now,
		bonus = {
			text = 'ALL ' .. weeklyTotal .. ' DONE: ' .. rewardsText(ProgressConfig.WeeklyBonus) .. (q.weeklyBonus == true and '  - PAID' or ''),
			frac = wDone / math.max(1, weeklyTotal), done = wDone >= weeklyTotal or q.weeklyBonus == true,
		},
	}

	if self.Phone then
		local tabs = {
			{ id = 'DAILY', label = 'DAILY' },
			{ id = 'WEEKLY', label = 'WEEKLY' },
			{ id = 'CHESTS', label = 'CHESTS', mark = held > 0 },
		}
		local tabH = 64
		PageKit.TabRow(stage, tabs, {
			x = 8, y = 8, h = tabH, size = G.primary, pad = 28, gap = 8, maxW = self.W - 16, current = self.Tab, z = 9,
			trove = self.RenderTrove, onPick = function(id) self.Tab = id; self:Refresh() end,
		})
		local y0 = 8 + tabH + 8
		local h = self.BodyH - y0 - 8
		if self.Tab == 'CHESTS' then
			self:_chestPanel(stage, 8, y0, self.W - 16, h, chests)
		elseif self.Tab == 'WEEKLY' then
			self:_questPanel(stage, 8, y0, self.W - 16, h, weeklySpec)
		else
			self:_questPanel(stage, 8, y0, self.W - 16, h, dailySpec)
		end
	else
		local colW = math.floor((self.W - 2 * PAD - 2 * GAP) / 3)
		local h = self.BodyH - 2 * PAD
		self:_questPanel(stage, PAD, PAD, colW, h, dailySpec)
		self:_questPanel(stage, PAD + colW + GAP, PAD, colW, h, weeklySpec)
		self:_chestPanel(stage, PAD + 2 * (colW + GAP), PAD, colW, h, chests)
	end
end

-- Gamepad starts on the first OPEN button, else on nothing.
function Page:FocusTarget()
	local stage = self.Body and self.Body:FindFirstChild('Stage')
	local open = stage and stage:FindFirstChild('Open', true)
	return open and open:FindFirstChild('Face') or nil
end

return Page
