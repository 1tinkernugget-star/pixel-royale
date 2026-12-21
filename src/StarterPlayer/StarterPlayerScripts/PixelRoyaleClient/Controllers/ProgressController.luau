-- ProgressController (client, Priority 47; ARCHITECTURE 67a). The screens' view of the server's ProgressState.
-- The client never decides levels, tiers, quests or chests: it shows the last state and asks the server for each change.
-- API: GetState(), GetStatus() ("loading" | "ready" | "failed"), GetReason(), Changed: Signal(state), Event: Signal(kind, payload)
--      (every ProgressEvent), Now(), SeasonLeft(), DailyLeft(), WeeklyLeft(), Refresh(),
--      Claim(track, tier) (track "Free" | "Premium"), ClaimAll(), BuyPass(kind, n, gems) (kind "premium" | "tiers"),
--      OpenChest(id), GetBoard(id, force) (cached 60 s, yields), Badges() -> { pass, quests, chests }.
-- Every action returns the server's answer { ok, reason?, granted?, state? } and applies its state. One request runs at a
-- time per kind ("claim", "buy", "chest"). Refresh runs on PR_ProfileReady, on page open (the pages call it), and 1-3 s after a
-- countdown reaches zero.
-- Test hooks: self._invoke(name, ...) -> ok, answer (replace it in tests), self.Resolve(name), self.ClockFn() -> server time.
-- Side effects only in Init/Start, so require is safe in Edit.
local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')

local Signal = require(ReplicatedStorage.PixelRoyale.Util.Signal)
local Net = require(ReplicatedStorage.PixelRoyale.Net)

local ProgressController = { Name = 'ProgressController', Priority = 47 }

local RETRY_TRIES = 3
local RETRY_GAP = 1.5
local REFRESH_MIN = 1
local REFRESH_JITTER = 2
local BOARD_TTL = 60
local MAX_TIER = 100
local MAX_STRING = 64
local FUNCTIONS = { RequestProgress = true, RequestPassClaim = true, RequestPassBuy = true, RequestChestOpen = true, RequestLeaderboard = true }
local TRACKS = { Free = true, Premium = true }
local BUY_KINDS = { premium = true, tiers = true }

local function resolveRemote(name: string)
	local ok, obj = pcall(function()
		if FUNCTIONS[name] then
			return Net.Function(name)
		end
		return Net.Event(name)
	end)
	if ok then return obj end
	return nil
end

local function isWhole(v: any): boolean
	return type(v) == 'number' and v == v and v % 1 == 0 and v ~= math.huge and v ~= -math.huge
end

local function badRequest()
	return { ok = false, reason = 'BAD_REQUEST' }
end

function ProgressController:Init(registry)
	self.Registry = registry
	self.Changed = Signal.new()
	self.Event = Signal.new()
	self.State = nil
	self.Status = 'loading'
	self.Reason = nil
	self.ArrivedAt = 0
	self.Token = 0
	self.Requesting = false
	self.Busy = {}
	self.Boards = {}
	self.BoardBusy = {}
	self.Started = false
	self.Resolve = nil
	self.ClockFn = nil
end

function ProgressController:_serverNow(): number
	if self.ClockFn then
		return self.ClockFn()
	end
	return workspace:GetServerTimeNow()
end

-- Calls a remote; returns true and the answer table, or false.
function ProgressController:_invoke(name: string, ...): (boolean, any)
	local fn
	if self.Resolve then
		fn = self.Resolve(name)
	else
		fn = resolveRemote(name)
	end
	if not fn then return false, nil end
	local ok, res = pcall(fn.InvokeServer, fn, ...)
	if ok and type(res) == 'table' then return true, res end
	return false, nil
end

-- Seconds from now to endsAt (0 when unknown).
local function secondsTo(endsAt: any, now: number): number
	if type(endsAt) ~= 'number' then return 0 end
	return math.max(0, endsAt - now)
end

-- Countdown of the nearest window ends, 1 to 3 s after it reaches zero.
function ProgressController:_scheduleRefresh()
	local token = self.Token
	local soonest = nil
	for _, left in ipairs({ self:SeasonLeft(), self:DailyLeft(), self:WeeklyLeft() }) do
		if left > 0 and (soonest == nil or left < soonest) then
			soonest = left
		end
	end
	if self.RefreshThread then
		pcall(task.cancel, self.RefreshThread)
		self.RefreshThread = nil
	end
	if soonest == nil then return end
	self.RefreshThread = task.delay(soonest + REFRESH_MIN + math.random() * REFRESH_JITTER, function()
		if self.Token == token then self:Refresh() end
	end)
end

-- Applies a ProgressState (ProgressSync, or the state inside an answer). ok = false keeps the last good state.
function ProgressController:_apply(state)
	if type(state) ~= 'table' then return end
	if state.ok == false then
		self.Reason = state.reason
		if state.reason == 'LOADING' then
			self.Status = 'loading'
		elseif state.reason ~= 'RATE' then
			self.Status = 'failed'
		end
		self.Changed:Fire(self.State)
		return
	end
	self.State = state
	self.Status = 'ready'
	self.Reason = nil
	self.ArrivedAt = self:_serverNow()
	self.Token += 1
	self:_scheduleRefresh()
	self.Changed:Fire(state)
end

-- Applies the state of an answer (or the answer itself when it is a failure).
function ProgressController:_answer(res)
	if type(res) ~= 'table' then return end
	if type(res.state) == 'table' then
		self:_apply(res.state)
	elseif res.ok == false then
		self:_apply(res)
	end
end

function ProgressController:GetState()
	return self.State
end

function ProgressController:GetStatus(): string
	return self.Status
end

function ProgressController:GetReason()
	return self.Reason
end

