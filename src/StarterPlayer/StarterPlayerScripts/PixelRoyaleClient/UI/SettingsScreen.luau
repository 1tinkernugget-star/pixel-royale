-- SettingsScreen (client, UI; ARCHITECTURE 74): the settings menu. Opened by the lobby SETTINGS button (UI.SettingsPanel), by the
-- OpenSettings action (P, controller View / X) and by the gear button in a match. Independent of the lobby / HUD rules: it opens
-- on top of anything and never closes by itself. Values: SettingsController's draft (Set / Apply / Discard / Reset) and
-- SettingsState for what is in force. Without SettingsController the defaults are shown and nothing can be saved.
-- Screen interface (UIController): Init, Start, SetVisible(v) (= the gear button may show), Open(tabId?), Close(force?), Toggle(),
-- IsOpen, Destroy(). Studio test events in PlayerGui.PR_DevClient: SettingsOpen(tabId?), SettingsClose, SettingsTouchEdit(true).
local Players = game:GetService('Players')
local GuiService = game:GetService('GuiService')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local RunService = game:GetService('RunService')
local UserInputService = game:GetService('UserInputService')

local UIKit = require(script.Parent.UIKit)
local PageKit = require(script.Parent.PageKit)
local Rows = require(script.Parent.SettingsRows)
local Theme = require(script.Parent.Theme)
local Trove = require(ReplicatedStorage.PixelRoyale.Util.Trove)
local Config = require(ReplicatedStorage.PixelRoyale.Config.SettingsConfig)
local Core = require(ReplicatedStorage.PixelRoyale.SettingsCore)
local State = require(ReplicatedStorage.PixelRoyale.SettingsState)
local Attr = require(ReplicatedStorage.PixelRoyale.Constants).CosmeticAttr

local Colors = Theme.Colors
local M = 8 -- inner margin of the panel (logical px)
local PENDING_TIMEOUT = 3 -- seconds before the owner switch works again when the server does not answer
local OWNER_HINT = 'Every skin, blaster, pickaxe, wall, emote, effect, banner and icon is yours while this is on. '
	.. 'Turn it off to go back to your real collection. Only you can see this.'

local TAB_ORDER = { 'Audio', 'Graphics', 'Gameplay', 'Controls' }
local TAB_NAMES = { Audio = 'AUDIO', Graphics = 'GRAPHICS', Gameplay = 'GAMEPLAY', Controls = 'CONTROLS', Owner = 'OWNER' }
local BIND_TEXT = {
	RESERVED = 'THAT KEY IS RESERVED',
	FIXED = 'THAT KEY CANNOT BE CHANGED',
	DEVICE = 'THAT KEY DOES NOT WORK HERE',
	NEEDED = 'THAT ACTION NEEDS A KEY',
	CONFLICT = 'THAT KEY IS IN USE',
}
local SAVE_TEXT = {
	NOT_READY = 'SERVER NOT READY, TRY AGAIN',
	RATE = 'SAVED TOO OFTEN, WAIT',
}

local SettingsScreen = { Name = 'SettingsScreen' }

local function grantLabel(): string
	local ok, cfg = pcall(function() return require(ReplicatedStorage.PixelRoyale.Config.EconomyConfig) end)
	local grant = if ok and type(cfg) == 'table' then cfg.OwnerGrant else nil
	if type(grant) ~= 'table' then return '+ COINS AND GEMS' end
	return string.format('+%s COINS AND %s GEMS', PageKit.Commas(grant.Coins), PageKit.Commas(grant.Gems))
end

local function actionName(id: string): string
	for _, group in ipairs(Config.ActionGroups) do
		for _, a in ipairs(group.actions) do
			if a.id == id then return a.name end
		end
	end
	return id
end

-- Controller selection stays inside this frame (vault: Gamepad and Console UX, rule 2).
local function trapSelection(frame: GuiObject)
	frame.SelectionGroup = true
	frame.SelectionBehaviorUp = Enum.SelectionBehavior.Stop
	frame.SelectionBehaviorDown = Enum.SelectionBehavior.Stop
	frame.SelectionBehaviorLeft = Enum.SelectionBehavior.Stop
	frame.SelectionBehaviorRight = Enum.SelectionBehavior.Stop
end

-- The dark layer behind a window. It reaches past the safe area, so the strip under the Roblox top bar is dark too.
local function dimBehind(parent: GuiObject, transparency: number, z: number)
	UIKit.Frame({ Name = 'Dim', Position = UDim2.fromOffset(-400, -300), Size = UDim2.new(1, 800, 1, 600), Color = Colors.Shadow, Transparency = transparency, ZIndex = z, Parent = parent })
end

local function listen(self, conn)
	if conn then table.insert(self.Conns, conn) end
end

---------------------------------------------------------------------------
-- Lifecycle (screen interface)
---------------------------------------------------------------------------

