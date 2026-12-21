-- SettingsPanel (client, lobby component): the lobby's SETTINGS button and panel.
-- For now it only holds owner tools, so the button only shows for the game's owner. The server sets PR_IsOwner
-- (ServerScriptService OwnerAccess) and re-checks every request, so a client that fakes the attribute gets nothing.
-- Owner tool: UNLOCK EVERYTHING (RequestOwnerUnlock) owns every cosmetic while it is on; off restores the real
-- collection. API (LobbyScreen:_mount): new(slot, registry), SetActive(active), SetOpen(open), Destroy().
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")

local Theme = require(script.Parent.Theme)
local UIKit = require(script.Parent.UIKit)
local Colors = Theme.Colors
local Attr = require(ReplicatedStorage:WaitForChild("PixelRoyale"):WaitForChild("Constants")).CosmeticAttr

local PENDING_TIMEOUT = 3 -- seconds before the switch works again if the server never answers

-- Owner wallet grant amounts (ReplicatedStorage.PixelRoyale.Config.EconomyConfig.OwnerGrant); the server sends the real grant.
local function grantLabel()
	local ok, cfg = pcall(function() return require(ReplicatedStorage.PixelRoyale.Config.EconomyConfig) end)
	local grant = ok and type(cfg) == "table" and cfg.OwnerGrant or nil
	if type(grant) ~= "table" then return "+ COINS AND GEMS" end
	local coins = (tostring(grant.Coins):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
	local gems = (tostring(grant.Gems):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
	return string.format("+%s COINS AND %s GEMS", coins, gems)
end
local COINS_ATTR = "Coins" -- Constants.EconomyAttr.Coins
local Z = 60 -- above the lobby's own overlays (ZIndex 40 to 44)
local HINT = "Every skin, blaster, pickaxe, wall, emote, effect, banner and icon is yours while this is on. "
	.. "Turn it off to go back to your real collection. Only you can see this."

-- Authored sizes as { desktop, phone }. The phone lobby renders at UIScale 0.55, so phone text is authored at
-- 26+ (primary) and 20+ (secondary), see UIKit.PhoneText.
local L = {
	ButtonSize = { UDim2.fromOffset(150, 46), UDim2.fromOffset(240, 70) },
	ButtonPos = { UDim2.new(1, -16, 0, 72), UDim2.new(1, -12, 0, 96) },
	ButtonText = { 18, 26 },
	Panel = { UDim2.fromOffset(600, 380), UDim2.fromOffset(1000, 600) },
	TitlePos = { UDim2.fromOffset(20, 14), UDim2.fromOffset(28, 20) },
	TitleSize = { UDim2.new(1, -110, 0, 44), UDim2.new(1, -160, 0, 70) },
	TitleText = { 30, 44 },
	CloseSize = { UDim2.fromOffset(56, 56), UDim2.fromOffset(90, 90) },
	ClosePos = { UDim2.new(1, -72, 0, 12), UDim2.new(1, -110, 0, 16) },
	CloseText = { 28, 40 },
	SectionPos = { UDim2.fromOffset(20, 84), UDim2.fromOffset(28, 124) },
	SectionSize = { UDim2.new(1, -40, 0, 24), UDim2.new(1, -56, 0, 40) },
	SectionText = { 18, 26 },
	RowY = { 116, 176 },
	LabelSize = { UDim2.new(1, -220, 0, 56), UDim2.new(1, -320, 0, 90) },
	LabelText = { 24, 32 },
	ToggleSize = { UDim2.fromOffset(160, 56), UDim2.fromOffset(240, 90) },
	ToggleX = { -180, -268 },
	ToggleText = { 24, 32 },
	HintPos = { UDim2.fromOffset(20, 190), UDim2.fromOffset(28, 290) },
	HintSize = { UDim2.new(1, -40, 0, 110), UDim2.new(1, -56, 0, 150) },
	HintText = { 16, 22 },
	-- owner grant button, under the hint: desktop 312 (panel 380), phone 456 (panel 600)
	GrantPos = { UDim2.fromOffset(20, 312), UDim2.fromOffset(28, 456) },
	GrantSize = { UDim2.new(1, -40, 0, 44), UDim2.new(1, -56, 0, 70) },
	GrantText = { 18, 26 },
}

local function setMax(obj, size)
	local target = obj:IsA("Frame") and UIKit.Face(obj) or obj
	local constraint = target and target:FindFirstChildOfClass("UITextSizeConstraint")
	if constraint then
		constraint.MaxTextSize = size
	end
end

local SettingsPanel = {}
SettingsPanel.__index = SettingsPanel

function SettingsPanel.new(slot, registry)
	local self = setmetatable({}, SettingsPanel)
	self.Slot = slot
	self.Registry = registry
	self.Player = Players.LocalPlayer
	self.Active = false
	self.Open = false
	self.Pending = false
	self.Conns = {}

	self.Button = UIKit.Button({ Name = "SettingsButton", AnchorPoint = Vector2.new(1, 0), Text = "SETTINGS", TextSize = 18,
		Color = Colors.Purple, ZIndex = Z, Visible = false, Parent = slot })

	local overlay = UIKit.Frame({ Name = "SettingsOverlay", Size = UDim2.fromScale(1, 1), Color = Colors.Dim,
		Transparency = 0.35, ZIndex = Z + 2, Visible = false, Parent = slot })
	overlay.Active = true -- swallows clicks meant for the lobby behind it
	self.Overlay = overlay
	local panel, content = UIKit.Panel({ Name = "Panel", AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5), ZIndex = Z + 3, Parent = overlay })
	self.PanelRoot = panel
	self.Title = UIKit.TextLabel({ Name = "Title", Text = "SETTINGS", TextColor = Colors.Gold,
		XAlign = Enum.TextXAlignment.Left, ZIndex = 2, Parent = content })
	self.Close = UIKit.Button({ Name = "Close", Text = "X", TextSize = 28, Color = Colors.Red, ZIndex = 2, Parent = content })
	self.Section = UIKit.TextLabel({ Name = "Section", Text = "OWNER ONLY", TextColor = Colors.Gold,
		XAlign = Enum.TextXAlignment.Left, ZIndex = 2, Parent = content })
	self.Label = UIKit.TextLabel({ Name = "UnlockLabel", Text = "UNLOCK EVERYTHING", XAlign = Enum.TextXAlignment.Left,
		ZIndex = 2, Parent = content })
	self.Toggle = UIKit.Button({ Name = "UnlockToggle", Text = "OFF", TextSize = 24, Color = Colors.Purple, ZIndex = 2,
		Parent = content })
	self.Hint = UIKit.TextLabel({ Name = "Hint", Text = HINT, TextWrapped = true, XAlign = Enum.TextXAlignment.Left,
		YAlign = Enum.TextYAlignment.Top, ZIndex = 2, Parent = content })
	self.GrantPending = false
	self.GrantButton = UIKit.Button({ Name = "OwnerGrantButton", Text = grantLabel(), TextSize = 18,
		Color = Colors.Gold, ZIndex = 2, Visible = false, Parent = content })

	local function on(signal, fn)
		table.insert(self.Conns, signal:Connect(fn))
	end
	on(UIKit.Face(self.Button).Activated, function() self:SetOpen(true) end)
	on(UIKit.Face(self.Close).Activated, function() self:SetOpen(false) end)
	on(UIKit.Face(self.Toggle).Activated, function() self:_flip() end)
	on(UIKit.Face(self.GrantButton).Activated, function() self:_grantWallet() end)
	if self.Player then
		-- The grant is done when the Coins attribute moves (or after 3 s, see _grantWallet).
		on(self.Player:GetAttributeChangedSignal(COINS_ATTR), function()
			if self.GrantPending then
				self.GrantPending = false
				self.GrantToken = nil
				self:_refreshGrant()
			end
		end)
		on(self.Player:GetAttributeChangedSignal(Attr.IsOwner), function() self:_refresh() end)
		on(self.Player:GetAttributeChangedSignal(Attr.OwnerUnlockAll), function()
			self.Pending = false
			self:_refresh()
		end)
	end
	on(UserInputService.InputBegan, function(input)
		if self.Open and input.KeyCode == Enum.KeyCode.ButtonB then
			self:SetOpen(false)
		end
	end)
	UIKit.AssignSelectionImages(slot)
	self:_layout()
	self:_refresh()
	return self
end

function SettingsPanel:_isOwner(): boolean
	return self.Player ~= nil and self.Player:GetAttribute(Attr.IsOwner) == true
end

function SettingsPanel:_layout()
	local i = if UIKit.IsPhone() then 2 else 1
	self.Button.Size = L.ButtonSize[i]
	self.Button.Position = L.ButtonPos[i]
	setMax(self.Button, L.ButtonText[i])
	self.PanelRoot.Size = L.Panel[i]
	self.Title.Position = L.TitlePos[i]
	self.Title.Size = L.TitleSize[i]
	setMax(self.Title, L.TitleText[i])
	self.Close.Size = L.CloseSize[i]
	self.Close.Position = L.ClosePos[i]
	setMax(self.Close, L.CloseText[i])
	self.Section.Position = L.SectionPos[i]
	self.Section.Size = L.SectionSize[i]
	setMax(self.Section, L.SectionText[i])
	self.Label.Position = UDim2.fromOffset(L.TitlePos[i].X.Offset, L.RowY[i])
	self.Label.Size = L.LabelSize[i]
	setMax(self.Label, L.LabelText[i])
	self.Toggle.Size = L.ToggleSize[i]
	self.Toggle.Position = UDim2.new(1, L.ToggleX[i], 0, L.RowY[i])
	setMax(self.Toggle, L.ToggleText[i])
	self.Hint.Position = L.HintPos[i]
	self.Hint.Size = L.HintSize[i]
	setMax(self.Hint, L.HintText[i])
	self.GrantButton.Position = L.GrantPos[i]
	self.GrantButton.Size = L.GrantSize[i]
	setMax(self.GrantButton, L.GrantText[i])
end

function SettingsPanel:_refreshGrant()
	local owner = self:_isOwner()
	self.GrantButton.Visible = self.Active and owner
	UIKit.SetButtonDisabled(self.GrantButton, self.GrantPending)
	UIKit.Face(self.GrantButton).Text = if self.GrantPending then "WAIT..." else grantLabel()
end

-- Asks the server for the owner wallet grant (RequestOwnerWallet, no arguments). The server re-checks ownership.
function SettingsPanel:_grantWallet()
	if self.GrantPending or not self:_isOwner() then
		return
	end
	local remote = UIKit.RemoteEvent("RequestOwnerWallet")
	if not remote then
		return
	end
	self.GrantPending = true
	self:_refreshGrant()
	local token = {}
	self.GrantToken = token
	remote:FireServer()
	task.delay(3, function()
		if self.GrantToken == token and self.GrantPending then
			self.GrantPending = false
			self:_refreshGrant()
		end
	end)
end

function SettingsPanel:_refresh()
	local owner = self:_isOwner()
	self.Button.Visible = self.Active and owner
	self:_refreshGrant()
	if self.Open and not (self.Active and owner) then
		self:SetOpen(false)
	end
	local on = self.Player ~= nil and self.Player:GetAttribute(Attr.OwnerUnlockAll) == true
	UIKit.Face(self.Toggle).Text = if self.Pending then "..." elseif on then "ON" else "OFF"
	UIKit.SetButtonColor(self.Toggle, if on then Colors.Green else Colors.Purple)
	UIKit.SetButtonDisabled(self.Toggle, self.Pending)
end

function SettingsPanel:_flip()
	if self.Pending or not self:_isOwner() then
		return
	end
	local remote = UIKit.RemoteEvent("RequestOwnerUnlock")
	if not remote then
		return
	end
	local want = self.Player:GetAttribute(Attr.OwnerUnlockAll) ~= true
	self.Pending = true
	self:_refresh()
	remote:FireServer(want)
	local token = {}
	self.PendingToken = token
	task.delay(PENDING_TIMEOUT, function()
		if self.PendingToken == token and self.Pending then
			self.Pending = false
			self:_refresh()
		end
	end)
end

function SettingsPanel:SetOpen(open)
	open = open == true and self.Active and self:_isOwner()
	if open == self.Open then
		return
	end
	self.Open = open
	self.Overlay.Visible = open
	if open then
		self:_layout()
		self:_refresh()
		if UserInputService.GamepadEnabled or GuiService.SelectedObject ~= nil then
			GuiService.SelectedObject = UIKit.Face(self.Toggle)
		end
	else
		local selected = GuiService.SelectedObject
		if selected and selected:IsDescendantOf(self.Overlay) then
			GuiService.SelectedObject = nil
		end
	end
end

function SettingsPanel:SetActive(active)
	self.Active = active == true
	if self.Active then
		self:_layout()
	else
		self:SetOpen(false)
	end
	self:_refresh()
end

function SettingsPanel:Destroy()
	for _, c in self.Conns do
		c:Disconnect()
	end
	table.clear(self.Conns)
	self.Button:Destroy()
	self.Overlay:Destroy()
end

return SettingsPanel
