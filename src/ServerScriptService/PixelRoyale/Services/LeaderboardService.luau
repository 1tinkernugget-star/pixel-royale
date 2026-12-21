-- LeaderboardService (server, Priority 58): global boards from ProgressConfig.Boards (ARCHITECTURE 63).
-- One OrderedDataStore per board ("PR_Board_v1_<id>", plus "_S<season>" for season boards). Scores only go up
-- (UpdateAsync with math.max), a player's board is written at most once per 60 s (a later change waits for the guard),
-- and reads are cached per board for ProgressConfig.BoardRefresh seconds. A failed read keeps the last good page.
-- Without a live DataStore (SaveMode not "datastore", i.e. Studio) an in-memory table is used and saved = false.
-- Submit is called by ProgressService (after a match and when a player leaves); it reads the values synchronously and
-- only the write runs on its own thread, so nothing here can break the match flow.
local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local UserService = game:GetService("UserService")

local shared = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
local ProgressConfig = require(shared.Config.ProgressConfig)
local BattlePassConfig = require(shared.Config.BattlePassConfig)
local Net = require(shared.Net)
local RateLimiter = require(shared.Util.RateLimiter)

local LeaderboardService = {
	Name = "LeaderboardService",
	Priority = 58,
}

local WRITE_GUARD = 60 -- seconds between writes of one player and board
local DIRTY_EVERY = 5 -- seconds between checks of the writes that waited for the guard
local CLOSE_WAIT = 5 -- longest wait for writes at shutdown (DataService waits longer for its own saves)
local MAX_STRING = 64
local STORE_PREFIX = "PR_Board_v1_"
local DEV_FOLDER_NAME = "PR_DevHooks"

local boardById = {}
for _, b in ipairs(ProgressConfig.Boards) do
	boardById[b.id] = b
end