function SettingsScreen:Init(registry, playerGui)
	self.Registry = registry
	self.PlayerGui = playerGui
	self.Conns = {}
	self.DevEvents = {}
	self.Rows = {}
	self.IsOpen = false
	self.HudShown = false
	self.Tab = 'Audio'
	self.Busy = false
	self.Message = nil
	self.MessageToken = 0
	self.Capture = nil
	self.Queued = false
	self.OwnerPending = false
	self.GrantPending = false
	self.Phone = false
	self.LayoutSig = nil
	self.PhoneOverride = nil -- Studio checks only
	self.TestDevices = nil -- Studio checks only: { kb = bool, pad = bool }
	self.TestTouch = nil -- Studio checks only

	local gui = UIKit.ScreenGui('PR_Settings', playerGui)
	gui.ClipToDeviceSafeArea = false -- the dark layer also covers the strips beside a phone's notch
	gui.DisplayOrder = 59 -- above the touch controls (45) and the HUD, below the transitions (60)
	self.Gui = gui

	local overlay = UIKit.Frame({ Name = 'Overlay', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 2, Visible = false, Parent = gui })
	overlay.Active = true -- swallows clicks meant for the lobby or the match behind it
	trapSelection(overlay)
	dimBehind(overlay, 0.45, 2)
	self.Overlay = overlay
	local panel, content = UIKit.Panel({ Name = 'Panel', AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), ZIndex = 4, Parent = overlay })
	self.Panel = panel
	self.Content = content

	self.Title = PageKit.Label(content, { name = 'Title', text = 'SETTINGS', size = 28, color = Colors.Gold, x = 0, y = 0, w = 300, h = 40, z = 8 })
	self.TabHost = UIKit.Frame({ Name = 'Tabs', Transparency = 1, ZIndex = 8, Parent = content })
	self.CloseBtn, self.CloseFace = PageKit.Button(content, { name = 'Close', x = 0, y = 0, w = 48, h = 48, text = 'X', size = 20, color = Colors.Red, z = 9, sound = 'UiBack', onPress = function() self:Close() end })
	self.Body = UIKit.Frame({ Name = 'Body', Transparency = 1, ZIndex = 6, Parent = content })
	self.Footer = UIKit.Frame({ Name = 'Footer', Transparency = 1, ZIndex = 6, Parent = content })
	self.MatchLabel = PageKit.Label(self.Footer, { name = 'Match', text = 'THE MATCH KEEPS RUNNING', size = 20, color = Colors.White, x = 0, y = 0, w = 400, h = 24, z = 8 })
	self.StatusLabel = PageKit.Label(self.Footer, { name = 'Status', text = '', size = 20, color = Colors.Gold, x = 0, y = 0, w = 400, h = 24, z = 8 })
	self.ResetBtn, self.ResetFace = PageKit.Button(self.Footer, { name = 'Reset', x = 0, y = 0, w = 260, h = 48, text = 'RESET TO DEFAULT', size = 20, color = Colors.Purple, z = 9, onPress = function() self:_askReset() end })
	self.ApplyBtn, self.ApplyFace = PageKit.Button(self.Footer, { name = 'Apply', x = 0, y = 0, w = 180, h = 48, text = 'APPLY', size = 20, color = Colors.Green, z = 9, onPress = function() self:_save(false) end })

	self:_buildGear(gui)
	self:_layout()
end

function SettingsScreen:Start()
	local ctl = self:_ctl()
	if ctl then
		if ctl.Changed then listen(self, ctl.Changed:Connect(function() self:_queue() end)) end
		if ctl.Saved then listen(self, ctl.Saved:Connect(function() self:_queue() end)) end
		if type(ctl.Loaded) == 'table' and ctl.Loaded.Connect then listen(self, ctl.Loaded:Connect(function() self:_queue() end)) end
	end
	listen(self, State.Changed:Connect(function() self:_queue() end))

	local ic = self.Registry and self.Registry.InputController
	if ic and ic.ActionBegan then
		listen(self, ic.ActionBegan:Connect(function(action)
			if action == 'OpenSettings' then self:Toggle() end
		end))
	end
	if ic and ic.BindingsChanged then listen(self, ic.BindingsChanged:Connect(function() self:_queue() end)) end
	listen(self, UserInputService.InputBegan:Connect(function(input) self:_onKey(input) end))

	local player = Players.LocalPlayer
	if player then
		listen(self, player:GetAttributeChangedSignal(Attr.IsOwner):Connect(function() self:_onOwnerChanged() end))
		listen(self, player:GetAttributeChangedSignal(Attr.OwnerUnlockAll):Connect(function()
			self.OwnerPending = false
			self:_queue()
		end))
		-- The owner grant is done when the Coins attribute moves (or after the timeout).
		listen(self, player:GetAttributeChangedSignal('Coins'):Connect(function()
			if self.GrantPending then
				self.GrantPending = false
				self.GrantToken = nil
				self:_queue()
			end
		end))
	end

	-- The match line of the footer follows the Phase state.
	task.spawn(function()
		local pr = ReplicatedStorage:WaitForChild('PixelRoyale', 30)
		local state = pr and pr:WaitForChild('State', 30)
		if state and self.Gui then
			listen(self, state.AttributeChanged:Connect(function(name)
				if name == 'Phase' then self:_queue() end
			end))
		end
	end)

	-- Gear button: follows the HUD chips it sits under, and the viewport.
	local hud = self:_screen('HUDScreen')
	local chips = hud and hud.Chips or nil
	if chips then
		listen(self, chips:GetPropertyChangedSignal('Position'):Connect(function() self:_placeGear() end))
		listen(self, chips:GetPropertyChangedSignal('Size'):Connect(function() self:_placeGear() end))
	end
	listen(self, UIKit.OnViewport(function() self:_queue() end))
	-- Another device: the touch rows and the key columns differ, and a controller needs a selection.
	local function deviceChanged()
		if self.Gui == nil then return end
		self.BodyTab = nil
		self:_updateGear()
		if self.IsOpen and self.Capture == nil then
			self:_buildBody()
			if self.Dialog == nil and GuiService.SelectedObject == nil then self:_focusFirst() end
		end
	end
	listen(self, UserInputService:GetPropertyChangedSignal('PreferredInput'):Connect(deviceChanged))
	listen(self, UserInputService:GetPropertyChangedSignal('GamepadEnabled'):Connect(deviceChanged))
	listen(self, UserInputService:GetPropertyChangedSignal('KeyboardEnabled'):Connect(deviceChanged))

	self:_devEvents()
	self:_updateGear()
	self:_queue()
end

-- UIController: true lets the gear button show (HUD rule); the menu itself is not affected.
function SettingsScreen:SetVisible(visible)
	self.HudShown = visible == true
	self:_updateGear()
end

function SettingsScreen:Destroy()
	for _, c in ipairs(self.Conns) do c:Disconnect() end
	self.Conns = {}
	for _, ev in ipairs(self.DevEvents) do ev:Destroy() end
	self.DevEvents = {}
	self:_clearBody()
	self:_endCapture()
	if self.GearTrove then self.GearTrove:Clean() end
	if self.IsOpen then
		self.IsOpen = false
		State.SetMenuOpen(false)
	end
	if self.Closer then
		local close = self.Closer
		self.Closer = nil
		close()
	end
	if self.Gui then
		self.Gui:Destroy()
		self.Gui = nil
	end
end

---------------------------------------------------------------------------
-- Open / close
---------------------------------------------------------------------------

