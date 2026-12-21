-- CareerScreen (ARCHITECTURE 67c): the CAREER page. OVERVIEW (profile, records, statistics), ACHIEVEMENTS and LEADERBOARDS.
-- Everything shown comes from ProgressController's state, the configs, CosmeticController and the board replies.
-- A missing value shows as "--". Player names are shortened to fit, never shrunk below the small text size.
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local Players = game:GetService('Players')
local HttpService = game:GetService('HttpService')

local PageKit = require(script.Parent.PageKit)
local UIKit = require(script.Parent.UIKit)
local Theme = require(script.Parent.Theme)
local ProgressConfig = require(ReplicatedStorage.PixelRoyale.Config.ProgressConfig)
local CosmeticConfig = require(ReplicatedStorage.PixelRoyale.Config.CosmeticConfig)

local Colors = Theme.Colors
local Page = PageKit.Class('CareerScreen')

local PAD, GAP = 12, 12
local SILVER = Color3.fromRGB(200, 200, 212)
local BRONZE = Color3.fromRGB(205, 127, 50)
local RANK_COLOR = { [1] = Colors.Gold, [2] = SILVER, [3] = BRONZE }
local TABS = {
	{ id = 'OVERVIEW', label = 'OVERVIEW' },
	{ id = 'ACHIEVEMENTS', label = 'ACHIEVEMENTS' },
	{ id = 'LEADERBOARDS', label = 'LEADERBOARDS' },
}
-- Achievement icons: the ShopArt keys that exist; anything else falls back to a star.
local ACH_ICON = { crown = 'Trophy', star = 'Star', scroll = 'QuestScroll' }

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