local function isWhole(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge and v % 1 == 0
end

-- Key of a board for one season (season boards only).
local function boardKey(board: any, season: any): string
	if board.season then
		return board.id .. "_S" .. tostring(season)
	end
	return board.id
end

-- The board value of a profile: a season stat (Progress.Pass[season].Stats) or the account level.
local function valueOf(data: any, board: any, season: any): number
	local p = if type(data) == "table" and type(data.Progress) == "table" then data.Progress else nil
	if p == nil then
		return 0
	end
	if board.stat == nil then
		return if type(p.Level) == "number" and p.Level >= 0 then math.floor(p.Level) else 0
	end
	local passes = if type(p.Pass) == "table" then p.Pass else nil
	local pass = if passes ~= nil and season ~= nil then passes[tostring(season)] else nil
	local stats = if type(pass) == "table" and type(pass.Stats) == "table" then pass.Stats else nil
	local v = if stats ~= nil then stats[board.stat] else nil
	return if type(v) == "number" and v == v and v >= 0 then math.floor(v) else 0
end

function LeaderboardService:Init(registry)
	self.Registry = registry
	self.Limiter = RateLimiter.new(4, 8)
	self._memory = {} -- boardKey -> { [userId] = { value, name } } (no live DataStore)
	self._pages = {} -- boardKey -> rows of the last good read
	self._fetchAt = {} -- boardKey -> os.clock() of the last read attempt
	self._fetching = {} -- boardKey -> true while a read runs
	self._names = {} -- userId -> name (successful lookups only)
	self._known = {} -- "userId|boardKey" -> highest value written (or queued and written)
	self._lastWrite = {} -- "userId|boardKey" -> os.clock() of the last write attempt
	self._dirty = {} -- "userId|boardKey" -> entry waiting for the guard
	self._stores = {} -- storeName -> ordered store, or false when unavailable
	self._inFlight = 0 -- writes running on their own threads
end

function LeaderboardService:_now(): number
	local shop = if self.Registry then self.Registry.ShopService else nil
	if type(shop) == "table" and type(shop._now) == "function" then
		local ok, t = pcall(shop._now, shop)
		if ok and type(t) == "number" then
			return t
		end
	end
	return os.time()
end

-- Clock for the write guard and the read cache (tests replace this method).
function LeaderboardService:_clock(): number
	return os.clock()
end

-- The OrderedDataStore of a name, or nil when it cannot be used. Tests replace this method.
function LeaderboardService:_ordered(name: string)
	local cached = self._stores[name]
	if cached ~= nil then
		return if cached then cached else nil
	end
	local ok, store = pcall(function()
		return DataStoreService:GetOrderedDataStore(name)
	end)
	if ok and store ~= nil then
		self._stores[name] = store
		return store
	end
	self._stores[name] = false
	return nil
end

function LeaderboardService:_nameOf(userId: number): string
	local cached = self._names[userId]
	if cached ~= nil then
		return cached
	end
	local ok, name = pcall(function()
		return Players:GetNameFromUserIdAsync(userId)
	end)
	if ok and type(name) == "string" then
		self._names[userId] = name
		return name
	end
	return "PLAYER"
end

-- Looks up the missing names of a page with one request. Names that stay unknown fall back to _nameOf.
function LeaderboardService:_loadNames(ids: { number })
	local missing = {}
	for _, uid in ipairs(ids) do
		if self._names[uid] == nil and uid > 0 then
			table.insert(missing, uid)
		end
	end
	if #missing == 0 then
		return
	end
	pcall(function()
		for _, info in ipairs(UserService:GetUserInfosByUserIdsAsync(missing)) do
			if type(info.Username) == "string" and #info.Username > 0 then
				self._names[info.Id] = info.Username
			end
		end
	end)
end

-- Memory rows of a board: sorted by value (then userId), ranked, cut to BoardSize.
function LeaderboardService:_memoryRows(key: string): { any }
	local list = {}
	for uid, e in pairs(self._memory[key] or {}) do
		table.insert(list, { userId = uid, value = e.value, name = e.name })
	end
	table.sort(list, function(a, b)
		if a.value ~= b.value then
			return a.value > b.value
		end
		return a.userId < b.userId
	end)
	local rows = {}
	for i = 1, math.min(#list, ProgressConfig.BoardSize) do
		local e = list[i]
		rows[i] = { rank = i, userId = e.userId, name = e.name or "PLAYER", value = e.value }
	end
	return rows
end

-- One read of the store (replaces the cached page on success). nil on error.
function LeaderboardService:_fetch(storeName: string): any?
	local store = self:_ordered(storeName)
	if store == nil then
		return nil
	end
	local ok, entries = pcall(function()
		local pages = store:GetSortedAsync(false, ProgressConfig.BoardSize)
		return pages:GetCurrentPage()
	end)
	if not ok or type(entries) ~= "table" then
		warn("[PixelRoyale] LeaderboardService: read of " .. storeName .. " failed, showing the last page")
		return nil
	end
	local ids = {}
	for _, e in ipairs(entries) do
		local uid = tonumber(e.key)
		if uid ~= nil and isWhole(uid) then
			table.insert(ids, uid)
		end
	end
	self:_loadNames(ids)
	local rows = {}
	for _, e in ipairs(entries) do
		local uid = tonumber(e.key)
		if uid ~= nil and isWhole(uid) and type(e.value) == "number" then
			table.insert(rows, { rank = #rows + 1, userId = uid, value = e.value, name = self:_nameOf(uid) })
		end
	end
	return rows
end

-- Rows of a board: memory when not live, else the cached page (read at most once per BoardRefresh).
function LeaderboardService:_read(board: any, season: any, live: boolean): ({ any }, boolean)
	local key = boardKey(board, season)
	if not live then
		return self:_memoryRows(key), false
	end
	local now = self:_clock()
	local last = self._fetchAt[key]
	if self._fetching[key] == true or (last ~= nil and now - last < ProgressConfig.BoardRefresh) then
		return self._pages[key] or {}, true
	end
	self._fetching[key] = true
	self._fetchAt[key] = now
	local rows = self:_fetch(STORE_PREFIX .. key)
	self._fetching[key] = nil
	if rows ~= nil then
		self._pages[key] = rows
	end
	return self._pages[key] or {}, true
end

-- Writes one entry now. live: UpdateAsync with math.max on its own thread; otherwise the memory table.
function LeaderboardService:_write(pair: string, entry: any)
	self._lastWrite[pair] = self:_clock()
	self._dirty[pair] = nil
	if not entry.live then
		local rows = self._memory[entry.key]
		if rows == nil then
			rows = {}
			self._memory[entry.key] = rows
		end
		local cur = rows[entry.userId]
		if cur == nil or cur.value < entry.value then
			rows[entry.userId] = { value = entry.value, name = entry.name }
		end
		self._known[pair] = math.max(self._known[pair] or 0, entry.value)
		return
	end
	self._inFlight += 1
	task.spawn(function()
		local ok = false
		local store = self:_ordered(entry.storeName)
		if store ~= nil then
			ok = pcall(function()
				store:UpdateAsync(tostring(entry.userId), function(old)
					return math.max(if type(old) == "number" then old else 0, entry.value)
				end)
			end)
		end
		if ok then
			self._known[pair] = math.max(self._known[pair] or 0, entry.value)
		else
			if self._dirty[pair] == nil then
				self._dirty[pair] = entry
			end
			warn("[PixelRoyale] LeaderboardService: write of " .. entry.storeName .. " failed, retrying later")
		end
		self._inFlight -= 1
	end)
end

-- Queues a write when the value went up. Inside the 60 s guard the write waits in _dirty.
function LeaderboardService:_queue(player: Player, board: any, season: any, value: number, live: boolean)
	local key = boardKey(board, season)
	local pair = tostring(player.UserId) .. "|" .. key
	if (self._known[pair] or 0) >= value then
		return
	end
	local entry = {
		userId = player.UserId,
		name = player.Name,
		key = key,
		storeName = STORE_PREFIX .. key,
		value = value,
		live = live,
	}
	local last = self._lastWrite[pair]
	if last ~= nil and self:_clock() - last < WRITE_GUARD then
		local waiting = self._dirty[pair]
		if waiting == nil or waiting.value < value then
			self._dirty[pair] = entry
		end
		return
	end
	self:_write(pair, entry)
end

-- Writes the waiting entries whose guard has passed (force: all of them, used at shutdown).
function LeaderboardService:_flushDirty(force: boolean?)
	local now = self:_clock()
	for pair, entry in pairs(table.clone(self._dirty)) do
		local last = self._lastWrite[pair]
		if force == true or last == nil or now - last >= WRITE_GUARD then
			self:_write(pair, entry)
		end
	end
	if self._inFlight < 0 then
		self._inFlight = 0
	end
end

-- Submit (ProgressService): reads each board value of a ready profile now and queues the ones that went up.
function LeaderboardService:Submit(player: Player, data: any, saveMode: any, season: any)
	if player == nil or type(data) ~= "table" then
		return
	end
	local live = saveMode == "datastore"
	for _, board in ipairs(ProgressConfig.Boards) do
		local s = nil
		if board.season then
			s = season
			if type(s) ~= "number" then
				continue
			end
		end
		local value = valueOf(data, board, s)
		if value > 0 then
			self:_queue(player, board, s, value, live)
		end
	end
end

-- RequestLeaderboard(boardId) -> { ok, board, rows, you = { value, rank? }, at, saved }.
function LeaderboardService:_hLeaderboard(player, ...)
	if select("#", ...) ~= 1 then
		return { ok = false, reason = "BAD_REQUEST" }
	end
	local boardId = ...
	if type(boardId) ~= "string" or #boardId > MAX_STRING then
		return { ok = false, reason = "BAD_REQUEST" }
	end
	local board = boardById[boardId]
	if board == nil then
		return { ok = false, reason = "BAD_REQUEST" }
	end
	if not self.Limiter:Check(player) then
		return { ok = false, reason = "RATE" }
	end
	local ds = if self.Registry then self.Registry.DataService else nil
	local profile = if ds then ds:GetProfile(player) else nil
	if type(profile) ~= "table" or profile.State ~= "ready" then
		return { ok = false, reason = if type(profile) == "table" then "DATA_OFF" else "LOADING" }
	end
	local season = nil
	if board.season then
		season = BattlePassConfig.SeasonAt(self:_now()).index
	end
	local live = profile.SaveMode == "datastore"
	local rows, saved = self:_read(board, season, live)
	local rank = nil
	for i, row in ipairs(rows) do
		if row.userId == player.UserId then
			rank = i
			break
		end
	end
	return {
		ok = true,
		board = board.id,
		rows = rows,
		you = { value = valueOf(profile.Data, board, season), rank = rank },
		at = os.time(),
		saved = saved,
	}
end

-- Shutdown: writes what is waiting (the guard is ignored) and waits at most CLOSE_WAIT seconds. Never in Studio.
function LeaderboardService:_onClose()
	if RunService:IsStudio() then
		return
	end
	self:_flushDirty(true)
	local deadline = os.clock() + CLOSE_WAIT
	while self._inFlight > 0 and os.clock() < deadline do
		task.wait(0.1)
	end
end

local function devFolder(): Folder
	local folder = ServerStorage:FindFirstChild(DEV_FOLDER_NAME)
	if folder == nil then
		folder = Instance.new("Folder")
		folder.Name = DEV_FOLDER_NAME
		folder.Parent = ServerStorage
	end
	return folder :: Folder
end

local function bindHook(folder: Folder, name: string, fn: (...any) -> any)
	local bf = folder:FindFirstChild(name)
	if bf == nil then
		bf = Instance.new("BindableFunction")
		bf.Name = name
		bf.Parent = folder
	end
	if bf:IsA("BindableFunction") then
		bf.OnInvoke = fn
	end
end

-- Studio dev hooks. Prog_Board(json) fills the memory boards: a JSON array of { board, userId, value, name }.
function LeaderboardService:_bindDevHooks()
	local folder = devFolder()
	bindHook(folder, "Prog_Board", function(json: any): number
		if type(json) ~= "string" then
			return 0
		end
		local ok, list = pcall(function()
			return HttpService:JSONDecode(json)
		end)
		if not ok or type(list) ~= "table" then
			return 0
		end
		local n = 0
		for _, r in ipairs(list) do
			if type(r) == "table" and type(r.board) == "string" and isWhole(r.userId) and type(r.value) == "number" and r.value >= 0 then
				local board = boardById[r.board]
				if board ~= nil then
					local season = nil
					if board.season then
						season = BattlePassConfig.SeasonAt(self:_now()).index
					end
					local key = boardKey(board, season)
					local rows = self._memory[key]
					if rows == nil then
						rows = {}
						self._memory[key] = rows
					end
					rows[r.userId] = { value = r.value, name = if type(r.name) == "string" then string.sub(r.name, 1, 20) else "PLAYER" }
					n += 1
				end
			end
		end
		return n
	end)
end

function LeaderboardService:Start()
	local reg = self.Registry or {}
	Net.Function("RequestLeaderboard").OnServerInvoke = function(player, ...)
		local ok, result = pcall(function(...)
			return self:_hLeaderboard(player, ...)
		end, ...)
		if ok and type(result) == "table" then
			return result
		end
		warn("[PixelRoyale] LeaderboardService RequestLeaderboard failed: " .. tostring(result))
		return { ok = false, reason = "BAD_REQUEST" }
	end

	task.spawn(function()
		while true do
			task.wait(DIRTY_EVERY)
			local ok, err = pcall(self._flushDirty, self, false)
			if not ok then
				warn("[PixelRoyale] LeaderboardService flush: " .. tostring(err))
			end
		end
	end)

	Players.PlayerRemoving:Connect(function(player)
		self.Limiter:Remove(player)
	end)

	game:BindToClose(function()
		self:_onClose()
	end)

	if RunService:IsStudio() then
		self:_bindDevHooks()
	end
	if reg.DataService == nil then
		warn("[PixelRoyale] LeaderboardService: DataService missing, boards are read only")
	end
end

return LeaderboardService
