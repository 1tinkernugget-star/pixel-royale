-- ProfileCore (ARCHITECTURE section 42). Pure profile logic: schema, migrations, reconcile, lease claim and
-- fenced save. No side effects at require time, so unit tests can require clones in Edit mode.
-- Record (the DataStore value): { Data = <profile data> or nil (brand new), Lease = { JobId, Token, ExpiresAt } or nil, SavedAt }.
-- Every function returns a NEW record table and never mutates the record it is given.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("PixelRoyale"):WaitForChild("Config"):WaitForChild("CosmeticConfig"))
local WalletCore = require(script.Parent:WaitForChild("WalletCore"))
local ProgressCore = require(script.Parent:WaitForChild("ProgressCore"))
local SettingsCore = require(ReplicatedStorage:WaitForChild("PixelRoyale"):WaitForChild("SettingsCore"))

local ProfileCore = {}

ProfileCore.CURRENT_SCHEMA = 1
ProfileCore.LEASE_SECONDS = 90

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
ProfileCore.DeepCopy = deepCopy

-- Categories that store a palette key in the old schema-0 shape.
local RENDER_CATEGORIES = { "PlayerSkin", "BlasterSkin", "PickaxeSkin", "WoodWall", "BrickWall", "MetalWall" }

-- First non-default item whose visual.key equals key, searching the categories in order.
local function findByKey(key, categories)
	for _, catId in ipairs(categories) do
		for _, it in ipairs(Config.ItemsIn(catId)) do
			if it.source ~= "Default" and it.visual.key == key then
				return it
			end
		end
	end
	return nil
end

-- Old palette key -> item table, "default" (implicit, nothing to store) or nil (unknown).
local function mapKey(key, categories)
	if type(key) ~= "string" then
		return nil
	end
	if key == "Default" then
		return "default"
	end
	return findByKey(key, categories)
end

-- Fresh profile data for a brand-new player. Every call builds new tables (no shared defaults).
function ProfileCore.NewData(now)
	now = now or os.time()
	local owned = {}
	for _, id in ipairs(Config.StarterIds) do
		owned[id] = true
	end
	local data = {
		Schema = ProfileCore.CURRENT_SCHEMA,
		Cosmetics = { Owned = owned, Equipped = {}, Favorites = {} },
		Meta = { Created = now, LastJoin = now, Joins = 0, StarterGiven = true },
	}
	WalletCore.Ensure(data)
	ProgressCore.Ensure(data, now)
	SettingsCore.Ensure(data)
	return data
end

-- Adds every missing field from a fresh template. Never removes anything. Mutates and returns data.
function ProfileCore.Reconcile(data, now)
	now = now or os.time()
	if type(data.Cosmetics) ~= "table" then
		data.Cosmetics = {}
	end
	local c = data.Cosmetics
	if type(c.Owned) ~= "table" then
		c.Owned = {}
	end
	if type(c.Equipped) ~= "table" then
		c.Equipped = {}
	end
	if type(c.Favorites) ~= "table" then
		c.Favorites = {}
	end
	if type(data.Meta) ~= "table" then
		data.Meta = {}
	end
	local m = data.Meta
	if m.Created == nil then
		m.Created = now
	end
	if m.LastJoin == nil then
		m.LastJoin = now
	end
	if m.Joins == nil then
		m.Joins = 0
	end
	if m.StarterGiven ~= true then
		for _, id in ipairs(Config.StarterIds) do
			c.Owned[id] = true
		end
		m.StarterGiven = true
	end
	WalletCore.Ensure(data)
	ProgressCore.Ensure(data, now)
	SettingsCore.Ensure(data)
	return data
end

-- Schema 0 (no Schema field; the roadmap shape) -> schema 1. Pure: builds a new table, reads old only.
local function migrateFromV0(old, now)
	local data = ProfileCore.NewData(now)
	data.Schema = 1
	local owned = if type(old.owned) == "table" then old.owned else {}
	local equipped = if type(old.equipped) == "table" then old.equipped else {}
	local unknown = false
	for key, flag in owned do
		if flag == true then
			local it = mapKey(key, RENDER_CATEGORIES)
			if type(it) == "table" then
				data.Cosmetics.Owned[it.id] = true
			elseif it ~= "default" then
				unknown = true
			end
		end
	end
	if equipped.character ~= nil then
		local skin = mapKey(equipped.character, { "PlayerSkin" })
		if type(skin) == "table" then
			data.Cosmetics.Owned[skin.id] = true
			data.Cosmetics.Equipped.PlayerSkin = skin.id
		elseif skin ~= "default" then
			unknown = true
		end
	end
	if equipped.wall ~= nil then
		local wall = mapKey(equipped.wall, { "WoodWall" })
		if type(wall) == "table" then
			data.Cosmetics.Owned[wall.id] = true
			data.Cosmetics.Equipped.WoodWall = wall.id
		elseif wall ~= "default" then
			unknown = true
		end
	end
	for key in equipped do
		if key ~= "character" and key ~= "wall" then
			unknown = true
		end
	end
	for key in old do
		if key ~= "owned" and key ~= "equipped" then
			unknown = true -- top-level fields we do not map (coins, notes, ...)
		end
	end
	if unknown then
		data.Legacy = deepCopy(old) -- nothing is lost: unmapped keys stay here verbatim
	end
	return data
