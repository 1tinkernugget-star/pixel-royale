-- AntiCheatService (server, Priority 61): position checks for living players. Contract: ARCHITECTURE.md section 82.
-- Never kicks, never bans, never tells the player. It refuses, puts the character back and logs.
-- Pure maths: AntiCheatService._internal. Side effects only in Init / Start.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local HttpService = game:GetService("HttpService")
local Workspace = game:GetService("Workspace")

local AntiCheatService = {
	Name = "AntiCheatService",
	Priority = 61,
}

local CHECK_EVERY_DEFAULT = 0.1
local ON_GROUND = 2.5 -- root height above the floor that counts as standing (standing is 2)
local ELAPSED_CAP = 0.75 -- seconds of movement a wall detour may use
local ARRIVE_MIN = 0.2 -- seconds (+ 1.5 x ping) after a server move before the character counts as arrived: until then
-- the client may still be sending where it was before
local CORRECTED_BUDGET = 10 -- studs of reserve after a correction (a full one would pay for being corrected)
local DEGRADED_FOR = 300 -- seconds that enforcement stays off after the safety rule fired
local GOOD_MAX_AGE = 1.0 -- a last good position older than this is not used for the wall check
local MIN_SIDE = 0.6 -- a wall is crossed only when both ends of the move are this far from its plane
local RAY_DOWN = Vector3.new(0, -40, 0)
local RING_SIZE = 100
local MASS_WINDOW = 60
local MASS_MIN_PLAYERS = 3
local MASS_SHARE = 0.3
local MAX_HITS = 8
local MAX_RUN = 3
local DEV_FOLDER_NAME = "PR_DevHooks"
local RULES = { Hover = true, Bounds = true, Reach = true, Speed = true, Noclip = true }
local MODES = { enforce = true, log = true, off = true }

---------------------------------------------------------------------------
-- Pure maths (no instances; exposed as AntiCheatService._internal)
---------------------------------------------------------------------------

local function isFinite(n: number): boolean
	return n == n and n > -math.huge and n < math.huge
end

local function flatDist(a: Vector3, b: Vector3): number
	local dx = a.X - b.X
	local dz = a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

-- Leaky bucket step. budget: studs left, refill: studs per second, cap: most it can hold, flat: studs moved.
-- Returns the new budget and true, or 0 and false when this move takes the budget below zero.
local function stepSpeed(budget: number, dt: number, refill: number, cap: number, flat: number): (number, boolean)
	local left = math.min(cap, budget + refill * math.max(dt, 0)) - flat
	if left < 0 then
		return 0, false
	end
	return left, true
end

-- Studs a wall detour may use: refill x min(elapsed, ELAPSED_CAP) + slack.
local function wallAllowance(refill: number, elapsed: number, slack: number): number
	return refill * math.clamp(elapsed, 0, ELAPSED_CAP) + slack
end

-- Does the flat segment A-B go through wall edge (kind, i, k)?
-- H: along X at z = k*G over x in [i*G, (i+1)*G]. V: along Z at x = i*G over z in [k*G, (k+1)*G].
-- Both ends must be at least minSide off the wall's plane, on different sides, and the crossing must lie inside the span.
local function crossesWall(A: Vector3, B: Vector3, kind: string, i: number, k: number, G: number, minSide: number): boolean
	local plane, sa, sb, pa, pb, lo, hi
	if kind == "H" then
		plane = k * G
		sa = A.Z - plane
		sb = B.Z - plane
		pa = A.X
		pb = B.X
		lo = i * G
		hi = (i + 1) * G
	else
		plane = i * G
		sa = A.X - plane
		sb = B.X - plane
		pa = A.Z
		pb = B.Z
		lo = k * G
		hi = (k + 1) * G
	end
	if math.abs(sa) < minSide or math.abs(sb) < minSide then
		return false
	end
	if (sa > 0) == (sb > 0) then
		return false
	end
	local cross = pa + (pb - pa) * (sa / (sa - sb))
	return cross >= lo and cross <= hi
end

