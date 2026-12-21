-- LockerScreen (ARCHITECTURE section 45): the LOCKER tab. LobbyScreen mounts it into its LockerHost frame:
--   LockerScreen.new(parent, registry, options?) -> obj;  obj:SetActive(bool);  obj:Focus();  obj:Destroy()
-- Shows only what CosmeticController's LockerState says; equip and favourite send requests (the server decides).
-- Layout: header (title, OWNED count, save badge), toolbar (search, rarity filter, OWNED, FAVORITES), category rail
-- (desktop: vertical list; phone: horizontal chips), card grid (RarityFrame cards), preview panel (animated).
-- Phone = PreferredInput Touch and short side < 520 (UIKit.IsPhone). options.phone forces it (tests only).
-- Pure filter for tests: LockerScreen._filter(items, state, opts) -> list.
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local Players = game:GetService('Players')
local UserInputService = game:GetService('UserInputService')
local GuiService = game:GetService('GuiService')

local UIKit = require(script.Parent.UIKit)
local Theme = require(script.Parent.Theme)
local CosmeticConfig = require(ReplicatedStorage.PixelRoyale.Config.CosmeticConfig)
local Colors = Theme.Colors

local ALL = 'ALL'
local SEARCH_MAX = 24
local BLASTERS = { 'PixelPistol', 'RapidRepeater', 'BurstBlaster', 'ScatterCannon', 'LongLaser' }
local WALL_MATERIAL = { WoodWall = 'Wood', BrickWall = 'Brick', MetalWall = 'Metal' }
local EFFECT_KIND = { Emote = 'Emote', ElimEffect = 'Elim', VictoryEffect = 'Victory' }
local WALL_STATES = { 'intact', 'dmg1', 'dmg2' }
local SHORT_RARITY = { Common = 'COM', Uncommon = 'UNC', Rare = 'RARE', Epic = 'EPIC', Legendary = 'LEG', Mythic = 'MYTH' }

-- Geometry in authored (logical) px. Phone text per ARCHITECTURE 38a: primary 26, secondary 20 (UIKit.PhoneText).
local DESKTOP = {
	headerH = 44, toolbarY = 52, toolbarH = 44, bodyY = 104, railW = 220, gap = 12, previewW = 300,
	cardW = 160, cardH = 200, cardTop = 26, stripH = 22, nameH = 24, cellGap = 10, gridPad = 10,
	stageH = 150, title = 28, primary = 20, body = 16, small = 14, name = 22,
	equipH = 52, favH = 44, pvStripH = 28, railChipH = 38,
	cardName = 16, wrapName = false,
}
local PHONE = {
	headerH = 0, toolbarY = 0, toolbarH = 84, railY = 88, railH = 80, bodyY = 172,
	cardW = 240, cardH = 192, cardTop = 30, stripH = 30, nameH = 52, cellGap = 8, gridPad = 8,
	stageH = 110, title = 30, primary = 26, body = 20,
	small = 20, name = 26, cardName = 22, wrapName = true,
	equipH = 80, favH = 80, pvStripH = 36, railChipH = 80, pinRowH = 36, pinH = 208,
}

---------------------------------------------------------------------------------------------------
-- Helpers (pure or shared; defined before use)
---------------------------------------------------------------------------------------------------
local lazyModules = {}

-- Shared sprite module (ReplicatedStorage.PixelRoyale.Sprites[name]); not cached on failure so a late module still loads.
local function sharedSprite(name)
	if lazyModules[name] then return lazyModules[name] end
	local ok, mod = pcall(function() return require(ReplicatedStorage.PixelRoyale.Sprites[name]) end)
	if ok and mod ~= nil then
		lazyModules[name] = mod
		return mod
	end
	return nil
end

local function spriteRenderer() return sharedSprite('SpriteRenderer') end
local function cosmeticArt() return sharedSprite('CosmeticArt') end

local function spriteForge()
	local s = UIKit.Sprites()
	return s and s.Forge or nil
end

local function spriteAnimatorModule()
	local s = UIKit.Sprites()
	return s and s.Animator or nil
end

-- UI.PixelFx sits next to this module.
local function pixelFx(folder)
	local module = folder and folder:FindFirstChild('PixelFx')
	if not module then return nil end
	local ok, mod = pcall(require, module)
	if ok and type(mod) == 'table' then return mod end
	return nil
end

-- Skin particles from Sprites.SkinArt.Fx[family][key] (Epic and up), or nil.
local function skinFx(family, key)
	local art = sharedSprite('SkinArt')
	local list = art and type(art.Fx) == 'table' and art.Fx[family]
	return list and key and list[key] or nil
end

-- One PixelFx spec inside a preview object, `pixel` GUI px per effect pixel; stopped with the preview.
local function playPreviewFx(self, target, spec, pixel, origin)
	local fx = spec and pixelFx(script.Parent)
	if not fx then return end
	local ok, handle = pcall(fx.Play, target, spec, { pixel = pixel, origin = origin or UDim2.fromScale(0.5, 0.5) })
	if ok and handle then
		self:_own(function() pcall(handle.Stop, handle) end)
	end
end

local function safeBuild(fn, ...)
	if type(fn) ~= 'function' then return nil end
	local ok, result = pcall(fn, ...)
	if ok and type(result) == 'table' then return result end
	return nil
end

local function fitScale(set, maxW, maxH)
	local k = math.floor(math.min(maxW / set.width, maxH / set.height))
	return math.max(1, k)
end

local function idleAnim(set)
	if set.anims.idle then return 'idle' end
	if set.anims.default then return 'default' end
	return next(set.anims)
end

local function frameBox(parent, set, k, name)
	return UIKit.Frame({
		Name = name or 'Sprite', Size = UDim2.fromOffset(set.width * k, set.height * k),
		AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Transparency = 1,
		ZIndex = parent.ZIndex + 1, Parent = parent,
	})
end

-- Sprite box (set size x k) with a static SpriteRenderer mount inside.
local function mountSprite(parent, set, k, name)
	local box = frameBox(parent, set, k, name)
	local renderer = spriteRenderer()
	if renderer then
		local ok, err = pcall(renderer.Mount, box, set, idleAnim(set), 1)
		if not ok then warn('[PixelRoyale] locker sprite failed: ' .. tostring(err)) end
	end
	return box
end

local function newAnimator(parent, set)
	local module = spriteAnimatorModule()
	if not module then return nil end
	local ok, animator = pcall(module.new, parent, set, { preload = true }) -- the locker sits in CanvasGroups
	if ok and animator then return animator end
	return nil
end

-- Neutral swatch used when an art builder is missing.
local function placeholder(parent, w, h)
	local box = UIKit.Frame({
		Name = 'Placeholder', Size = UDim2.fromOffset(w, h), AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5), Color = Colors.Grey, Transparency = 0.35,
		ZIndex = parent.ZIndex + 1, Parent = parent,
	})
	UIKit.Stroke(box, Colors.BorderDark, 2)
	return box
end

local function localName()
	local player = Players.LocalPlayer
	return string.upper(player and player.Name or 'PLAYER')
end

local function localInitial()
	return string.sub(localName(), 1, 1)
end

-- Plain gold square with a letter (the ProfileIcon "Initial" look).
local function letterSquare(parent, px, letter)
	local box = UIKit.Frame({
		Name = 'InitialIcon', Size = UDim2.fromOffset(px, px), AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5), Color = Colors.Gold, ZIndex = parent.ZIndex + 1, Parent = parent,
	})
	UIKit.Stroke(box, Colors.BorderDark, 2)
	UIKit.TextLabel({
		Name = 'Letter', Text = letter, TextColor = Colors.BorderDark, StrokeTransparency = 1,
		TextSize = math.max(8, math.floor(px * 0.6)), Size = UDim2.fromScale(1, 1), ZIndex = box.ZIndex + 1, Parent = box,
	})
	return box
end

local function trim(s)
	return string.match(s, '^%s*(.-)%s*$') or ''
end

local function indexList(list)
	local set = {}
	if type(list) == 'table' then
		for _, id in pairs(list) do
			if type(id) == 'string' then set[id] = true end
		end
	end
	return set
end

local catalogCache = nil
local function catalogItems()
	if catalogCache == nil then
		catalogCache = {}
		for _, cat in ipairs(CosmeticConfig.Categories) do
			for _, item in ipairs(CosmeticConfig.ItemsIn(cat.id)) do
				table.insert(catalogCache, item)
			end
		end
	end
	return catalogCache
end

local function setButtonMax(face, size)
	local c = face:FindFirstChildOfClass('UITextSizeConstraint')
	if c then c.MaxTextSize = size end
end

local function toggleButton(parent, name, text, color, order)
	return UIKit.Button({ Name = name, Size = UDim2.fromOffset(100, 36), Text = text, TextSize = 16, Color = color, LayoutOrder = order, ZIndex = 7, Parent = parent })
end

local function catLabel(id)
	if id == ALL then return 'ALL' end
	local c = CosmeticConfig.GetCategory(id)
	return c and c.label or id
end

---------------------------------------------------------------------------------------------------
-- Preview builders: PREVIEW[categoryId](self, stage, item, W, H). Animations are owned by self:_own / self:_loop.
---------------------------------------------------------------------------------------------------
local PREVIEW = {}

-- Pre-built frames (F4): every frame of the walk cycle (and its _flip set) is mounted once and stays loaded. A step only
-- changes ImageTransparency between those labels. The animator instead swapped ImageContent on every frame, and
-- some captures of the swapped frame were blank.
local function setCellShown(root, on)
	local img = root:FindFirstChild('Image')
	if img then
		img.ImageTransparency = on and 0 or 1
	else
		root.Visible = on
	end
