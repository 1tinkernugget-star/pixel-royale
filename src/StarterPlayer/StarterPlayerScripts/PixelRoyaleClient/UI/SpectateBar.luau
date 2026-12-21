-- SpectateBar: bottom-centre spectate bar. Cycles alive players and drives CameraController:SetTarget.
local Players = game:GetService('Players')
local RunService = game:GetService('RunService')

local Theme = require(script.Parent.Theme)
local UIKit = require(script.Parent.UIKit)
local Colors = Theme.Colors

local CHECK_EVERY = 0.25

local SpectateBar = { Name = 'SpectateBar' }

function SpectateBar:Init(registry, playerGui)
    self.Registry = registry
    self.IsOpen = false
    self.Current = nil

    local gui = UIKit.ScreenGui('PR_Spectate', playerGui, { Hud = true })
    gui.DisplayOrder = 40 -- ARCHITECTURE 38 ladder
    self.Gui = gui
    local root = Instance.new('CanvasGroup')
    root.Name = 'Root'
    root.BackgroundTransparency = 1
    root.BorderSizePixel = 0
    root.Size = UDim2.fromScale(1, 1)
    root.Visible = false
    root.Parent = gui
    self.Root = root

    local _, content = UIKit.Panel({ Name = 'SpectatePanel', AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -30), Size = UDim2.fromOffset(440, 72), ZIndex = 5, Parent = root })
    self.PrevButton = UIKit.Button({ Name = 'Prev', Size = UDim2.fromOffset(56, 44), Position = UDim2.fromOffset(12, 14), Text = '<', TextSize = 30, Color = Colors.Purple, ZIndex = 6, Parent = content })
    self.NextButton = UIKit.Button({ Name = 'Next', Size = UDim2.fromOffset(56, 44), Position = UDim2.new(1, -68, 0, 14), Text = '>', TextSize = 30, Color = Colors.Purple, ZIndex = 6, Parent = content })
    self.NameLabel = UIKit.TextLabel({ Name = 'Name', Text = '', Size = UDim2.new(1, -160, 0, 44), Position = UDim2.fromOffset(80, 14), TextColor = Colors.Gold, MaxTextSize = 22, ZIndex = 6, Parent = content })
end

-- Alive players (not local) that have a HumanoidRootPart, sorted by name.
function SpectateBar:Candidates()
    local list = {}
    local me = Players.LocalPlayer
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= me and p:GetAttribute('Alive') == true then
            local character = p.Character
            local hrp = character and character:FindFirstChild('HumanoidRootPart')
            if hrp then table.insert(list, { player = p, hrp = hrp }) end
        end
    end
    table.sort(list, function(a, b) return a.player.Name < b.player.Name end)
    return list
end

function SpectateBar:SetCameraTarget(hrp)
    local camera = self.Registry and self.Registry.CameraController
    if camera and camera.SetTarget then
        local ok, err = pcall(function() camera:SetTarget(hrp) end)
        if not ok then warn('[PixelRoyale] SpectateBar: SetTarget failed: ' .. tostring(err)) end
    end
end

-- Moves the selection by delta (wraps around). Returns false when nobody is left to watch.
function SpectateBar:Step(delta)
    local list = self:Candidates()
    if #list == 0 then return false end
    local current = 0
    for i, entry in ipairs(list) do
        if entry.player == self.Current then current = i end
    end
    local index = ((current + delta - 1) % #list) + 1
    local entry = list[index]
    self.Current = entry.player
    self.NameLabel.Text = 'SPECTATING  ' .. string.upper(entry.player.Name)
    self:SetCameraTarget(entry.hrp)
    return true
end

-- Re-evaluates lobby/HUD visibility after spectating starts or stops.
function SpectateBar:_refreshLobby()
    local ui = self.Registry and self.Registry.UIController
    if ui and ui.Refresh then
        local ok, err = pcall(ui.Refresh, ui)
        if not ok then warn('[PixelRoyale] SpectateBar refresh failed: ' .. tostring(err)) end
    end
end

function SpectateBar:Open()
    if self.IsOpen then return end
    if not self:Step(1) then
        require(script.Parent.Toasts):Show('Nobody left to spectate', 'info')
        return
    end
    self.IsOpen = true
    UIKit.FadeSlide(self.Root, true)
    self:_refreshLobby()
end

function SpectateBar:Close()
    if not self.IsOpen then return end
    self.IsOpen = false
    self.Current = nil
    UIKit.FadeSlide(self.Root, false)
    self:SetCameraTarget(nil)
    self:_refreshLobby()
end

-- Closes when the local player is alive again or the match is not running; advances if the target is gone.
function SpectateBar:Check()
    if not self.IsOpen then return end
    local player = Players.LocalPlayer
    local phase = UIKit.GetState('Phase', 'Waiting')
    if not player or player:GetAttribute('Alive') == true or phase ~= 'InProgress' then
        self:Close()
        return
    end
    local target = self.Current
    local valid = target ~= nil and target.Parent == Players and target:GetAttribute('Alive') == true and target.Character ~= nil and target.Character:FindFirstChild('HumanoidRootPart') ~= nil
    if not valid then
        if not self:Step(1) then self:Close() end
    end
end

function SpectateBar:Start()
    local input = self.Registry and self.Registry.InputController
    if input and input.ActionBegan then
        input.ActionBegan:Connect(function(action)
            if not self.IsOpen then return end
            if action == 'SpectateNext' then
                self:Step(1)
            elseif action == 'SpectatePrev' then
                self:Step(-1)
            end
        end)
    end
    UIKit.Face(self.PrevButton).Activated:Connect(function()
        if self.IsOpen then self:Step(-1) end
    end)
    UIKit.Face(self.NextButton).Activated:Connect(function()
        if self.IsOpen then self:Step(1) end
    end)

    local accumulator = 0
    RunService.Heartbeat:Connect(function(dt)
        accumulator += dt
        if accumulator < CHECK_EVERY then return end
        accumulator = 0
        self:Check()
    end)
end

return SpectateBar