function SettingsScreen:Open(tabId: string?)
	if self.Gui == nil then return end
	if self.IsOpen then
		if type(tabId) == 'string' then self:_pick(tabId) end
		return
	end
	self.IsOpen = true
	self.Overlay.Visible = true
	self.Closer = PageKit.OpenModal() -- pages ignore their gamepad keys while the menu is open
	State.SetMenuOpen(true)
	if type(tabId) == 'string' and self:_validTab(tabId) then self.Tab = tabId end
	self:_layout()
	self:_buildTabs()
	if self.Scroll == nil or self.BodyTab ~= self.Tab then self:_buildBody() end
	UIKit.PopIn(self.Panel)
	self:_refreshAll()
	self:_updateGear()
	self:_focusFirst()
end

-- Closing with changes that are not saved asks first: KEEP CHANGES / UNDO CHANGES / CANCEL. force = true skips the question.
function SettingsScreen:Close(force: boolean?)
	if not self.IsOpen then return end
	if force ~= true and self:_dirty() then
		self:_askUnsaved()
		return
	end
	self:_closeDialog()
	self:_endCapture()
	self.IsOpen = false
	self.Overlay.Visible = false
	State.SetMenuOpen(false)
	if self.Closer then
		local close = self.Closer
		self.Closer = nil
		close()
	end
	local selected = GuiService.SelectedObject
	if selected and self.Gui and selected:IsDescendantOf(self.Gui) then GuiService.SelectedObject = nil end
	self:_updateGear()
end

function SettingsScreen:Toggle()
	if self.IsOpen then self:Close() else self:Open() end
end

function SettingsScreen:_focusFirst()
	-- A selection somewhere else (a lobby button) also moves into the menu; mouse and touch players never get one.
	if UserInputService.PreferredInput ~= Enum.PreferredInput.Gamepad and GuiService.SelectedObject == nil then return end
	local target = self.CloseFace
	for _, row in ipairs(self.Rows) do
		if row.Focus then
			target = row.Focus
			break
		end
	end
	if target then GuiService.SelectedObject = target end
end

-- Controller: B closes (a dialog first), LB / RB change the page; none of them while a key is captured (or just was: the same
-- press) or while the touch layout editor is open. Keyboard keys: Esc cancels a key capture (InputController).
function SettingsScreen:_onKey(input)
	if not self.IsOpen or self.Capture or os.clock() < (self.QuietUntil or 0) then return end
	local touch = self:_screen('TouchControls')
	if touch and touch.Editing then return end
	local code = input.KeyCode
	if self.Dialog and code ~= Enum.KeyCode.ButtonB then return end
	if code == Enum.KeyCode.ButtonB then
		if self.Dialog then
			self:_closeDialog()
			return
		end
		self:Close()
	elseif code == Enum.KeyCode.ButtonL1 then
		self:_cycle(-1)
	elseif code == Enum.KeyCode.ButtonR1 then
		self:_cycle(1)
	end
end

function SettingsScreen:_cycle(delta: number)
	local list = self:_tabList()
	local index = 1
	for i, t in ipairs(list) do
		if t.id == self.Tab then index = i end
	end
	local nextIndex = (index - 1 + delta) % #list + 1
	self:_pick(list[nextIndex].id)
end

---------------------------------------------------------------------------
-- Layout (logical px; the panel is 1080 x 700 at most on the desktop, the whole screen minus 8 on the phone)
---------------------------------------------------------------------------

function SettingsScreen:_isPhone(): boolean
	if self.PhoneOverride ~= nil then return self.PhoneOverride end
	return UIKit.IsPhone()
end

