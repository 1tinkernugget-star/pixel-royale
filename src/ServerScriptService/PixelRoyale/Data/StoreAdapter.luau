-- StoreAdapter (ARCHITECTURE section 42): the only code that talks to DataStoreService.
--   StoreAdapter.Open(name) -> store            store.Kind = "datastore" | "memory"
--   store:Update(key, transform, userIds) -> ok, result|err
--       transform(old, keyInfo) returns the new value, or nil to cancel (no write). It must not yield.
--       UpdateAsync under pcall: 3 tries, waits 1 s and 2 s with jitter, no retry on permanent errors.
--   store:Read(key) -> ok, value|err             uncached GetAsync (tests and dev hooks only)
--   StoreAdapter.NewMemory(name) -> memory store (tests)
-- The memory store emulates UpdateAsync in server memory and lives as long as the server does.
local DataStoreService = game:GetService("DataStoreService")
local RunService = game:GetService("RunService")

local StoreAdapter = {}

local Store = {}
Store.__index = Store

local TRIES = 3

-- Error codes that retrying cannot fix (the leading three digits of the message).
local PERMANENT = {
	[101] = true, [102] = true, [103] = true, [104] = true, [105] = true, [106] = true, [107] = true,
	[403] = true, [509] = true, [511] = true, [512] = true, [513] = true,
}

local memoryByName = {}

local function deepCopy(value)
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for k, v in value do
		out[deepCopy(k)] = deepCopy(v)
	end
	return out
end

local function isPermanent(err)
	local code = tonumber(string.match(tostring(err), "^(%d%d%d)"))
	return code ~= nil and PERMANENT[code] == true
end

local function keyInfoFor(store, key)
	return {
		GetUserIds = function()
			return deepCopy(store._ids[key] or {})
		end,
		GetMetadata = function()
			return deepCopy(store._meta[key] or {})
		end,
	}
end

local function memoryUpdate(self, key, transform, userIds)
	local current = self._values[key]
	local ok, newValue = pcall(transform, deepCopy(current), keyInfoFor(self, key))
	if not ok then
		return false, newValue
	end
	if newValue == nil then
		return true, deepCopy(current) -- cancelled: stored value unchanged
	end
	self._values[key] = deepCopy(newValue)
	self._ids[key] = deepCopy(userIds or self._ids[key] or {})
	return true, deepCopy(newValue)
end

local function datastoreUpdate(self, key, transform, userIds)
	local lastErr = nil
	local delay = 1
	for attempt = 1, TRIES do
		local ok, result = pcall(self._ds.UpdateAsync, self._ds, key, function(old, keyInfo)
			local value = transform(old, keyInfo)
			if value == nil then
				return nil
			end
			-- Pass user ids and metadata through, or the store drops them on this write.
			local ids = userIds
			local meta = nil
			if keyInfo ~= nil then
				if ids == nil then
					ids = keyInfo:GetUserIds()
				end
				meta = keyInfo:GetMetadata()
			end
			return value, ids, meta
		end)
		if ok then
			return true, result
		end
		lastErr = result
		if isPermanent(result) or attempt == TRIES then
			break
		end
		task.wait(delay * (0.5 + math.random()))
		delay = delay * 2
	end
	return false, lastErr
end

function Store:Update(key, transform, userIds)
	if self.Kind == "memory" then
		return memoryUpdate(self, key, transform, userIds)
	end
	return datastoreUpdate(self, key, transform, userIds)
end

function Store:Read(key)
	if self.Kind == "memory" then
		return true, deepCopy(self._values[key])
	end
	local optsOk, opts = pcall(Instance.new, "DataStoreGetOptions")
	if optsOk then
		opts.UseCache = false
	end
	local ok, value = pcall(function()
		return self._ds:GetAsync(key, if optsOk then opts else nil)
	end)
	if ok then
		return true, value
	end
	return false, value
end

function StoreAdapter.NewMemory(name)
	return setmetatable({
		Kind = "memory",
		Name = name or "memory",
		_values = {},
		_ids = {},
		_meta = {},
	}, Store)
end

-- Real DataStore when the place allows it; otherwise the shared memory store for that name.
-- An unpublished place errors in GetDataStore. In Studio one probe read also has to succeed.
function StoreAdapter.Open(name)
	local ok, ds = pcall(function()
		return DataStoreService:GetDataStore(name)
	end)
	local reason = "GetDataStore failed: " .. tostring(ds)
	if ok and ds then
		local usable = true
		if RunService:IsStudio() then
			usable = pcall(function()
				return ds:GetAsync("PR_Probe")
			end)
			reason = "probe read failed"
		end
		if usable then
			return setmetatable({ Kind = "datastore", Name = name, _ds = ds }, Store)
		end
	end
	local store = memoryByName[name]
	if store == nil then
		store = StoreAdapter.NewMemory(name)
		memoryByName[name] = store
		warn("[StoreAdapter] DataStore '" .. name .. "' unavailable (" .. reason .. "); using the memory store")
	end
	return store
end

return StoreAdapter
