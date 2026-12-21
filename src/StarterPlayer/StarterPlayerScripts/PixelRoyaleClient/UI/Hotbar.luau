-- Hotbar: bottom-centre inventory bar for the HUD (ARCHITECTURE section 19, 33).
-- Six slots (pickaxe + 5), ammo line, use/reload progress bar, interact prompt and chest odds line.
-- Event-driven: InventoryController.Changed, CombatController.InteractTargetChanged, the prompt target's
-- AncestryChanged, and HUDScreen calls on Alive / input-mode changes. Per frame only while a use, reload or chest
-- hold is active. Slot taps call InputController:VirtualAction("SlotN", true/false) and do nothing if it is missing.
-- Glyphs follow UserInputService.PreferredInput (never TouchEnabled / LastInputType).
-- Side-effect free at require time. ItemConfig, SpriteForge and the controllers are looked up lazily and nil-guarded.
local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local UserInputService = game:GetService('UserInputService')

local Theme = require(script.Parent.Theme)
local KeyNames = require(script.Parent.KeyNames)
local SettingsCore = require(ReplicatedStorage.PixelRoyale.SettingsCore)
local UIKit = require(script.Parent.UIKit)
local Colors = Theme.Colors

-- UIKit.TextLabel with fixed pixel text (TextScaled left off): scaled labels were measured stuck at 8 px in Edit.
-- The HUD UIScale still scales everything.
local function textLabel(props)
	local label = UIKit.TextLabel(props)
	label.TextScaled = false
	label.TextSize = props.MaxTextSize or 28
	return label
end

local SLOT_COUNT = 6
local SLOT_SIZE = 96
local SLOT_RAISE = 6
local SLOT_GAP = 8
local STACK_WIDTH = 800
local PROMPT_WIDTH = 616 -- as wide as the six slots, so it never reaches the health box
local ICON_MAX = 62
local RAISE_TIME = 0.08
local NAVY = Color3.fromRGB(16, 18, 40)
local NAVY_INNER = Color3.fromRGB(30, 32, 70)
local EMPTY_BORDER = Color3.fromRGB(64, 62, 92)

-- Only used when ItemConfig is not available yet.
local FALLBACK_RARITY = {
	Common = Color3.fromRGB(176, 176, 176),
	Uncommon = Color3.fromRGB(88, 200, 72),
	Rare = Color3.fromRGB(64, 150, 255),
	Epic = Color3.fromRGB(176, 80, 240),
	Legendary = Color3.fromRGB(255, 176, 40),
}
local FALLBACK_AMMO = { PixelPistol = 'Light', RapidRepeater = 'Light', BurstBlaster = 'Medium', ScatterCannon = 'Shells', LongLaser = 'Heavy' }


local cache = {}
local function lazy(key, getModule)
	local hit = cache[key]
	if hit == nil then
		local ok, mod = pcall(getModule)
		hit = (ok and mod) or false
		cache[key] = hit
	end
	return hit or nil
end

local function itemConfig()
	return lazy('ItemConfig', function()
		return require(ReplicatedStorage.PixelRoyale.Config.ItemConfig)
	end)
end

local function spriteRenderer()
	return lazy('SpriteRenderer', function()
		return require(ReplicatedStorage.PixelRoyale.Sprites.SpriteRenderer)
	end)
end


local function rarityColor(rarity)
	local cfg = itemConfig()
	local colors = cfg and cfg.RarityColors
	return (colors and colors[rarity]) or FALLBACK_RARITY[rarity] or FALLBACK_RARITY.Common
end

local function itemDef(itemId)
	local cfg = itemConfig()
	local items = cfg and cfg.Items
	return (items and items[itemId]) or nil
end

local function isWeapon(spec)
	local def = itemDef(spec.itemId)
	if def then
		return def.kind == 'Weapon'
	end
	return spec.mag ~= nil
end

local function ammoType(spec)
	local def = itemDef(spec.itemId)
	if def and def.ammo then
		return def.ammo
	end
	return FALLBACK_AMMO[spec.itemId]
end

-- Cosmetic skin key for an item icon: weapons use the local player's BlasterSkin attribute, the pickaxe uses
-- PickaxeSkin. nil (no override) when the attribute is unset or the item is neither.
local function skinFor(spec)
	local def = itemDef(spec.itemId)
	local attr = nil
	if def and def.kind == 'Weapon' then
		attr = 'BlasterSkin'
	elseif spec.itemId == 'Pickaxe' then
		attr = 'PickaxeSkin'
	end
	if attr == nil then
		return nil
	end
	local player = Players.LocalPlayer
	local value = player and player:GetAttribute(attr)
	if type(value) == 'string' and value ~= '' then
		return value
	end
	return nil
