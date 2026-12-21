-- MatchService (server, Priority 50): match phase state machine, spawning, eliminations, winner, reset.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local MatchService = {
	Name = "MatchService",
	Priority = 50,
}

local TWO_PI = math.pi * 2
local TICK = 0.25

local function toVector3(v: any): Vector3
	if typeof(v) == "CFrame" then
		return v.Position
	elseif typeof(v) == "Vector3" then
		return v
	end
	return Vector3.zero
end

function MatchService:Init(registry)
	self.Registry = registry
	local shared = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	self.Constants = require(shared.Constants)
	self.Net = require(shared.Net)
	self.Signal = require(shared.Util.Signal)
	self.MatchConfig = require(shared.Config.MatchConfig)
	self.MapConfig = require(shared.Config.MapConfig)
	self.PA = self.Constants.PlayerAttr
	self.SA = self.Constants.StateAttr
	self.Phases = self.Constants.Phases

	self.MinPlayers = self.MatchConfig.MinPlayers or 1
	self.MaxPlayers = self.MatchConfig.MaxPlayers or 24

	self.Active = false
	self.Finished = false
	self.MatchId = 0
	self.Teams = {}
	self.TeamCount = 0
	self.Participants = {}
	self.MatchStartedAt = 0
	self.PlayerFinished = self.Signal.new() -- (player, payload): fired once per participant, with the YouPlaced payload

	local state = shared:FindFirstChild("State")
	if not state then
		state = Instance.new("Folder")
		state.Name = "State"
		state.Parent = shared
	end
	local SA = self.SA
	local defaults = {
		[SA.Phase] = self.Phases.Waiting,
		[SA.PhaseEndsAt] = 0,
		[SA.Mode] = self.MatchConfig.DefaultMode or "Solo",
		[SA.MatchId] = 0,
		[SA.AliveCount] = 0,
		[SA.AliveTeams] = 0,
		[SA.QueuedCount] = 0,
		[SA.MinPlayers] = self.MinPlayers,
		[SA.MaxPlayers] = self.MaxPlayers,
		[SA.StormPhase] = 0,
		[SA.StormCenterX] = 0,
		[SA.StormCenterZ] = 0,
		[SA.StormRadius] = 0,
		[SA.StormTargetX] = 0,
		[SA.StormTargetZ] = 0,
		[SA.StormTargetRadius] = 0,
		[SA.StormShrinkStart] = 0,
		[SA.StormShrinkEnd] = 0,
		[SA.StormDamage] = 0,
		[SA.WinnerText] = "",
	}
	for name, value in defaults do
		state:SetAttribute(name, value)
	end
end

function MatchService:Start()
	local reg = self.Registry
	self.PlayerService = reg.PlayerService
	self.Matchmaking = reg.MatchmakingService
	self.Storm = reg.StormService
	self.MapService = reg.MapService
	self.MatchEvent = self.Net.Event("MatchEvent")
	self.Notify = self.Net.Event("Notify")

	self.PlayerService.Died:Connect(function(victim, killer)
		self:_onDied(victim, killer)
	end)
	self.PlayerService.PlayerLeft:Connect(function(player)
		self:_onPlayerLeft(player)
	end)
	self.Storm.FinalPhaseFinished:Connect(function()
		self:_onStormFinal()
	end)
	self.Storm.PhaseStarted:Connect(function()
		self:_onStormShrink()
	end)

	task.spawn(function()
		self:_mainLoop()
	end)
end

---------------------------------------------------------------------------
-- State helpers
---------------------------------------------------------------------------

function MatchService:_getStateFolder()
	local shared = ReplicatedStorage:FindFirstChild("PixelRoyale")
	return shared and shared:FindFirstChild("State")
end

function MatchService:_setState(name: string, value: any)
	local state = self:_getStateFolder()
	if state then
		state:SetAttribute(name, value)
	end
end

function MatchService:_getState(name: string): any
	local state = self:_getStateFolder()
	return state and state:GetAttribute(name)
end

function MatchService:_setPhase(phase: string, endsAt: number)
	self:_setState(self.SA.Phase, phase)
	self:_setState(self.SA.PhaseEndsAt, endsAt)
end

function MatchService:_queuedCount(): number
	return self:_getState(self.SA.QueuedCount) or 0
end

function MatchService:_timer(kind: string, fallback: number): number
	local cfg = self.MatchConfig
	if RunService:IsStudio() and cfg.FastTimersInStudio == true and cfg.Studio then
		local v = cfg.Studio[kind]
		if typeof(v) == "number" then
			return v
		end
	end
	local v = cfg[kind]
	if typeof(v) == "number" then
		return v
	end
	return fallback
end

---------------------------------------------------------------------------
-- Phase loop
---------------------------------------------------------------------------

