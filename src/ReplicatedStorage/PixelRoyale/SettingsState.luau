-- SettingsState (client, ARCHITECTURE section 72): the settings in force right now. Any client module may require it, at any time:
-- it starts with the defaults and SettingsController writes the player's own values into it (live, also while the menu previews a change).
--   SettingsState.Get(key)                 current value (performance mode already applied)
--   SettingsState.Observe(key, fn)         runs fn(value) now and on every change; returns a function that stops it
--   SettingsState.ParticleScale()          0 .. 1, share of particles to spawn
--   SettingsState.ParticleCount(n)         n scaled; at least 1 while particles are on, 0 when they are off
--   SettingsState.SpriteRate()             0 (still) .. 1, speed of animated pixel art
--   SettingsState.IsMenuOpen() / MenuChanged:Connect(fn(open))   the settings menu is on screen (game input is paused)
-- Only SettingsController calls Replace and SetMenuOpen. Values must not be written by anybody else.
local shared = script.Parent
local Config = require(shared:WaitForChild("Config"):WaitForChild("SettingsConfig"))
local Core = require(shared:WaitForChild("SettingsCore"))
local Signal = require(shared:WaitForChild("Util"):WaitForChild("Signal"))

local SettingsState = {}

SettingsState.Values = Core.Effective(Core.Full({}, nil))
SettingsState.Changed = Signal.new() -- (key, value)
SettingsState.MenuChanged = Signal.new() -- (open)

local menuOpen = false

function SettingsState.Get(key: string): any
	return SettingsState.Values[key]
end

function SettingsState.Observe(key: string, fn: (any) -> ()): () -> ()
	local conn = SettingsState.Changed:Connect(function(k, v)
		if k == key then fn(v) end
	end)
	fn(SettingsState.Values[key])
	return function()
		conn:Disconnect()
	end
end

function SettingsState.ParticleScale(): number
	return Config.ParticleScale[SettingsState.Values.Particles] or 1
end

function SettingsState.ParticleCount(n: number): number
	local k = SettingsState.ParticleScale()
	if k <= 0 or n <= 0 then return 0 end
	return math.max(1, math.floor(n * k + 0.5))
end

function SettingsState.SpriteRate(): number
	return Config.SpriteRate[SettingsState.Values.PixelArt] or 1
end

function SettingsState.IsMenuOpen(): boolean
	return menuOpen
end

function SettingsState.SetMenuOpen(open: boolean)
	open = open == true
	if open == menuOpen then return end
	menuOpen = open
	SettingsState.MenuChanged:Fire(open)
end

-- full = SettingsCore.Full(...). Fires Changed for every key whose effective value is different now.
function SettingsState.Replace(full: any)
	local nextValues = Core.Effective(full)
	local changed = {}
	for key, v in nextValues do
		if not Core.Same(SettingsState.Values[key], v) then
			SettingsState.Values[key] = v
			table.insert(changed, key)
		end
	end
	for _, key in changed do SettingsState.Changed:Fire(key, SettingsState.Values[key]) end
end

return SettingsState