-- Run of touching walls along one line around index i. hasWall(j) is true when neighbour j belongs to the run.
-- At most maxEach walls are looked at each way. Returns the first and last index of the run.
local function runEnds(hasWall: (number) -> boolean, i: number, maxEach: number): (number, number)
	local lo, hi = i, i
	for _ = 1, maxEach do
		if hasWall(lo - 1) then
			lo -= 1
		else
			break
		end
	end
	for _ = 1, maxEach do
		if hasWall(hi + 1) then
			hi += 1
		else
			break
		end
	end
	return lo, hi
end

-- The two end points of a run lo..hi. For H the plane index is k and the run index is i; for V it is the other way round.
local function runEndPoints(kind: string, i: number, k: number, lo: number, hi: number, G: number): (Vector3, Vector3)
	if kind == "H" then
		return Vector3.new(lo * G, 0, k * G), Vector3.new((hi + 1) * G, 0, k * G)
	end
	return Vector3.new(i * G, 0, lo * G), Vector3.new(i * G, 0, (hi + 1) * G)
end

-- Shortest legal way round a run: the cheaper of going round either end point.
local function detourAround(A: Vector3, B: Vector3, E1: Vector3, E2: Vector3): number
	local d1 = flatDist(A, E1) + flatDist(E1, B)
	local d2 = flatDist(A, E2) + flatDist(E2, B)
	return math.min(d1, d2)
end

AntiCheatService._internal = {
	stepSpeed = stepSpeed,
	wallAllowance = wallAllowance,
	crossesWall = crossesWall,
	runEnds = runEnds,
	runEndPoints = runEndPoints,
	detourAround = detourAround,
	flatDist = flatDist,
}

---------------------------------------------------------------------------
-- Records and flags
---------------------------------------------------------------------------

local function bindHook(folder: Instance, name: string, fn: (...any) -> any)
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

function AntiCheatService:Init(registry)
	self.Registry = registry
	local shared = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	self.Constants = require(shared.Constants)
	self.GameConfig = require(shared.Config.GameConfig)
	self.MapConfig = require(shared.Config.MapConfig)
	self.G = require(shared.Config.BuildConfig).GridSize
	self.Grid = require(shared.BuildGrid)
	self.PA = self.Constants.PlayerAttr
	self.WA = self.Constants.WallAttr

	local configModule = script.Parent.Parent:FindFirstChild("SecurityConfig")
	local ok, cfg = false, nil
	if configModule and configModule:IsA("ModuleScript") then
		ok, cfg = pcall(require, configModule)
	end
	if not ok or type(cfg) ~= "table" then
		warn("[PixelRoyale] AntiCheatService: SecurityConfig missing, every rule is off")
		cfg = {}
	end
	self.Config = cfg
	self.Refill = self.GameConfig.WalkSpeed * (cfg.SpeedFactor or 1)
	self.ArenaCenter = self.MapConfig.ArenaCenter
	self.ArenaHalf = self.MapConfig.ArenaSize / 2
	self.GroundY = self.MapConfig.GroundY
	self.Version = self.GameConfig.Version

	self.Recs = {}
	self.Override = {}
	self.DegradedUntil = 0
	self.Ring = {}
	self.RingNext = 0
	self.FlagTimes = {}
	self.Pass = 0
	self.ParamsPass = -1
	self.Params = nil
	self.WallFolder = nil
	self.WallRay = nil
	self.WallOverlap = nil
	self.LastPass = os.clock()
	self.FrameDt = 1 / 60
	self.ErrorWarned = false
end

function AntiCheatService:_rec(player: Player)
	local rec = self.Recs[player]
	if rec == nil then
		rec = {
			character = nil,
			pivotChar = nil,
			waitSince = nil,
			waitTarget = nil,
			corrected = false,
			good = nil,
			goodAt = 0,
			safe = nil,
			lastPos = nil,
			lastAt = nil,
			changedAt = 0,
			budget = 0,
			hoverSince = nil,
			ping = 0,
			score = 0,
			scoreAt = 0,
			flags = {},
			lastWarn = {},
		}
		self.Recs[player] = rec
	end
	return rec
end

-- Mode of a rule: the Sec_Mode override or SecurityConfig.Rules. Enforce becomes log while the server is degraded.
function AntiCheatService:_mode(rule: string): string
	local mode = self.Override[rule] or (self.Config.Rules and self.Config.Rules[rule]) or "off"
	if mode == "enforce" and os.clock() < self.DegradedUntil then
		return "log"
	end
	return mode
end