-- Text shortened with "..." until it fits width at size. Names come from the server as they are.
local function fitText(text, size, width)
	text = tostring(text or '')
	if PageKit.TextW(text, size) <= width then return text end
	local t = text
	while #t > 1 and PageKit.TextW(t .. '...', size) > width do
		t = string.sub(t, 1, #t - 1)
	end
	return t .. '...'
end

local function recordValue(id, v)
	if type(v) ~= 'number' or v <= 0 then return '--' end
	if id == 'BestPlacement' then return '#' .. PageKit.Commas(v) end
	if id == 'LongestSurvival' then return PageKit.Duration(v) end
	return PageKit.Commas(v)
end

local function statValue(stat, v)
	if type(v) ~= 'number' then return '--' end
	if stat.id == 'TimeAlive' then return PageKit.Duration(v) end
	return PageKit.Commas(v)
end

local function achProgress(state, id)
	local ach = type(state.ach) == 'table' and state.ach[id] or nil
	if type(ach) ~= 'table' then return 0, nil end
	return tonumber(ach.step) or 0, tonumber(ach.have)
end

-- A card-style grid in a scroll list. cols columns, cards at least minH tall.
local function cardList(self, parent, list, x, y, w, h, cols, minH, draw)
	local gap = 8
	local n = #list
	local rows = math.max(1, math.ceil(n / cols))
	local cardW = math.floor((w - gap * (cols - 1)) / cols)
	local cardH = math.max(minH, math.floor((h - gap * (rows - 1)) / rows))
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

-- Panel with a coloured head strip. Returns content, inner width, inner height, head height.
local function panel(self, parent, x, y, w, h, title, headColor, dark)
	local G = self.G
	local hh = self.Phone and 56 or 44
	local _, content = UIKit.Panel({ Name = 'Panel_' .. title, Size = UDim2.fromOffset(w, h), Position = UDim2.fromOffset(x, y), ZIndex = 6, Parent = parent })
	local cw, ch = w - 6, h - 6
	local head = UIKit.Frame({ Name = 'Head', Size = UDim2.fromOffset(cw, hh), Color = headColor, ZIndex = 9, Parent = content })
	UIKit.Stroke(head, Colors.BorderDark, 2)
	PageKit.Label(head, {
		name = 'HeadTitle', text = title, size = G.big, fit = G.small, color = dark and Colors.BorderDark or Colors.White,
		x = 14, y = 0, w = cw - 28, h = hh, z = 10,
	})
	return content, cw, ch, hh
end

-- Banner and icon art use the lobby's helpers: SpriteRenderer.Mount of CosmeticArt sets.
local function spriteRenderer()
	local ok, mod = pcall(function() return require(ReplicatedStorage.PixelRoyale.Sprites.SpriteRenderer) end)
	if ok then return mod end
	return nil
end

local function cosmeticArt()
	local ok, mod = pcall(function() return require(ReplicatedStorage.PixelRoyale.Sprites.CosmeticArt) end)
	if ok then return mod end
	return nil
end

-- Mounts a CosmeticArt set centred in parent at whole-number scale k. Returns the box or nil.
local function mountArt(parent, set, k)
	local renderer = spriteRenderer()
	if not renderer or type(set) ~= 'table' or type(set.anims) ~= 'table' then return nil end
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

-- Banner art filling w x h exactly.
local function bannerArt(parent, item, w, h)
	local art = cosmeticArt()
	if not art or not item or not item.visual or not item.visual.key then return false end
	local ok, set = pcall(art.BuildBanner, item.visual.key, w, h)
	if not ok or type(set) ~= 'table' then return false end
	return mountArt(parent, set, 1) ~= nil
end

-- Profile icon, as large as fits at a whole-number scale.
local function iconArt(parent, item, px)
	local art = cosmeticArt()
	if not art or not item or not item.visual or not item.visual.key or item.visual.key == 'Initial' then return false end
	local ok, set = pcall(art.BuildIcon, item.visual.key)
	if not ok or type(set) ~= 'table' then return false end
	local k = math.max(1, math.floor(px / math.max(set.width, set.height)))
	return mountArt(parent, set, k) ~= nil
end

-- Stacks groups { h, gap } between top and bottom. gap is the minimum space before a group; the free height is spread evenly.
local function spread(groups, top, bottom)
	local sum = 0
	for i, g in ipairs(groups) do
		sum += g.h
		if i > 1 then sum += g.gap end
	end
	local free = math.max(0, (bottom - top) - sum)
	local extra = free / math.max(1, #groups - 1)
	local ys = {}
	local y = top
	for i, g in ipairs(groups) do
		if i > 1 then y += g.gap + extra end
		ys[i] = math.floor(y)
		y += g.h
	end
	return ys
end

-- Profile panel: banner (no text on it), icon slot centred on the banner's lower edge, name, level, XP bar, next reward.
-- Desktop: head strip, banner 130 high. Phone: no head, banner 84 high, reward in a row beside its text.
function Page:_profile(parent, x, y, w, h, state, phone)
	local G = self.G
	local cc = self.Registry.CosmeticController
	local _, content = UIKit.Panel({ Name = 'Profile', Size = UDim2.fromOffset(w, h), Position = UDim2.fromOffset(x, y), ZIndex = 6, Parent = parent })
	local cw, ch = w - 6, h - 6
	local top = 0
	if not phone then
		local head = UIKit.Frame({ Name = 'Head', Size = UDim2.fromOffset(cw, 44), Color = Colors.Purple, ZIndex = 9, Parent = content })
		UIKit.Stroke(head, Colors.BorderDark, 2)
		PageKit.Label(head, { name = 'HeadTitle', text = 'PROFILE', size = G.big, fit = G.small, color = Colors.White, x = 14, y = 0, w = cw - 28, h = 44, z = 10 })
		top = 44
	end

	local bannerH = phone and 84 or 130
	local banner = UIKit.Frame({ Name = 'Banner', Position = UDim2.fromOffset(0, top), Size = UDim2.fromOffset(cw, bannerH), Color = Colors.InnerFill, ZIndex = 8, Parent = content })
	banner.ClipsDescendants = true
	bannerArt(banner, CosmeticConfig.Get(call(cc, 'GetEquipped', 'Banner')), cw, bannerH)
	UIKit.Frame({ Name = 'BannerLine', Position = UDim2.fromOffset(0, top + bannerH), Size = UDim2.fromOffset(cw, 3), Color = Colors.BorderDark, ZIndex = 9, Parent = content })

	local slotPx = phone and 76 or 104
	local slotY = top + bannerH - slotPx // 2
	local slot = UIKit.Frame({ Name = 'IconSlot', Position = UDim2.fromOffset((cw - slotPx) // 2, slotY), Size = UDim2.fromOffset(slotPx, slotPx), Color = Colors.InnerFill, ZIndex = 11, Parent = content })
	UIKit.Stroke(slot, Colors.BorderDark, 3)
	if not iconArt(slot, CosmeticConfig.Get(call(cc, 'GetEquipped', 'ProfileIcon')), slotPx - 12) then
		local initial = string.sub(tostring(Players.LocalPlayer and Players.LocalPlayer.DisplayName or '?'), 1, 1)
		PageKit.Label(slot, { name = 'Initial', text = string.upper(initial), size = G.big, color = Colors.Gold, x = 0, y = slotPx // 2 + 2, w = slotPx, h = slotPx // 2 - 4, align = 'Center', z = 12 })
	end

	local vip = Players.LocalPlayer ~= nil and Players.LocalPlayer:GetAttribute('PR_Vip') == true
	local level = tonumber(state.level)
	local maxLevel = tonumber(state.maxLevel) or ProgressConfig.MaxLevel
	local atMax = level ~= nil and level >= maxLevel
	local xp, need = tonumber(state.xp), tonumber(state.xpToNext)
	local nameSize = phone and 26 or G.big
	local levelSize = phone and 26 or G.primary
	local tagSize = G.small
	local tagW = vip and (PageKit.TextW('VIP', tagSize) + 16) or 0
	local nameFull = string.upper(Players.LocalPlayer and Players.LocalPlayer.DisplayName or '--')
	local maxNameW = cw - 24 - (vip and (tagW + 10) or 0)
	local nSize = PageKit.Fit(nameFull, nameSize, tagSize, maxNameW)
	local nameText = fitText(nameFull, nSize, maxNameW)

	-- Next reward: the next cosmetic level, else the next level's chest or gems, else coins.
	local nextBlock = level ~= nil and not atMax
	local nextAt, rewardPick = nil, nil
	if nextBlock then
		local at, id = ProgressConfig.NextLevelItem(level)
		if at and id then
			nextAt, rewardPick = at, { kind = 'item', id = id }
		else
			nextAt = level + 1
			local list = ProgressConfig.LevelRewards(level + 1)
			for _, r in ipairs(list) do
				if r.kind == 'chest' or r.kind == 'gems' then rewardPick = r end
			end
			rewardPick = rewardPick or list[1]
		end
	end
	local rewardInfo = rewardPick and PageKit.RewardInfo(rewardPick) or nil
	local rewardName = rewardInfo and rewardInfo.name or '--'

	local nameH = phone and 34 or 40
	local levelH = phone and 32 or 36
	local barH = phone and 28 or 24
	local groups = {
		{ h = nameH, gap = 0 },
		{ h = levelH, gap = phone and 4 or 6 },
		{ h = barH, gap = 6 },
	}
	local textW = cw - 12 - 72 - 10 - 12
	local rowH = 0
	if nextBlock then
		if phone then
			local nameLines = rewardInfo and PageKit.TextH(rewardName, G.small, textW) or 24
			rowH = math.max(72, 48 + math.max(24, nameLines))
			table.insert(groups, { h = rowH, gap = 12 })
		else
			table.insert(groups, { h = 30, gap = 16 })
			table.insert(groups, { h = 96, gap = 6 })
			table.insert(groups, { h = 30, gap = 6 })
		end
	end
	local ys = spread(groups, slotY + slotPx + 8, ch - 8)

	-- Name (VIP tag right of it), level, bar
	local nameW = PageKit.TextW(nameText, nSize) + 4
	local totalW = nameW + (vip and (tagW + 10) or 0)
	local sx = (cw - totalW) // 2
	PageKit.Label(content, { name = 'PlayerName', text = nameText, size = nSize, color = Colors.White, x = sx, y = ys[1], w = nameW, h = nameH, align = 'Left', z = 12 })
	if vip then
		local tag = UIKit.Frame({ Name = 'Vip', Position = UDim2.fromOffset(sx + nameW + 10, ys[1] + (nameH - 26) // 2), Size = UDim2.fromOffset(tagW, 26), Color = Colors.Gold, ZIndex = 12, Parent = content })
		UIKit.Stroke(tag, Colors.BorderDark, 2)
		PageKit.Label(tag, { name = 'VipText', text = 'VIP', size = tagSize, color = Colors.BorderDark, w = tagW, h = 26, align = 'Center', z = 13 })
	end
	PageKit.Label(content, { name = 'Level', text = 'LEVEL ' .. num(level), size = levelSize, color = Colors.Gold, x = 12, y = ys[2], w = cw - 24, h = levelH, align = 'Center', z = 12 })
	local frac = 0
	if atMax then
		frac = 1
	elseif xp and need and need > 0 then
		frac = xp / need
	end
	PageKit.Bar(content, {
		name = 'XpBar', x = 20, y = ys[3], w = cw - 40, h = barH, value = frac, color = PageKit.XP, size = G.small, z = 12,
		text = atMax and 'MAX LEVEL' or (num(xp) .. ' / ' .. num(need) .. ' XP'),
	})

	if nextBlock and phone then
		local rx = 12
		local rslot = UIKit.Frame({ Name = 'NextSlot', Position = UDim2.fromOffset(rx, ys[4]), Size = UDim2.fromOffset(72, 72), Color = Colors.InnerFill, ZIndex = 12, Parent = content })
		UIKit.Stroke(rslot, Colors.BorderDark, 3)
		if rewardPick then PageKit.RewardArt(rslot, rewardPick, 60, 60, self.RenderTrove) end
		local tx = rx + 72 + 10
		PageKit.Label(content, { name = 'NextText', text = 'NEXT REWARD', size = G.small, color = Colors.Gold, x = tx, y = ys[4], w = textW, h = 24, z = 12 })
		PageKit.Label(content, { name = 'NextLevel', text = 'LEVEL ' .. nextAt, size = G.small, color = Colors.Gold, x = tx, y = ys[4] + 24, w = textW, h = 24, z = 12 })
		local wrapName = PageKit.TextW(rewardName, G.small) > textW
		PageKit.Label(content, {
			name = 'NextName', text = rewardName, size = G.small, color = rewardInfo and rewardInfo.color or Colors.White,
			x = tx, y = ys[4] + 48, w = textW, h = wrapName and PageKit.TextH(rewardName, G.small, textW) or 24, wrap = wrapName, z = 12,
		})
	elseif nextBlock then
		PageKit.Label(content, { name = 'NextText', text = 'NEXT REWARD: LEVEL ' .. nextAt, size = G.small, fit = G.tiny, color = Colors.Gold, x = 12, y = ys[4], w = cw - 24, h = 30, align = 'Center', z = 12 })
		local slotNext = UIKit.Frame({ Name = 'NextSlot', Position = UDim2.fromOffset((cw - 96) // 2, ys[5]), Size = UDim2.fromOffset(96, 96), Color = Colors.InnerFill, ZIndex = 12, Parent = content })
		UIKit.Stroke(slotNext, Colors.BorderDark, 3)
		if rewardPick then PageKit.RewardArt(slotNext, rewardPick, 84, 84, self.RenderTrove) end
		PageKit.Label(content, {
			name = 'NextName', text = fitText(rewardName, PageKit.Fit(rewardName, G.small, G.tiny, cw - 24), cw - 24),
			size = PageKit.Fit(rewardName, G.small, G.tiny, cw - 24), color = rewardInfo and rewardInfo.color or Colors.White,
			x = 12, y = ys[6], w = cw - 24, h = 30, align = 'Center', z = 12,
		})
	end
end

-- One record or stat tile: label on top (wrapped when wrap is true), value below. Text is centred.
local function tile(parent, x, y, w, h, label, value, z, G, labelH, wrap)
	local box = UIKit.Frame({ Name = 'Tile', Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h), Color = Colors.InnerFill, ZIndex = z, Parent = parent })
	UIKit.Stroke(box, Colors.BorderDark, 2)
	PageKit.Label(box, {
		name = 'TileLabel', text = label, size = G.small, fit = (not wrap) and G.tiny or nil, wrap = wrap == true,
		color = Colors.Gold, x = 8, y = 4, w = w - 16, h = labelH, align = 'Center', z = z + 1,
	})
	PageKit.Label(box, {
		name = 'TileValue', text = value, size = G.primary, fit = G.small, color = Colors.White,
		x = 8, y = labelH + 6, w = w - 16, h = h - labelH - 10, align = 'Center', z = z + 1,
	})
	return box
end

-- Overview. Desktop: profile on the left, records / tabs / stat tiles on the right. Phone: profile on the left (430),
-- the right column is one vertical scroll list with the records, the tabs and the stats.
function Page:_overview(parent, x, y, w, h, state)
	local G = self.G
	local phone = self.Phone
	local stats = type(state.stats) == 'table' and state.stats or {}
	local records = type(stats.records) == 'table' and stats.records or {}
	local scope = (self.Season and stats.season or stats.life) or {}
	local scopeTable = type(scope) == 'table' and scope or {}

	local tiles = {}
	for _, s in ipairs(ProgressConfig.Stats) do
		if not (phone and s.minor) then
			table.insert(tiles, { label = s.label, value = statValue(s, scopeTable[s.id]) })
		end
	end
	local matches, wins = tonumber(scopeTable.Matches), tonumber(scopeTable.Wins)
	if matches and matches > 0 then
		table.insert(tiles, { label = 'WIN RATE', value = tostring(math.floor((wins or 0) * 100 / matches)) .. '%' })
	end

	local function switch(target, tx, ty, tw, th)
		PageKit.TabRow(target, {
			{ id = 'LIFETIME', label = 'LIFETIME' },
			{ id = 'SEASON', label = 'THIS SEASON' },
		}, {
			x = tx, y = ty, h = th, size = G.body, pad = 26, gap = 8, maxW = tw,
			current = self.Season and 'SEASON' or 'LIFETIME', z = 9, trove = self.RenderTrove,
			onPick = function(id) self.Season = id == 'SEASON'; self:Refresh() end,
		})
	end

	if phone then
		local profileW = 430
		local rx = x + profileW + 8
		local rw = (x + w) - rx
		self:_profile(parent, x, y, profileW, h, state, true)
		local sf = PageKit.Scroll(parent, 'Overview', { stack = false, bar = 8, z = 7 })
		PageKit.Box(sf, rx, y, rw, h)
		local tw = math.floor((rw - 16) / 3)
		for i, r in ipairs(ProgressConfig.Records) do
			local label = (r.id == 'MostEliminations') and 'MOST ELIMINATIONS' or r.label
			tile(sf, (i - 1) * (tw + 8), 0, tw, 96, label, recordValue(r.id, records[r.id]), 8, G, 44, true)
		end
		switch(sf, 0, 108, rw, 64)
		local cols, gap, th = 3, 8, 84
		local tw2 = math.floor((rw - gap * (cols - 1)) / cols)
		local top = 184
		for i, t in ipairs(tiles) do
			local col = (i - 1) % cols
			local row = math.floor((i - 1) / cols)
			tile(sf, col * (tw2 + gap), top + row * (th + gap), tw2, th, t.label, t.value, 8, G, 40, true)
		end
		local rows = math.ceil(#tiles / cols)
		sf.CanvasSize = UDim2.fromOffset(0, math.max(h, top + rows * (th + gap) + 8))
	else
		local profileW = 380
		self:_profile(parent, x, y, profileW, h, state, false)
		local rx = x + profileW + 12
		local rw = (x + w) - rx
		local gap = 8
		local tw = math.floor((rw - gap * 2) / 3)
		for i, r in ipairs(ProgressConfig.Records) do
			tile(parent, rx + (i - 1) * (tw + gap), y, tw, 92, r.label, recordValue(r.id, records[r.id]), 8, G, 24, false)
		end
		switch(parent, rx, y + 104, rw, 44)
		local cols = (rw >= 900) and 5 or 4
		local rows = math.ceil(#tiles / cols)
		local top = y + 160
		local bottom = y + h - 12
		local th = math.min(110, math.floor((bottom - top - gap * (rows - 1)) / rows))
		local tw2 = math.floor((rw - gap * (cols - 1)) / cols)
		for i, t in ipairs(tiles) do
			local col = (i - 1) % cols
			local row = math.floor((i - 1) / cols)
			tile(parent, rx + col * (tw2 + gap), top + row * (th + gap), tw2, th, t.label, t.value, 8, G, 24, false)
		end
	end
end

-- Achievement card: icon, name, the next goal, a bar, four step pips, the rewards of the next step (or COMPLETE).
function Page:_achCard(parent, entry, x, y, w, h)
	local G = self.G
	local a, step, have = entry.a, entry.step, entry.have
	local n = #a.steps
	local complete = step >= n
	local goalStep = complete and a.steps[n] or a.steps[step + 1]
	local unit = a.unit or 1
	local goal = goalStep and goalStep.goal or nil

	local body = UIKit.Frame({ Name = 'Ach_' .. a.id, Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h), Color = Colors.InnerFill, ZIndex = 9, Parent = parent })
	UIKit.Stroke(body, complete and Colors.Gold or Colors.BorderDark, complete and 3 or 2)

	local iconPx = 56
	local iconBox = UIKit.Frame({ Name = 'Icon', Position = UDim2.fromOffset(12, 12), Size = UDim2.fromOffset(iconPx, iconPx), Color = Colors.PanelFill, ZIndex = 10, Parent = body })
	UIKit.Stroke(iconBox, Colors.BorderDark, 2)
	PageKit.Icon(iconBox, ACH_ICON[a.icon] or 'Star', iconPx - 12, self.RenderTrove, true)

	local tx = 80
	local tw = w - tx - 12
	PageKit.Label(body, { name = 'AchName', text = a.name, size = G.primary, fit = G.small, color = Colors.Gold, x = tx, y = 10, w = tw, h = 28, z = 10 })
	local goalShown = goal and math.floor(goal / unit) or nil
	local desc = if goal then ProgressConfig.GoalText(a, goalShown, PageKit.Commas(goalShown)) else ProgressConfig.GoalText(a, nil, '--')
	PageKit.Label(body, { name = 'AchText', text = desc, size = G.small, fit = G.tiny, color = Colors.White, x = tx, y = 40, w = tw, h = 26, z = 10 })

	local frac = 0
	if complete then
		frac = 1
	elseif type(have) == 'number' and goal and goal > 0 then
		frac = have / goal
	end
	local barText
	if complete then
		barText = 'COMPLETE'
	else
		barText = num(have and math.floor(have / unit) or nil) .. ' / ' .. num(goalShown)
	end
	PageKit.Bar(body, { name = 'AchBar', x = 12, y = 80, w = w - 24, h = 24, value = frac, color = complete and Colors.Gold or PageKit.XP, text = barText, size = G.small, z = 10 })

	-- Step pips: one per step, gold for the steps paid.
	local pipS = 14
	for i = 1, n do
		local pip = UIKit.Frame({ Name = 'Pip' .. i, Position = UDim2.fromOffset(12 + (i - 1) * (pipS + 8), 114), Size = UDim2.fromOffset(pipS, pipS), Color = i <= step and Colors.Gold or Colors.Grey, ZIndex = 10, Parent = body })
		UIKit.Stroke(pip, Colors.BorderDark, 2)
	end

	local rowY = h - 12 - 40
	if complete then
		local holder = UIKit.Frame({ Name = 'CheckHolder', Position = UDim2.fromOffset(12, rowY + 6), Size = UDim2.fromOffset(28, 28), Transparency = 1, ZIndex = 10, Parent = body })
		PageKit.Icon(holder, 'Check', 28, self.RenderTrove)
		PageKit.Label(body, { name = 'Complete', text = 'ALL STEPS DONE', size = G.small, fit = G.tiny, color = Colors.Gold, x = 48, y = rowY, w = w - 60, h = 40, z = 10 })
	elseif goalStep then
		local cx = 12
		local slotPx = 40
		local artOnly = false
		for _, r in ipairs(goalStep.rewards) do
			local info = PageKit.RewardInfo(r)
			local labelW = PageKit.TextW(info.short, G.small) + 8
			local full = slotPx + 6 + labelW
			local withLabel = (not artOnly) and (cx + full <= w - 12)
			if not withLabel and cx + slotPx > w - 12 then break end
			if not withLabel then artOnly = true end
			local slot = UIKit.Frame({ Name = 'RewardSlot', Position = UDim2.fromOffset(cx, rowY), Size = UDim2.fromOffset(slotPx, slotPx), Color = Colors.PanelFill, ZIndex = 10, Parent = body })
			UIKit.Stroke(slot, Colors.BorderDark, 2)
			PageKit.RewardArt(slot, r, 32, 32, self.RenderTrove, true)
			if withLabel then
				PageKit.Label(body, { name = 'RewardText', text = info.short, size = G.small, color = info.color or Colors.White, x = cx + 46, y = rowY, w = labelW, h = 40, z = 10 })
				cx += full + 10
			else
				cx += slotPx + 10
			end
		end
	end
	return body
end

function Page:_achievements(parent, x, y, w, h, state)
	local rows = {}
	for _, a in ipairs(ProgressConfig.Achievements) do
		local step, have = achProgress(state, a.id)
		local n = #a.steps
		local complete = step >= n
		local goal = complete and a.steps[n].goal or (a.steps[step + 1] and a.steps[step + 1].goal) or nil
		local ratio = -1
		if not complete and type(have) == 'number' and goal and goal > 0 then ratio = have / goal end
		table.insert(rows, { a = a, step = step, have = have, complete = complete, ratio = ratio, index = #rows + 1 })
	end
	-- Closest to the next step first, complete ones last (ties keep the config order).
	table.sort(rows, function(p, q)
		if p.complete ~= q.complete then return not p.complete end
		if p.ratio ~= q.ratio then return p.ratio > q.ratio end
		return p.index < q.index
	end)
	local cols = self.Phone and 2 or 3
	local minH = self.Phone and 186 or 176
	return cardList(self, parent, rows, x, y, w, h, cols, minH, function(list, entry, cx, cy, cw, ch)
		self:_achCard(list, entry, cx, cy, cw, ch)
	end)
end

-- One board row. rank, name and value as the server gave them ("--" when missing).
function Page:_boardRow(parent, rank, name, value, own, x, y, w, h, tag)
	local G = self.G
	local r = tonumber(rank)
	local box = UIKit.Frame({ Name = tag or 'Row', Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h), Color = own and Colors.Gold or Colors.InnerFill, Transparency = own and 0.7 or 0, ZIndex = 10, Parent = parent })
	UIKit.Stroke(box, own and Colors.Gold or Colors.BorderDark, 2)
	local rankX = 10
	if r and RANK_COLOR[r] then
		local holder = UIKit.Frame({ Name = 'Trophy', Position = UDim2.fromOffset(rankX, (h - 28) // 2), Size = UDim2.fromOffset(28, 28), Transparency = 1, ZIndex = 11, Parent = box })
		PageKit.Icon(holder, 'Trophy', 28, self.RenderTrove, true)
	end
	PageKit.Label(box, {
		name = 'Rank', text = r and PageKit.Commas(r) or '--', size = G.primary, fit = G.small, color = (r and RANK_COLOR[r]) or Colors.White,
		x = rankX + 36, y = 0, w = 70, h = h, z = 11,
	})
	local nameW = w - 120 - 200
	PageKit.Label(box, {
		name = 'Name', text = fitText(name or '--', G.body, nameW), size = G.body, color = own and Colors.Gold or Colors.White,
		x = 120, y = 0, w = nameW, h = h, z = 11,
	})
	PageKit.Label(box, {
		name = 'Value', text = num(value), size = G.body, color = PageKit.XP, x = w - 12 - 180, y = 0, w = 180, h = h, align = 'Right', z = 11,
	})
end

-- Leaderboards: board tabs, the table, the saved badge, the own row fixed at the bottom.
function Page:_leaderboards(parent, x, y, w, h)
	local G = self.G
	local phone = self.Phone
	local tabs = {}
	for _, b in ipairs(ProgressConfig.Boards) do
		table.insert(tabs, { id = b.id, label = b.label })
	end
	local tabH = phone and 64 or 48
	PageKit.TabRow(parent, tabs, {
		x = x, y = y, h = tabH, size = G.body, pad = 24, gap = 8, maxW = w, current = self.Board, z = 9,
		trove = self.RenderTrove, onPick = function(id) self.Board = id; self:Refresh() end,
	})

	local board = ProgressConfig.Boards[1]
	for _, b in ipairs(ProgressConfig.Boards) do
		if b.id == self.Board then board = b end
	end
	local py = y + tabH + 10
	local ph = h - (tabH + 10)
	local content, cw, ch, hh = panel(self, parent, x, py, w, ph, board.label, Colors.Blue, false)

	local reply = self.BoardReply[board.id]
	if reply == nil then self:_fetchBoard(board.id) end
	if reply and reply.saved == false then
		PageKit.Label(content:FindFirstChild('Head'), { name = 'Saved', text = 'STUDIO TEST - NOT SAVED', size = G.small, fit = G.tiny, color = Colors.Orange, x = cw - 14 - 300, y = 0, w = 300, h = hh, align = 'Right', z = 10 })
	end

	local rowH = phone and 56 or 44
	local hdrH = 30
	local footH = 26
	local listY = hh + 6 + hdrH
	local listH = ch - listY - rowH - footH - 12
	PageKit.Label(content, { name = 'HRank', text = 'RANK', size = G.small, color = Colors.Gold, x = 12, y = hh + 6, w = 110, h = hdrH, z = 10 })
	PageKit.Label(content, { name = 'HName', text = 'PLAYER', size = G.small, color = Colors.Gold, x = 130, y = hh + 6, w = cw - 330, h = hdrH, z = 10 })
	PageKit.Label(content, { name = 'HValue', text = 'VALUE', size = G.small, color = Colors.Gold, x = cw - 12 - 180, y = hh + 6, w = 180, h = hdrH, align = 'Right', z = 10 })

	if reply == nil then
		PageKit.Label(content, { name = 'Status', text = 'LOADING...', size = G.primary, fit = G.small, x = 12, y = listY, w = cw - 24, h = listH, align = 'Center', z = 10 })
	elseif reply.ok ~= true then
		PageKit.Label(content, { name = 'Status', text = PageKit.Reason(reply.reason), size = G.primary, fit = G.small, color = Colors.Red, x = 12, y = listY, w = cw - 24, h = listH, align = 'Center', z = 10 })
	else
		local rows = type(reply.rows) == 'table' and reply.rows or {}
		if #rows == 0 then
			PageKit.Label(content, { name = 'Status', text = 'NOBODY HERE YET - BE THE FIRST', size = G.primary, fit = G.small, color = Colors.Gold, x = 12, y = listY, w = cw - 24, h = listH, align = 'Center', z = 10 })
		else
			local me = Players.LocalPlayer and Players.LocalPlayer.UserId
			local sf = PageKit.Scroll(content, 'Rows', { stack = false, bar = 8, z = 9 })
			PageKit.Box(sf, 6, listY, cw - 12, listH)
			local gap = 4
			local canvas = #rows * (rowH + gap) + gap
			sf.CanvasSize = UDim2.fromOffset(0, math.max(canvas, listH))
			for i, r in ipairs(rows) do
				self:_boardRow(sf, r.rank, r.name, r.value, r.userId == me, 0, (i - 1) * (rowH + gap) + gap, cw - 12, rowH)
			end
		end
		local you = type(reply.you) == 'table' and reply.you or {}
		local youY = ch - footH - rowH - 6
		self:_boardRow(content, you.rank, Players.LocalPlayer and Players.LocalPlayer.DisplayName or '--', you.value, true, 6, youY, cw - 12, rowH, 'YOU')
		PageKit.Label(content, { name = 'Updates', text = 'UPDATES EVERY 2 MINUTES', size = G.small, fit = G.tiny, color = Colors.White, x = 12, y = ch - footH - 2, w = cw - 24, h = footH, align = 'Center', z = 10 })
	end
end

-- Asks for a board (the controller keeps its own 60 s cache). Redraws when the reply arrives.
function Page:_fetchBoard(id)
	if self.BoardPending[id] then return end
	self.BoardPending[id] = true
	local ctl = self.Registry.ProgressController
	task.spawn(function()
		local reply = call(ctl, 'GetBoard', id, false)
		self.BoardPending[id] = nil
		if self.Root == nil then return end
		if type(reply) ~= 'table' then reply = { ok = false, reason = 'BAD_REQUEST' } end
		self.BoardReply[id] = reply
		self.BoardVersion += 1
		if self.Active then self:Refresh() end
	end)
end

---------------------------------------------------------------------------
-- Life cycle
---------------------------------------------------------------------------

function Page:Build()
	self.Tab = 'OVERVIEW'
	self.Season = false
	self.Board = ProgressConfig.Boards[1].id
	self.BoardReply = {}
	self.BoardPending = {}
	self.BoardVersion = 0
	local ctl = self.Registry.ProgressController
	if type(ctl) == 'table' and ctl.Changed and type(ctl.Changed.Connect) == 'function' then
		self.Trove:Add(ctl.Changed:Connect(function() self:Refresh() end))
	end
	local cc = self.Registry.CosmeticController
	if type(cc) == 'table' and cc.Changed and type(cc.Changed.Connect) == 'function' then
		self.Trove:Add(cc.Changed:Connect(function() self:Refresh() end))
	end
	self:Dev('CareerTab', function(id)
		self.Tab = tostring(id)
		self:Refresh()
	end)
	self:Dev('CareerSeason', function(on)
		self.Season = on == true
		self:Refresh()
	end)
	self:Dev('CareerBoard', function(id)
		self.Board = tostring(id)
		self:Refresh()
	end)
end

-- Boards are asked again on every open; the controller's own cache decides whether that is a request.
function Page:OnOpen()
	self.BoardReply = {}
end

function Page:OnClose()
	self.Key = nil
end

-- Redraws only when something shown changed.
function Page:Refresh()
	if self.Root == nil or not self.Active then return end
	local ctl = self.Registry.ProgressController
	local cc = self.Registry.CosmeticController
	local state = call(ctl, 'GetState')
	local data = {
		w = self.W or 0, h = self.H or 0, phone = self.Phone == true, tab = self.Tab, season = self.Season == true,
		board = self.Board, boardVersion = self.BoardVersion, pending = self.BoardPending[self.Board] == true,
		status = call(ctl, 'GetStatus') or 'none', banner = call(cc, 'GetEquipped', 'Banner'), icon = call(cc, 'GetEquipped', 'ProfileIcon'),
		vip = Players.LocalPlayer and Players.LocalPlayer:GetAttribute('PR_Vip') == true,
	}
	if type(state) == 'table' then
		data.level = state.level
		data.xp = state.xp
		data.xpToNext = state.xpToNext
		data.stats = state.stats
		data.ach = state.ach
	end
	local ok, key = pcall(HttpService.JSONEncode, HttpService, data)
	if not ok then key = tostring(math.random()) end
	if key == self.Key then return end
	self.Key = key
	getmetatable(Page).Refresh(self)
end

---------------------------------------------------------------------------
-- Render
---------------------------------------------------------------------------

function Page:Render()
	local G = self.G
	local stage = UIKit.Frame({ Name = 'Stage', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 6, Parent = self.Body })
	self.RenderTrove:Add(stage)
	self:SetTitle('CAREER')
	self.Sub.Text = ''

	local function pick(id)
		self.Tab = id
		self:Refresh()
	end
	local y0, x, w, h
	if self.Phone then
		local tabH = 64
		PageKit.TabRow(stage, TABS, {
			x = 8, y = 8, h = tabH, size = G.primary, pad = 24, gap = 8, maxW = self.W - 16, current = self.Tab, z = 9,
			trove = self.RenderTrove, onPick = pick,
		})
		y0 = 8 + tabH + 8
		x, w = 8, self.W - 16
		h = self.BodyH - y0 - 8
	else
		local size = 20
		local tw = 8 * (#TABS - 1)
		for _, t in ipairs(TABS) do
			tw += PageKit.TextW(t.label, size) + 28
		end
		PageKit.TabRow(self.Header, TABS, {
			x = self.W - tw - 12, y = (G.headerH - 44) // 2, h = 44, size = size, pad = 28, gap = 8, maxW = self.W - 260,
			current = self.Tab, z = 9, trove = self.RenderTrove, onPick = pick,
		})
		y0 = PAD
		x, w = PAD, self.W - 2 * PAD
		h = self.BodyH - 2 * PAD
	end

	if self.Tab == 'LEADERBOARDS' then
		self:_leaderboards(stage, x, y0, w, h)
		return
	end
	local ctl = self.Registry.ProgressController
	local state = call(ctl, 'GetState')
	if type(state) ~= 'table' then
		local failed = call(ctl, 'GetStatus') == 'failed'
		PageKit.Label(stage, {
			name = 'Status', text = failed and 'PROGRESS IS NOT AVAILABLE' or 'LOADING...', size = G.big, fit = G.small,
			color = failed and Colors.Red or Colors.White, x = x, y = y0, w = w, h = h, align = 'Center', z = 8,
		})
		return
	end
	if self.Tab == 'ACHIEVEMENTS' then
		self:_achievements(stage, x, y0, w, h, state)
	else
		self:_overview(stage, x, y0, w, h, state)
	end
end

-- Gamepad starts on the current tab button.
function Page:FocusTarget()
	local tab = self.Header and self.Header:FindFirstChild('Tab_' .. self.Tab, true)
	if tab == nil and self.Body then
		local stage = self.Body:FindFirstChild('Stage')
		tab = stage and stage:FindFirstChild('Tab_' .. self.Tab, true)
	end
	return tab and tab:FindFirstChild('Face') or nil
end

return Page
