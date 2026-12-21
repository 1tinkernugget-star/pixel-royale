-- SettingsCore (ARCHITECTURE section 71): the rules for player settings, used by the server and the client.
-- Pure: no services besides requiring the configs, no yields, no state. Every function returns new tables.
-- A "sparse" table holds only what the player chose themselves: { [settingKey] = value, Binds = { kb = {...}, pad = {...} },
-- TouchPos = { [control] = { x, y } } }. That is what is sent and saved. "Full" = every key, defaults filled in.
-- Bad entries (unknown key, wrong type, out of range, reserved or clashing key) are ignored, never clamped into something else.
local shared = script.Parent
local Config = require(shared:WaitForChild("Config"):WaitForChild("SettingsConfig"))
local Keybinds = require(shared:WaitForChild("Config"):WaitForChild("Keybinds"))

local SettingsCore = {}

local DEFS, ACTIONS, ACTION_ORDER = {}, {}, {}
for _, def in Config.Settings do
	DEFS[def.key] = def
end
for _, group in Config.ActionGroups do
	for _, a in group.actions do
		ACTIONS[a.id] = a
		table.insert(ACTION_ORDER, a.id)
	end
end
local RESERVED, PAD, MOUSE, TOUCH = {}, {}, {}, {}
for _, n in Config.ReservedKeys do RESERVED[n] = true end
for _, n in Config.PadKeys do PAD[n] = true end
for _, n in Config.MouseKeys do MOUSE[n] = true end
for _, n in Config.TouchControls do TOUCH[n] = true end
local KEYCODES = {}
for _, item in Enum.KeyCode:GetEnumItems() do KEYCODES[item.Name] = item end

SettingsCore.Defs = DEFS
SettingsCore.Actions = ACTIONS
SettingsCore.ActionOrder = ACTION_ORDER
SettingsCore.Devices = { "kb", "pad" }

local function copy(v)
	if type(v) ~= "table" then return v end
	local out = {}
	for k, x in v do out[k] = copy(x) end
	return out
end
SettingsCore.Copy = copy

