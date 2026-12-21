-- ChestOpening (client, ARCHITECTURE 67a): the free cosmetic chest on screen. A plain module used by the pages (not a screen).
-- API:
--   ChestOpening.Open(registry, host, chestId, onClosed?) -> handle { Skip(), Close() } | nil
--       Asks ProgressController:OpenChest(chestId) FIRST: no reward is drawn before the server answered. Failure: a toast
--       with the reason and the overlay closes. Success: drop, 3 shakes (3, 4, 6 px, each faster), a 2-frame white flash,
--       the open chest, a burst in the reward's rarity colour, the reward rises into a card: about 1.9 s. A tap or ButtonA
--       skips to the end. Then OPEN ANOTHER (n LEFT) when more are in hand, EQUIP NOW for items (CosmeticController:Equip),
--       CLOSE. Closing in the middle destroys everything in one Trove; the server's answer is still applied by the controller.
--   ChestOpening.Odds(registry, host, chestId) -> handle { Close() } | nil
--       Every row of the chest with its exact chance (ProgressConfig.ChanceText), OWNED marks, the duplicate coin line.
--   Studio dev events (PlayerGui.PR_DevClient): ChestOpen(id), ChestOdds(id), ChestSkip(), ChestClose().
local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local RunService = game:GetService('RunService')
local UserInputService = game:GetService('UserInputService')

local Theme = require(script.Parent.Theme)
local UIKit = require(script.Parent.UIKit)
local PageKit = require(script.Parent.PageKit)
local PixelFx = require(script.Parent.PixelFx)
local Trove = require(ReplicatedStorage.PixelRoyale.Util.Trove)
local ProgressConfig = require(ReplicatedStorage.PixelRoyale.Config.ProgressConfig)
local CosmeticConfig = require(ReplicatedStorage.PixelRoyale.Config.CosmeticConfig)
local AudioCue = require(ReplicatedStorage.PixelRoyale.AudioCue)

local Colors = Theme.Colors
local FRAME = 1 / 60
local DROP_END = 0.40
local SHAKES = { { t0 = 0.40, t1 = 0.55, px = 3 }, { t0 = 0.55, t1 = 0.67, px = 4 }, { t0 = 0.67, t1 = 0.76, px = 6 } }
local FLASH_T0, FLASH_T1 = 0.76, 0.80
local OPEN_T = 0.80
local RISE_T = 0.50
local TOTAL = 1.90
local CHEST_Y = 60 -- px below the centre
local CARD_Y = -150 -- px: the card's final centre
local DROP_FROM = -260 -- px above the rest position at the start of the drop

-- Tests can force the phone layout (ForcePhone = true/false); nil = ask UIKit.
local function isPhoneMode(self)
	if self.ForcePhone ~= nil then return self.ForcePhone == true end
	return UIKit.IsPhone()
end

local ChestOpening = {}
local current = nil
local devTrove = nil

-- Icon key of a chest sprite (ShopArt): ChestPixel / ChestRoyal.
local function chestKey(chestId: string): string
	return chestId == 'Royal' and 'ChestRoyal' or 'ChestPixel'
end

-- True when ShopArt can draw this icon key (PageKit.Icon falls back to a letter square otherwise).
local function hasIcon(key: string): boolean
	local ok, art = pcall(function() return require(ReplicatedStorage.PixelRoyale.Sprites.ShopArt) end)
	if not ok or type(art) ~= 'table' or type(art.BuildIcon) ~= 'function' then return false end
	local ok2, set = pcall(art.BuildIcon, key)
	return ok2 and type(set) == 'table'
end

-- The burst on opening: 18 pixels in the rarity colour and white, under 1 s.
local function burstSpec(color: Color3)
	return { duration = 0.9, bursts = { { t = 0, count = 18, shape = 'star', size = { 2, 3 }, colors = { color, Color3.new(1, 1, 1) }, speed = { 40, 90 }, angle = { 0, 360 }, gravity = 40, life = { 0.5, 0.8 }, from = 'center' } } }
end