function MatchService:_mainLoop()
	while true do
		self:_setPhase(self.Phases.Waiting, 0)
		while self:_queuedCount() < self.MinPlayers do
			task.wait(0.5)
		end

		local countdown = self:_timer("CountdownSeconds", 15)
		local endsAt = workspace:GetServerTimeNow() + countdown
		self:_setPhase(self.Phases.Countdown, endsAt)
		local cancelled = false
		while workspace:GetServerTimeNow() < endsAt do
			task.wait(0.25)
			if self:_queuedCount() < self.MinPlayers then
				cancelled = true
				break
			end
		end

		if not cancelled then
			self:_runMatch()
		end
	end
end

-- One spawn centre per team, drawn from the per-match Random. Each centre is at least
-- MapConfig.MinSpawnSeparation from the centres already taken (MapService relaxes this if the arena is full).
function MatchService:_pickTeamSpots(count: number, rng: Random)
	local spots = {}
	local separation = self.MapConfig.MinSpawnSeparation or 40
	local map = self.MapService
	for teamId = 1, count do
		local spot = nil
		if map and map.GetRandomSpawnPoint then
			local ok, result = pcall(function()
				return map:GetRandomSpawnPoint(rng, spots, separation)
			end)
			if ok and result ~= nil then
				spot = toVector3(result)
			end
		end
		spots[teamId] = spot or self:_arenaCenter()
	end
	return spots
end

function MatchService:_arenaCenter(): Vector3
	return toVector3(self.MapConfig.ArenaCenter or Vector3.zero)
end

function MatchService:_arenaRadius(): number
	return (self.MapConfig.ArenaSize or 400) * 0.75
end