function AntiCheatService:_pingOf(player: Player): number
	local ok, value = pcall(player.GetNetworkPing, player)
	if not ok or type(value) ~= "number" or not isFinite(value) then
		return 0
	end
	return math.clamp(value, 0, self.Config.PingMax or 0.5)
end

-- Safety rule: movement flags from at least 3 players within 60 s and more than 30 % of the living players mean that the
-- rules are wrong rather than the players: enforcement drops to log for DEGRADED_FOR seconds.
function AntiCheatService:_checkMass(now: number)
	local kept, users, count = {}, {}, 0
	for _, entry in self.FlagTimes do
		if now - entry.t <= MASS_WINDOW then
			table.insert(kept, entry)
			if not users[entry.uid] then
				users[entry.uid] = true
				count += 1
			end
		end
	end
	self.FlagTimes = kept
	local living = 0
	for _, player in Players:GetPlayers() do
		if player:GetAttribute(self.PA.Alive) == true then
			living += 1
		end
	end
	if count >= MASS_MIN_PLAYERS and living > 0 and count / living > MASS_SHARE then
		self.DegradedUntil = now + DEGRADED_FOR
		self.FlagTimes = {}
		warn(string.format("[Security] %d players flagged in %d s with %d alive: enforcement drops to log for %d s", count, MASS_WINDOW, living, DEGRADED_FOR))
	end
end

-- Records a flag: score, counts, ring buffer (last 100), one warn per player and rule every LogEvery seconds.
function AntiCheatService:Flag(player: any, rule: string, detail: string)
	if typeof(player) ~= "Instance" or not player:IsA("Player") or not RULES[rule] or player.Parent ~= Players then
		return
	end
	local cfg = self.Config
	local rec = self:_rec(player)
	local now = os.clock()
	local weight = (cfg.Weights and cfg.Weights[rule]) or 1
	rec.score = rec.score * 0.5 ^ ((now - rec.scoreAt) / (cfg.ScoreHalfLife or 60)) + weight
	rec.scoreAt = now
	rec.flags[rule] = (rec.flags[rule] or 0) + 1

	self.RingNext = self.RingNext % RING_SIZE + 1
	self.Ring[self.RingNext] = { t = now, uid = player.UserId, rule = rule, detail = detail }
	if rule ~= "Reach" and now >= self.DegradedUntil then
		table.insert(self.FlagTimes, { t = now, uid = player.UserId })
		self:_checkMass(now)
	end

	local last = rec.lastWarn[rule]
	if last == nil or now - last >= (cfg.LogEvery or 5) then
		rec.lastWarn[rule] = now
		warn(string.format("[Security] %s user=%d %s | ping %d ms | server %d ms | v%s",
			rule, player.UserId, detail, math.round(rec.ping * 1000), math.round(self.FrameDt * 1000), tostring(self.Version)))
	end
end

-- Reach claim from a handler that refused for distance. Logged only when far beyond the limit.
function AntiCheatService:Reach(player: any, action: string, distance: number, limit: number)
	if typeof(player) ~= "Instance" or not player:IsA("Player") or type(distance) ~= "number" or type(limit) ~= "number" then
		return
	end
	if self:_mode("Reach") == "off" then
		return
	end
	local cfg = self.Config
	if distance > limit * (cfg.ReachFactor or 2) + (cfg.ReachSlack or 10) then
		self:Flag(player, "Reach", string.format("%s from %.1f studs, allowed %.1f", tostring(action), distance, limit))
	end
end

---------------------------------------------------------------------------
-- World queries
---------------------------------------------------------------------------

function AntiCheatService:_inArena(pos: Vector3, margin: number): boolean
	local half = self.ArenaHalf + margin
	return math.abs(pos.X - self.ArenaCenter.X) <= half and math.abs(pos.Z - self.ArenaCenter.Z) <= half
end

-- Ray params for the floor test: every character, loot drops and client FX are ignored. Built once per loop pass.
function AntiCheatService:_rayParams(): RaycastParams
	if self.ParamsPass ~= self.Pass or self.Params == nil then
		local ignore = {}
		for _, player in Players:GetPlayers() do
			if player.Character then
				table.insert(ignore, player.Character)
			end
		end
		local loot = Workspace:FindFirstChild("LootDrops")
		if loot then
			table.insert(ignore, loot)
		end
		local fx = Workspace:FindFirstChild("PR_ClientFX")
		if fx then
			table.insert(ignore, fx)
		end
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = ignore
		params.RespectCanCollide = true
		self.Params = params
		self.ParamsPass = self.Pass
	end
	return self.Params