end

-- Migration steps by source schema. Ordered and never edited after release.
local MIGRATIONS = {
	[0] = migrateFromV0,
}

-- Returns migrated data (copy-safe: pass a deep copy you own), or nil and reason "newer" | "malformed".
function ProfileCore.Migrate(old, now)
	now = now or os.time()
	if type(old) ~= "table" then
		return nil, "malformed"
	end
	local schema = old.Schema
	if schema == nil then
		schema = 0
	end
	if type(schema) ~= "number" or schema ~= math.floor(schema) or schema < 0 then
		return nil, "malformed"
	end
	if schema > ProfileCore.CURRENT_SCHEMA then
		return nil, "newer"
	end
	local data = old
	while schema < ProfileCore.CURRENT_SCHEMA do
		local step = MIGRATIONS[schema]
		if step == nil then
			return nil, "malformed"
		end
		data = step(data, now)
		schema = data.Schema
	end
	return ProfileCore.Reconcile(data, now), nil
end

-- ctx = { JobId, Token, Now, LeaseSeconds? }. A lease is live when ExpiresAt > Now and JobId ~= ctx.JobId.
-- Returns newRecord, "claimed" | nil, "locked" | nil, "newer" | nil, "malformed".
function ProfileCore.Claim(record, ctx)
	if record ~= nil and type(record) ~= "table" then
		return nil, "malformed"
	end
	if record ~= nil and type(record.Data) == "table" and type(record.Data.Schema) == "number" and record.Data.Schema > ProfileCore.CURRENT_SCHEMA then
		return nil, "newer"
	end
	local lease = if record ~= nil then record.Lease else nil
	if type(lease) == "table" and (tonumber(lease.ExpiresAt) or 0) > ctx.Now and lease.JobId ~= ctx.JobId then
		return nil, "locked"
	end
	local out = {}
	if record ~= nil then
		for k, v in record do
			out[k] = v
		end
	end
	out.Lease = {
		JobId = ctx.JobId,
		Token = ctx.Token,
		ExpiresAt = ctx.Now + (ctx.LeaseSeconds or ProfileCore.LEASE_SECONDS),
	}
	return out, "claimed"
end

-- Fenced write: only when the stored lease token is ctx.Token. release = true clears the lease.
-- Returns newRecord, "saved" | "released" | nil, "lost" | nil, "invalid" (data not a table).
function ProfileCore.Save(record, ctx, data, release)
	if type(record) ~= "table" or type(record.Lease) ~= "table" or record.Lease.Token ~= ctx.Token then
		return nil, "lost"
	end
	if type(record.Data) == "table" and type(record.Data.Schema) == "number" and record.Data.Schema > ProfileCore.CURRENT_SCHEMA then
		return nil, "lost"
	end
	if type(data) ~= "table" then
		return nil, "invalid"
	end
	local out = {}
	for k, v in record do
		out[k] = v
	end
	out.Data = data
	out.SavedAt = ctx.Now
	if release then
		out.Lease = nil
		return out, "released"
	end
	out.Lease = {
		JobId = ctx.JobId,
		Token = ctx.Token,
		ExpiresAt = ctx.Now + (ctx.LeaseSeconds or ProfileCore.LEASE_SECONDS),
	}
	return out, "saved"
end

-- Clears the lease without touching Data (used when a claimed profile cannot be used). ctx = { Token }.
-- Returns newRecord, "released" | nil, "lost".
function ProfileCore.Release(record, ctx)
	if type(record) ~= "table" or type(record.Lease) ~= "table" or record.Lease.Token ~= ctx.Token then
		return nil, "lost"
	end
	local out = {}
	for k, v in record do
		out[k] = v
	end
	out.Lease = nil
	return out, "released"
end

return ProfileCore