end

local function specKey(spec)
	if spec == nil then
		return ''
	end
	return tostring(spec.itemId) .. '|' .. tostring(spec.rarity or 'Common') .. '|' .. tostring(skinFor(spec) or '')
end

local function countText(spec)
	if spec == nil then
		return ''
	end
	if isWeapon(spec) then
		return spec.mag ~= nil and tostring(spec.mag) or ''
	end
	if spec.count ~= nil then
		return 'x' .. tostring(spec.count)
	end
	return ''
end

-- Odds row: 'COMMON 40%   UNCOMMON 35% ...', each rarity in its own colour.
local function formatOdds(odds)
	local parts = {}
	for _, row in ipairs(odds) do
		if type(row) == 'table' and type(row.rarity) == 'string' then
			local pct = tonumber(row.percent) or 0
			local color = rarityColor(row.rarity)
			table.insert(parts, string.format('<font color="#%s">%s %g%%</font>', color:ToHex(), string.upper(row.rarity), pct))
		end
	end
	return table.concat(parts, '   ')
end

-- Fills the slot icon from SpriteForge.BuildItem (integer scale when it fits, fractional otherwise).
local function mountIcon(slot, spec)
	local renderer = spriteRenderer()
	local sprites = UIKit.Sprites()
	local forge = sprites and sprites.Forge
	if not renderer or not forge or type(forge.BuildItem) ~= 'function' then
		return
	end
	local ok, set = pcall(forge.BuildItem, spec.itemId, spec.rarity or 'Common', skinFor(spec))
	if not ok or type(set) ~= 'table' or not set.width or not set.height then
		return
	end
	local scale = ICON_MAX / math.max(set.width, set.height)
	if scale >= 1 then
		scale = math.floor(scale)
	end
	slot.Icon.Size = UDim2.fromOffset(set.width * scale, set.height * scale)
	local okMount, handle = pcall(renderer.Mount, slot.Icon, set, 'default', 1)
	if okMount then
		slot.Handle = handle
	end
end

local function makeSlot(parent, index)
	local container = UIKit.Frame({ Name = 'Slot' .. index, Size = UDim2.new(0, SLOT_SIZE, 1, 0), Transparency = 1, LayoutOrder = index, ZIndex = 6, Parent = parent })
	local body = UIKit.Frame({ Name = 'Body', AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 0, 1, 0), Size = UDim2.fromOffset(SLOT_SIZE, SLOT_SIZE), Color = NAVY, ZIndex = 7, Parent = container })
	local stroke = UIKit.Stroke(body, EMPTY_BORDER, 3)
	local inner = UIKit.Frame({ Name = 'Inner', Position = UDim2.fromOffset(4, 4), Size = UDim2.new(1, -8, 1, -8), Color = NAVY_INNER, ZIndex = 8, Parent = body })
	local innerStroke = UIKit.Stroke(inner, EMPTY_BORDER, 2)
	local icon = UIKit.Frame({ Name = 'Icon', AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, -2), Size = UDim2.fromOffset(ICON_MAX, ICON_MAX), Transparency = 1, ZIndex = 9, Parent = inner })
	local num = textLabel({ Name = 'Num', Text = tostring(index), Size = UDim2.fromOffset(20, 22), Position = UDim2.fromOffset(8, 4), XAlign = Enum.TextXAlignment.Left, TextColor = Colors.Gold, MaxTextSize = 20, ZIndex = 11, Parent = body })
	local count = textLabel({ Name = 'Count', Text = '', AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -8, 1, -6), Size = UDim2.fromOffset(72, 22), XAlign = Enum.TextXAlignment.Right, TextColor = Colors.White, MaxTextSize = 20, ZIndex = 11, Parent = body })
	-- Transparent tap target above everything in the slot (tap = select, same as the number key).
	local tap = Instance.new('TextButton')
	tap.Name = 'Tap'
	tap.Text = ''
	tap.AutoButtonColor = false
	tap.BackgroundTransparency = 1
	tap.BorderSizePixel = 0
	tap.Size = UDim2.fromScale(1, 1)
	tap.ZIndex = 14
	tap.Parent = body
	return {
		Container = container,
		Body = body,
		Stroke = stroke,
		InnerStroke = innerStroke,
		Icon = icon,
		Num = num,
		Count = count,
		Tap = tap,
		Handle = nil,
		SpecKey = '',
		Raised = false,
	}
