-- SettingsController (Priority 8, ARCHITECTURE section 72): the player's settings on the client.
-- Stored = what the server has (sparse). Draft = what the menu edits (sparse). Every change of the draft goes live at once:
-- SettingsState, the input bindings, the ReducedFlashing attribute, registry.Settings, then Changed. Apply saves the draft
-- through the server (RequestSaveSettings); Discard drops it.
-- Signals: Changed() on every draft change, Saved(result) after a successful Apply, Loaded(isLoaded) once the load ended.
-- IsLoaded is false when the server never answered: the defaults stay in force and play goes on.
-- Side effects only in Init/Start, so require is safe in Edit mode.
local Players = game:GetService("Players")
local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local SettingsController = {
	Name = "SettingsController",
	Priority = 8,
}

local LOAD_TRIES = 5
local LOAD_GAP = 2 -- seconds between tries

local function copy(v)
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, x in v do
		out[k] = copy(x)
	end
	return out
end

function SettingsController:Init(registry)
	self.Registry = registry
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	self.Config = require(pr:WaitForChild("Config", 10):WaitForChild("SettingsConfig", 10))
	self.Core = require(pr:WaitForChild("SettingsCore", 10))
	self.State = require(pr:WaitForChild("SettingsState", 10))
	self.Net = require(pr:WaitForChild("Net", 10))
	local Signal = require(pr:WaitForChild("Util", 10):WaitForChild("Signal", 10))
	self.Changed = Signal.new()
	self.Saved = Signal.new()
	self.Loaded = Signal.new()
	self.IsLoaded = false
	self.Stored = {}
	self.Draft = {}
	self.Applying = false
	self.BindsKey = nil -- the binds last pushed to the input; SetBindings runs only when they change
	self.env = { reducedMotion = self:_reducedMotion() }
	self.State.Replace(self.Core.Full({}, self.env))
	registry.Settings = self.State.Values

	-- The device asks for less motion: shake and flashes follow, until the player chooses otherwise.
	pcall(function()
		GuiService:GetPropertyChangedSignal("ReducedMotionEnabled"):Connect(function()
			self.env.reducedMotion = self:_reducedMotion()
			self:_changed()
		end)
	end)
end

function SettingsController:_reducedMotion(): boolean
	local ok, value = pcall(function()
		return GuiService.ReducedMotionEnabled
	end)
	return ok and value == true
end

function SettingsController:_input()
	local input = self.Registry and self.Registry.InputController
	if input and type(input.SetBindings) == "function" then
		return input
	end
	return nil
end

-- Pushes the draft into everything that reads settings. Does not fire Changed (see _changed).
function SettingsController:_apply()
	local full = self.Core.Full(self.Draft, self.env)
	self.State.Replace(full)
	self.Registry.Settings = self.State.Values
	local player = Players.LocalPlayer
	if player then
		player:SetAttribute("ReducedFlashing", full.ReducedFlashing == true)
	end
	if self.BindsKey == nil or not self.Core.Same(self.BindsKey, full.Binds) then
		self.BindsKey = copy(full.Binds)
		local input = self:_input()
		if input then
			input:SetBindings(self.Core.BuildBindings(full.Binds))
		end
	end
end

-- Every change of the draft: apply, then Changed.
function SettingsController:_changed()
	self:_apply()
	self.Changed:Fire()
end

