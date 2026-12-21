-- SettingsPanel (client, lobby component): the lobby's SETTINGS button. It opens UI.SettingsScreen, the whole menu
-- (audio, graphics, gameplay, controls, and the OWNER tab for the owner). Shown to every player. The menu is independent
-- of the lobby: hiding the lobby (a match starts) does not close it.
-- API (LobbyScreen:_mount): new(slot, registry), SetActive(active), SetOpen(open), Destroy().
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Theme = require(script.Parent.Theme)
local UIKit = require(script.Parent.UIKit)
local Colors = Theme.Colors

local Z = 60 -- above the lobby's own overlays (ZIndex 40 to 44)

-- Authored sizes as { desktop, phone }. The phone lobby renders at UIScale 0.55, so phone text is authored at 26 (primary).
local L = {
	ButtonSize = { UDim2.fromOffset(150, 46), UDim2.fromOffset(240, 70) },
	ButtonPos = { UDim2.new(1, -16, 0, 72), UDim2.new(1, -12, 0, 96) },
	ButtonText = { 18, 26 },
}

local SettingsPanel = {}
SettingsPanel.__index = SettingsPanel

function SettingsPanel.new(slot, registry)
	local self = setmetatable({}, SettingsPanel)
	self.Slot = slot
	self.Registry = registry
	self.Active = false
	self.Open = false
	self.Conns = {}

	self.Button = UIKit.Button({ Name = "SettingsButton", AnchorPoint = Vector2.new(1, 0), Text = "SETTINGS", TextSize = 18,
		Color = Colors.Purple, ZIndex = Z, Visible = false, Parent = slot })
	table.insert(self.Conns, UIKit.Face(self.Button).Activated:Connect(function()
		self:SetOpen(true)
	end))

	UIKit.AssignSelectionImages(slot)
	self:_layout()
	self:_refresh()
	return self
end

-- The SettingsScreen (UIController screen), or nil while it is not mounted.
function SettingsPanel:_screen()
	local ui = self.Registry and self.Registry.UIController
	local screens = ui and ui.Screens
	return screens and screens.SettingsScreen or nil
end

function SettingsPanel:_layout()
	local i = if UIKit.IsPhone() then 2 else 1
	self.Button.Size = L.ButtonSize[i]
	self.Button.Position = L.ButtonPos[i]
	local constraint = UIKit.Face(self.Button):FindFirstChildOfClass("UITextSizeConstraint")
	if constraint then
		constraint.MaxTextSize = L.ButtonText[i]
	end
end

function SettingsPanel:_refresh()
	self.Button.Visible = self.Active
end

-- true opens the menu (only from the button while this panel is active); false closes it.
function SettingsPanel:SetOpen(open)
	open = open == true and self.Active
	self.Open = open
	local screen = self:_screen()
	if screen == nil then
		return
	end
	if open then
		pcall(screen.Open, screen)
	elseif screen.IsOpen then
		pcall(screen.Close, screen)
	end
end

function SettingsPanel:SetActive(active)
	self.Active = active == true
	self:_layout()
	self:_refresh()
end

function SettingsPanel:Destroy()
	for _, c in self.Conns do
		c:Disconnect()
	end
	table.clear(self.Conns)
	self.Button:Destroy()
end

return SettingsPanel