function MatchService:_runMatch()
	local players, mode = self.Matchmaking:TakePlayersForMatch(self.MaxPlayers)
	if #players == 0 then
		return
	end
	local teams = self.Matchmaking:BuildTeams(players, mode)

	self.MatchId += 1
	self.Teams = teams
	self.TeamCount = #teams
	self.Participants = {}
	self.Finished = false
	self.Active = true
	self.MatchStartedAt = workspace:GetServerTimeNow()

	for teamId, members in teams do
		for _, player in members do
			self.Participants[player] = {
				teamId = teamId,
				placement = 0,
				survived = 0,
				notified = false,
			}
		end
	end

	self:_setState(self.SA.Mode, mode)
	self:_setState(self.SA.MatchId, self.MatchId)
	self:_setState(self.SA.WinnerText, "")
	self:_setPhase(self.Phases.InProgress, 0)
	self:_refreshCounts()

	local rng = Random.new()
	local spots = self:_pickTeamSpots(#teams, rng)
	for teamId, members in teams do
		local center = spots[teamId]
		for index, player in members do
			player:SetAttribute(self.PA.InMatch, true)
			player:SetAttribute(self.PA.Alive, true)
			player:SetAttribute(self.PA.Shield, 0)
			player:SetAttribute(self.PA.Eliminations, 0)
			player:SetAttribute(self.PA.Placement, 0)
			local offset = Vector3.zero
			if #members > 1 then
				local angle = (index - 1) * (TWO_PI / #members)
				offset = Vector3.new(math.cos(angle), 0, math.sin(angle)) * 3
			end
			local spot = center + offset
			task.spawn(function()
				self.PlayerService:SpawnInArena(player, spot)
			end)
		end
	end
	-- Alive flags are now set: publish the real AliveCount/AliveTeams (was 0 for the whole match).
	self:_refreshCounts()

	for _, player in players do
		self.Notify:FireClient(player, "Match starting!", "good")
		self.MatchEvent:FireClient(player, "MatchStarted", { mode = mode, total = #players })
	end

	self.Storm:Begin(self:_arenaCenter(), self:_arenaRadius())

	while not self.Finished do
		task.wait(TICK)
		self:_checkEnd()
	end

	local endingSeconds = self:_timer("EndingSeconds", 8)
	self:_setPhase(self.Phases.Ending, workspace:GetServerTimeNow() + endingSeconds)
	task.wait(endingSeconds)
	self:_reset()
end

---------------------------------------------------------------------------
-- Counting helpers
---------------------------------------------------------------------------

function MatchService:_aliveCount(): number
	local n = 0
	for player in self.Participants do
		if player:GetAttribute(self.PA.Alive) == true then
			n += 1
		end
	end
	return n
end

function MatchService:_aliveTeamIds()
	local ids = {}
	for teamId, members in self.Teams do
		for _, player in members do
			if player:GetAttribute(self.PA.Alive) == true then
				table.insert(ids, teamId)
				break
			end
		end
	end
	return ids
end

function MatchService:_teamHasAlive(teamId: number): boolean
	for _, player in self.Teams[teamId] or {} do
		if player:GetAttribute(self.PA.Alive) == true then
			return true
		end
	end
	return false
end

function MatchService:_refreshCounts()
	self:_setState(self.SA.AliveCount, self:_aliveCount())
	self:_setState(self.SA.AliveTeams, #self:_aliveTeamIds())
end

---------------------------------------------------------------------------
-- Results
---------------------------------------------------------------------------

function MatchService:_sendYou(player: Player, record, placement: number, victory: boolean)
	if record.notified then
		return
	end
	record.notified = true
	if player:GetAttribute(self.PA.Alive) == true then
		record.survived = workspace:GetServerTimeNow() - self.MatchStartedAt
	end
	local payload = {
		placement = placement,
		total = self.TeamCount,
		eliminations = player:GetAttribute(self.PA.Eliminations) or 0,
		survived = math.floor(record.survived),
		victory = victory,
	}
	self.MatchEvent:FireClient(player, "YouPlaced", payload)
	self.PlayerFinished:Fire(player, payload)
end

function MatchService:_eliminate(player: Player, killer: Player?, reason: string?)
	local record = self.Participants[player]
	if not record or player:GetAttribute(self.PA.Alive) ~= true then
		return
	end
	record.survived = workspace:GetServerTimeNow() - self.MatchStartedAt
	player:SetAttribute(self.PA.Alive, false)

	local killerName = "The Storm"
	if reason == "left" then
		killerName = ""
	elseif killer and self.Participants[killer] then
		killerName = killer.Name
		killer:SetAttribute(self.PA.Eliminations, (killer:GetAttribute(self.PA.Eliminations) or 0) + 1)
	end

	if not self:_teamHasAlive(record.teamId) then
		local placement = #self:_aliveTeamIds() + 1
		for _, member in self.Teams[record.teamId] do
			local mrec = self.Participants[member]
			if mrec then
				mrec.placement = placement
				member:SetAttribute(self.PA.Placement, placement)
			end
		end
		for _, member in self.Teams[record.teamId] do
			local mrec = self.Participants[member]
			if mrec then
				self:_sendYou(member, mrec, placement, false)
			end
		end
	end

	self.MatchEvent:FireAllClients("Eliminated", {
		victimName = player.Name,
		killerName = killerName,
		placement = record.placement,
		aliveCount = self:_aliveCount(),
		reason = reason,
	})
	self:_refreshCounts()
end

function MatchService:_onDied(victim: Player, killer: Player?)
	if not self.Active or self.Finished then
		return
	end
	if not self.Participants[victim] then
		return
	end
	self:_eliminate(victim, killer)
end

function MatchService:_onPlayerLeft(player: Player)
	local record = self.Participants[player]
	if not record or not self.Active or self.Finished then
		return
	end
	record.left = true
	if player:GetAttribute(self.PA.Alive) == true then
		self:_eliminate(player, nil, "left")
	end
end

function MatchService:_onStormShrink()
	if self.Active and not self.Finished then
		self.Notify:FireAllClients("Storm shrinking!", "bad")
	end
end

function MatchService:_onStormFinal()
	if not self.Active or self.Finished then
		return
	end
	if self.TeamCount == 1 then
		local alive = self:_aliveTeamIds()
		self:_finish(alive[1])
	end
end

-- Ends a match when at most one team is alive (2+ teams) or the only team is out (1-team practice).
function MatchService:_checkEnd()
	if not self.Active or self.Finished then
		return
	end
	local alive = self:_aliveTeamIds()
	if self.TeamCount >= 2 and #alive <= 1 then
		self:_finish(alive[1])
	elseif self.TeamCount == 1 and #alive == 0 then
		self:_finish(nil)
	end
end

function MatchService:_finish(winnerTeamId: number?)
	if self.Finished then
		return
	end
	self.Finished = true
	self.Storm:Stop()

	local winnerNames = {}
	if winnerTeamId and self.Teams[winnerTeamId] then
		for _, player in self.Teams[winnerTeamId] do
			local record = self.Participants[player]
			if record then
				table.insert(winnerNames, player.Name)
				record.placement = 1
				player:SetAttribute(self.PA.Placement, 1)
				self:_sendYou(player, record, 1, true)
			end
		end
	end

	local text = "No winner"
	if #winnerNames > 0 then
		text = table.concat(winnerNames, " & ") .. " wins!"
	end
	self:_setState(self.SA.WinnerText, text)

	for player, record in self.Participants do
		if not record.notified then
			local placement = record.placement > 0 and record.placement or self.TeamCount
			self:_sendYou(player, record, placement, false)
		end
	end
	self:_refreshCounts()
end

---------------------------------------------------------------------------
-- Reset to lobby
---------------------------------------------------------------------------

function MatchService:_reset()
	self.Active = false
	self.Finished = false
	self.Storm:Stop()
	for player in self.Participants do
		player:SetAttribute(self.PA.Alive, false)
		player:SetAttribute(self.PA.InMatch, false)
		player:SetAttribute(self.PA.Queued, false)
		player:SetAttribute(self.PA.Shield, 0)
		player:SetAttribute(self.PA.TeamId, 0)
		-- YouPlaced was already sent for this match (_finish / _eliminate), so the EndScreen keeps its data.
		player:SetAttribute(self.PA.Placement, 0)
		self.PlayerService:SendToLobby(player)
	end
	self.Participants = {}
	self.Teams = {}
	self.TeamCount = 0
	self:_refreshCounts()
	self:_setPhase(self.Phases.Waiting, 0)
end

return MatchService