end

local Hotbar = {}
Hotbar.__index = Hotbar

-- 'Touch', 'Gamepad' or 'Keyboard' from PreferredInput only.
function Hotbar.Mode()
	local ok, pref = pcall(function()
		return UserInputService.PreferredInput
	end)
	if ok and pref == Enum.PreferredInput.Touch then
		return 'Touch'
	end
	if ok and pref == Enum.PreferredInput.Gamepad then
		return 'Gamepad'
	end
	return 'Keyboard'
end

-- Short label of the first key of a binding list for a mode (KeyNames.Short): keyboard = first keyboard or mouse key,
-- gamepad = first pad button, touch = 'TAP'. '' when the list has no key for the mode: no hint is shown then.
function Hotbar.Glyph(list, mode, fallbackKey)
	if mode == 'Touch' then
		return 'TAP'
	end
	local want = if mode == 'Gamepad' then 'pad' else 'kb'
	if type(list) == 'table' then
		for _, input in ipairs(list) do
			if SettingsCore.DeviceOf(input) == want then
				return KeyNames.Short(input)
			end
		end
	end
	return fallbackKey or ''
end

-- '[K] ' for a binding list in a mode, or '' when the action has no key.
function Hotbar.Hint(list, mode)
	local glyph = Hotbar.Glyph(list, mode)
	if glyph == '' then
		return ''
	end
	return '[' .. glyph .. '] '
end

-- Live bindings of an action (InputController.ActionKeys), or {} before the input exists.
function Hotbar:_actionKeys(id: string)
	local input = self.Registry and self.Registry.InputController
	local keys = input and input.ActionKeys
	return (keys and keys[id]) or {}
end

-- Slot numbers show the key of each item slot. Touch shows the plain number; a slot without a key shows nothing.
function Hotbar:_refreshKeys()
	local mode = Hotbar.Mode()
	for i, slot in self.Slots do
		if slot.Num then
			if mode == 'Touch' then
				slot.Num.Text = tostring(i)
			else
				slot.Num.Text = Hotbar.Glyph(self:_actionKeys('Slot' .. tostring(i)), mode)
			end
		end
	end
end

