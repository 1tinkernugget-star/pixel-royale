-- UIController (Priority 60): mounts every UI screen into PlayerGui and drives their visibility from match state.
local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')

local UIController = { Name = 'UIController', Priority = 60 }

local SCREEN_ORDER = { 'Toasts', 'ProgressToasts', 'LobbyScreen', 'HUDScreen', 'EndScreen', 'SpectateBar', 'TouchControls', 'SettingsScreen', 'Transitions' }

function UIController:Init(registry)
    self.Registry = registry
    self.Screens = {}
    self.Shown = {}
end

function UIController:SetShown(name, value)
    if self.Shown[name] == value then return end
    self.Shown[name] = value
    local screen = self.Screens[name]
    if screen and screen.SetVisible then
        local ok, err = pcall(screen.SetVisible, screen, value)
        if not ok then warn('[PixelRoyale] ' .. name .. ':SetVisible failed: ' .. tostring(err)) end
    end
end

-- Lobby: not Alive, not spectating and the end panel closed, in ANY phase (its status line shows the match state).
-- HUD: while Alive, while spectating, and during InProgress, so the kill feed stays up for spectators.
function UIController:Refresh()
    local UIKit = self.UIKit
    local player = Players.LocalPlayer
    if not UIKit or not player then return end
    local phase = UIKit.GetState('Phase', 'Waiting')
    local alive = player:GetAttribute('Alive') == true
    local endScreen = self.Screens.EndScreen
    if endScreen and endScreen.OnState then
        local ok, err = pcall(endScreen.OnState, endScreen, phase, alive)
        if not ok then warn('[PixelRoyale] EndScreen:OnState failed: ' .. tostring(err)) end
    end
    -- A phase or Alive change that flips lobby <-> HUD plays the wipe, with the switch at its midpoint.
    -- Spectate toggles (no phase/Alive change) switch directly.
    local key = tostring(phase) .. (alive and '|1' or '|0')
    local changed = self.LastKey ~= nil and key ~= self.LastKey
    self.LastKey = key
    local lobby, hud = self:Targets()
    local switching = self.Shown.LobbyScreen ~= lobby or self.Shown.HUDScreen ~= hud
    local transitions = self.Screens.Transitions
    if changed and switching and self.Shown.LobbyScreen ~= nil and transitions and type(transitions.Wipe) == 'function' then
        self.WipePending = true
        local ok, err = pcall(transitions.Wipe, transitions, function()
            self.WipePending = false
            self:Apply()
        end)
        if not ok then
            self.WipePending = false
            warn('[PixelRoyale] Transitions:Wipe failed: ' .. tostring(err))
            self:Apply()
        end
    else
        self:Apply()
    end
end

-- Desired lobby / HUD visibility. The same rules as before: lobby and HUD depend on Alive, spectating,
-- the end panel and the phase. TouchControls uses the HUD rule and hides itself when input is not Touch.
function UIController:Targets()
    local phase = self.UIKit.GetState('Phase', 'Waiting')
    local alive = Players.LocalPlayer:GetAttribute('Alive') == true
    local endScreen = self.Screens.EndScreen
    local spectate = self.Screens.SpectateBar
    local spectating = spectate ~= nil and spectate.IsOpen == true
    local endShown = endScreen ~= nil and endScreen.Shown == true
    local lobby = (not alive) and (not spectating) and (not endShown)
    local hud = alive or spectating or phase == 'InProgress'
    return lobby, hud
end

-- Applies the desired visibility. While a wipe is pending, the wipe midpoint does the switch instead.
function UIController:Apply()
    if self.WipePending then return end
    local lobby, hud = self:Targets()
    self:SetShown('LobbyScreen', lobby)
    self:SetShown('HUDScreen', hud)
    self:SetShown('TouchControls', hud)
    -- SettingsScreen: only its gear button follows the HUD rule; the menu itself is opened by its own controls.
    self:SetShown('SettingsScreen', hud)
    -- Toasts sit bottom-centre in the lobby and shop, and under the ALIVE / ELIMS chips in a match.
    local toasts = self.Screens.Toasts
    if toasts and toasts.SetPlacement then
        pcall(toasts.SetPlacement, toasts, lobby and 'bottom' or 'top')
    end
end

function UIController:Start()
    local uiFolder = script.Parent.Parent:WaitForChild('UI')
    self.UIKit = require(uiFolder:WaitForChild('UIKit'))
    local player = Players.LocalPlayer
    local playerGui = player:WaitForChild('PlayerGui')

    for _, name in ipairs(SCREEN_ORDER) do
        local moduleScript = uiFolder:FindFirstChild(name)
        local ok, screen = false, nil
        if moduleScript then
            ok, screen = pcall(require, moduleScript)
        end
        if ok and type(screen) == 'table' then
            self.Screens[name] = screen
            if screen.Init then
                local okInit, err = pcall(screen.Init, screen, self.Registry, playerGui)
                if not okInit then warn('[PixelRoyale] UI ' .. name .. ' Init failed: ' .. tostring(err)) end
            end
        else
            warn('[PixelRoyale] UI module failed to load: ' .. name .. ' ' .. tostring(screen))
        end
    end

    for _, name in ipairs(SCREEN_ORDER) do
        local screen = self.Screens[name]
        if screen and screen.Start then
            local ok, err = pcall(screen.Start, screen)
            if not ok then warn('[PixelRoyale] UI ' .. name .. ' Start failed: ' .. tostring(err)) end
        end
    end

    player.AttributeChanged:Connect(function()
        self:Refresh()
    end)
    local pr = ReplicatedStorage:WaitForChild('PixelRoyale')
    local function hookState(folder)
        folder.AttributeChanged:Connect(function()
            self:Refresh()
        end)
    end
    local state = pr:FindFirstChild('State')
    if state then hookState(state) end
    pr.ChildAdded:Connect(function(child)
        if child.Name == 'State' then
            hookState(child)
            self:Refresh()
        end
    end)
    self:Refresh()
end

return UIController