function SettingsScreen:_layout()
	if self.Overlay == nil then return end
	local ls = UIKit.LogicalSize(self.Overlay)
	local W, H = math.floor(ls.X), math.floor(ls.Y)
	local phone = self:_isPhone()
	local sig = (if phone then 'P' else 'D') .. W .. 'x' .. H
	if sig == self.LayoutSig then return end
	self.LayoutSig = sig
	self.Phone = phone
	local G = Rows.Metrics(phone)
	self.G = G

	local panelW = if phone then W - 8 else math.min(1080, W - 24)
	local panelH = if phone then H - 8 else math.min(700, H - 24)
	self.Panel.Size = UDim2.fromOffset(panelW, panelH)
	local cw = panelW - 6 - 2 * M -- inside the panel border
	local ch = panelH - 6
	self.Overlay.Size = UDim2.fromScale(1, 1)

	-- Header: title, tabs and close on one row (TabRow shrinks its text when the row is short).
	local titleW = PageKit.TextW('SETTINGS', G.title) + 12
	self.Title.TextSize = G.title
	self.Title.Size = UDim2.fromOffset(titleW, G.headerH)
	self.Title.Position = UDim2.fromOffset(M, M)
	self.CloseBtn.Size = UDim2.fromOffset(G.closeW, G.closeW)
	self.CloseBtn.Position = UDim2.fromOffset(M + cw - G.closeW, M + (G.headerH - G.closeW) // 2)
	self.CloseFace.TextSize = G.big
	local tabsX = M + titleW + 16
	local tabsY = M + (G.headerH - G.tabH) // 2
	local tabsW = cw - titleW - 16 - G.closeW - 16
	self.TabHost.Position = UDim2.fromOffset(tabsX, tabsY)
	self.TabHost.Size = UDim2.fromOffset(tabsW, G.tabH)
	local headerBottom = M + G.headerH

	-- Footer: two status lines on the left, RESET and APPLY on the right.
	local footerY = ch - M - G.footerH
	self.Footer.Position = UDim2.fromOffset(M, footerY)
	self.Footer.Size = UDim2.fromOffset(cw, G.footerH)
	local btnY = (G.footerH - G.btn) // 2
	self.ApplyBtn.Position = UDim2.fromOffset(cw - G.applyW, btnY)
	self.ApplyBtn.Size = UDim2.fromOffset(G.applyW, G.btn)
	self.ResetBtn.Position = UDim2.fromOffset(cw - G.applyW - G.gap - G.resetW, btnY)
	self.ResetBtn.Size = UDim2.fromOffset(G.resetW, G.btn)
	local lineH = math.ceil(G.name * 1.25)
	local statusW = cw - G.applyW - G.resetW - 3 * G.gap
	local lineY = (G.footerH - 2 * lineH) // 2
	self.MatchLabel.Position = UDim2.fromOffset(0, lineY)
	self.MatchLabel.Size = UDim2.fromOffset(statusW, lineH)
	self.MatchLabel.TextSize = G.name
	self.StatusLabel.Position = UDim2.fromOffset(0, lineY + lineH)
	self.StatusLabel.Size = UDim2.fromOffset(statusW, lineH)
	self.StatusLabel.TextSize = G.name

	-- Body: the scrolling list between the header and the footer.
	local bodyY = headerBottom + G.gap
	local bodyH = math.max(0, footerY - G.gap - bodyY)
	self.Body.Position = UDim2.fromOffset(M, bodyY)
	self.Body.Size = UDim2.fromOffset(cw, bodyH)
	self.RowW = cw - 2 * G.pad

	if self.Scroll then
		self:_buildTabs()
		self:_buildBody()
	end
end

function SettingsScreen:_buildGear(gui: ScreenGui)
	local container, face = PageKit.Button(gui, { name = 'Gear', x = 0, y = 0, w = 44, h = 44, text = '', size = 20, color = Colors.Purple, z = 20, sound = 'UiTab',
		onPress = function() self:Toggle() end })
	container.AnchorPoint = Vector2.new(1, 0)
	container.Visible = false
	self.Gear = container
	self.GearFace = face
	self.GearTrove = Trove.new()
	self.GearPx = 0
	local key = PageKit.Label(container, { name = 'Key', text = 'P', size = 20, color = Colors.White, x = 0, y = 0, w = 44, h = 26, align = 'Center', z = 21 })
	key.Position = UDim2.new(0, 0, 1, 4)
	key.Size = UDim2.new(1, 0, 0, 26)
	self.GearKey = key
end

-- The gear sits under the HUD chips at the right edge: 44 px on the screen (56 on touch), more on a big screen, where the rest
-- grows too. HUD chips are read from the HUD screen.
function SettingsScreen:_placeGear()
	local g = self.Gear
	if g == nil then return end
	local gearK = UIKit.ScaleOf(g)
	local side = math.max(if self:_isTouch() then 56 else 44, 48 * gearK)
	local hud = self:_screen('HUDScreen')
	local chips = hud and hud.Chips or nil
	local hudK = if chips then UIKit.ScaleOf(chips) else 1
	local top, chipH = 8, 44
	if chips then
		top = chips.Position.Y.Offset
		chipH = chips.Size.Y.Offset
	end
	local topEff = (top + chipH + 8) * hudK
	local rightEff = 24 * hudK
	g.Size = UDim2.fromOffset(side / gearK, side / gearK)
	local px = math.floor(side / gearK) - 8
	if px ~= self.GearPx then
		self.GearPx = px
		self.GearTrove:Clean()
		PageKit.Icon(self.GearFace, 'Gear', px, self.GearTrove, true)
	end
	g.Position = UDim2.new(1, -rightEff / gearK, 0, topEff / gearK)
end

function SettingsScreen:_updateGear()
	local g = self.Gear
	if g == nil then return end
	local show = self.HudShown and not self.IsOpen
	g.Visible = show
	if show then
		self:_placeGear()
		self.GearKey.Text = self:_openKeyLabel()
	end
	self.GearKey.Visible = not self:_isTouch()
end

-- The key that opens the menu (live from InputController.ActionKeys).
function SettingsScreen:_openKeyLabel(): string
	local ic = self.Registry and self.Registry.InputController
	local keys = ic and ic.ActionKeys
	local first = if type(keys) == 'table' then keys.OpenSettings else nil
	if type(first) == 'table' then first = first[1] end
	if typeof(first) == 'EnumItem' then return string.upper(first.Name) end
	if type(first) == 'string' then return string.upper(Rows.KeyShort(first)) end
	return 'P'
end

---------------------------------------------------------------------------
-- Tabs and body
---------------------------------------------------------------------------

function SettingsScreen:_isOwner(): boolean
	local player = Players.LocalPlayer
	return player ~= nil and player:GetAttribute(Attr.IsOwner) == true
end

function SettingsScreen:_isTouch(): boolean
	if self.TestTouch ~= nil then return self.TestTouch end
	return UserInputService.PreferredInput == Enum.PreferredInput.Touch
end

-- Keyboard and controller columns of the key list: only what the device has (ARCHITECTURE 74).
function SettingsScreen:_devices(): (boolean, boolean)
	if self.TestDevices then return self.TestDevices.kb == true, self.TestDevices.pad == true end
	return UserInputService.KeyboardEnabled == true, UserInputService.GamepadEnabled == true
end

function SettingsScreen:_tabList()
	local list = {}
	for _, id in ipairs(TAB_ORDER) do table.insert(list, { id = id, label = TAB_NAMES[id] }) end
	if self:_isOwner() then table.insert(list, { id = 'Owner', label = TAB_NAMES.Owner }) end
	return list
end

function SettingsScreen:_validTab(id: string): boolean
	for _, t in ipairs(self:_tabList()) do
		if t.id == id then return true end
	end
	return false
end

function SettingsScreen:_buildTabs()
	local host = self.TabHost
	if host == nil or self.G == nil then return end
	host:ClearAllChildren()
	local G = self.G
	PageKit.TabRow(host, self:_tabList(), {
		x = 0, y = 0, h = G.tabH, size = G.big, current = self.Tab, maxW = host.Size.X.Offset, z = 9,
		onPick = function(id) self:_pick(id) end,
	})
end

function SettingsScreen:_pick(id: string)
	if id == self.Tab or not self:_validTab(id) then return end
	self.Tab = id
	self:_endCapture()
	self:_buildTabs()
	self:_buildBody()
	self:_focusFirst() -- the pressed tab button is gone
end

function SettingsScreen:_clearBody()
	for _, row in ipairs(self.Rows) do
		if row.Trove then row.Trove:Destroy() end
	end
	self.Rows = {}
	if self.Scroll then
		self.Scroll:Destroy()
		self.Scroll = nil
	end
	if self.Body then self.Body:ClearAllChildren() end
end

-- Context of the rows: values, actions and the metrics. See UI.SettingsRows.
function SettingsScreen:_ctx()
	local ctx = {}
	ctx.G = self.G
	ctx.Phone = self.Phone
	ctx.Width = self.RowW
	ctx.Read = function(key) return self:_read(key) end
	ctx.Forced = function(key) return self:_forced(key) end
	ctx.Performable = function(key) return Config.Performance[key] ~= nil end
	ctx.Set = function(key, value) return self:_set(key, value) end
	ctx.Cue = function(name) UIKit.Cue(name) end
	ctx.SetScrolling = function(on) if self.Scroll then self.Scroll.ScrollingEnabled = on end end
	ctx.Keys = function(id, device) return self:_keys(id, device) end
	ctx.Changed = function(id, device) return self:_keyChanged(id, device) end
	ctx.Capturing = function(id, device) return self.Capture ~= nil and self.Capture.id == id and self.Capture.device == device end
	ctx.Capture = function(id, device, face) self:_startCapture(id, device, face) end
	ctx.ResetKey = function(id) self:_resetKey(id) end
	ctx.EditTouch = function() self:_editTouch() end
	return ctx
end

function SettingsScreen:_showDef(def): boolean
	local touch = self:_isTouch()
	if def.touch == true and not touch then return false end
	if def.kb == true and touch then return false end
	return true
end

function SettingsScreen:_rowFor(def, parent: Instance, ctx, order: number)
	if def.key == 'HudScale' then
		-- The slider ends at the biggest size this screen has room for, so every step does something.
		def = table.clone(def)
		def.max = math.min(def.max, UIKit.HudMax())
	end
	if def.kind == 'slider' then return Rows.Slider(parent, def, ctx, order) end
	if def.kind == 'toggle' then return Rows.Toggle(parent, def, ctx, order) end
	return Rows.Choice(parent, def, ctx, order)
end

function SettingsScreen:_buildBody()
	self:_clearBody()
	if self.Body == nil or self.G == nil then return end
	local G = self.G
	local scroll = PageKit.Scroll(self.Body, 'Rows', { dir = 'Y', pad = G.pad, gap = G.gap, bar = G.bar, z = 7 })
	scroll.Size = UDim2.fromScale(1, 1)
	scroll.Position = UDim2.fromOffset(0, 0)
	self.Scroll = scroll
	self.BodyTab = self.Tab
	local ctx = self:_ctx()
	local n = 0
	local function nextOrder(): number
		n += 1
		return n
	end
	local function add(row)
		table.insert(self.Rows, row)
	end
	if self.Tab == 'Owner' then
		self:_buildOwner(scroll, ctx, nextOrder, add)
	elseif self.Tab == 'Controls' then
		self:_buildControls(scroll, ctx, nextOrder, add)
	else
		for _, def in ipairs(Config.Settings) do
			if def.cat == self.Tab and self:_showDef(def) then
				add(self:_rowFor(def, scroll, ctx, nextOrder()))
			end
		end
	end
	self:_refreshAll()
end

-- Controls page: the touch settings and the layout editor on touch devices, the other settings, then the key list.
function SettingsScreen:_buildControls(scroll: Instance, ctx, nextOrder, add)
	local touch = self:_isTouch()
	local defs = {}
	for _, def in ipairs(Config.Settings) do
		if def.cat == 'Controls' and self:_showDef(def) then table.insert(defs, def) end
	end
	if touch then
		for _, def in ipairs(defs) do
			if def.touch == true then add(self:_rowFor(def, scroll, ctx, nextOrder())) end
		end
		add(Rows.Touch(scroll, ctx, nextOrder()))
	end
	for _, def in ipairs(defs) do
		if def.touch ~= true then add(self:_rowFor(def, scroll, ctx, nextOrder())) end
	end

	local kb, pad = self:_devices()
	if not (kb or pad) then return end
	local columns = {}
	if kb then table.insert(columns, { device = 'kb' }) end
	if pad then table.insert(columns, { device = 'pad' }) end
	add(Rows.Section(scroll, 'KEYS', ctx, nextOrder()))
	add(Rows.Heads(scroll, columns, ctx, nextOrder()))
	for _, group in ipairs(Config.ActionGroups) do
		local list = {}
		for _, action in ipairs(group.actions) do
			if kb or action.pad ~= false then table.insert(list, action) end
		end
		if #list > 0 then
			add(Rows.Section(scroll, group.name, ctx, nextOrder()))
			for _, action in ipairs(list) do
				add(Rows.KeyRow(scroll, action, columns, ctx, nextOrder()))
			end
		end
	end
end

-- Owner page (only for the owner): the unlock switch and the wallet grant, the same server requests as before.
function SettingsScreen:_buildOwner(scroll: Instance, ctx, nextOrder, add)
	add(Rows.Section(scroll, 'OWNER ONLY', ctx, nextOrder()))
	add(self:_ownerUnlockRow(scroll, ctx, nextOrder()))
	add(self:_ownerGrantRow(scroll, ctx, nextOrder()))
end

function SettingsScreen:_ownerUnlockRow(parent: Instance, ctx, order: number)
	local G = self.G
	local def = { name = 'UNLOCK EVERYTHING', hint = OWNER_HINT }
	local lay = Rows.Layout(def, ctx, G.toggleW, G.btn, nil)
	local frame = Rows.NewRow(parent, 'Row_OwnerUnlock', ctx, lay, order)
	local trove = Trove.new()
	trove:Add(frame)
	local nameLabel = Rows.DrawText(frame, def, ctx, lay, nil)
	local box, face = PageKit.Button(frame, { name = 'Unlock', x = lay.ctlX, y = lay.ctlY, w = G.toggleW, h = G.btn, text = 'OFF', size = G.big, color = Colors.Purple, z = 9, trove = trove, sound = 'UiToggle',
		onPress = function() self:_ownerFlip() end })
	local function refresh()
		local player = Players.LocalPlayer
		local on = player ~= nil and player:GetAttribute(Attr.OwnerUnlockAll) == true
		face.Text = if self.OwnerPending then '...' elseif on then 'ON' else 'OFF'
		UIKit.SetButtonColor(box, if on then Colors.Green else Colors.Purple)
		UIKit.SetButtonDisabled(box, self.OwnerPending == true)
		nameLabel.TextColor3 = Colors.White
	end
	refresh()
	return Rows.Object(frame, lay, refresh, face, trove)
end

function SettingsScreen:_ownerGrantRow(parent: Instance, ctx, order: number)
	local G = self.G
	local def = { name = 'OWNER WALLET', hint = 'Adds the owner grant to your coins and gems.' }
	local lay = Rows.Layout(def, ctx, G.grantW, G.btn, nil)
	local frame = Rows.NewRow(parent, 'Row_OwnerGrant', ctx, lay, order)
	local trove = Trove.new()
	trove:Add(frame)
	Rows.DrawText(frame, def, ctx, lay, nil)
	local box, face = PageKit.Button(frame, { name = 'Grant', x = lay.ctlX, y = lay.ctlY, w = G.grantW, h = G.btn, text = grantLabel(), size = G.big, color = Colors.Gold, textColor = Colors.BorderDark, z = 9, trove = trove,
		onPress = function() self:_grantWallet() end })
	local function refresh()
		face.Text = if self.GrantPending then 'WAIT...' else grantLabel()
		UIKit.SetButtonDisabled(box, self.GrantPending == true)
	end
	refresh()
	return Rows.Object(frame, lay, refresh, face, trove)
end

-- Owner switch (RequestOwnerUnlock). The pending state ends with the Attribute change or after the timeout.
function SettingsScreen:_ownerFlip()
	local player = Players.LocalPlayer
	if self.OwnerPending or player == nil or not self:_isOwner() then return end
	local remote = UIKit.RemoteEvent('RequestOwnerUnlock')
	if not remote then return end
	local want = player:GetAttribute(Attr.OwnerUnlockAll) ~= true
	self.OwnerPending = true
	self:_refreshAll()
	remote:FireServer(want)
	local token = {}
	self.OwnerToken = token
	task.delay(PENDING_TIMEOUT, function()
		if self.OwnerToken == token and self.OwnerPending then
			self.OwnerPending = false
			self:_queue()
		end
	end)
end

-- Owner wallet grant (RequestOwnerWallet, no arguments). The server re-checks ownership.
function SettingsScreen:_grantWallet()
	if self.GrantPending or not self:_isOwner() then return end
	local remote = UIKit.RemoteEvent('RequestOwnerWallet')
	if not remote then return end
	self.GrantPending = true
	self:_refreshAll()
	local token = {}
	self.GrantToken = token
	remote:FireServer()
	task.delay(3, function()
		if self.GrantToken == token and self.GrantPending then
			self.GrantPending = false
			self:_queue()
		end
	end)
end

function SettingsScreen:_onOwnerChanged()
	if self.Gui == nil then return end
	if not self:_isOwner() and self.Tab == 'Owner' then
		self.Tab = 'Audio'
		self:_buildBody()
	end
	self:_buildTabs()
	self:_queue()
end

---------------------------------------------------------------------------
-- Values, SettingsController and SettingsState
---------------------------------------------------------------------------

function SettingsScreen:_ctl()
	return self.Registry and self.Registry.SettingsController or nil
end

function SettingsScreen:_screen(name: string)
	local ui = self.Registry and self.Registry.UIController
	local screens = ui and ui.Screens
	return screens and screens[name] or nil
end

-- The draft (what the menu edits) or the defaults while SettingsController is missing or not ready.
function SettingsScreen:_draft()
	if self.DraftCache then return self.DraftCache end
	local ctl = self:_ctl()
	if ctl and type(ctl.GetFull) == 'function' then
		local ok, full = pcall(ctl.GetFull, ctl)
		if ok and type(full) == 'table' then return full end
	end
	return State.Values
end

-- Performance mode forces these rows: they show what is in force and stay greyed.
function SettingsScreen:_forced(key: string): boolean
	if Config.Performance[key] == nil then return false end
	return State.Get('PerformanceMode') == true
end

function SettingsScreen:_read(key: string)
	if self:_forced(key) then return State.Get(key) end
	local v = self:_draft()[key]
	if v == nil then return State.Get(key) end
	return v
end

function SettingsScreen:_set(key: string, value): boolean
	local ctl = self:_ctl()
	if ctl == nil or type(ctl.Set) ~= 'function' then return false end
	local ok, res = pcall(ctl.Set, ctl, key, value)
	return ok and res == true
end

function SettingsScreen:_dirty(): boolean
	local ctl = self:_ctl()
	if ctl == nil or type(ctl.IsDirty) ~= 'function' then return false end
	local ok, v = pcall(ctl.IsDirty, ctl)
	return ok and v == true
end

function SettingsScreen:_keys(id: string, device: string)
	return Core.KeysOf(self:_draft().Binds, id, device)
end

-- The key list of one action on a device differs from its default.
function SettingsScreen:_keyChanged(id: string, device: string): boolean
	return not Core.Same(Core.KeysOf(self:_draft().Binds, id, device), Core.DefaultKeys(id, device))
end

-- Saves the draft (APPLY). closeAfter = true closes the menu when the save worked (KEEP CHANGES).
function SettingsScreen:_save(closeAfter: boolean)
	local ctl = self:_ctl()
	if ctl == nil or self.Busy or not self:_dirty() then return end
	self.Busy = true
	self:_refreshFooter()
	task.spawn(function()
		local called, res = pcall(ctl.Apply, ctl)
		self.Busy = false
		if self.Gui == nil then return end
		local ok = called and type(res) == 'table' and res.ok == true
		if ok then
			self:_closeDialog()
			if closeAfter then
				self:Close(true)
			else
				self:_refreshAll()
			end
		else
			local reason = if called and type(res) == 'table' then res.reason else nil
			self:_closeDialog()
			self:_setMessage(SAVE_TEXT[reason or ''] or 'NOT SAVED, TRY AGAIN', Colors.Red)
		end
	end)
end

function SettingsScreen:_undoAndClose()
	local ctl = self:_ctl()
	if ctl and type(ctl.Discard) == 'function' then pcall(ctl.Discard, ctl) end
	self:_closeDialog()
	self:Close(true)
end

function SettingsScreen:_reset(category: string?)
	local ctl = self:_ctl()
	if ctl == nil or type(ctl.Reset) ~= 'function' or category == 'Owner' then return end
	pcall(ctl.Reset, ctl, category)
	self:_refreshAll()
end

function SettingsScreen:_resetKey(id: string)
	local ctl = self:_ctl()
	if ctl == nil or type(ctl.ResetBind) ~= 'function' then return end
	for _, device in ipairs({ 'kb', 'pad' }) do
		if self:_keyChanged(id, device) then pcall(ctl.ResetBind, ctl, id, device) end
	end
	self:_queue()
end

-- Key capture for one cell (InputController:Capture). Esc (keyboard) and B (controller) cancel; a reserved or wrong-device
-- key keeps the capture going with a line of text.
function SettingsScreen:_startCapture(id: string, device: string, face)
	self:_endCapture()
	local ic = self.Registry and self.Registry.InputController
	if ic == nil or type(ic.Capture) ~= 'function' then
		self:_setMessage('CONTROLS ARE NOT READY', Colors.Red)
		return
	end
	local rec = { id = id, device = device }
	self.Capture = rec
	self:_setMessage(if device == 'pad' then 'PRESS A BUTTON. B CANCELS.' else 'PRESS A KEY. ESC CANCELS.', Colors.White, true)
	local ok, cancel = pcall(ic.Capture, ic, device, function(result: string, keyName)
		if self.Capture ~= rec then return end
		if result == 'key' then
			self.Capture = nil
			self.QuietUntil = os.clock() + 0.1
			self:_setMessage(nil)
			self:_bindKey(id, device, keyName)
		elseif result == 'cancel' or result == 'timeout' then
			self:_endCapture()
			if result == 'timeout' then self:_setMessage('NO KEY PRESSED', Colors.Gold) end
		elseif result == 'reserved' then
			self:_setMessage('THAT KEY IS RESERVED', Colors.Red)
		elseif result == 'device' then
			self:_setMessage(if device == 'pad' then 'USE A CONTROLLER BUTTON' else 'USE A KEY OR MOUSE BUTTON', Colors.Gold)
		end
		self:_queue()
	end, 6)
	if ok and type(cancel) == 'function' then
		rec.Cancel = cancel
	elseif not ok then
		self:_endCapture()
		self:_setMessage('CONTROLS ARE NOT READY', Colors.Red)
	end
	self:_queue()
end

function SettingsScreen:_endCapture()
	local rec = self.Capture
	if rec == nil then return end
	self.Capture = nil
	self.QuietUntil = os.clock() + 0.1
	if rec.Cancel then pcall(rec.Cancel) end
	self:_setMessage(nil) -- the PRESS A KEY line
end

function SettingsScreen:_bindKey(id: string, device: string, keyName: string)
	local ctl = self:_ctl()
	if ctl == nil or type(ctl.Bind) ~= 'function' then
		self:_setMessage('SETTINGS ARE NOT READY', Colors.Red)
		return
	end
	local called, ok, reason, other = pcall(ctl.Bind, ctl, id, device, keyName, false)
	if called and ok then
		self:_queue()
		return
	end
	if called and reason == 'CONFLICT' and other then
		self:_askSwap(id, device, keyName, other)
		return
	end
	self:_setMessage(BIND_TEXT[if called then (reason or '') else ''] or 'THAT KEY CANNOT BE USED', Colors.Red)
end

-- E IS USED BY PICK UP / OPEN: SWAP gives the other action this action's old key, CANCEL changes nothing.
function SettingsScreen:_askSwap(id: string, device: string, keyName: string, other: string)
	local keyText = Rows.KeyShort(keyName)
	self:_dialog({
		title = keyText .. ' IS USED BY ' .. actionName(other),
		buttons = {
			{ text = 'SWAP', color = Colors.Green, run = function()
				local ctl = self:_ctl()
				if ctl == nil or type(ctl.Bind) ~= 'function' then return end
				local called, ok, reason = pcall(ctl.Bind, ctl, id, device, keyName, true)
				if not (called and ok) then
					self:_setMessage(BIND_TEXT[if called then (reason or '') else ''] or 'SWAP NOT POSSIBLE', Colors.Red)
				end
				self:_queue()
			end },
			{ text = 'CANCEL', color = Colors.Blue },
		},
	})
end

function SettingsScreen:_editTouch()
	local tc = self:_screen('TouchControls')
	if tc == nil or type(tc.BeginEdit) ~= 'function' then
		self:_setMessage('TOUCH LAYOUT IS NOT READY', Colors.Red)
		return
	end
	self.Overlay.Visible = false -- only the game or the lobby is behind the editor
	local ok = pcall(tc.BeginEdit, tc, function(action: string, map)
		self.QuietUntil = os.clock() + 0.1 -- the B press that ended the editor does not close the menu as well
		if self.Gui and self.IsOpen then self.Overlay.Visible = true end
		if action ~= 'save' then return end
		local ctl = self:_ctl()
		if ctl and type(ctl.SetTouchPos) == 'function' then pcall(ctl.SetTouchPos, ctl, map) end
		self:_queue()
	end)
	if not ok or tc.Editing ~= true then self.Overlay.Visible = self.IsOpen end
end

---------------------------------------------------------------------------
-- Footer, messages, refresh
---------------------------------------------------------------------------

-- A line of text in the footer for a few seconds (or until the next message). Sticky messages stay until the capture ends.
function SettingsScreen:_setMessage(text: string?, color, sticky: boolean?)
	self.MessageToken += 1
	local token = self.MessageToken
	if text == nil then
		self.Message = nil
	else
		self.Message = { text = text, color = color or Colors.White }
		if sticky ~= true then
			task.delay(3, function()
				if self.MessageToken == token and self.Gui then
					self.Message = nil
					self:_queue()
				end
			end)
		end
	end
	self:_queue()
end

function SettingsScreen:_refreshFooter()
	if self.StatusLabel == nil then return end
	local ctl = self:_ctl()
	local dirty = self:_dirty()
	UIKit.SetButtonDisabled(self.ApplyBtn, ctl == nil or not dirty or self.Busy)
	UIKit.SetButtonDisabled(self.ResetBtn, ctl == nil or self.Busy)
	self.ResetBtn.Visible = self.Tab ~= 'Owner' -- nothing on that page has a default
	self.MatchLabel.Visible = UIKit.GetState('Phase', 'Waiting') == 'InProgress'
	local text, color = 'ALL CHANGES SAVED', Colors.Green
	if self.Message then
		text, color = self.Message.text, self.Message.color
	elseif self.Busy then
		text, color = 'SAVING...', Colors.White
	elseif ctl == nil or ctl.IsLoaded == false then
		text, color = 'DEFAULTS SHOWN: NOT LOADED', Colors.Gold
	elseif dirty then
		text, color = 'NOT SAVED YET', Colors.Gold
	end
	self.StatusLabel.Text = text
	self.StatusLabel.TextColor3 = color
end

-- Re-reads every visible row. Rows are not rebuilt: only their values change.
function SettingsScreen:_refreshAll()
	if self.Gui == nil then return end
	self.DraftCache = self:_draft()
	for _, row in ipairs(self.Rows) do
		if row.Refresh then
			local ok, err = pcall(row.Refresh)
			if not ok then warn('[PixelRoyale] settings row: ' .. tostring(err)) end
		end
	end
	self.DraftCache = nil
	self:_refreshFooter()
	self:_updateGear()
end

-- Coalesced refresh: many Changed events in one frame cause one pass.
function SettingsScreen:_queue()
	if self.Queued or self.Gui == nil then return end
	self.Queued = true
	task.defer(function()
		self.Queued = false
		if self.Gui == nil then return end
		self:_layout()
		self:_refreshAll()
	end)
end

---------------------------------------------------------------------------
-- Dialogs (one at a time, on top of the panel)
---------------------------------------------------------------------------

function SettingsScreen:_closeDialog()
	if self.Dialog then
		self.Dialog:Destroy()
		self.Dialog = nil
		PageKit.FocusOut(self.DialogBefore)
		self.DialogBefore = nil
	end
end

-- spec = { title, note?, buttons = { { text, color?, run?, stay? } } }. A button closes the dialog unless stay = true; run is called after.
-- The last button gets the gamepad focus (CANCEL in every dialog here).
function SettingsScreen:_dialog(spec)
	self:_closeDialog()
	local G = self.G
	local ls = UIKit.LogicalSize(self.Overlay)
	local w = math.min(math.floor(ls.X) - 16, if self.Phone then 900 else 640)
	local inner = w - 40
	local titleH = G.title + 16
	local noteH = if spec.note then PageKit.TextH(spec.note, G.name, inner) else 0
	local count = #spec.buttons
	local widths, total = {}, 0
	for i, b in ipairs(spec.buttons) do
		local bw = math.max(G.dlgBtnMin, PageKit.TextW(b.text, G.big) + 40)
		widths[i] = bw
		total += bw
	end
	total += G.gap * (count - 1)
	local stacked = total > inner
	local rows = if stacked then count else 1
	local buttonsH = rows * G.btn + (rows - 1) * G.gap
	local h = 16 + titleH + (if noteH > 0 then G.gap + noteH else 0) + 16 + buttonsH + 16

	local dim = UIKit.Frame({ Name = 'Dialog', Size = UDim2.fromScale(1, 1), Transparency = 1, ZIndex = 30, Parent = self.Overlay })
	dimBehind(dim, 0.3, 30)
	dim.Active = true
	trapSelection(dim)
	self.Dialog = dim
	local panel, content = UIKit.Panel({ Name = 'DialogPanel', Size = UDim2.fromOffset(w, h), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), ZIndex = 31, Parent = dim })
	UIKit.PopIn(panel)

	local y = 16
	PageKit.Label(content, { name = 'DlgTitle', text = spec.title, size = G.title, fit = G.name, color = Colors.Gold, x = 20, y = y, w = inner, h = titleH, align = 'Center', z = 34 })
	y += titleH
	if noteH > 0 then
		PageKit.Label(content, { name = 'DlgNote', text = spec.note, size = G.name, wrap = true, x = 20, y = y + G.gap, w = inner, h = noteH, align = 'Center', z = 34 })
		y += G.gap + noteH
	end
	y += 16
	local x0 = 20 + math.floor((inner - total) / 2)
	local faces = {}
	local x = x0
	for i, b in ipairs(spec.buttons) do
		local bx, by, bw
		if stacked then
			bx, by, bw = 20, y + (i - 1) * (G.btn + G.gap), inner
		else
			bx, by, bw = x, y, widths[i]
			x += bw + G.gap
		end
		local _, face = PageKit.Button(content, { name = 'Dlg_' .. i, x = bx, y = by, w = bw, h = G.btn, text = b.text, size = G.big, color = b.color or Colors.Purple, z = 35,
			onPress = function()
				if b.stay ~= true then self:_closeDialog() end
				if b.run then b.run() end
			end })
		faces[i] = face
	end
	local focus = faces[count]
	self.DialogFocus = focus
	self.DialogBefore = PageKit.FocusIn(focus)