function Hotbar.new(root, registry)
	local self = setmetatable({}, Hotbar)
	self.Registry = registry
	self.Snapshot = nil
	self.Alive = false
	self.PromptInfo = nil
	self.TargetConn = nil
	self.Slots = {}
	self.Wired = { Inventory = false, Combat = false }
	-- Key hints read the live bindings and refresh when they change (settings menu, saved settings).
	local input = registry and registry.InputController
	if input and input.BindingsChanged then
		self.BindConn = input.BindingsChanged:Connect(function()
			self:_refreshKeys()
			self:RenderPrompt()
			self:Refresh()
		end)
	end
	-- Skin attributes: rebuild the icons when the local player's blaster or pickaxe skin changes.
	self.SkinConns = {}
	local localPlayerRef = Players.LocalPlayer
	if localPlayerRef then
		for _, attr in ipairs({ 'BlasterSkin', 'PickaxeSkin' }) do
			table.insert(self.SkinConns, localPlayerRef:GetAttributeChangedSignal(attr):Connect(function()
				self:Refresh()
			end))
		end
	end

	-- Bottom stack LayoutOrder (all unique): prompt 1, use/reload bar 2, ammo line 3, build banner 4, hotbar row 5 (bottom). Hidden unless Alive.
	local stack = UIKit.Frame({ Name = 'BottomStack', AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -24), Size = UDim2.fromOffset(STACK_WIDTH, 0), Transparency = 1, ZIndex = 6, Parent = root })
	stack.AutomaticSize = Enum.AutomaticSize.Y
	stack.Visible = false
	self.Stack = stack
	local stackLayout = Instance.new('UIListLayout')
	stackLayout.SortOrder = Enum.SortOrder.LayoutOrder
	stackLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	stackLayout.Padding = UDim.new(0, 6)
	stackLayout.Parent = stack

	-- Interact prompt block (plate, hold bar and odds line for chests).
	local promptBlock = UIKit.Frame({ Name = 'Prompt', Size = UDim2.fromOffset(PROMPT_WIDTH, 0), Transparency = 1, LayoutOrder = 1, ZIndex = 6, Parent = stack })
	promptBlock.AutomaticSize = Enum.AutomaticSize.Y
	promptBlock.Visible = false
	self.PromptBlock = promptBlock
	local blockLayout = Instance.new('UIListLayout')
	blockLayout.SortOrder = Enum.SortOrder.LayoutOrder
	blockLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	blockLayout.Padding = UDim.new(0, 4)
	blockLayout.Parent = promptBlock
	local plate = UIKit.Frame({ Name = 'Plate', Size = UDim2.new(1, 0, 0, 34), Color = NAVY, LayoutOrder = 1, ZIndex = 7, Parent = promptBlock })
	self.PromptStroke = UIKit.Stroke(plate, EMPTY_BORDER, 3)
	self.PromptLabel = textLabel({ Name = 'Text', Size = UDim2.new(1, -16, 1, 0), Position = UDim2.fromOffset(8, 0), MaxTextSize = 24, ZIndex = 8, Parent = plate })
	self.HoldRoot, self.HoldFill = UIKit.Bar({ Name = 'Hold', Size = UDim2.new(1, 0, 0, 16), Segments = 10, Color = Colors.Gold, LayoutOrder = 2, ZIndex = 7, Parent = promptBlock })
	self.HoldRoot.Visible = false
	self.OddsLabel = textLabel({ Name = 'Odds', Size = UDim2.new(1, 0, 0, 0), MaxTextSize = 20, LayoutOrder = 3, ZIndex = 7, Parent = promptBlock })
	self.OddsLabel.RichText = true
	self.OddsLabel.TextWrapped = true
	self.OddsLabel.AutomaticSize = Enum.AutomaticSize.Y
	self.OddsLabel.Visible = false

	-- Use / reload progress.
	self.ProgressRoot, self.ProgressFill = UIKit.Bar({ Name = 'Progress', Size = UDim2.fromOffset(360, 24), Segments = 12, Color = Colors.HealthGreen, LayoutOrder = 2, ZIndex = 6, Parent = stack })
	self.ProgressRoot.Visible = false
	self.ProgressText = textLabel({ Name = 'Text', Size = UDim2.fromScale(1, 1), MaxTextSize = 18, ZIndex = 12, Parent = self.ProgressRoot })

	-- Ammo line (weapons only).
	self.AmmoLabel = textLabel({ Name = 'Ammo', Size = UDim2.new(1, 0, 0, 22), MaxTextSize = 20, LayoutOrder = 3, ZIndex = 6, Parent = stack })
	self.AmmoLabel.RichText = true
	self.AmmoLabel.Visible = false

	-- Hotbar row, slots bottom-aligned so the selected slot can rise by SLOT_RAISE.
	local bar = UIKit.Frame({ Name = 'Hotbar', Size = UDim2.new(1, 0, 0, SLOT_RAISE + SLOT_SIZE), Transparency = 1, LayoutOrder = 5, ZIndex = 6, Parent = stack })
	local barLayout = Instance.new('UIListLayout')
	barLayout.FillDirection = Enum.FillDirection.Horizontal
	barLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	barLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	barLayout.SortOrder = Enum.SortOrder.LayoutOrder
	barLayout.Padding = UDim.new(0, SLOT_GAP)
	barLayout.Parent = bar
	for i = 1, SLOT_COUNT do
		local slot = makeSlot(bar, i)
		self.Slots[i] = slot
		slot.Tap.Activated:Connect(function()
			self:_tapSlot(i)
		end)
	end
	return self
end

-- Bottom stack geometry (logical px). spec nil = desktop: 800 wide, centred, 96 px slots, 8 px gaps.
-- spec = touch band from HUDScreen:_touchHotbarSpec { width, centreX (from the left), slot, gap }, so the stack sits
-- left of the touch buttons (ARCHITECTURE 38). Slot size changes the container, body and row height.
function Hotbar:SetLayout(spec)
	local width = spec and spec.width or STACK_WIDTH
	local slot = spec and spec.slot or SLOT_SIZE
	local gap = spec and spec.gap or SLOT_GAP
	if spec then
		self.Stack.Position = UDim2.new(0, spec.centreX, 1, -24)
	else
		self.Stack.Position = UDim2.new(0.5, 0, 1, -24)
	end
	self.Stack.Size = UDim2.fromOffset(width, 0)
	self.PromptBlock.Size = UDim2.fromOffset(math.min(PROMPT_WIDTH, width), 0)
	local bar = self.Stack:FindFirstChild("Hotbar")
	if bar then
		bar.Size = UDim2.new(1, 0, 0, SLOT_RAISE + slot)
		local layout = bar:FindFirstChildOfClass("UIListLayout")
		if layout then
			layout.Padding = UDim.new(0, gap)
		end
	end
	for _, s in self.Slots do
		s.Container.Size = UDim2.new(0, slot, 1, 0)
		s.Body.Size = UDim2.fromOffset(slot, slot)
	end