end

-- Root height above the floor, 40 studs ray down.
function AntiCheatService:_height(pos: Vector3): number
	local hit = Workspace:Raycast(pos, RAY_DOWN, self:_rayParams())
	local floorY = self.GroundY
	if hit then
		floorY = hit.Position.Y
	end
	return pos.Y - floorY
end

function AntiCheatService:_wallFolder(): Instance?
	return Workspace:FindFirstChild("Walls")
end

-- Ray and overlap params that only see the Walls folder (cached while the folder is the same).
function AntiCheatService:_wallParams(folder: Instance): (RaycastParams, OverlapParams)
	if self.WallFolder ~= folder or self.WallRay == nil then
		local ray = RaycastParams.new()
		ray.FilterType = Enum.RaycastFilterType.Include
		ray.FilterDescendantsInstances = { folder }
		local overlap = OverlapParams.new()
		overlap.FilterType = Enum.RaycastFilterType.Include
		overlap.FilterDescendantsInstances = { folder }
		self.WallRay = ray
		self.WallOverlap = overlap
		self.WallFolder = folder
	end
	return self.WallRay, self.WallOverlap
end

-- A standing place: finite, inside the arena and not inside a wall.
function AntiCheatService:_standing(pos: Vector3): boolean
	if not (isFinite(pos.X) and isFinite(pos.Y) and isFinite(pos.Z)) or not self:_inArena(pos, 0) then
		return false
	end
	local folder = self:_wallFolder()
	if folder then
		local _, overlap = self:_wallParams(folder)
		if #Workspace:GetPartBoundsInBox(CFrame.new(pos), Vector3.new(1, 3, 1), overlap) > 0 then
			return false
		end
	end
	return true
end

-- Walls of BuildService that are older than WallAge + ping are checked; younger ones may have changed during the move.
function AntiCheatService:_wallBreach(A: Vector3, B: Vector3, allow: number, ping: number): string?
	local folder = self:_wallFolder()
	if folder == nil then
		return nil
	end
	local ray = self:_wallParams(folder)
	local serverNow = workspace:GetServerTimeNow()
	local maxAge = (self.Config.WallAge or 1) + ping
	local bs = self.Registry and self.Registry.BuildService
	local function old(part: Instance): boolean
		local built = part:GetAttribute(self.WA.BuiltAt)
		return type(built) ~= "number" or serverNow - built >= maxAge
	end
	local function neighbour(edge: string): boolean
		if bs == nil or type(bs.GetWallAt) ~= "function" then
			return false
		end
		local wall = bs:GetWallAt(edge)
		return wall ~= nil and old(wall)
	end
	local y = B.Y
	local from = Vector3.new(A.X, y, A.Z)
	local to = Vector3.new(B.X, y, B.Z)
	for _ = 1, MAX_HITS do
		local delta = to - from
		if delta.Magnitude < 0.01 then
			break
		end
		local hit = Workspace:Raycast(from, delta, ray)
		if hit == nil then
			break
		end
		local part = hit.Instance
		local edge = part:GetAttribute(self.WA.Edge)
		local kind, i, k = self.Grid.Parse(edge)
		if kind ~= nil and old(part) and crossesWall(A, B, kind, i, k, self.G, MIN_SIDE) then
			local lo, hi
			if kind == "H" then
				lo, hi = runEnds(function(j: number): boolean
					return neighbour(string.format("H:%d:%d", j, k))
				end, i, MAX_RUN)
			else
				lo, hi = runEnds(function(j: number): boolean
					return neighbour(string.format("V:%d:%d", i, j))
				end, k, MAX_RUN)
			end
			local e1, e2 = runEndPoints(kind, i, k, lo, hi, self.G)
			local detour = detourAround(A, B, e1, e2)
			if detour > allow then
				return string.format("crossed wall %s, detour %.1f, allowed %.1f", tostring(edge), detour, allow)
			end
		end
		from = hit.Position + delta.Unit * 0.05
		if (to - from):Dot(delta) <= 0 then
			break
		end
	end
	return nil