function SettingsController:Start()
	self:_apply() -- the defaults (with the device's reduced motion) until the saved settings arrive
	task.spawn(function()
		local settings = nil
		for try = 1, LOAD_TRIES do
			local okRemote, remote = pcall(self.Net.Function, "RequestSettings")
			if okRemote then
				local ok, res = pcall(function()
					return remote:InvokeServer()
				end)
				if ok and type(res) == "table" and res.ok == true and type(res.settings) == "table" then
					settings = res.settings
					break
				end
			end
			if try < LOAD_TRIES then
				task.wait(LOAD_GAP)
			end
		end
		if settings then
			self.Stored = self.Core.Sanitize(settings)
			self.IsLoaded = true
			self.Draft = copy(self.Stored)
		else
			-- Nothing came: the defaults, plus whatever the player changed meanwhile.
			warn("[PixelRoyale] saved settings did not load; defaults are in use")
		end
		self:_changed()
		self.Loaded:Fire(self.IsLoaded)
	end)

	if RunService:IsStudio() then
		pcall(function()
			self:_installDevHooks()
		end)
	end
end

-- Full table of the draft (every key, defaults filled in, Binds and TouchPos always tables).
function SettingsController:GetFull()
	return self.Core.Full(self.Draft, self.env)
end

-- True when the draft differs from what the server has.
function SettingsController:IsDirty(): boolean
	return not self.Core.Same(self.Core.Full(self.Draft, self.env), self.Core.Full(self.Stored, self.env))
end

-- Sets one plain setting in the draft. false when the key or the value is not allowed.
function SettingsController:Set(key: string, value: any): boolean
	local def = self.Core.Defs[key]
	local v = self.Core.Check(key, value)
	if def == nil or v == nil then
		return false
	end
	-- A sparse draft keeps a value only when it differs from the default (or the player chose a motion setting).
	if def.motionDefault == nil and v == self.Core.DefaultOf(key, self.env) then
		self.Draft[key] = nil
	else
		self.Draft[key] = v
	end
	self:_changed()
	return true
end

-- Gives an action a key on a device. Returns true, or false plus reason (RESERVED, DEVICE, FIXED, CONFLICT, NEEDED) and the
-- other action when there is one. swap = true moves the conflicting key to the other action.
function SettingsController:Bind(id: string, device: string, keyName: string, swap: boolean?): (boolean, string?, string?)
	local newBinds, reason, other = self.Core.Bind(self.Draft.Binds or {}, id, device, keyName, swap == true)
	if newBinds == nil then
		return false, reason, other
	end
	self.Draft.Binds = if next(newBinds) ~= nil then newBinds else nil
	self:_changed()
	return true
end

-- Puts the default keys back for one action on one device. An action whose custom key holds one of these default keys
-- goes back to its own defaults in the same step (a swap made earlier would otherwise block both resets).
-- Returns true, or false, "INVALID" when the result still cannot be saved.
function SettingsController:ResetBind(id: string, device: string): (boolean, string?)
	local binds = copy(self.Draft.Binds or {})
	local function drop(actionId: string)
		if binds[device] then
			binds[device][actionId] = nil
			if next(binds[device]) == nil then
				binds[device] = nil
			end
		end
	end
	drop(id)
	for _, name in self.Core.DefaultKeys(id, device) do
		local other = self.Core.Conflict(binds, id, device, name)
		if other then
			drop(other)
		end
	end
	local clean, ok = self.Core.CheckBinds(binds)
	if not ok then
		return false, "INVALID"
	end
	self.Draft.Binds = clean
	self:_changed()
	return true
end

-- Touch layout: map { [control] = { x, y } } or nil for the default layout.
function SettingsController:SetTouchPos(map): boolean
	if map == nil then
		self.Draft.TouchPos = nil
	else
		local clean, ok = self.Core.CheckTouchPos(map)
		if not ok then
			return false
		end
		self.Draft.TouchPos = clean
	end
	self:_changed()
	return true
end

-- Back to the defaults in the draft: one category, or everything when categoryId is nil. Controls includes the bindings
-- and the touch layout. Saving needs Apply.
function SettingsController:Reset(categoryId: string?)
	local all = categoryId == nil
	for _, def in self.Config.Settings do
		if all or def.cat == categoryId then
			self.Draft[def.key] = nil
		end
	end
	if all or categoryId == "Controls" then
		self.Draft.Binds = nil
		self.Draft.TouchPos = nil
	end
	self:_changed()
end

-- Saves the draft. Yields. On success the server's answer becomes Stored and the draft. On failure the draft stays in
-- force and dirty. Returns { ok = true, refused = {...} } or { ok = false, reason = "..." }.
function SettingsController:Apply()
	if self.Applying then
		return { ok = false, reason = "BUSY" }
	end
	self.Applying = true
	local ok, res = pcall(function()
		return self.Net.Function("RequestSaveSettings"):InvokeServer(copy(self.Draft))
	end)
	self.Applying = false
	if not ok or type(res) ~= "table" then
		return { ok = false, reason = "NETWORK" }
	end
	if res.ok ~= true or type(res.settings) ~= "table" then
		return { ok = false, reason = tostring(res.reason or "REFUSED") }
	end
	self.Stored = self.Core.Sanitize(res.settings)
	self.Draft = copy(self.Stored)
	self:_changed()
	self.Saved:Fire(res)
	return { ok = true, refused = res.refused or {} }
end

-- Drops the draft and goes back to what is stored.
function SettingsController:Discard()
	self.Draft = copy(self.Stored)
	self:_changed()
end

-- Studio test events in PlayerGui.PR_DevClient (same style as the other controllers).
function SettingsController:_installDevHooks()
	local gui = Players.LocalPlayer:WaitForChild("PlayerGui", 10)
	if not gui then
		return
	end
	local dev = gui:FindFirstChild("PR_DevClient")
	if not dev then
		dev = Instance.new("Folder")
		dev.Name = "PR_DevClient"
		dev.Parent = gui
	end
	local function event(name: string, fn: (...any) -> ())
		local b = dev:FindFirstChild(name)
		if b == nil then
			b = Instance.new("BindableEvent")
			b.Name = name
			b.Parent = dev
		end
		if b:IsA("BindableEvent") then
			b.Event:Connect(fn)
		end
	end
	local function func(name: string, fn: (...any) -> any)
		local b = dev:FindFirstChild(name)
		if b == nil then
			b = Instance.new("BindableFunction")
			b.Name = name
			b.Parent = dev
		end
		if b:IsA("BindableFunction") then
			b.OnInvoke = fn
		end
	end
	event("SettingsSet", function(key, value)
		self:Set(key, value)
	end)
	event("SettingsBind", function(id, device, key, swap)
		self:Bind(id, device, key, swap)
	end)
	event("SettingsTouchPos", function(map)
		self:SetTouchPos(map)
	end)
	event("SettingsApply", function()
		self:Apply()
	end)
	event("SettingsDiscard", function()
		self:Discard()
	end)
	event("SettingsReset", function(cat)
		self:Reset(cat)
	end)
	func("SettingsInfo", function()
		return {
			loaded = self.IsLoaded,
			dirty = self:IsDirty(),
			stored = copy(self.Stored),
			draft = copy(self.Draft),
			effective = copy(self.State.Values),
		}
	end)
end

return SettingsController