end

local function prebuiltCycle(parent, set, baseName, noFlip)
	local renderer = spriteRenderer()
	if not renderer or set.anims[baseName] == nil then return nil end
	local cycle = { anim = baseName, frame = 1, cells = {}, handles = {} }
	local function build(name)
		if cycle.cells[name] ~= nil then return cycle.cells[name] ~= false end
		local list = set.anims[name]
		if list == nil then return false end
		local roots = {}
		for i = 1, #list do
			local ok, handle = pcall(renderer.Mount, parent, set, name, i)
			if not ok or handle == nil then
				cycle.cells[name] = false
				return false
			end
			table.insert(cycle.handles, handle)
			roots[i] = handle.Root
		end
		cycle.cells[name] = roots
		return true
	end
	local function present()
		for name, roots in pairs(cycle.cells) do
			if roots then
				for i, root in ipairs(roots) do
					setCellShown(root, name == cycle.anim and i == cycle.frame)
				end
			end
		end
	end
	if not build(baseName) then return nil end
	if not noFlip then build(baseName .. '_flip') end
	present()
	function cycle.step()
		local roots = cycle.cells[cycle.anim]
		if not roots then return end
		cycle.frame = cycle.frame % #roots + 1
		present()
	end
	function cycle.setFlipped(flag)
		local name = baseName
		if flag and set.anims[baseName .. '_flip'] ~= nil then name = baseName .. '_flip' end
		local roots = cycle.cells[name]
		if not roots then return end
		cycle.anim = name
		if cycle.frame > #roots then cycle.frame = 1 end
		present()
	end
	function cycle.destroy()
		for _, handle in ipairs(cycle.handles) do pcall(handle.Destroy, handle) end
		cycle.handles = {}
	end
	return cycle
end

function PREVIEW.PlayerSkin(self, stage, item, W, H)
	local forge = spriteForge()
	local set = forge and safeBuild(forge.BuildCharacter, item.visual.key)
	if not set then
		placeholder(stage, 90, 110)
		return
	end
	local k = fitScale(set, W * 0.7, H * 0.85)
	local hero = frameBox(stage, set, k, 'Hero')
	-- Epic and up: the skin's own particles (smoke, sparkles, void motes) drift around the preview.
	local charFx = skinFx('Character', item.visual.key)
	if charFx and charFx.ambient then
		local every = charFx.ambient.every or { 1, 1 }
		local function puff()
			playPreviewFx(self, hero, charFx.ambient.spec, k, UDim2.fromScale(0.5, 0.55))
		end
		puff()
		self:_loop((every[1] + every[2]) / 2, puff, hero)
	end
	local cycle = prebuiltCycle(hero, set, 'walk')
	if cycle then
		self:_own(cycle.destroy)
		self:_loop(1 / 6, cycle.step, hero)
		local flipped = false
		self:_loop(2, function()
			flipped = not flipped
			cycle.setFlipped(flipped)
		end, hero)
		return
	end
	local animator = newAnimator(hero, set)
	if not animator then return end
	animator:Play('walk', 6)
	self:_own(function() animator:Destroy() end)
	local flipped = false
	self:_loop(2, function()
		flipped = not flipped
		animator:SetFlipped(flipped)
	end, hero)
end