end

---------------------------------------------------------------------------
-- Judging
---------------------------------------------------------------------------

function AntiCheatService:_cap(ping: number): number
	return (self.Config.BurstStuds or 24) + self.Refill * ping
end

-- Stores a standing position as the last good one (never one inside a wall).
function AntiCheatService:_setGood(rec, pos: Vector3, now: number)
	if rec.good ~= nil and (pos - rec.good).Magnitude < 0.25 then
		rec.goodAt = now
		return
	end
	if self:_standing(pos) then
		rec.good = pos
		rec.goodAt = now
	end
end

-- Starts the baseline at pos: a fresh budget (a small one after a correction), no judging of the move that led here.
function AntiCheatService:_baseline(rec, pos: Vector3, now: number, ping: number)
	if not (isFinite(pos.X) and isFinite(pos.Y) and isFinite(pos.Z)) then
		return
	end
	rec.lastPos = pos
	rec.lastAt = now
	rec.changedAt = now
	rec.budget = if rec.corrected then math.min(CORRECTED_BUDGET, self:_cap(ping)) else self:_cap(ping)
	rec.corrected = false
	rec.hoverSince = nil
	local h = self:_height(pos)
	if h <= ON_GROUND and h >= -(self.Config.SinkDepth or 1) then
		self:_setGood(rec, pos, now)
	end
end

-- Puts the character back on target (rotation kept, velocity zeroed) and waits for it to arrive.
function AntiCheatService:_pivot(rec, character: Model, target: Vector3?, now: number)
	if target == nil then
		return
	end
	local hrp = character:FindFirstChild("HumanoidRootPart")
	local pivot = character:GetPivot()
	pcall(character.PivotTo, character, CFrame.new(target) * (pivot - pivot.Position))
	if hrp and hrp:IsA("BasePart") then
		hrp.AssemblyLinearVelocity = Vector3.zero
	end
	rec.pivotChar = character
	rec.waitTarget = target
	rec.waitSince = now
	rec.lastPos = nil
	rec.corrected = true
end

-- Waiting record: true while the server's own move is not yet visible on the client. No judging then.
function AntiCheatService:_waiting(player: Player, rec, character: Model, hrp: BasePart, now: number): boolean
	if rec.waitSince == nil then
		return false
	end
	local ping = self:_pingOf(player)
	if now - rec.waitSince < ARRIVE_MIN + 1.5 * ping then
		return true -- right after the move the server sees its own value, then the client's old one
	end
	local target = rec.waitTarget
	local pos = hrp.Position
	if target ~= nil and rec.pivotChar == character then
		if (pos - target).Magnitude <= (self.Config.SettleRadius or 14) then
			rec.waitSince = nil
			rec.waitTarget = nil
			rec.pivotChar = nil
			rec.good = nil
			rec.safe = target
			self:_baseline(rec, pos, now, ping)
			return false
		end
	end
	if now - rec.waitSince >= (self.Config.SettleTime or 3) then
		if target == nil then
			rec.waitSince = nil
			self:_baseline(rec, pos, now, ping)
			return false
		end
		self:_pivot(rec, character, target, now)
	end
	return true
end