end

function SettingsScreen:_askUnsaved()
	self:_dialog({
		title = 'KEEP YOUR CHANGES?',
		note = 'Your changes are shown but not saved yet.',
		buttons = {
			{ text = 'KEEP CHANGES', color = Colors.Green, stay = true, run = function() self:_save(true) end },
			{ text = 'UNDO CHANGES', color = Colors.Red, run = function() self:_undoAndClose() end },
			{ text = 'CANCEL', color = Colors.Blue },
		},
	})
end

function SettingsScreen:_askReset()
	if self:_ctl() == nil then return end
	self:_dialog({
		title = 'RESET TO DEFAULT',
		note = 'THIS PAGE resets this page only. EVERYTHING resets every setting. Nothing is saved until you press APPLY.',
		buttons = {
			{ text = 'THIS PAGE', color = Colors.Purple, run = function() self:_reset(self.Tab) end },
			{ text = 'EVERYTHING', color = Colors.Red, run = function() self:_reset(nil) end },
			{ text = 'CANCEL', color = Colors.Blue },
		},
	})
end

---------------------------------------------------------------------------
-- Studio test events (PlayerGui.PR_DevClient, same style as PageKit Base:Dev)
---------------------------------------------------------------------------

function SettingsScreen:_devEvents()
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
	local function bind(name: string, fn)
		local old = dev:FindFirstChild(name)
		if old then old:Destroy() end
		local ev = Instance.new('BindableEvent')
		ev.Name = name
		ev.Parent = dev
		table.insert(self.DevEvents, ev)
		listen(self, ev.Event:Connect(function(...)
			if self.Gui then fn(...) end
		end))
	end
	bind('SettingsOpen', function(tab) self:Open(if type(tab) == 'string' then tab else nil) end)
	bind('SettingsClose', function() self:Close() end)
	bind('SettingsTouchEdit', function(on) if on ~= false then self:_editTouch() end end)
end

return SettingsScreen