-- One blaster at a time, as big as the stage allows (skins pad the icons for wings, canisters and crystals, so five
-- in a row would drop to 1x). Cycles through every blaster; animated skins run their frames, Epic and up fire their
-- muzzle burst on each switch. Pips under the stage show which blaster of the five is up.
function PREVIEW.BlasterSkin(self, stage, item, W, H)
	local forge = spriteForge()
	local muzzle = skinFx('Blaster', item.visual.key)
	muzzle = muzzle and muzzle.muzzle
	local guns = {}
	for _, id in ipairs(BLASTERS) do
		local set = forge and safeBuild(forge.BuildItem, id, 'Common', item.visual.key)
		if set then
			local k = fitScale(set, W * 0.8, H * 0.62)
			local frames = set.anims.default and #set.anims.default or 1
			local box, cycle
			if frames > 1 then
				box = frameBox(stage, set, k, 'Blaster' .. #guns + 1)
				cycle = prebuiltCycle(box, set, 'default', true)
				if cycle then self:_own(cycle.destroy) end
			else
				box = mountSprite(stage, set, k, 'Blaster' .. #guns + 1)
			end
			box.Position = UDim2.fromScale(0.5, 0.45)
			box.Visible = false
			table.insert(guns, { box = box, cycle = cycle, k = k, fps = set.fps and set.fps.default or 8 })
		end
	end
	if #guns == 0 then
		placeholder(stage, 90, 60)
		return
	end
	local pips = {}
	local pipSize = 8
	for i = 1, #guns do
		pips[i] = UIKit.Frame({
			Name = 'Pip' .. i, Size = UDim2.fromOffset(pipSize, pipSize), AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, (i - (#guns + 1) / 2) * (pipSize + 6), 0.9, 0),
			Color = Colors.Grey, ZIndex = stage.ZIndex + 2, Parent = stage,
		})
	end
	local index = 0
	local function show()
		index = index % #guns + 1
		for i, gun in ipairs(guns) do
			gun.box.Visible = (i == index)
			pips[i].BackgroundColor3 = (i == index) and Colors.Gold or Colors.Grey
		end
		local gun = guns[index]
		if muzzle then
			playPreviewFx(self, gun.box, muzzle, gun.k, UDim2.fromScale(0.95, 0.45))
		end
	end
	show()
	self:_loop(1.6, show, stage)
	if guns[1].cycle then
		self:_loop(1 / guns[1].fps, function()
			local gun = guns[index]
			if gun and gun.cycle then gun.cycle.step() end
		end, stage)
	end
end

function PREVIEW.PickaxeSkin(self, stage, item, W, H)
	local forge = spriteForge()
	local set = forge and safeBuild(forge.BuildItem, 'Pickaxe', 'Common', item.visual.key)
	if not set then
		placeholder(stage, 90, 90)
		return
	end
	local k = fitScale(set, W * 0.6, H * 0.7)
	local box
	local frames = set.anims.default and #set.anims.default or 1
	if frames > 1 then
		-- animated skin (Epic and up): pulsing lava, shining gold, cycling prism
		box = frameBox(stage, set, k, 'Pickaxe')
		local cycle = prebuiltCycle(box, set, 'default', true)
		if cycle then
			self:_own(cycle.destroy)
			self:_loop(1 / (set.fps and set.fps.default or 8), cycle.step, box)
		end
	else
		box = mountSprite(stage, set, k, 'Pickaxe')
	end
	local hit = skinFx('Pickaxe', item.visual.key)
	hit = hit and hit.hit
	local steps = { -35, 0, 35, 0 }
	local index = 1
	box.Rotation = steps[1]
	self:_loop(0.2, function()
		index = index % #steps + 1
		box.Rotation = steps[index]
		if hit and index == 3 then
			playPreviewFx(self, stage, hit, k, UDim2.fromScale(0.62, 0.42))
		end
	end, box)
end

function PREVIEW.Wall(self, stage, item, W, H)
	local forge = spriteForge()
	local renderer = spriteRenderer()
	local material = WALL_MATERIAL[item.category]
	local key = item.visual.key
	local column = UIKit.Frame({ Name = 'Wall', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 3, Parent = stage })
	local layout = Instance.new('UIListLayout')
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = column
	local handles = {} -- { handle, n, fps } of the mounted cap and face
	local boxes = {}   -- Cap / Face boxes, kept across damage states so particles playing in them live on
	local faceBox, scale = nil, 1
	local function mountWall(set, k, name, order)
		local box = boxes[name]
		if box == nil or box.Parent == nil then
			box = frameBox(column, set, k, name)
			box.LayoutOrder = order
			boxes[name] = box
		end
		if renderer then
			local frames = set.anims.default
			local n = if frames then #frames else 1
			local fps = (type(set.fps) == 'table' and set.fps.default) or 8
			-- Animated skins: every frame mounted once and toggled (no blank frame on each swap, see setCellShown).
			local ok, handle
			if n > 1 and renderer.MountFrames then
				ok, handle = pcall(renderer.MountFrames, box, set, 'default')
				if ok and handle then handle:SetFrame(math.floor(os.clock() * fps) % n + 1) end
			else
				ok, handle = pcall(renderer.Mount, box, set, 'default', 1)
			end
			if ok and handle then
				table.insert(handles, { handle = handle, n = n, fps = fps })
			elseif not ok then
				warn('[PixelRoyale] locker sprite failed: ' .. tostring(handle))
			end
		end
		return box
	end
	local function show(state)
		-- The previous state stays up a moment under the new one, so the swap never shows an empty box.
		local old = handles
		if #old > 0 then
			task.delay(0.12, function()
				for _, h in ipairs(old) do
					pcall(h.handle.Destroy, h.handle)
				end
			end)
		end
		handles = {}
		local face = forge and safeBuild(forge.BuildWallFace, material, key, state)
		local cap = forge and safeBuild(forge.BuildWallCap, material, key, state)
		if not face or not cap then
			for _, child in ipairs(column:GetChildren()) do
				if child:IsA('GuiObject') then child:Destroy() end
			end
			boxes, faceBox = {}, nil
			placeholder(column, 120, 120)
			return
		end
		local stale = column:FindFirstChild('Placeholder')
		if stale then stale:Destroy() end
		scale = fitScale(face, W * 0.6, H * 0.5)
		mountWall(cap, scale, 'Cap', 1)
		faceBox = mountWall(face, scale, 'Face', 2)
	end
	show('intact')
	-- Animated skins (Epic and up) play their frames: flicker, shine sweeps, flowing lava.
	local fps = 0
	for _, h in ipairs(handles) do
		if h.n > 1 then fps = math.max(fps, h.fps) end
	end
	if fps > 0 then
		self:_loop(1 / fps, function()
			local now = os.clock()
			for _, h in ipairs(handles) do
				if h.n > 1 then h.handle:SetFrame('default', math.floor(now * h.fps) % h.n + 1) end
			end
		end, column)
	end
	-- The damage states take turns, long enough to watch the animation in each.
	local index = 1
	self:_loop(if fps > 0 then 1.8 else 1, function()
		index = index % #WALL_STATES + 1
		show(WALL_STATES[index])
	end, column)
	-- Epic and up: the wall's own particles (ghost wisps, sparks, embers, stars) drift off the face.
	local wallFx = skinFx('Wall', key)
	if wallFx and wallFx.ambient then
		local every = wallFx.ambient.every or { 1, 2 }
		local function puff()
			if faceBox and faceBox.Parent then
				playPreviewFx(self, faceBox, wallFx.ambient.spec, scale, UDim2.fromScale(0.2 + math.random() * 0.6, 0.25 + math.random() * 0.5))
			end
		end
		puff()
		self:_loop(math.max(0.35, every[1] * 0.5), puff, column)
	end
end

PREVIEW.WoodWall = PREVIEW.Wall
PREVIEW.BrickWall = PREVIEW.Wall
PREVIEW.MetalWall = PREVIEW.Wall

function PREVIEW.Emote(self, stage, item, W, H)
	local forge = spriteForge()
	local art = cosmeticArt()
	local fx = pixelFx(script.Parent)
	local set = forge and safeBuild(forge.BuildCharacter, 'Default')
	if not set then
		placeholder(stage, 90, 110)
		return
	end
	local hero = frameBox(stage, set, fitScale(set, W * 0.5, H * 0.8), 'Hero')
	local animator = newAnimator(hero, set)
	if not animator then return end
	animator:Play('idle', 2)
	self:_own(function() animator:Destroy() end)
	local spec = art and art.Emotes and art.Emotes[item.visual.key]
	if not (fx and spec) then return end
	local handle = nil
	self:_own(function()
		if handle then pcall(handle.Stop, handle) end
	end)
	local target = {
		frame = hero, heightPx = set.height, particleParent = stage,
		setFlip = function(flag) animator:SetFlipped(flag) end,
	}
	local function play()
		if handle then pcall(handle.Stop, handle) end
		local ok, h = pcall(fx.PlayEmote, target, item.visual.key, {})
		handle = ok and h or nil
	end
	play()
	self:_loop(3.5, play, hero)
end

function PREVIEW.ElimEffect(self, stage, item, W, H)
	local art = cosmeticArt()
	local fx = pixelFx(script.Parent)
	local dummy = UIKit.Frame({
		Name = 'Dummy', Size = UDim2.fromOffset(64, 84), AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5), Color = Colors.Grey, ZIndex = 3, Parent = stage,
	})
	UIKit.Stroke(dummy, Colors.BorderDark, 3)
	local spec = art and art.ElimEffects and art.ElimEffects[item.visual.key]
	local handle = nil
	self:_own(function()
		if handle then pcall(handle.Stop, handle) end
	end)
	local function pop()
		UIKit.PopIn(dummy)
		if fx and spec then
			if handle then pcall(handle.Stop, handle) end
			local ok, h = pcall(fx.Play, stage, spec, { origin = UDim2.fromScale(0.5, 0.5) })
			handle = ok and h or nil
		end
	end
	pop()
	self:_loop(2, pop, stage)
end

function PREVIEW.Banner(self, stage, item, W, H)
	local art = cosmeticArt()
	local bw = math.max(60, math.floor(W - 24))
	local bh = math.max(60, math.min(math.floor(H - 16), 150))
	local frame = UIKit.Frame({
		Name = 'BannerFrame', Size = UDim2.fromOffset(bw, bh), AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.4, 0), Color = Colors.BorderDark, ZIndex = 3, Parent = stage,
	})
	UIKit.Stroke(frame, Colors.BorderGold, 2)
	local set = art and safeBuild(art.BuildBanner, item.visual.key, bw, bh)
	if set then
		-- Animated banners (Aurora: 4 frames) step through their frames; static ones show frame 1.
		local anim = idleAnim(set)
		local renderer = spriteRenderer()
		local box = frameBox(frame, set, 1, 'Art')
		local okM, handle = false, nil
		local frames = set.anims[anim]
		local count = type(frames) == 'table' and #frames or 1
		if renderer then
			-- every frame mounted once (MountFrames): swapping one label's image blinks inside the locker's CanvasGroups
			if count > 1 and renderer.MountFrames then
				okM, handle = pcall(renderer.MountFrames, box, set, anim)
			else
				okM, handle = pcall(renderer.Mount, box, set, anim, 1)
			end
		end
		if okM and handle and count > 1 then
			local i = 1
			self:_loop(0.25, function()
				i = i % count + 1
				handle:SetFrame(anim, i)
			end, box)
		end
	else
		placeholder(frame, math.floor(bw * 0.5), math.floor(bh * 0.5))
	end
	self:_bob(frame, 2)
	local icon = self:_playerIcon(frame, 56)
	icon.AnchorPoint = Vector2.new(0, 0)
	icon.Position = UDim2.fromOffset(12, bh - 68)
	UIKit.TextLabel({
		Name = 'PlayerName', Text = localName(), TextColor = Colors.White, XAlign = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(80, bh - 62), Size = UDim2.new(1, -92, 0, 44), TextSize = self.G.name,
		ZIndex = 6, Parent = frame,
	})
end

function PREVIEW.ProfileIcon(self, stage, item, W, H)
	local art = cosmeticArt()
	local px = math.floor(math.min(W, H) * 0.7)
	if item.visual.key == 'Initial' then
		self:_bob(letterSquare(stage, px, localInitial()), 2)
		return
	end
	local set = art and safeBuild(art.BuildIcon, item.visual.key)
	if not set then
		placeholder(stage, px, px)
		return
	end
	local k = fitScale(set, px, px)
	local box = mountSprite(stage, set, k, 'Icon')
	self:_bob(box, k)
	if item.rarity == 'Legendary' or item.rarity == 'Mythic' then
		self:_glint(box, k, set.width * k)
	end
end

function PREVIEW.VictoryEffect(self, stage, item, W, H)
	local art = cosmeticArt()
	local fx = pixelFx(script.Parent)
	local plateW = math.max(80, math.min(W - 24, 200))
	local plate = UIKit.Frame({
		Name = 'Plate', Size = UDim2.fromOffset(plateW, math.floor(plateW * 0.5)), AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5), Color = Colors.Gold, ZIndex = 4, Parent = stage,
	})
	UIKit.Stroke(plate, Colors.BorderDark, 3)
	UIKit.TextLabel({
		Name = 'Place', Text = '#1', TextColor = Colors.BorderDark, StrokeTransparency = 1, TextSize = 56,
		Size = UDim2.fromScale(1, 1), ZIndex = 5, Parent = plate,
	})
	local spec = art and art.VictoryEffects and art.VictoryEffects[item.visual.key]
	if fx and spec then
		local ok, handle = pcall(fx.Play, stage, spec, { loop = true })
		if ok and handle then
			self:_own(function() pcall(handle.Stop, handle) end)
		end
	end
end

---------------------------------------------------------------------------------------------------
-- LockerScreen
---------------------------------------------------------------------------------------------------
local LockerScreen = { Name = 'LockerScreen' }
LockerScreen.__index = LockerScreen

-- Pure filter (tests): items = list of CosmeticConfig items (ordered); state = LockerState or nil;
-- opts = { category, search, rarities (set), ownedOnly, favoritesOnly }.
function LockerScreen._filter(items, state, opts)
	opts = opts or {}
	local owned = indexList(state and state.owned)
	local favs = opts.favorites or {}
	local search = string.lower(trim(string.sub(opts.search or '', 1, SEARCH_MAX)))
	local category = opts.category
	local rarities = opts.rarities or {}
	local anyRarity = next(rarities) ~= nil
	local out = {}
	for _, item in ipairs(items or {}) do
		local keep = (category == nil or category == ALL or item.category == category)
			and (not anyRarity or rarities[item.rarity] == true)
			and (search == '' or string.find(string.lower(item.name or ''), search, 1, true) ~= nil)
			and (not opts.ownedOnly or owned[item.id] == true or item.source == 'Default')
			and (not opts.favoritesOnly or favs[item.id] == true)
		if keep then table.insert(out, item) end
	end
	return out
end

function LockerScreen.new(parent, registry, options)
	local self = setmetatable({}, LockerScreen)
	options = options or {}
	self.Registry = registry
	self.Cc = registry and registry.CosmeticController or nil
	self.PhoneOverride = options.phone
	self.Active = false
	self.Dirty = true
	self.Conns = {}
	self.PreviewTrove = {}
	self.Category = ALL
	self.Rarities = {}
	self.OwnedOnly = false
	self.FavoritesOnly = false
	self.SelectedId = nil
	self.Filtered = {}
	self.CardSel = {}
	self.CardHit = {}
	self.CategoryButtons = {}
	self.Swatches = {}
	self.Root = UIKit.Frame({ Name = 'LockerRoot', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 5, Parent = parent })
	self:_build()
	self:_wire()
	self:_layout()
	return self
end

function LockerScreen:_build()
	local root = self.Root

	-- Header
	self.Header = UIKit.Frame({ Name = 'Header', Color = Colors.PanelFill, Transparency = 0, ZIndex = 6, Parent = root })
	self.Title = UIKit.TextLabel({ Name = 'Title', Text = 'LOCKER', TextColor = Colors.Gold, XAlign = Enum.TextXAlignment.Left, TextSize = 28, Size = UDim2.new(0, 220, 1, 0), ZIndex = 7, Parent = self.Header })
	self.OwnedLabel = UIKit.TextLabel({ Name = 'Owned', Text = 'OWNED --', TextColor = Colors.Grey, XAlign = Enum.TextXAlignment.Left, TextSize = 20, Position = UDim2.fromOffset(230, 0), Size = UDim2.new(0, 420, 1, 0), ZIndex = 7, Parent = self.Header })
	self.SaveBadge = UIKit.Frame({ Name = 'SaveBadge', AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, 0, 0.5, 0), Size = UDim2.fromOffset(380, 32), Color = Colors.Grey, ZIndex = 7, Parent = self.Header })
	self.BadgeText = UIKit.TextLabel({ Name = 'Text', Text = 'LOADING...', TextColor = Colors.BorderDark, StrokeTransparency = 1, TextSize = 16, Size = UDim2.fromScale(1, 1), ZIndex = 8, Parent = self.SaveBadge })

	-- Toolbar
	self.Toolbar = UIKit.Frame({ Name = 'Toolbar', Transparency = 1, ZIndex = 6, Parent = root })
	local tbLayout = Instance.new('UIListLayout')
	tbLayout.FillDirection = Enum.FillDirection.Horizontal
	tbLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	tbLayout.Padding = UDim.new(0, 6)
	tbLayout.SortOrder = Enum.SortOrder.LayoutOrder
	tbLayout.Parent = self.Toolbar

	self.BackContainer, self.BackFace = UIKit.Button({ Name = 'Back', Size = UDim2.fromOffset(132, 80), Text = 'BACK', TextSize = 26, Color = Colors.Blue, LayoutOrder = 0, ZIndex = 7, Parent = self.Toolbar })
	self.BackContainer.Visible = false
	local box = Instance.new('TextBox')
	box.Name = 'Search'
	box.PlaceholderText = 'SEARCH'
	box.Text = ''
	box.ClearTextOnFocus = false
	box.MultiLine = false
	box.BackgroundColor3 = Colors.BorderDark
	box.BorderSizePixel = 0
	box.TextColor3 = Colors.White
	box.PlaceholderColor3 = Colors.Grey
	box.FontFace = Theme.Font
	box.TextXAlignment = Enum.TextXAlignment.Left
	box.TextSize = 16
	box.LayoutOrder = 1
	box.ZIndex = 7
	box.Parent = self.Toolbar
	UIKit.Stroke(box, Colors.BorderGold, 2)
	self.SearchBox = box

	self.AllRarity, self.AllRarityFace = toggleButton(self.Toolbar, 'RarityAll', 'ALL', Colors.Purple, 2)
	for i, rarity in ipairs(CosmeticConfig.Rarities) do
		local style = CosmeticConfig.RarityStyle[rarity]
		local container, face = toggleButton(self.Toolbar, 'Rarity_' .. rarity, SHORT_RARITY[rarity] or rarity, style.color, 2 + i)
		self.Swatches[rarity] = { container = container, face = face, color = style.color }
	end
	self.RarityCycle, self.RarityCycleFace = toggleButton(self.Toolbar, 'RarityCycle', 'RARITY: ALL', Colors.Purple, 9)
	self.OwnedToggle, self.OwnedToggleFace = toggleButton(self.Toolbar, 'OwnedToggle', 'OWNED ONLY', Colors.Purple, 10)
	self.FavToggle, self.FavToggleFace = toggleButton(self.Toolbar, 'FavToggle', 'FAVORITES', Colors.Purple, 11)

	-- Category rail (desktop: vertical list; phone: horizontal chips)
	self.Rail = Instance.new('ScrollingFrame')
	self.Rail.Name = 'Rail'
	self.Rail.BackgroundTransparency = 1
	self.Rail.BorderSizePixel = 0
	self.Rail.ScrollBarThickness = 6
	self.Rail.ScrollBarImageColor3 = Colors.BorderGold
	self.Rail.CanvasSize = UDim2.new()
	self.Rail.ZIndex = 6
	self.Rail.Parent = root
	self.RailLayout = Instance.new('UIListLayout')
	self.RailLayout.SortOrder = Enum.SortOrder.LayoutOrder
	self.RailLayout.Padding = UDim.new(0, 6)
	self.RailLayout.Parent = self.Rail
	local ids = { ALL }
	for _, cat in ipairs(CosmeticConfig.Categories) do table.insert(ids, cat.id) end
	for i, id in ipairs(ids) do
		local container, face = UIKit.Button({ Name = 'Cat_' .. id, Size = UDim2.fromOffset(200, 38), Text = catLabel(id), TextSize = 16, Color = Colors.Purple, LayoutOrder = i, ZIndex = 7, Parent = self.Rail })
		self.CategoryButtons[i] = { id = id, container = container, face = face }
	end

	-- Card grid (in a Panel)
	local gridRoot, gridContent = UIKit.Panel({ Name = 'GridPanel', ZIndex = 4, Parent = root })
	self.GridPanel = gridRoot
	self.Grid = Instance.new('ScrollingFrame')
	self.Grid.Name = 'Grid'
	self.Grid.BackgroundTransparency = 1
	self.Grid.BorderSizePixel = 0
	self.Grid.Size = UDim2.fromScale(1, 1)
	self.Grid.ScrollBarThickness = 8
	self.Grid.ScrollBarImageColor3 = Colors.BorderGold
	self.Grid.AutomaticCanvasSize = Enum.AutomaticSize.Y
	self.Grid.CanvasSize = UDim2.new()
	self.Grid.ZIndex = 5
	self.Grid.Parent = gridContent
	local gridPad = Instance.new('UIPadding')
	gridPad.Parent = self.Grid
	self.GridPad = gridPad
	self.GridLayout = Instance.new('UIGridLayout')
	self.GridLayout.SortOrder = Enum.SortOrder.LayoutOrder
	self.GridLayout.Parent = self.Grid
	self.Notice = UIKit.TextLabel({
		Name = 'Notice', Text = '', TextWrapped = true, TextColor = Colors.Gold,
		Size = UDim2.new(1, -40, 0, 80), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, -24),
		ZIndex = 9, Parent = gridContent,
	})
	self.Notice.Visible = false
	self.RetryContainer, self.RetryFace = UIKit.Button({
		Name = 'Retry', Size = UDim2.fromOffset(240, 52), AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 44), Text = 'RETRY', TextSize = 22, Color = Colors.Blue, ZIndex = 9, Parent = gridContent,
	})
	self.RetryContainer.Visible = false

	-- Preview panel (scrolling column)
	local previewRoot, previewContent = UIKit.Panel({ Name = 'PreviewPanel', ZIndex = 4, Parent = root })
	self.PreviewPanel = previewRoot
	self.PreviewScroll = Instance.new('ScrollingFrame')
	self.PreviewScroll.Name = 'PreviewScroll'
	self.PreviewScroll.BackgroundTransparency = 1
	self.PreviewScroll.BorderSizePixel = 0
	self.PreviewScroll.Size = UDim2.fromScale(1, 1)
	self.PreviewScroll.ScrollBarThickness = 6
	self.PreviewScroll.ScrollBarImageColor3 = Colors.BorderGold
	self.PreviewScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	self.PreviewScroll.CanvasSize = UDim2.new()
	self.PreviewScroll.ZIndex = 5
	self.PreviewScroll.Parent = previewContent
	local pvLayout = Instance.new('UIListLayout')
	pvLayout.FillDirection = Enum.FillDirection.Vertical
	pvLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	pvLayout.Padding = UDim.new(0, 6)
	pvLayout.SortOrder = Enum.SortOrder.LayoutOrder
	pvLayout.Parent = self.PreviewScroll
	local pvPad = Instance.new('UIPadding')
	pvPad.PaddingTop = UDim.new(0, 10)
	pvPad.PaddingLeft = UDim.new(0, 10)
	pvPad.PaddingRight = UDim.new(0, 10)
	pvPad.PaddingBottom = UDim.new(0, 10)
	pvPad.Parent = self.PreviewScroll

	self.Stage = UIKit.Frame({ Name = 'Stage', Size = UDim2.new(1, -8, 0, 250), Color = Colors.BorderDark, Transparency = 0.2, ClipsDescendants = true, LayoutOrder = 1, ZIndex = 5, Parent = self.PreviewScroll })
	self.PvName = UIKit.TextLabel({ Name = 'PvName', Text = '', TextColor = Colors.Gold, XAlign = Enum.TextXAlignment.Left, Size = UDim2.new(1, -8, 0, 36), LayoutOrder = 2, ZIndex = 5, Parent = self.PreviewScroll })
	self.PvName.TextTruncate = Enum.TextTruncate.AtEnd
	self.PvStrip = UIKit.Frame({ Name = 'PvStrip', Size = UDim2.new(1, -8, 0, 28), Color = Colors.Grey, LayoutOrder = 3, ZIndex = 5, Parent = self.PreviewScroll })
	self.PvStripText = UIKit.TextLabel({ Name = 'StripText', Text = '', TextColor = Colors.White, Size = UDim2.fromScale(1, 1), TextSize = 14, ZIndex = 6, Parent = self.PvStrip })
	self.PvDesc = UIKit.TextLabel({ Name = 'PvDesc', Text = '', TextWrapped = true, TextColor = Colors.White, XAlign = Enum.TextXAlignment.Left, YAlign = Enum.TextYAlignment.Top, Size = UDim2.new(1, -8, 0, 40), LayoutOrder = 4, ZIndex = 5, Parent = self.PreviewScroll })
	self.PvDesc.AutomaticSize = Enum.AutomaticSize.Y
	self.PvHowTo = UIKit.TextLabel({ Name = 'PvHowTo', Text = '', TextWrapped = true, TextColor = Colors.Gold, XAlign = Enum.TextXAlignment.Left, YAlign = Enum.TextYAlignment.Top, Size = UDim2.new(1, -8, 0, 30), LayoutOrder = 5, ZIndex = 5, Parent = self.PreviewScroll })
	self.PvHowTo.AutomaticSize = Enum.AutomaticSize.Y
	self.EquipContainer, self.EquipFace = UIKit.Button({ Name = 'Equip', Size = UDim2.new(1, -8, 0, 52), Text = 'EQUIP', TextSize = 24, Color = Colors.Green, LayoutOrder = 6, ZIndex = 5, Parent = self.PreviewScroll })
	self.PvFavContainer, self.PvFavFace = UIKit.Button({ Name = 'Favorite', Size = UDim2.new(1, -8, 0, 44), Text = 'FAVORITE', TextSize = 20, Color = Colors.Purple, LayoutOrder = 7, ZIndex = 5, Parent = self.PreviewScroll })
	self.PinArea = UIKit.Frame({ Name = 'PinArea', Transparency = 1, Visible = false, ZIndex = 6, Parent = previewContent })

	self.Notice.TextSize = 20
	UIKit.AssignSelectionImages(root)