end

-- Slot tap: press and release the same virtual action as the number key (Slot1-6 equip, Slot1-3 pick materials in
-- build mode). Does nothing if InputController has no VirtualAction.
function Hotbar:_tapSlot(index)
	local inp = self.Registry and self.Registry.InputController
	if type(inp) ~= 'table' or type(inp.VirtualAction) ~= 'function' then
		return
	end
	local name = 'Slot' .. tostring(index)
	pcall(inp.VirtualAction, inp, name, true)
	pcall(inp.VirtualAction, inp, name, false)
end

function Hotbar:RenderSlot(index, spec, selected)
	local slot = self.Slots[index]
	local color = spec and rarityColor(spec.rarity or 'Common') or EMPTY_BORDER
	slot.Stroke.Color = selected and Colors.BorderGold or color
	slot.InnerStroke.Color = color
	slot.Body.BackgroundTransparency = spec and 0 or 0.35
	local key = specKey(spec)
	if key ~= slot.SpecKey then
		slot.SpecKey = key
		if slot.Handle then
			slot.Handle:Destroy()
			slot.Handle = nil
		end
		if spec then
			mountIcon(slot, spec)
		end
	end
	slot.Count.Text = countText(spec)
	if selected ~= slot.Raised then
		slot.Raised = selected
		UIKit.Tween(slot.Body, { Position = UDim2.new(0, 0, 1, selected and -SLOT_RAISE or 0) }, RAISE_TIME)
	end
end

function Hotbar:RenderAmmo()
	local snap = self.Snapshot
	local selected = snap and math.floor(tonumber(snap.selected) or 1) or 1
	local spec = snap and type(snap.slots) == 'table' and snap.slots[selected] or nil
	if type(spec) ~= 'table' or not isWeapon(spec) then
		self.AmmoLabel.Visible = false
		return
	end
	local kind = ammoType(spec)
	local reserve = (kind and type(snap.ammo) == 'table' and tonumber(snap.ammo[kind])) or 0
	self.AmmoLabel.Visible = true
	self.AmmoLabel.Text = string.format('MAG <font color="#FFD54A">%d</font>   |   RESERVE <font color="#FFD54A">%d</font>', math.floor(tonumber(spec.mag) or 0), math.floor(reserve))
end

-- Use / reload progress; only does work while a use or reload is in the snapshot (times are workspace:GetServerTimeNow()).
function Hotbar:RenderProgress()
	local snap = self.Snapshot
	local label, startAt, endAt, color
	if snap and type(snap.using) == 'table' then
		local def = itemDef(snap.using.itemId)
		label = string.upper(def and def.name or tostring(snap.using.itemId))
		startAt, endAt = snap.using.startedAt, snap.using.endsAt
		color = Colors.HealthGreen
	elseif snap and type(snap.reloading) == 'table' then
		label = 'RELOADING'
		startAt, endAt = snap.reloading.startedAt, snap.reloading.endsAt
		color = Colors.Gold
	end
	if not label or type(startAt) ~= 'number' or type(endAt) ~= 'number' then
		if self.ProgressRoot.Visible then
			self.ProgressRoot.Visible = false
		end
		return
	end
	local duration = endAt - startAt
	local fraction = duration > 0 and (workspace:GetServerTimeNow() - startAt) / duration or 1
	self.ProgressRoot.Visible = true
	local phone = UIKit.IsPhone()
	self.ProgressRoot.Size = UDim2.fromOffset(phone and 420 or 360, phone and 36 or 24)
	self.ProgressText.TextSize = phone and UIKit.PhoneText.Primary or 18
	self.ProgressFill.BackgroundColor3 = color
	self.ProgressText.Text = label
	UIKit.SetBar(self.ProgressFill, fraction, true)
end

function Hotbar:Refresh()
	self:_refreshKeys()
	local snap = self.Snapshot
	if not snap then
		return
	end
	local selected = math.floor(tonumber(snap.selected) or 1)
	local slots = type(snap.slots) == 'table' and snap.slots or {}
	for i = 1, SLOT_COUNT do
		local spec = slots[i]
		if type(spec) ~= 'table' then
			spec = nil
		end
		self:RenderSlot(i, spec, i == selected)
	end
	self:RenderAmmo()
	self:RenderProgress()