local function same(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then return a == b end
	for k, v in a do if not same(v, b[k]) then return false end end
	for k in b do if a[k] == nil then return false end end
	return true
end
SettingsCore.Same = same

---------------------------------------------------------------------------
-- Plain settings
---------------------------------------------------------------------------

-- env = { reducedMotion = bool }: the device asks for less motion, so shake is off and flashes are reduced until the player decides.
function SettingsCore.DefaultOf(key: string, env): any
	local def = DEFS[key]
	if def == nil then return nil end
	if env and env.reducedMotion == true and def.motionDefault ~= nil then return def.motionDefault end
	return def.default
end

-- The value when it is allowed for this key, else nil.
function SettingsCore.Check(key: string, value: any): any
	local def = DEFS[key]
	if def == nil then return nil end
	if def.kind == "toggle" then
		if type(value) == "boolean" then return value end
	elseif def.kind == "slider" then
		if type(value) == "number" and value == value and value >= def.min and value <= def.max and (value - def.min) % def.step == 0 then return value end
	elseif def.kind == "choice" then
		if type(value) == "string" then
			for _, o in def.options do if o.id == value then return value end end
		end
	end
	return nil
end

---------------------------------------------------------------------------
-- Key bindings. device = "kb" (keyboard and mouse) or "pad" (controller). Keys are saved by name.
---------------------------------------------------------------------------

function SettingsCore.KeyItem(name: any): EnumItem?
	if type(name) ~= "string" then return nil end
	if MOUSE[name] then return (Enum.UserInputType :: any)[name] end
	return KEYCODES[name]
end

-- "kb" | "pad" | nil for a KeyCode or a mouse button.
function SettingsCore.DeviceOf(item: any): string?
	if typeof(item) ~= "EnumItem" then return nil end
	if item.EnumType == Enum.UserInputType then return if MOUSE[item.Name] then "kb" else nil end
	if item.EnumType ~= Enum.KeyCode then return nil end
	if PAD[item.Name] then return "pad" end
	if string.find(item.Name, "^Button") or string.find(item.Name, "^DPad") or string.find(item.Name, "^Thumbstick") or string.find(item.Name, "^World%d") or string.find(item.Name, "^Mouse") then return nil end
	return "kb"
end

function SettingsCore.IsReserved(name: string): boolean
	return RESERVED[name] == true
end

local function rebindable(id: string, device: string): boolean
	local a = ACTIONS[id]
	return a ~= nil and (device == "kb" or (device == "pad" and a.pad ~= false))
end
SettingsCore.CanRebind = rebindable

-- Default key names of an action on a device, from Config.Keybinds.
function SettingsCore.DefaultKeys(id: string, device: string): { string }
	local out = {}
	for _, item in Keybinds[id] or {} do
		if SettingsCore.DeviceOf(item) == device then table.insert(out, item.Name) end
	end
	return out
end

-- Key names in force: the player's own list, else the defaults. May be empty (no key).
function SettingsCore.KeysOf(binds: any, id: string, device: string): { string }
	local own = binds and binds[device] and binds[device][id]
	if type(own) == "table" then return copy(own) end
	return SettingsCore.DefaultKeys(id, device)
end

local function shareContext(a, b): boolean
	for _, x in a.ctx do for _, y in b.ctx do if x == y then return true end end end
	return false
end

-- The action that already uses this key where `id` works, or nil.
function SettingsCore.Conflict(binds: any, id: string, device: string, keyName: string): string?
	local a = ACTIONS[id]
	if a == nil then return nil end
	for _, other in ACTION_ORDER do
		if other ~= id and shareContext(a, ACTIONS[other]) and table.find(SettingsCore.KeysOf(binds, other, device), keyName) then return other end
	end
	return nil
end

-- A list for one action is fine when every key exists, belongs to the device and is not reserved.
local function listOk(id: string, device: string, list: any): boolean
	if type(list) ~= "table" or not rebindable(id, device) then return false end
	local n = 0
	for k in list do
		n += 1
		if type(k) ~= "number" or n > Config.MaxKeysPerAction then return false end
	end
	if n ~= #list or n > Config.MaxKeysPerAction or (n == 0 and ACTIONS[id].need and #SettingsCore.DefaultKeys(id, device) > 0) then return false end
	local seen = {}
	for _, name in list do
		local item = SettingsCore.KeyItem(name)
		if item == nil or RESERVED[name] or seen[name] or SettingsCore.DeviceOf(item) ~= device then return false end
		seen[name] = true
	end
	return true
end

-- True when no two actions that work in the same place share a key.
function SettingsCore.BindsClear(binds: any, device: string): boolean
	for _, id in ACTION_ORDER do
		for _, name in SettingsCore.KeysOf(binds, id, device) do
			if SettingsCore.Conflict(binds, id, device, name) then return false end
		end
	end
	return true
end

-- Checks { kb = {...}, pad = {...} }. A device with a bad or clashing list is left out as a whole. Second result: true when all was fine.
function SettingsCore.CheckBinds(raw: any): (any, boolean)
	if type(raw) ~= "table" then return nil, false end
	local out, clean = {}, true
	for device in raw do if device ~= "kb" and device ~= "pad" then clean = false end end
	for _, device in SettingsCore.Devices do
		local map = raw[device]
		if type(map) == "table" then
			local kept, ok = {}, true
			for id, list in map do
				if type(id) ~= "string" or not listOk(id, device, list) then ok = false break end
				if not same(list, SettingsCore.DefaultKeys(id, device)) then kept[id] = copy(list) end
			end
			if ok and SettingsCore.BindsClear({ [device] = kept }, device) then
				if next(kept) ~= nil then out[device] = kept end
			else
				clean = false
			end
		elseif map ~= nil then
			clean = false
		end
	end
	return (if next(out) ~= nil then out else nil), clean
end

-- Gives an action a new key (it replaces the action's other keys on that device).
-- -> newBinds | nil, "RESERVED" | nil, "DEVICE" | nil, "FIXED" | nil, "CONFLICT", otherActionId | nil, "NEEDED", otherActionId
-- swap = true resolves a conflict: the other action gets this action's old first key (or loses the key when there is none).
function SettingsCore.Bind(binds: any, id: string, device: string, keyName: string, swap: boolean?): (any, string?, string?)
	if not rebindable(id, device) then return nil, "FIXED" end
	local item = SettingsCore.KeyItem(keyName)
	if item == nil or RESERVED[keyName] then return nil, "RESERVED" end
	if SettingsCore.DeviceOf(item) ~= device then return nil, "DEVICE" end
	local out = copy(binds or {})
	out[device] = out[device] or {}
	local old = SettingsCore.KeysOf(binds, id, device)
	out[device][id] = { keyName }
	local give = if old[1] ~= keyName then old[1] else nil
	for _ = 1, #ACTION_ORDER do
		local other = SettingsCore.Conflict(out, id, device, keyName)
		if other == nil then break end
		if not swap then return nil, "CONFLICT", other end
		if not rebindable(other, device) then return nil, "FIXED", other end
		local list = SettingsCore.KeysOf(out, other, device)
		local at = table.find(list, keyName) :: number
		if give and SettingsCore.Conflict(out, other, device, give) == nil and not table.find(list, give) then
			list[at] = give
		else
			table.remove(list, at)
		end
		if #list == 0 and ACTIONS[other].need then return nil, "NEEDED", other end
		out[device][other] = list
	end
	local clean, ok = SettingsCore.CheckBinds(out)
	if not ok then return nil, "CONFLICT" end
	return clean or {}
end

-- Table for InputController:SetBindings: { [action] = { EnumItem, ... } } for every action in Config.Keybinds.
function SettingsCore.BuildBindings(binds: any): { [string]: { EnumItem } }
	local out = {}
	for id, defaults in Keybinds do
		if ACTIONS[id] then
			local list = {}
			for _, device in SettingsCore.Devices do
				for _, name in SettingsCore.KeysOf(binds, id, device) do table.insert(list, SettingsCore.KeyItem(name)) end
			end
			out[id] = list
		else
			out[id] = copy(defaults)
		end
	end
	return out
end

---------------------------------------------------------------------------
-- Touch layout
---------------------------------------------------------------------------

function SettingsCore.CheckTouchPos(raw: any): (any, boolean)
	if type(raw) ~= "table" then return nil, false end
	local out, clean, n = {}, true, 0
	for name, p in raw do
		n += 1
		if n > Config.MaxEntries then return nil, false end
		local ok = TOUCH[name] == true and type(p) == "table" and #p == 2
		if ok then
			for i = 1, 2 do
				local v = p[i]
				if type(v) ~= "number" or v ~= v or v % 1 ~= 0 or v < 0 or v > Config.TouchMaxOffset then ok = false end
			end
		end
		if ok then out[name] = { p[1], p[2] } else clean = false end
	end
	return (if next(out) ~= nil then out else nil), clean
end

---------------------------------------------------------------------------
-- Whole tables
---------------------------------------------------------------------------

-- Sparse table from untrusted input. Second result: list of the top-level keys that were refused (wholly or partly).
function SettingsCore.Sanitize(raw: any): (any, { string })
	local out, refused = {}, {}
	if type(raw) ~= "table" then return out, refused end
	local n = 0
	for key, value in raw do
		n += 1
		if n > Config.MaxEntries then break end
		if key == "Binds" then
			local b, ok = SettingsCore.CheckBinds(value)
			out.Binds = b
			if not ok then table.insert(refused, "Binds") end
		elseif key == "TouchPos" then
			local t, ok = SettingsCore.CheckTouchPos(value)
			out.TouchPos = t
			if not ok then table.insert(refused, "TouchPos") end
		elseif type(key) == "string" and SettingsCore.Check(key, value) ~= nil then
			out[key] = value
		else
			table.insert(refused, string.sub(tostring(key), 1, 32))
		end
	end
	return out, refused
end

-- What the server stores: the clean request; a refused entry keeps the value stored before.
function SettingsCore.Accept(stored: any, raw: any): (any, { string })
	local clean, refused = SettingsCore.Sanitize(raw)
	local before = SettingsCore.Sanitize(stored)
	for _, key in refused do
		if key == "Binds" then
			for _, device in SettingsCore.Devices do
				local had = before.Binds and before.Binds[device]
				if had and not (clean.Binds and clean.Binds[device]) and type(raw.Binds) == "table" and raw.Binds[device] ~= nil then
					clean.Binds = clean.Binds or {}
					clean.Binds[device] = had
				end
			end
		elseif clean[key] == nil and before[key] ~= nil then
			clean[key] = before[key]
		end
	end
	return clean, refused
end

-- Every setting with a value, plus Binds and TouchPos (always tables).
function SettingsCore.Full(sparse: any, env): any
	local clean = SettingsCore.Sanitize(sparse)
	local out = {}
	for key in DEFS do
		local v = clean[key]
		if v == nil then v = SettingsCore.DefaultOf(key, env) end
		out[key] = v
	end
	out.Binds = clean.Binds or {}
	out.TouchPos = clean.TouchPos or {}
	return out
end

-- What the game uses: the full table with performance mode applied.
function SettingsCore.Effective(full: any): any
	local out = copy(full)
	if full.PerformanceMode == true then
		for k, v in Config.Performance do out[k] = v end
	end
	return out
end

-- Profile field data.Settings (additive, schema stays 1). Repairs a broken table; called by ProfileCore for new and loaded profiles.
function SettingsCore.Ensure(data: any)
	data.Settings = (SettingsCore.Sanitize(data.Settings))
	return data
end

return SettingsCore