end

-- Event wiring: layout on size change, live filters, buttons, live state.
function LockerScreen:_wire()
	local conns = self.Conns
	local function connect(face, fn)
		table.insert(conns, face.Activated:Connect(fn))
	end
	table.insert(conns, self.Root:GetPropertyChangedSignal('AbsoluteSize'):Connect(function() self:_layout() end))
	if self.Cc and self.Cc.Changed then
		table.insert(conns, self.Cc.Changed:Connect(function()
			if self.Active then self:Render() else self.Dirty = true end
		end))
	end
	table.insert(conns, self.SearchBox:GetPropertyChangedSignal('Text'):Connect(function()
		local text = self.SearchBox.Text
		if #text > SEARCH_MAX then
			self.SearchBox.Text = string.sub(text, 1, SEARCH_MAX)
		end
		if self.Active then self:Render() end
	end))

	for _, entry in ipairs(self.CategoryButtons) do
		local id = entry.id
		connect(entry.face, function() self:SetCategory(id) end)
	end

	connect(self.AllRarityFace, function()
		self.Rarities = {}
		self:Render()
	end)
	for rarity, sw in pairs(self.Swatches) do
		connect(sw.face, function()
			if self.Rarities[rarity] then self.Rarities[rarity] = nil else self.Rarities[rarity] = true end
			self:Render()
		end)
	end
	-- Phone: one cycling rarity button (ALL, then each rarity, then ALL).
	connect(self.RarityCycleFace, function()
		local current = false
		for r in pairs(self.Rarities) do current = r end
		local seq = { false }
		for _, r in ipairs(CosmeticConfig.Rarities) do table.insert(seq, r) end
		local idx = 1
		for i, r in ipairs(seq) do
			if r == current then idx = i end
		end
		local nextValue = seq[idx % #seq + 1]
		self.Rarities = {}
		if nextValue then self.Rarities[nextValue] = true end
		self:Render()
	end)
	connect(self.OwnedToggleFace, function()
		self.OwnedOnly = not self.OwnedOnly
		self:Render()
	end)
	connect(self.FavToggleFace, function()
		self.FavoritesOnly = not self.FavoritesOnly
		self:Render()
	end)

	connect(self.EquipFace, function() self:_onEquip() end)
	connect(self.PvFavFace, function() self:_onFavorite() end)
	connect(self.BackFace, function() self:Back() end)
	connect(self.RetryFace, function()
		if self.Cc then self.Cc:Refresh() end
	end)
end

-- Phone text: a TextScaled button shrinks its text to about 4 px under the 0.55 phone UIScale (ARCHITECTURE 38a),
-- so phone sets an explicit TextSize. Desktop turns TextScaled back on, exactly as it was.
local function setFaceText(face, phone, size)
	if not face then return end
	face.TextScaled = not phone
	if phone then face.TextSize = size end
end

-- Layout: desktop = rail left, grid centre, preview right; phone = chips on top, grid 58 %, preview 42 %.
local function setPhoneOrDesktopVisible(self, phone)
	self.AllRarity.Visible = not phone
	for _, sw in pairs(self.Swatches) do sw.container.Visible = not phone end
	self.RarityCycle.Visible = phone
end

function LockerScreen:_layout()
	if not self.Root then return end
	local phone = self.PhoneOverride
	if phone == nil then phone = UIKit.IsPhone() end
	local size = UIKit.LogicalSize(self.Root)
	local key = (phone and 'P' or 'D') .. math.floor(size.X) .. 'x' .. math.floor(size.Y)
	if key == self.LayoutKey then return end
	self.LayoutKey = key
	self.Phone = phone
	local G = phone and PHONE or DESKTOP
	self.G = G

	-- header
	self.Header.Size = UDim2.new(1, 0, 0, G.headerH)
	self.Title.TextSize = G.title
	self.Title.Size = UDim2.new(0, 220, 1, 0)
	self.OwnedLabel.TextSize = G.primary
	self.OwnedLabel.Size = UDim2.new(0, 420, 1, 0)
	self.SaveBadge.Size = phone and UDim2.fromOffset(600, 40) or UDim2.fromOffset(380, 32)
	self.BadgeText.TextSize = phone and G.primary or 16

	-- Phone: full-screen locker. Header gone; owned count and save badge, EQUIP and FAVORITE pinned at the
	-- bottom of the preview column (only the description scrolls). Desktop restores the original parents and geometry.
	self.Header.Visible = not phone
	self.PinArea.Visible = phone
	self.PreviewScroll.Size = phone and UDim2.new(1, 0, 1, -(G.pinH + 16)) or UDim2.fromScale(1, 1)
	self.OwnedLabel.Parent = phone and self.PinArea or self.Header
	self.SaveBadge.Parent = phone and self.PinArea or self.Header
	self.EquipContainer.Parent = phone and self.PinArea or self.PreviewScroll
	self.PvFavContainer.Parent = phone and self.PinArea or self.PreviewScroll
	self.BackContainer.Visible = phone
	setButtonMax(self.BackFace, phone and G.primary or 16)
	setFaceText(self.BackFace, phone, G.primary)
	setFaceText(self.AllRarityFace, phone, G.primary)
	setFaceText(self.RarityCycleFace, phone, G.primary)
	setFaceText(self.OwnedToggleFace, phone, G.primary)
	setFaceText(self.FavToggleFace, phone, G.primary)
	setFaceText(self.EquipFace, phone, G.primary)
	setFaceText(self.PvFavFace, phone, G.primary)
	setFaceText(self.RetryFace, phone, G.primary)
	for _, sw in pairs(self.Swatches) do setFaceText(sw.face, phone, G.primary) end
	for _, entry in ipairs(self.CategoryButtons) do setFaceText(entry.face, phone, G.primary) end
	if phone then
		self.PinArea.Size = UDim2.new(1, -8, 0, G.pinH)
		self.PinArea.Position = UDim2.new(0, 4, 1, -(G.pinH + 8))
		self.OwnedLabel.Position = UDim2.fromOffset(0, 0)
		self.OwnedLabel.Size = UDim2.new(0.5, 0, 0, G.pinRowH)
		self.SaveBadge.AnchorPoint = Vector2.new(1, 0)
		self.SaveBadge.Position = UDim2.new(1, 0, 0, 0)
		self.SaveBadge.Size = UDim2.new(0.5, 0, 0, G.pinRowH)
		self.EquipContainer.Position = UDim2.fromOffset(0, G.pinRowH + 6)
		self.PvFavContainer.Position = UDim2.fromOffset(0, G.pinRowH + 6 + G.equipH + 6)
	else
		self.SaveBadge.AnchorPoint = Vector2.new(1, 0.5)
		self.SaveBadge.Position = UDim2.new(1, 0, 0.5, 0)
		self.OwnedLabel.Position = UDim2.fromOffset(230, 0)
	end

	-- toolbar
	local btnH = phone and (G.toolbarH - 4) or 36
	self.Toolbar.Position = UDim2.fromOffset(0, G.toolbarY)
	self.Toolbar.Size = UDim2.new(1, 0, 0, G.toolbarH)
	self.SearchBox.Size = phone and UDim2.fromOffset(280, btnH) or UDim2.fromOffset(240, btnH)
	self.SearchBox.TextSize = phone and G.primary or 16
	self.AllRarity.Size = UDim2.fromOffset(56, btnH)
	for _, sw in pairs(self.Swatches) do sw.container.Size = UDim2.fromOffset(62, btnH) end
	self.RarityCycle.Size = UDim2.fromOffset(340, btnH)
	self.OwnedToggle.Size = UDim2.fromOffset(phone and 280 or 150, btnH)
	self.FavToggle.Size = UDim2.fromOffset(phone and 260 or 150, btnH)
	setPhoneOrDesktopVisible(self, phone)
	local tbMax = phone and G.primary or 16
	setButtonMax(self.AllRarityFace, tbMax)
	setButtonMax(self.RarityCycleFace, tbMax)
	setButtonMax(self.OwnedToggleFace, tbMax)
	setButtonMax(self.FavToggleFace, tbMax)
	for _, sw in pairs(self.Swatches) do setButtonMax(sw.face, tbMax) end

	-- rail
	if phone then
		self.Rail.Position = UDim2.fromOffset(0, G.railY)
		self.Rail.Size = UDim2.new(1, 0, 0, G.railH)
		self.Rail.AutomaticCanvasSize = Enum.AutomaticSize.X
		self.Rail.ScrollingDirection = Enum.ScrollingDirection.X
		self.RailLayout.FillDirection = Enum.FillDirection.Horizontal
	else
		self.Rail.Position = UDim2.fromOffset(0, G.bodyY)
		self.Rail.Size = UDim2.new(0, G.railW, 1, -G.bodyY)
		self.Rail.AutomaticCanvasSize = Enum.AutomaticSize.Y
		self.Rail.ScrollingDirection = Enum.ScrollingDirection.Y
		self.RailLayout.FillDirection = Enum.FillDirection.Vertical
	end
	for _, entry in ipairs(self.CategoryButtons) do
		entry.container.Size = phone and UDim2.fromOffset(math.max(280, #entry.face.Text * G.primary + 40), G.railChipH) or UDim2.fromOffset(G.railW - 16, G.railChipH)
		setButtonMax(entry.face, phone and G.primary or 16)
	end

	-- body
	if phone then
		self.GridPanel.Position = UDim2.fromOffset(0, G.bodyY)
		self.GridPanel.Size = UDim2.new(0.58, -4, 1, -G.bodyY)
		self.PreviewPanel.Position = UDim2.new(0.58, 4, 0, G.bodyY)
		self.PreviewPanel.Size = UDim2.new(0.42, -4, 1, -G.bodyY)
	else
		self.GridPanel.Position = UDim2.fromOffset(G.railW + G.gap, G.bodyY)
		self.GridPanel.Size = UDim2.new(1, -(G.railW + G.gap + G.previewW + G.gap), 1, -G.bodyY)
		self.PreviewPanel.Position = UDim2.new(1, -G.previewW, 0, G.bodyY)
		self.PreviewPanel.Size = UDim2.new(0, G.previewW, 1, -G.bodyY)
	end
	self.GridLayout.CellSize = UDim2.fromOffset(G.cardW, G.cardH)
	self.GridLayout.CellPadding = UDim2.fromOffset(G.cellGap, G.cellGap)
	self.GridPad.PaddingTop = UDim.new(0, G.gridPad)
	self.GridPad.PaddingBottom = UDim.new(0, G.gridPad)
	self.GridPad.PaddingLeft = UDim.new(0, G.gridPad)
	self.GridPad.PaddingRight = UDim.new(0, G.gridPad)
	self.Notice.TextSize = G.primary

	-- preview
	self.Stage.Size = UDim2.new(1, -8, 0, G.stageH)
	self.PvName.TextSize = G.name
	self.PvName.Size = UDim2.new(1, -8, 0, G.name + 14)
	self.PvStrip.Size = UDim2.new(1, -8, 0, G.pvStripH)
	self.PvStripText.TextSize = G.small
	self.PvDesc.TextSize = G.body
	self.PvHowTo.TextSize = G.body
	self.EquipContainer.Size = UDim2.new(1, -8, 0, G.equipH)
	self.PvFavContainer.Size = UDim2.new(1, -8, 0, G.favH)
	self.EquipFace.TextSize = phone and 26 or 24
	self.PvFavFace.TextSize = G.primary
	setButtonMax(self.EquipFace, phone and 26 or 24)
	setButtonMax(self.PvFavFace, G.primary)

	if self.Active then self:Render() end
end

function LockerScreen:_countFor(categoryId, ready)
	local items = (categoryId == ALL) and catalogItems() or CosmeticConfig.ItemsIn(categoryId)
	local owned = 0
	if ready and self.Cc then
		for _, item in ipairs(items) do
			if self.Cc:IsOwned(item.id) then owned += 1 end
		end
	end
	return owned, #items
end

function LockerScreen:_renderHeader(state)
	local cc = self.Cc
	local total, owned = 0, 0
	for _, item in ipairs(catalogItems()) do
		total += 1
		if cc and cc:IsOwned(item.id) then owned += 1 end
	end
	if state == nil then
		self.OwnedLabel.Text = 'OWNED --'
		self.OwnedLabel.TextColor3 = Colors.Grey
		self.BadgeText.Text = (cc and cc:GetStatus() == 'failed') and 'NOT LOADED' or 'LOADING...'
		self.BadgeText.TextColor3 = Colors.White
		self.SaveBadge.BackgroundColor3 = Colors.Grey
		return
	end
	self.OwnedLabel.Text = 'OWNED ' .. owned .. ' / ' .. total
	self.OwnedLabel.TextColor3 = Colors.White
	local mode = state.saveMode
	local text, fill, ink
	if mode == 'datastore' then
		text, fill, ink = 'SAVED', Colors.Green, Colors.BorderDark
	elseif mode == 'studio' then
		text = self.Phone and 'STUDIO - NOT SAVED' or 'STUDIO TEST - NOT SAVED'
		fill, ink = Colors.Orange, Colors.BorderDark
	else
		text, fill, ink = 'NOT SAVING THIS VISIT', Colors.Red, Colors.White
	end
	self.BadgeText.Text = text
	self.BadgeText.TextColor3 = ink
	self.SaveBadge.BackgroundColor3 = fill
end

function LockerScreen:_renderRail(state)
	for _, entry in ipairs(self.CategoryButtons) do
		local owned, total = self:_countFor(entry.id, state ~= nil)
		entry.face.Text = catLabel(entry.id) .. '  ' .. ((state and (owned .. '/' .. total)) or '--')
		local selected = entry.id == self.Category
		UIKit.SetButtonColor(entry.container, selected and Colors.Gold or Colors.Purple)
		entry.face.TextColor3 = selected and Colors.BorderDark or Colors.White
		entry.face.TextStrokeTransparency = selected and 1 or 0
	end
end

function LockerScreen:_renderToolbar()
	local anyRarity = next(self.Rarities) ~= nil
	UIKit.SetButtonColor(self.AllRarity, anyRarity and Colors.Purple or Colors.Gold)
	self.AllRarityFace.TextColor3 = anyRarity and Colors.White or Colors.BorderDark
	self.AllRarityFace.TextStrokeTransparency = anyRarity and 0 or 1
	for _, sw in pairs(self.Swatches) do
		-- Swatch keys are rarity names; compare by stored colour order below.
	end
	for rarity, sw in pairs(self.Swatches) do
		local on = self.Rarities[rarity] == true
		UIKit.SetButtonColor(sw.container, on and sw.color or Colors.InnerFill)
		sw.face.TextColor3 = on and Colors.BorderDark or sw.color
		sw.face.TextStrokeTransparency = on and 1 or 0
	end
	local single = nil
	for r in pairs(self.Rarities) do single = r end
	self.RarityCycleFace.Text = 'RARITY: ' .. (single and (SHORT_RARITY[single] or single) or 'ALL')
	UIKit.SetButtonColor(self.OwnedToggle, self.OwnedOnly and Colors.Gold or Colors.Purple)
	self.OwnedToggleFace.TextColor3 = self.OwnedOnly and Colors.BorderDark or Colors.White
	self.OwnedToggleFace.TextStrokeTransparency = self.OwnedOnly and 1 or 0
	UIKit.SetButtonColor(self.FavToggle, self.FavoritesOnly and Colors.Gold or Colors.Purple)
	self.FavToggleFace.TextColor3 = self.FavoritesOnly and Colors.BorderDark or Colors.White
	self.FavToggleFace.TextStrokeTransparency = self.FavoritesOnly and 1 or 0
end

function LockerScreen:_findFiltered(id)
	for _, item in ipairs(self.Filtered or {}) do
		if item.id == id then return item end
	end
	return nil
end

function LockerScreen:_selectedItem()
	if self.SelectedId == nil then return nil end
	return self:_findFiltered(self.SelectedId)
end

function LockerScreen:_refreshSelection()
	for id, frame in pairs(self.CardSel) do
		frame.Visible = (id == self.SelectedId)
	end
end

function LockerScreen:_select(id)
	self.SelectedId = id
	self:_refreshSelection()
	self:_renderPreview(self.Cc and self.Cc:GetState() or nil)
end

-- Gold selection is drawn on a card; LB / RB step categories; cards are gamepad-selectable through their Hit buttons.
function LockerScreen:_cardSet(item, w, h)
	local key = item.visual.key
	local cat = item.category
	local forge = spriteForge()
	local art = cosmeticArt()
	if cat == 'PlayerSkin' then
		return forge and safeBuild(forge.BuildCharacter, key)
	elseif cat == 'BlasterSkin' then
		return forge and safeBuild(forge.BuildItem, 'BurstBlaster', 'Common', key)
	elseif cat == 'PickaxeSkin' then
		return forge and safeBuild(forge.BuildItem, 'Pickaxe', 'Common', key)
	elseif WALL_MATERIAL[cat] then
		return forge and safeBuild(forge.BuildWallFace, WALL_MATERIAL[cat], key, 'intact')
	elseif EFFECT_KIND[cat] then
		return art and safeBuild(art.BuildEffectIcon, EFFECT_KIND[cat], key)
	elseif cat == 'Banner' then
		return art and safeBuild(art.BuildBanner, key, w, h)
	elseif cat == 'ProfileIcon' then
		return art and safeBuild(art.BuildIcon, key)
	end
	return nil
end

function LockerScreen:_mountCardArt(parent, item, w, h)
	if item.category == 'ProfileIcon' and item.visual.key == 'Initial' then
		letterSquare(parent, math.floor(math.min(w, h) * 0.8), localInitial())
		return
	end
	local set = self:_cardSet(item, w, h)
	if set then
		mountSprite(parent, set, fitScale(set, w, h), 'Icon')
	else
		local px = math.floor(math.min(w, h) * 0.6)
		placeholder(parent, px, px)
	end
end

-- Player icon for the banner preview: the equipped ProfileIcon (or the initial square).
function LockerScreen:_playerIcon(parent, px)
	local cc = self.Cc
	local iconItem = cc and CosmeticConfig.Get(cc:GetEquipped('ProfileIcon'))
	local key = iconItem and iconItem.visual.key or 'Initial'
	if key == 'Initial' then return letterSquare(parent, px, localInitial()) end
	local art = cosmeticArt()
	local set = art and safeBuild(art.BuildIcon, key)
	if not set then return letterSquare(parent, px, localInitial()) end
	local box = UIKit.Frame({
		Name = 'PlayerIcon', Size = UDim2.fromOffset(px, px), Color = Colors.Gold, ZIndex = parent.ZIndex + 1, Parent = parent,
	})
	UIKit.Stroke(box, Colors.BorderDark, 2)
	mountSprite(box, set, fitScale(set, px - 8, px - 8), 'Icon')
	return box
end

function LockerScreen:_makeCard(item, index)
	local G = self.G
	local cc = self.Cc
	local owned = cc:IsOwned(item.id)
	local equipped = cc:GetEquipped(item.category) == item.id
	local fav = cc:IsFavorite(item.id)
	local card = UIKit.RarityFrame({
		Name = 'Card_' .. item.id, Rarity = item.rarity, Size = UDim2.fromOffset(G.cardW, G.cardH),
		Label = true, LabelSize = G.small, StripHeight = G.stripH, ZIndex = 2, LayoutOrder = index, Parent = self.Grid,
	})
	local inner = card:FindFirstChild('Inner')
	local innerH = G.cardH - 10
	local artH = innerH - G.cardTop - G.stripH - G.nameH - 4
	local artW = G.cardW - 18
	local art = UIKit.Frame({ Name = 'Art', Position = UDim2.fromOffset(0, G.cardTop), Size = UDim2.new(1, 0, 0, artH), Transparency = 1, ZIndex = 4, Parent = inner })
	self:_mountCardArt(art, item, artW, artH)

	local name = UIKit.TextLabel({
		Name = 'Name', Text = string.upper(item.name), TextColor = Colors.White, TextSize = G.cardName,
		Position = UDim2.new(0, 4, 0, innerH - G.stripH - G.nameH), Size = UDim2.new(1, -8, 0, G.nameH), ZIndex = 5, Parent = inner,
	})
	name.TextWrapped = G.wrapName == true
	name.TextTruncate = Enum.TextTruncate.AtEnd

	if equipped then
		local rib = UIKit.Frame({ Name = 'Equipped', Position = UDim2.fromOffset(4, 4), Size = UDim2.new(1, -30, 0, G.cardTop - 6), Color = Colors.Gold, ZIndex = 8, Parent = inner })
		UIKit.TextLabel({ Name = 'Text', Text = 'EQUIPPED', TextColor = Colors.BorderDark, StrokeTransparency = 1, TextSize = G.small, Size = UDim2.fromScale(1, 1), ZIndex = 9, Parent = rib })
	end
	if fav then
		local star = UIKit.Frame({ Name = 'Favorite', Position = UDim2.new(1, -22, 0, 4), Size = UDim2.fromOffset(14, 14), Color = Colors.Gold, ZIndex = 8, Parent = inner })
		UIKit.Stroke(star, Colors.BorderDark, 2)
	end
	if not owned then
		UIKit.Frame({ Name = 'Dim', Size = UDim2.fromScale(1, 1), Color = Colors.BorderDark, Transparency = 0.45, ZIndex = 10, Parent = inner })
		local lock = UIKit.Frame({ Name = 'Lock', Size = UDim2.fromOffset(18, 14), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0, G.cardTop + artH / 2), Color = Colors.White, ZIndex = 11, Parent = inner })
		UIKit.Stroke(lock, Colors.BorderDark, 2)
		local shackle = UIKit.Frame({ Name = 'Shackle', Size = UDim2.fromOffset(10, 8), AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 0, -2), Transparency = 1, ZIndex = 11, Parent = lock })
		UIKit.Stroke(shackle, Colors.White, 2)
	end

	local sel = UIKit.Frame({ Name = 'Selected', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 18, Visible = false, Parent = card })
	UIKit.Stroke(sel, Colors.Gold, 3)
	self.CardSel[item.id] = sel

	local hit = Instance.new('TextButton')
	hit.Name = 'Hit'
	hit.Text = ''
	hit.AutoButtonColor = false
	hit.BackgroundTransparency = 1
	hit.BorderSizePixel = 0
	hit.Size = UDim2.fromScale(1, 1)
	hit.ZIndex = 20
	hit.Parent = card
	hit.Activated:Connect(function() self:_select(item.id) end)
	self.CardHit[item.id] = hit
	return card
end

function LockerScreen:_renderGrid(state)
	for _, child in ipairs(self.Grid:GetChildren()) do
		if child:IsA('GuiObject') then child:Destroy() end
	end
	self.CardSel = {}
	self.CardHit = {}
	self.Filtered = {}
	self.Notice.Visible = false
	self.RetryContainer.Visible = false
	if state == nil then
		local failed = self.Cc ~= nil and self.Cc:GetStatus() == 'failed'
		self.Notice.Text = failed and 'COULD NOT LOAD THE LOCKER' or 'LOADING THE LOCKER...'
		self.Notice.Visible = true
		self.RetryContainer.Visible = failed
		return
	end
	local source = (self.Category == ALL) and catalogItems() or CosmeticConfig.ItemsIn(self.Category)
	local items = LockerScreen._filter(source, state, {
		category = self.Category, search = self.SearchBox.Text, rarities = self.Rarities,
		ownedOnly = self.OwnedOnly, favoritesOnly = self.FavoritesOnly,
		favorites = self.Cc and self.Cc:GetFavorites() or {},
	})
	self.Filtered = items
	if #items == 0 then
		self.Notice.Text = 'NO ITEMS MATCH'
		self.Notice.Visible = true
	end
	if self:_findFiltered(self.SelectedId) == nil then
		self.SelectedId = items[1] and items[1].id or nil
	end
	for i, item in ipairs(items) do
		self:_makeCard(item, i)
	end
	self:_refreshSelection()
end

function LockerScreen:_setEquipButton(text, enabled, color)
	self.EquipFace.Text = text
	UIKit.SetButtonColor(self.EquipContainer, color)
	UIKit.SetButtonDisabled(self.EquipContainer, not enabled)
	-- Really inactive when not equippable: no Activated, no hover colour.
	self.EquipFace.Active = enabled == true
	self.EquipFace.AutoButtonColor = false
end

function LockerScreen:_setFavButton(fav, disabled)
	self.PvFavFace.Text = fav and 'FAVORITED' or 'FAVORITE'
	UIKit.SetButtonColor(self.PvFavContainer, fav and Colors.Gold or Colors.Purple)
	self.PvFavFace.TextColor3 = fav and Colors.BorderDark or Colors.White
	UIKit.SetButtonDisabled(self.PvFavContainer, disabled == true)
end

function LockerScreen:_own(cleanup)
	table.insert(self.PreviewTrove, cleanup)
end

-- Repeats step every period seconds while anchor is in the tree and visible; stopped by the preview trove.
function LockerScreen:_loop(period, step, anchor)
	local alive = true
	self:_own(function() alive = false end)
	task.spawn(function()
		while alive and anchor.Parent ~= nil do
			task.wait(period)
			if alive and anchor.Parent ~= nil and UIKit.ChainVisible(anchor) then
				local ok, err = pcall(step)
				if not ok then
					warn('[PixelRoyale] locker preview stopped: ' .. tostring(err))
					return
				end
			end
		end
	end)
end

-- Static previews idle: the box bobs `amp` px up and down every 0.5 s (whole px, so it stays pixel-crisp).
function LockerScreen:_bob(box, amp)
	local base = box.Position
	local steps = { 0, -1, 0, 1 }
	local index = 0
	self:_loop(0.5, function()
		index = index % #steps + 1
		box.Position = UDim2.new(base.X.Scale, base.X.Offset, base.Y.Scale, base.Y.Offset + steps[index] * amp)
	end, box)
end

-- Legendary and Mythic icons: a 2-art-px white glint in the top-right corner, shown 0.5 s every 2 s.
function LockerScreen:_glint(box, k, w)
	local glint = UIKit.Frame({
		Name = 'Glint', Size = UDim2.fromOffset(2 * k, 2 * k), Position = UDim2.fromOffset(w - 3 * k, k),
		Color = Colors.White, Transparency = 1, ZIndex = box.ZIndex + 2, Parent = box,
	})
	local index = 0
	self:_loop(0.5, function()
		index = index % 4 + 1
		glint.Transparency = (index == 4) and 0 or 1
	end, box)
end

function LockerScreen:_clearPreview()
	local trove = self.PreviewTrove
	self.PreviewTrove = {}
	for i = #trove, 1, -1 do
		local ok, err = pcall(trove[i])
		if not ok then warn('[PixelRoyale] locker preview cleanup: ' .. tostring(err)) end
	end
	if self.Stage then self.Stage:ClearAllChildren() end
end

function LockerScreen:_stageSize()
	local size = UIKit.LogicalSize(self.Stage)
	if size.X < 20 or size.Y < 20 then return 260, self.G.stageH end
	return size.X, size.Y
end

function LockerScreen:_renderPreview(state)
	self:_clearPreview()
	local cc = self.Cc
	local item = self:_selectedItem()
	if item == nil or state == nil or cc == nil then
		self.PvName.Text = (state == nil) and 'LOADING...' or 'NO ITEM SELECTED'
		self.PvStripText.Text = ''
		self.PvDesc.Text = ''
		self.PvHowTo.Text = ''
		self:_setEquipButton('EQUIP', false, Colors.Grey)
		self:_setFavButton(false, true)
		return
	end
	local owned = cc:IsOwned(item.id)
	local equipped = cc:GetEquipped(item.category) == item.id
	local fav = cc:IsFavorite(item.id)
	local style = CosmeticConfig.RarityStyle[item.rarity] or { color = Colors.Grey, label = item.rarity }
	self.PvName.Text = string.upper(item.name)
	self.PvStrip.BackgroundColor3 = style.color
	self.PvStripText.Text = style.label or string.upper(item.rarity)
	self.PvDesc.Text = item.desc or ''
	if owned then
		self.PvHowTo.Text = (item.source == 'Default') and (CosmeticConfig.SourceText.Default) or 'YOU OWN THIS'
	else
		self.PvHowTo.Text = 'HOW TO GET: ' .. (CosmeticConfig.SourceText[item.source] or 'NOT AVAILABLE')
	end
	if cc:GetPending(item.category) == item.id then
		self:_setEquipButton('EQUIPPING...', false, Colors.Grey)
	elseif equipped then
		self:_setEquipButton('EQUIPPED', false, Colors.Grey)
	elseif owned then
		self:_setEquipButton('EQUIP', true, Colors.Green)
	elseif (item.source == 'Shop' or item.source == 'Event') and self.OnOpenShop then
		self:_setEquipButton('VIEW IN SHOP', true, Colors.Blue)
	else
		self:_setEquipButton('LOCKED', false, Colors.Grey)
	end
	self:_setFavButton(fav, false)

	local W, H = self:_stageSize()
	local builder = PREVIEW[item.category]
	if builder then
		local ok, err = pcall(builder, self, self.Stage, item, W, H)
		if not ok then warn('[PixelRoyale] locker preview failed: ' .. tostring(err)) end
	end
end

function LockerScreen:Render()
	if not self.Root or not self.G then return end
	self.Dirty = false
	local state = self.Cc and self.Cc:GetState() or nil
	self:_renderHeader(state)
	self:_renderRail(state)
	self:_renderToolbar()
	self:_renderGrid(state)
	self:_renderPreview(state)
end

function LockerScreen:SetCategory(id)
	if id == self.Category then return end
	self.Category = id
	self.SelectedId = nil
	if self.Active then self:Render() else self.Dirty = true end
end

function LockerScreen:_stepCategory(dir)
	local ids = { ALL }
	for _, cat in ipairs(CosmeticConfig.Categories) do table.insert(ids, cat.id) end
	local idx = 1
	for i, id in ipairs(ids) do
		if id == self.Category then idx = i end
	end
	idx = ((idx - 1 + dir) % #ids) + 1
	self:SetCategory(ids[idx])
end

function LockerScreen:_onEquip()
	local cc = self.Cc
	local item = self:_selectedItem()
	if not (cc and item and cc:GetState()) then return end
	-- Unowned shop items: the button opens the item in the SHOP (LobbyScreen wires OnOpenShop).
	if not cc:IsOwned(item.id) and (item.source == 'Shop' or item.source == 'Event') and self.OnOpenShop then
		self.OnOpenShop(item.id)
		return
	end
	if cc:IsOwned(item.id) and cc:GetEquipped(item.category) ~= item.id then
		cc:Equip(item.category, item.id)
	end
end

function LockerScreen:_onFavorite()
	local cc = self.Cc
	local item = self:_selectedItem()
	if not (cc and item and cc:GetState()) then return end
	cc:SetFavorite(item.id, not cc:IsFavorite(item.id))
end

-- Studio test hook: selects an item by id, clearing filters if it is hidden. Returns true when selected.
function LockerScreen:SelectItem(id)
	if not self.Active or type(id) ~= 'string' then return false end
	if self:_findFiltered(id) == nil then
		local item = CosmeticConfig.Get(id)
		if item == nil then return false end
		self.Category = item.category
		self.Rarities = {}
		self.OwnedOnly = false
		self.FavoritesOnly = false
		self.SearchBox.Text = ''
		self.SelectedId = id
		self:Render()
	end
	if self:_findFiltered(id) == nil then return false end
	self:_select(id)
	return true
end

-- Gamepad: put selection on the selected card (or the first category).
-- BACK (phone): LobbyScreen sets OnBack to the same handler as the PLAY tab.
function LockerScreen:Back()
	if self.OnBack then self.OnBack() end
end

function LockerScreen:Focus()
	if not self.Active or not self.Root then return end
	if UserInputService.PreferredInput ~= Enum.PreferredInput.Gamepad then return end
	local target = self.CardHit[self.SelectedId] or (self.CategoryButtons[1] and UIKit.Face(self.CategoryButtons[1].container))
	if target then GuiService.SelectedObject = target end
end

function LockerScreen:SetActive(active)
	active = active == true
	if active == self.Active then return end
	self.Active = active
	if self.InputConn then
		self.InputConn:Disconnect()
		self.InputConn = nil
	end
	if not self.Root then return end
	self.Root.Visible = active
	if active then
		self:_layout()
		self:Render()
		self.InputConn = UserInputService.InputBegan:Connect(function(input, processed)
			if processed or not self.Active then return end
			if input.KeyCode == Enum.KeyCode.ButtonL1 then
				self:_stepCategory(-1)
			elseif input.KeyCode == Enum.KeyCode.ButtonR1 then
				self:_stepCategory(1)
			end
		end)
		-- Every open asks the server again (LockerSync may have fired before this client listened).
		if self.Cc then self.Cc:Refresh() end
	else
		self:_clearPreview()
		if self.SearchBox:IsFocused() then self.SearchBox:ReleaseFocus() end
		local sel = GuiService.SelectedObject
		if sel and self.Root:IsAncestorOf(sel) then GuiService.SelectedObject = nil end
	end
end

function LockerScreen:Destroy()
	self:SetActive(false)
	self:_clearPreview()
	if self.InputConn then
		self.InputConn:Disconnect()
		self.InputConn = nil
	end
	for _, c in ipairs(self.Conns) do c:Disconnect() end
	self.Conns = {}
	if self.Root then
		-- Selection templates live under the ScreenGui, not under the root: remove them explicitly.
		for _, d in ipairs(self.Root:GetDescendants()) do
			if d:IsA('GuiButton') and d.SelectionImageObject then d.SelectionImageObject:Destroy() end
		end
		self.Root:Destroy()
		self.Root = nil
	end
	self.Cc = nil
end

-- ARCHITECTURE 55: standalone preview for the SHOP detail panel. The host is a LockerScreen-shaped table, so the
-- PREVIEW builders run unchanged (self:_own / _loop / _bob / _glint / _playerIcon / _clearPreview).
local PreviewHost = {}
PreviewHost.__index = LockerScreen

function LockerScreen.NewPreview(stage, cosmeticController)
	local host = setmetatable({
		Stage = stage, Cc = cosmeticController, G = UIKit.IsPhone() and PHONE or DESKTOP,
		PreviewTrove = {}, Destroyed = false,
	}, PreviewHost)
	local api = {}
	function api.Show(item)
		if host.Destroyed or type(item) ~= 'table' or stage == nil or stage.Parent == nil then return false end
		host:_clearPreview()
		local builder = PREVIEW[item.category]
		if not builder then return false end
		local W, H = host:_stageSize()
		local ok, err = pcall(builder, host, stage, item, W, H)
		if not ok then
			warn('[PixelRoyale] preview failed: ' .. tostring(err))
			return false
		end
		return true
	end
	function api.Clear()
		if not host.Destroyed then host:_clearPreview() end
	end
	function api.Destroy()
		if host.Destroyed then return end
		host:_clearPreview()
		host.Destroyed = true
		host.Stage = nil
	end
	return api
end

-- Card art for any catalog item (the locker card rules, no copy).
function LockerScreen.MountCardArt(parent, item, w, h)
	if type(item) ~= 'table' or parent == nil then return end
	LockerScreen._mountCardArt(LockerScreen, parent, item, w, h)
end

return LockerScreen