-- Progress clock (unix seconds): the server's state.now plus the time since it arrived.
function ProgressController:Now(): number
	if self.State == nil then return 0 end
	return self.State.now + (self:_serverNow() - self.ArrivedAt)
end

function ProgressController:SeasonLeft(): number
	local st = self.State
	if st == nil or type(st.season) ~= 'table' then return 0 end
	return secondsTo(st.season.endsAt, self:Now())
end

function ProgressController:DailyLeft(): number
	local st = self.State
	if st == nil or type(st.quests) ~= 'table' then return 0 end
	return secondsTo(st.quests.dailyEndsAt, self:Now())
end

function ProgressController:WeeklyLeft(): number
	local st = self.State
	if st == nil or type(st.quests) ~= 'table' then return 0 end
	return secondsTo(st.quests.weeklyEndsAt, self:Now())
end

-- Asks the server for the state. One request at a time; retries while the server is still loading.
function ProgressController:Refresh()
	if self.Requesting then return end
	self.Requesting = true
	task.spawn(function()
		local answered = false
		for attempt = 1, RETRY_TRIES do
			local ok, res = self:_invoke('RequestProgress')
			if ok then
				answered = true
				self:_answer(res)
				if res.ok ~= false or res.reason ~= 'LOADING' then break end
			end
			if attempt < RETRY_TRIES then task.wait(RETRY_GAP) end
		end
		if not answered and self.State == nil then
			self.Status = 'failed'
			self.Reason = 'BAD_REQUEST'
			self.Changed:Fire(nil)
		end
		self.Requesting = false
	end)
end

-- Runs one request of a kind ("claim" | "buy" | "chest"); a second one while it runs gets BUSY.
function ProgressController:_act(kind: string, name: string, ...)
	if self.Busy[kind] then return { ok = false, reason = 'BUSY' } end
	self.Busy[kind] = true
	local pok, ok, res = pcall(self._invoke, self, name, ...)
	self.Busy[kind] = nil
	if not pok or not ok or type(res) ~= 'table' then return badRequest() end
	self:_answer(res)
	if type(res.ok) ~= 'boolean' then res.ok = false end
	return res
end

-- Claims one battle pass tier on a track ("Free" | "Premium", tier 1..100).
function ProgressController:Claim(track: any, tier: any)
	if type(track) ~= 'string' or TRACKS[track] ~= true or not isWhole(tier) or tier < 1 or tier > MAX_TIER then
		return badRequest()
	end
	return self:_act('claim', 'RequestPassClaim', track, tier)
end

-- Claims every reachable tier on both tracks.
function ProgressController:ClaimAll()
	return self:_act('claim', 'RequestPassClaim', 'All')
end

-- kind "premium" (n = 1) or "tiers" (n = 1..25); gems = the price the screen showed.
function ProgressController:BuyPass(kind: any, n: any, gems: any)
	if type(kind) ~= 'string' or BUY_KINDS[kind] ~= true or not isWhole(n) or n < 1 or not isWhole(gems) or gems < 0 then
		return badRequest()
	end
	return self:_act('buy', 'RequestPassBuy', kind, n, gems)
end

-- Opens one chest of a kind. The server rolls; the answer carries granted = { reward }.
function ProgressController:OpenChest(id: any)
	if type(id) ~= 'string' or #id < 1 or #id > MAX_STRING then
		return badRequest()
	end
	return self:_act('chest', 'RequestChestOpen', id)
end

-- Leaderboard page of a board id (ProgressConfig.Boards). Cached for 60 s unless force; yields while the request runs.
function ProgressController:GetBoard(id: any, force: boolean?)
	if type(id) ~= 'string' or #id < 1 or #id > MAX_STRING then
		return badRequest()
	end
	local cached = self.Boards[id]
	local now = self:_serverNow()
	if cached and force ~= true and now - cached.at < BOARD_TTL then
		return cached.res
	end
	if self.BoardBusy[id] then
		return cached and cached.res or { ok = false, reason = 'BUSY' }
	end
	self.BoardBusy[id] = true
	local pok, ok, res = pcall(self._invoke, self, 'RequestLeaderboard', id)
	self.BoardBusy[id] = nil
	if not pok or not ok or type(res) ~= 'table' then
		return cached and cached.res or badRequest()
	end
	if res.ok ~= false then
		self.Boards[id] = { at = now, res = res }
	end
	return res
end

-- Numbers for the lobby badges: pass = tiers ready to claim, quests = 0 (quest badge: chests), chests = chests in hand.
function ProgressController:Badges()
	local st = self.State
	local pass, chests = 0, 0
	if st then
		if type(st.pass) == 'table' and type(st.pass.claimable) == 'number' then
			pass = st.pass.claimable
		end
		if type(st.chests) == 'table' then
			for _, n in pairs(st.chests) do
				if type(n) == 'number' then chests += n end
			end
		end
	end
	return { pass = pass, quests = 0, chests = chests }
end

function ProgressController:Start()
	if self.Started then return end
	self.Started = true
	local player = Players.LocalPlayer
	if not player then return end
	task.spawn(function()
		local sync = resolveRemote('ProgressSync')
		if sync and sync.OnClientEvent then
			sync.OnClientEvent:Connect(function(state) self:_apply(state) end)
		end
		local ev = resolveRemote('ProgressEvent')
		if ev and ev.OnClientEvent then
			ev.OnClientEvent:Connect(function(kind, payload)
				if type(kind) == 'string' then self.Event:Fire(kind, payload) end
			end)
		end
	end)
	local function maybeRefresh()
		if player:GetAttribute('PR_ProfileReady') == true then self:Refresh() end
	end
	player:GetAttributeChangedSignal('PR_ProfileReady'):Connect(maybeRefresh)
	maybeRefresh()
end

return ProgressController