local function bindDev(registry, host)
	if not RunService:IsStudio() then return end
	if devTrove then devTrove:Destroy() end
	devTrove = Trove.new()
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
		devTrove:Add(ev)
		devTrove:Add(ev.Event:Connect(fn))
	end
	hook('ChestOpen', function(id)
		if type(id) == 'string' then ChestOpening.Open(registry, host, id) end
	end)
	hook('ChestOdds', function(id)
		if type(id) == 'string' then ChestOpening.Odds(registry, host, id) end
	end)
	hook('ChestSkip', function()
		if current and not current.closed and current.Skip then current.Skip() end
	end)
	hook('ChestClose', function()
		if current and not current.closed then current.Close() end
	end)
end

---------------------------------------------------------------------------
-- Open
---------------------------------------------------------------------------

-- Fills the card with the granted reward (called once the server answered).
local function buildCard(card: Frame, granted, trove, chestId: string, phone: boolean)
	local info = PageKit.RewardInfo(granted)
	local color = info.color or Colors.Gold
	UIKit.Stroke(card, color, 4)
	local artHolder = UIKit.Frame({ Name = 'Art', Size = UDim2.fromOffset(110, 110), AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 10), Transparency = 1, ZIndex = 86, Parent = card })
	PageKit.RewardArt(artHolder, granted, 96, 96, trove, false)
	local name = info.name
	PageKit.Label(card, { name = 'Name', text = name, size = phone and 26 or 22, fit = 14, color = color, x = 8, y = 120, w = card.Size.X.Offset - 16, h = 28, align = 'Center', z = 86 })
	local sub = info.sub
	if granted.kind == 'item' and granted.duplicate == true then
		sub = 'YOU HAVE IT ALREADY: +' .. PageKit.Commas(granted.coins or 0) .. ' PIXEL COINS'
	end
	PageKit.Label(card, { name = 'Sub', text = sub, size = phone and 20 or 15, wrap = true, color = Colors.White, x = 10, y = 150, w = card.Size.X.Offset - 20, h = card.Size.Y.Offset - 152, align = 'Center', valign = 'Top', z = 86 })
end