-- Runs the rules on one sample. Returns (rule, detail) when an enforced rule broke; the caller puts the character back.
function AntiCheatService:_judge(player: Player, rec, hrp: BasePart, now: number): (string?, string?)
	local cfg = self.Config
	local pos = hrp.Position
	local ping = self:_pingOf(player)
	rec.ping = ping
	if not (isFinite(pos.X) and isFinite(pos.Y) and isFinite(pos.Z)) then
		return self:_settle(player, rec, now, nil, nil, "Bounds", "position is not a number")
	end
	if not self:_inArena(pos, cfg.BoundsMargin or 12) then
		return self:_settle(player, rec, now, nil, nil, "Bounds", string.format("at %d, %d, outside the arena", pos.X, pos.Z))
	end
	local dt = math.huge
	if rec.lastAt then
		dt = now - rec.lastAt
	end
	if rec.lastPos == nil or dt > (cfg.HitchTime or 0.75) then
		self:_baseline(rec, pos, now, ping)
		return nil
	end

	local refill = self.Refill
	local cap = self:_cap(ping)
	local flat = flatDist(rec.lastPos, pos)
	local allowed = math.min(cap, rec.budget + refill * dt)
	local budget, speedOk = stepSpeed(rec.budget, dt, refill, cap, flat)
	rec.budget = budget
	local rule, detail = nil, nil
	if not speedOk then
		rule = "Speed"
		detail = string.format("moved %.1f in %.2f s, allowed %.1f", flat, dt, allowed)
	end

	local h = self:_height(pos)
	if h > (cfg.HoverHeight or 3.4) or h < -(cfg.SinkDepth or 1) then
		rec.hoverSince = rec.hoverSince or now
		if rule == nil and now - rec.hoverSince >= (cfg.HoverTime or 0.6) then
			rule = "Hover"
			detail = string.format("%.1f studs from the floor for %.1f s", h, now - rec.hoverSince)
		end
	else
		rec.hoverSince = nil
	end

	if rule == nil and flat > 1e-3 and rec.good ~= nil and now - rec.goodAt <= GOOD_MAX_AGE and self:_mode("Noclip") ~= "off" then
		-- The walk started at the last good position or at the last change that was seen, whichever is longer ago.
		local allow = wallAllowance(refill, math.max(now - rec.changedAt, now - rec.goodAt), cfg.WallSlack or 3)
		local breach = self:_wallBreach(rec.good, pos, allow, ping)
		if breach then
			rule = "Noclip"
			detail = breach
		end
	end

	if flat > 1e-3 then
		rec.changedAt = now
	end
	rec.lastPos = pos
	rec.lastAt = now
	return self:_settle(player, rec, now, pos, h, rule, detail)
end

-- Applies the mode of a broken rule. enforce: returns it to the caller. log: flag only. A clean sample may become the good position.
function AntiCheatService:_settle(player: Player, rec, now: number, pos: Vector3?, h: number?, rule: string?, detail: string?): (string?, string?)
	local broke = false
	if rule ~= nil then
		local mode = self:_mode(rule)
		if mode ~= "off" then
			broke = true
			self:Flag(player, rule, detail or "")
			if rule == "Hover" then
				rec.hoverSince = now
			end
			if mode == "enforce" then
				return rule, detail
			end
		end
	end
	if broke then
		return nil, nil
	end
	local cfg = self.Config
	if pos ~= nil and h ~= nil and h <= ON_GROUND and h >= -(cfg.SinkDepth or 1) then
		self:_setGood(rec, pos, now)
	end
	return nil, nil
end

-- One step for a living player: character change, waiting record, then the rules.
-- quick (CanAct): an unchanged position is not judged again; the loop does that. Returns false when the player may not act.
function AntiCheatService:_step(player: Player, rec, now: number, quick: boolean): boolean
	local character = player.Character
	if character ~= rec.character then
		rec.character = character
		rec.lastPos = nil
		rec.hoverSince = nil
		rec.waitSince = now
	end
	local humanoid = nil
	local hrp = nil
	if character then
		humanoid = character:FindFirstChildOfClass("Humanoid")
		hrp = character:FindFirstChild("HumanoidRootPart")
	end
	if humanoid == nil or hrp == nil or not hrp:IsA("BasePart") or humanoid.Health <= 0 then
		rec.lastPos = nil
		return true
	end
	if self:_waiting(player, rec, character, hrp, now) then
		return false
	end
	if quick and rec.lastPos ~= nil and hrp.Position == rec.lastPos then
		return true
	end
	local rule = self:_judge(player, rec, hrp, now)
	if rule ~= nil then
		self:_pivot(rec, character, rec.good or rec.safe, now)
		return false
	end
	return true
end

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------

-- Server-made move: the record waits until the character is seen within SettleRadius of target.
-- from (optional) is the position just before the move: given when the move is done, so it binds to the character of now.
-- Without it the move is only announced (a new character is still loading).
function AntiCheatService:NoteMove(player: any, position: any, from: any?)
	if typeof(player) ~= "Instance" or not player:IsA("Player") or player.Parent ~= Players then
		return
	end
	if typeof(position) ~= "Vector3" or not isFinite(position.X) or not isFinite(position.Y) or not isFinite(position.Z) then
		return
	end
	local rec = self:_rec(player)
	local armed = typeof(from) == "Vector3"
	rec.waitTarget = position
	rec.waitSince = os.clock()
	rec.corrected = false
	rec.pivotChar = if armed then player.Character else nil
	rec.safe = position
	rec.good = nil
	rec.lastPos = nil