end

function Hotbar:SetSnapshot(snapshot)
	if type(snapshot) ~= 'table' then
		return
	end
	self.Snapshot = snapshot
	self:Refresh()
end

-- '[E] PICK UP X' (keyboard), '[Y] PICK UP X' (gamepad), 'TAP USE PICK UP X' (touch).
function Hotbar:_promptText(info)
	local mode = Hotbar.Mode()
	local label = string.upper(tostring(info.label or ''))
	if mode == 'Touch' then
		return 'TAP USE ' .. label
	end
	return Hotbar.Hint(self:_actionKeys('Interact'), mode) .. label
end

function Hotbar:RenderPrompt()
	local info = self.PromptInfo
	local instance = type(info) == 'table' and info.instance or nil
	local valid = type(info) == 'table' and self.Alive and (instance == nil or instance.Parent ~= nil)
	if not valid then
		self.PromptBlock.Visible = false
		return
	end
	local color = rarityColor(info.rarity or 'Common')
	self.PromptBlock.Visible = true
	-- Phone: prompt text 26 px authored (14.3 px rendered) in a 40 px plate. Desktop keeps 24 px in 34 px.
	local phone = UIKit.IsPhone()
	self.PromptLabel.TextSize = phone and UIKit.PhoneText.Primary or 24
	self.PromptLabel.Parent.Size = UDim2.new(1, 0, 0, phone and 40 or 34)
	self.PromptLabel.Text = self:_promptText(info)
	self.PromptLabel.TextColor3 = color
	self.PromptStroke.Color = color
	local isChest = info.kind == 'Chest'
	self.HoldRoot.Visible = isChest
	local hasOdds = isChest and type(info.odds) == 'table' and #info.odds > 0
	self.OddsLabel.Visible = hasOdds == true
	if hasOdds then
		self.OddsLabel.Text = formatOdds(info.odds)
	end
end

-- Watches the prompt's target so the prompt hides when the target is removed (no polling).
function Hotbar:_watchTarget(info)
	if self.TargetConn then
		self.TargetConn:Disconnect()
		self.TargetConn = nil
	end
	local instance = type(info) == 'table' and info.instance or nil
	if typeof(instance) == 'Instance' then
		self.TargetConn = instance.AncestryChanged:Connect(function()
			self:RenderPrompt()
		end)
	end
end

-- Per frame: progress bar and chest hold bar (only while visible).
function Hotbar:Frame()
	if not self.Alive then
		return
	end
	self:RenderProgress()
	if self.HoldRoot.Visible then
		local combat = self.Registry and self.Registry.CombatController
		if combat and combat.GetHoldProgress then
			local ok, p = pcall(combat.GetHoldProgress, combat)
			if ok and type(p) == 'number' then
				UIKit.SetBar(self.HoldFill, p, true)
			end
		end
	end
end

-- Alive gate and prompt validity. Called by HUDScreen on Alive and input-mode changes.
function Hotbar:Update()
	local player = Players.LocalPlayer
	local alive = player ~= nil and player:GetAttribute('Alive') == true
	if alive ~= self.Alive then
		self.Alive = alive
		self.Stack.Visible = alive
		if alive then
			self:Refresh()
		end
	end
	self:RenderPrompt()
end

function Hotbar:Wire()
	local registry = self.Registry or {}
	if not self.Wired.Inventory then
		local inv = registry.InventoryController
		if inv and inv.Changed then
			self.Wired.Inventory = true
			inv.Changed:Connect(function(snapshot)
				self:SetSnapshot(snapshot)
			end)
			if inv.GetSnapshot then
				local ok, snap = pcall(inv.GetSnapshot, inv)
				if ok then
					self:SetSnapshot(snap)
				end
			end
		end
	end
	if not self.Wired.Combat then
		local combat = registry.CombatController
		if combat and combat.InteractTargetChanged then
			self.Wired.Combat = true
			combat.InteractTargetChanged:Connect(function(info)
				self.PromptInfo = info
				self:_watchTarget(info)
				self:RenderPrompt()
			end)
		end
	end
end

function Hotbar:Start()
	self:Wire()
	-- Controllers may finish their Start after the HUD: retry briefly until both are wired.
	task.spawn(function()
		for _ = 1, 60 do
			if self.Wired.Inventory and self.Wired.Combat then
				return
			end
			task.wait(0.25)
			self:Wire()
		end
	end)
end

return Hotbar