-- Opens one chest. Returns the handle, or nil when the arguments are wrong.
function ChestOpening.Open(registry, host, chestId: any, onClosed)
	if typeof(host) ~= 'Instance' or not host:IsA('GuiObject') or type(chestId) ~= 'string' or ProgressConfig.Chests[chestId] == nil then
		return nil
	end
	local phone = isPhoneMode(ChestOpening)
	local px = phone and 168 or 192
	local cardW, cardH = phone and 340 or 300, phone and 200 or 190
	local chestColor = PageKit.RewardInfo({ kind = 'chest', id = chestId }).color or Colors.Gold
	local trove = Trove.new()
	local rec = { closed = false, ready = false, opened = false, elapsed = 0, buttonsReady = false, endModal = PageKit.OpenModal() }
	bindDev(registry, host)

	local function teardown()
		if rec.closed then return end
		rec.closed = true
		trove:Destroy()
		if current == rec then current = nil end
		PageKit.FocusOut(rec.prev)
		rec.endModal()
	end
	local function close()
		local wasOpen = rec.closed
		teardown()
		if not wasOpen and type(onClosed) == 'function' then pcall(onClosed) end
	end
	rec.Close = close

	local overlay = UIKit.Frame({ Name = 'ChestOverlay', Size = UDim2.fromScale(1, 1), Color = Colors.BorderDark, Transparency = 0.25, ZIndex = 70, Parent = host })
	overlay.Active = true
	trove:Add(overlay)
	local hit = Instance.new('TextButton')
	hit.Name = 'Skip'
	hit.Size = UDim2.fromScale(1, 1)
	hit.BackgroundTransparency = 1
	hit.BorderSizePixel = 0
	hit.Text = ''
	hit.AutoButtonColor = false
	hit.ZIndex = 70
	hit.Parent = overlay
	local stage = UIKit.Frame({ Name = 'Stage', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 71, Parent = overlay })

	local holder = UIKit.Frame({ Name = 'Chest', Size = UDim2.fromOffset(px, px), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, CHEST_Y), Transparency = 1, ZIndex = 72, Parent = stage })
	trove:Add(holder)
	local glow = UIKit.Frame({ Name = 'Glow', Size = UDim2.fromScale(1, 1), Color = chestColor, Transparency = 1, ZIndex = 72, Parent = holder })
	local key = chestKey(chestId)
	local closedBox = PageKit.Icon(holder, key, px, trove, true)
	local openBox = nil
	if hasIcon(key .. 'Open') then
		openBox = PageKit.Icon(holder, key .. 'Open', px, trove, true)
		openBox.Visible = false
	end
	local flash = UIKit.Frame({ Name = 'Flash', Size = UDim2.fromScale(1, 1), Color = Colors.White, Transparency = 0, Visible = false, ZIndex = 80, Parent = holder })
	local card = UIKit.Frame({ Name = 'RewardCard', Size = UDim2.fromOffset(cardW, cardH), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, CHEST_Y), Color = Colors.InnerFill, Visible = false, ZIndex = 85, Parent = stage })
	trove:Add(card)
	local btnW, btnH, btnGap = phone and 300 or 220, phone and 80 or 60, 14
	local rowW = btnW * 3 + btnGap * 2
	local row = UIKit.Frame({ Name = 'Buttons', Size = UDim2.fromOffset(rowW, btnH), AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, phone and -12 or -24), Transparency = 1, Visible = false, ZIndex = 90, Parent = stage })

	hit.SelectionImageObject = UIKit.Frame({ Name = 'NoBox', Transparency = 1 }) -- the whole screen is the button: no selection box around it
	trove:Add(hit.SelectionImageObject)
	rec.prev = PageKit.FocusIn(hit)
	local function skip()
		if not rec.ready or rec.closed then return end
		rec.elapsed = TOTAL
		rec.render(TOTAL)
	end
	rec.Skip = skip
	current = rec

	-- Frame-based timeline: drop, shakes, flash, open + burst, rise, then the buttons.
	function rec.render(t: number)
		local y = CHEST_Y
		if t < DROP_END then
			local k = 1 - t / DROP_END
			y = CHEST_Y + DROP_FROM * k * k
		end
		local dx = 0
		for _, s in ipairs(SHAKES) do
			if t >= s.t0 and t < s.t1 then
				local step = math.floor((t - s.t0) / FRAME)
				dx = (step % 2 == 0) and s.px or -s.px
			end
		end
		holder.Position = UDim2.new(0.5, dx, 0.5, math.floor(y))
		flash.Visible = t >= FLASH_T0 and t < FLASH_T1
		if t >= FLASH_T0 and not rec.swapped then -- the lid changes under the flash
			rec.swapped = true
			closedBox.Visible = openBox == nil
			if openBox then openBox.Visible = true end
		end
		if t >= OPEN_T then
			if not rec.opened then
				rec.opened = true
				AudioCue.Play('UiChestReveal')
				glow.Transparency = 0.5
				local okB, burst = pcall(PixelFx.Play, stage, burstSpec(rec.color or chestColor), { zIndex = 88 })
				if okB and burst then trove:Add(function() burst:Stop() end) end
			end
			card.Visible = true
			local k = math.clamp((t - OPEN_T) / RISE_T, 0, 1)
			local ease = 1 - (1 - k) ^ 3
			card.Position = UDim2.new(0.5, 0, 0.5, math.floor(CHEST_Y + (CARD_Y - CHEST_Y) * ease))
		end
		if t >= TOTAL and rec.buttonsReady then
			if not row.Visible then
				row.Visible = true
				PageKit.FocusIn(row)
			end
		end
	end
	rec.render(0)

	local conn = nil
	local function startTimeline()
		AudioCue.Play('UiChestCharge')
		conn = RunService.Heartbeat:Connect(function(dt)
			rec.elapsed = math.min(TOTAL, rec.elapsed + dt)
			rec.render(rec.elapsed)
			if rec.elapsed >= TOTAL and conn then
				conn:Disconnect()
				conn = nil
			end
		end)
		trove:Add(function()
			if conn then conn:Disconnect() end
		end)
	end

	-- Buttons and the card contents for the granted reward.
	local function showResult(granted)
		rec.color = PageKit.RewardInfo(granted).color or Colors.Gold
		buildCard(card, granted, trove, chestId, phone)
		local left = 0
		local ctl = registry and registry.ProgressController
		local st = ctl and ctl.GetState and ctl:GetState()
		if type(st) == 'table' and type(st.chests) == 'table' and type(st.chests[chestId]) == 'number' then
			left = st.chests[chestId]
		end
		local buttons = {}
		if left > 0 then
			table.insert(buttons, { text = 'OPEN ANOTHER (' .. tostring(left) .. ' LEFT)', color = Colors.Gold, textColor = Colors.BorderDark, onPress = function()
				teardown()
				ChestOpening.Open(registry, host, chestId, onClosed)
			end })
		end
		if granted.kind == 'item' then
			table.insert(buttons, { text = 'EQUIP NOW', color = Colors.Green, onPress = function()
				local cos = registry and registry.CosmeticController
				local item = CosmeticConfig.Get(granted.id)
				if cos == nil or item == nil then return end
				local okE, ok, reason = pcall(cos.Equip, cos, item.category, item.id)
				if okE and ok then
					PageKit.Toast('EQUIPPED: ' .. string.upper(item.name), 'good', 2.5)
				elseif reason == 'EQUIPPED' then
					PageKit.Toast('ALREADY EQUIPPED', 'info', 2.5)
				else
					PageKit.Toast('COULD NOT EQUIP - TRY AGAIN', 'bad', 2.5)
				end
			end })
		end
		table.insert(buttons, { text = 'CLOSE', color = Colors.Blue, onPress = close })
		local startX = math.floor((rowW - (#buttons * btnW + (#buttons - 1) * btnGap)) / 2)
		for i, b in ipairs(buttons) do
			PageKit.Button(row, { name = 'Btn' .. i, x = startX + (i - 1) * (btnW + btnGap), y = 0, w = btnW, h = btnH - 4, text = b.text, size = phone and 26 or 20, color = b.color, textColor = b.textColor, z = 91, trove = trove, onPress = b.onPress })
		end
		rec.buttonsReady = true
		rec.ready = true
	end

	trove:Add(hit.Activated:Connect(skip))
	trove:Add(UserInputService.InputBegan:Connect(function(input, processed)
		if processed then return end
		if input.KeyCode == Enum.KeyCode.ButtonA then skip() elseif input.KeyCode == Enum.KeyCode.ButtonB or input.KeyCode == Enum.KeyCode.Escape then close() end
	end))

	-- The server first. Nothing is drawn as a reward before its answer.
	task.spawn(function()
		local ctl = registry and registry.ProgressController
		local okOpen, res = pcall(function()
			if ctl == nil or type(ctl.OpenChest) ~= 'function' then return nil end
			return ctl:OpenChest(chestId)
		end)
		if rec.closed then return end
		local granted = nil
		if okOpen and type(res) == 'table' and res.ok == true and type(res.granted) == 'table' then
			granted = res.granted[1]
		end
		if type(granted) ~= 'table' then
			local reason = (okOpen and type(res) == 'table' and res.reason) or 'BAD_REQUEST'
			PageKit.Toast(PageKit.Reason(reason), 'bad', 3)
			close()
			return
		end
		showResult(granted)
		startTimeline()
	end)

	return { Skip = skip, Close = close }
end

---------------------------------------------------------------------------
-- Odds
---------------------------------------------------------------------------

-- Every row of a chest with its chance. Returns the handle, or nil when the arguments are wrong.
function ChestOpening.Odds(registry, host, chestId: any)
	if typeof(host) ~= 'Instance' or not host:IsA('GuiObject') or type(chestId) ~= 'string' then return nil end
	local chest = ProgressConfig.Chests[chestId]
	if chest == nil then return nil end
	bindDev(registry, host)
	local phone = isPhoneMode(ChestOpening)
	local pw = phone and 1180 or 920
	local ph = 560
	local cols = 2
	local listTop, listBottom = 60, phone and 172 or 130
	local trove = Trove.new()
	local rec = { closed = false, endModal = PageKit.OpenModal() }
	local function close()
		if rec.closed then return end
		rec.closed = true
		trove:Destroy()
		if current == rec then current = nil end
		PageKit.FocusOut(rec.prev)
		rec.endModal()
	end
	rec.Close = close
	current = rec

	local overlay = UIKit.Frame({ Name = 'OddsOverlay', Size = UDim2.fromScale(1, 1), Color = Colors.BorderDark, Transparency = 0.3, ZIndex = 70, Parent = host })
	overlay.Active = true
	trove:Add(overlay)
	local panel, content = UIKit.Panel({ Name = 'OddsPanel', Size = UDim2.fromOffset(pw, ph), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), ZIndex = 71, Parent = overlay })
	PageKit.Label(content, { name = 'Title', text = 'ODDS: ' .. chest.name, size = 26, fit = 16, color = Colors.Gold, x = 16, y = 10, w = pw - 32, h = 40, align = 'Center', z = 73 })

	local ctl = registry and registry.CosmeticController
	local rows = {}
	for _, r in ipairs(chest.table) do table.insert(rows, r) end
	table.sort(rows, function(a, b)
		if a.weight ~= b.weight then return a.weight > b.weight end
		return PageKit.RewardInfo(a.reward).name < PageKit.RewardInfo(b.reward).name
	end)
	local colW = math.floor((pw - 40 - (cols - 1) * 16) / cols)
	local listH = ph - listTop - listBottom
	local perCol = math.ceil(#rows / cols)
	for c = 1, cols do
		local list = PageKit.Scroll(content, 'Rows' .. c, { dir = 'Y', pad = 6, gap = 6, z = 72 })
		list.Position = UDim2.fromOffset(20 + (c - 1) * (colW + 16), listTop)
		list.Size = UDim2.fromOffset(colW, listH)
		for i = (c - 1) * perCol + 1, math.min(#rows, c * perCol) do
			local r = rows[i]
			local info = PageKit.RewardInfo(r.reward)
			local owned = r.reward.kind == 'item' and ctl ~= nil and ctl.IsOwned ~= nil and ctl:IsOwned(r.reward.id) == true
			local rowW = colW - 12
			local row = UIKit.Frame({ Name = 'Row' .. i, Size = UDim2.fromOffset(rowW, 56), Color = Colors.InnerFill, ZIndex = 73, LayoutOrder = i, Parent = list })
			local artHolder = UIKit.Frame({ Name = 'Art', Size = UDim2.fromOffset(44, 44), Position = UDim2.fromOffset(6, 6), Transparency = 1, ZIndex = 74, Parent = row })
			PageKit.RewardArt(artHolder, r.reward, 40, 40, trove, true)
			PageKit.Label(row, { name = 'Name', text = info.name, size = phone and 22 or 16, fit = 12, color = info.color or Colors.White, x = 58, y = 4, w = rowW - 58 - 190, h = 48, z = 75 })
			if owned then
				PageKit.Label(row, { name = 'Owned', text = 'OWNED', size = phone and 18 or 14, fit = 12, color = Colors.Green, x = rowW - 186, y = 4, w = 70, h = 48, align = 'Center', z = 75 })
			end
			PageKit.Label(row, { name = 'Chance', text = ProgressConfig.ChanceText(r.weight), size = phone and 24 or 18, color = Colors.Gold, x = rowW - 112, y = 4, w = 104, h = 48, align = 'Right', z = 75 })
		end
	end

	local dupes = {}
	for _, rar in ipairs({ 'Uncommon', 'Rare', 'Epic' }) do
		table.insert(dupes, string.upper(rar) .. ' ' .. tostring(ProgressConfig.DuplicateCoins[rar]))
	end
	PageKit.Label(content, { name = 'Earned', text = 'EARNED BY PLAYING. CHESTS ARE NOT FOR SALE.', size = phone and 20 or 16, fit = 12, color = Colors.White, x = 16, y = ph - listBottom + 8, w = pw - 32, h = 26, align = 'Center', z = 73 })
	PageKit.Label(content, { name = 'Dupes', text = 'IF YOU OWN THE ITEM YOU GET COINS INSTEAD: ' .. table.concat(dupes, ', '), size = phone and 20 or 14, fit = 12, color = Colors.Gold, x = 16, y = ph - listBottom + 38, w = pw - 32, h = 32, align = 'Center', z = 73 })
	PageKit.Button(content, { name = 'Close', x = math.floor((pw - (phone and 300 or 200)) / 2), y = ph - (phone and 96 or 60), w = phone and 300 or 200, h = phone and 78 or 48, text = 'CLOSE', size = phone and 28 or 22, color = Colors.Blue, z = 73, trove = trove, onPress = close })
	trove:Add(UserInputService.InputBegan:Connect(function(input, processed)
		if processed then return end
		if input.KeyCode == Enum.KeyCode.ButtonB or input.KeyCode == Enum.KeyCode.ButtonA or input.KeyCode == Enum.KeyCode.Escape then close() end
	end))
	rec.prev = PageKit.FocusIn(content)
	return { Close = close }
end

-- Closes the chest or odds window that is open (the page or the lobby went away).
function ChestOpening.CloseCurrent()
	if current and not current.closed then current.Close() end
end

return ChestOpening