end

-- True when the player may act now. Never errors: on a fault it allows the action.
function AntiCheatService:CanAct(player: any): boolean
	local ok, result = pcall(self._canAct, self, player)
	if ok then
		return result
	end
	return true
end

function AntiCheatService:_canAct(player: any): boolean
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return true
	end
	if player:GetAttribute(self.PA.Alive) ~= true then
		return true
	end
	local rec = self.Recs[player]
	if rec == nil then
		return true
	end
	return self:_step(player, rec, os.clock(), true)
end

function AntiCheatService:_onHeartbeat(dt: number)
	self.FrameDt = dt
	local now = os.clock()
	if now - self.LastPass < (self.Config.CheckEvery or CHECK_EVERY_DEFAULT) then
		return
	end
	self.LastPass = now
	self.Pass += 1
	for player, rec in self.Recs do
		if player:GetAttribute(self.PA.Alive) == true then
			local ok, err = pcall(self._step, self, player, rec, now, false)
			if not ok and not self.ErrorWarned then
				self.ErrorWarned = true
				warn("[PixelRoyale] AntiCheatService step failed: " .. tostring(err))
			end
		else
			rec.lastPos = nil
			rec.hoverSince = nil
		end
	end
end

function AntiCheatService:_clearUser(uid: number)
	local player = Players:GetPlayerByUserId(uid)
	local rec = player and self.Recs[player]
	if rec then
		rec.flags = {}
		rec.score = 0
		rec.scoreAt = os.clock()
		rec.lastWarn = {}
	end
	for slot = 1, RING_SIZE do
		local entry = self.Ring[slot]
		if entry and entry.uid == uid then
			self.Ring[slot] = nil
		end
	end
	local kept = {}
	for _, entry in self.FlagTimes do
		if entry.uid ~= uid then
			table.insert(kept, entry)
		end
	end
	self.FlagTimes = kept
end

function AntiCheatService:_stateJson(uid: number): string
	local player = Players:GetPlayerByUserId(uid)
	local rec = player and self.Recs[player]
	local modes = {}
	for rule in RULES do
		modes[rule] = self:_mode(rule)
	end
	local recent = {}
	for slot = 1, RING_SIZE do
		local entry = self.Ring[slot]
		if entry and entry.uid == uid then
			table.insert(recent, { t = math.round(entry.t * 10) / 10, rule = entry.rule, detail = entry.detail })
		end
	end
	local score = 0
	local flags = {}
	if rec then
		score = rec.score * 0.5 ^ ((os.clock() - rec.scoreAt) / (self.Config.ScoreHalfLife or 60))
		flags = rec.flags
	end
	return HttpService:JSONEncode({ rules = modes, flags = flags, score = math.round(score * 10) / 10, recent = recent })
end

function AntiCheatService:Start()
	Players.PlayerAdded:Connect(function(player)
		self:_rec(player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		self:_clearUser(player.UserId)
		self.Recs[player] = nil
	end)
	for _, player in Players:GetPlayers() do
		self:_rec(player)
	end
	RunService.Heartbeat:Connect(function(dt)
		self:_onHeartbeat(dt)
	end)

	if RunService:IsStudio() then
		local folder = ServerStorage:FindFirstChild(DEV_FOLDER_NAME)
		if folder == nil then
			folder = Instance.new("Folder")
			folder.Name = DEV_FOLDER_NAME
			folder.Parent = ServerStorage
		end
		bindHook(folder, "Sec_State", function(userId: any): string
			if type(userId) ~= "number" then
				return "{}"
			end
			return self:_stateJson(userId)
		end)
		bindHook(folder, "Sec_Mode", function(rule: any, mode: any): boolean
			if type(rule) ~= "string" or not RULES[rule] or type(mode) ~= "string" or not MODES[mode] then
				return false
			end
			self.Override[rule] = mode
			return true
		end)
		bindHook(folder, "Sec_Clear", function(userId: any): boolean
			if type(userId) ~= "number" then
				return false
			end
			self:_clearUser(userId)
			return true
		end)
	end
end

return AntiCheatService
