-- MatchmakingService (server, Priority 40): join-ordered lobby queue, mode votes, team building.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MatchmakingService = {
	Name = "MatchmakingService",
	Priority = 40,
}

local TEAM_SIZE = { Solo = 1, Duo = 2, Squad = 4 }
local MODE_ORDER = { "Solo", "Duo", "Squad" }

function MatchmakingService:Init(registry)
	self.Registry = registry
	local shared = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	self.Constants = require(shared.Constants)
	self.Net = require(shared.Net)
	self.Validate = require(shared.Util.Validate)
	self.RateLimiter = require(shared.Util.RateLimiter)
	self.MatchConfig = require(shared.Config.MatchConfig)
	self.PA = self.Constants.PlayerAttr
	self.SA = self.Constants.StateAttr
	self.Queue = {}
	self.QueueLimiter = self.RateLimiter.new(4, 4)
	self.VoteLimiter = self.RateLimiter.new(4, 4)
end

function MatchmakingService:_stateFolder()
	local shared = ReplicatedStorage:FindFirstChild("PixelRoyale")
	return shared and shared:FindFirstChild("State")
end

function MatchmakingService:_publish()
	local state = self:_stateFolder()
	if state then
		state:SetAttribute(self.SA.QueuedCount, #self.Queue)
	end
end

-- A player can sit in the queue only while connected and not in a match.
function MatchmakingService:_isQueueable(player: Player): boolean
	return player:IsDescendantOf(Players)
		and player:GetAttribute(self.PA.InMatch) ~= true
		and player:GetAttribute(self.PA.Alive) ~= true
end

function MatchmakingService:_prune()
	for i = #self.Queue, 1, -1 do
		local player = self.Queue[i]
		if not self:_isQueueable(player) then
			table.remove(self.Queue, i)
			if player:IsDescendantOf(Players) then
				player:SetAttribute(self.PA.Queued, false)
			end
		end
	end
end

function MatchmakingService:_pickMode(votes)
	local default = self.MatchConfig.DefaultMode or "Solo"
	local top = 0
	for _, mode in MODE_ORDER do
		if votes[mode] > top then
			top = votes[mode]
		end
	end
	if top == 0 then
		return default
	end
	local winners = {}
	for _, mode in MODE_ORDER do
		if votes[mode] == top then
			table.insert(winners, mode)
		end
	end
	if #winners == 1 then
		return winners[1]
	end
	return default
end

-- Takes up to `max` queueable players for one match (parties kept whole, see PickForMatch) and the most-voted mode.
function MatchmakingService:TakePlayersForMatch(max: number)
	self:_prune()
	local votes = { Solo = 0, Duo = 0, Squad = 0 }
	for _, player in self.Queue do
		local vote = player:GetAttribute(self.PA.ModeVote)
		if typeof(vote) == "string" and votes[vote] ~= nil then
			votes[vote] += 1
		end
	end
	local mode = self:_pickMode(votes)
	local limit = math.max(1, math.floor(max or 24))
	local candidates = {}
	for _, player in self.Queue do
		if self:_isQueueable(player) then
			table.insert(candidates, player)
		end
	end
	local taken = MatchmakingService.PickForMatch(candidates, limit, function(player: any)
		return player:GetAttribute("PartyId")
	end)
	local takenSet = {}
	for _, player in taken do
		takenSet[player] = true
		player:SetAttribute(self.PA.Queued, false)
	end
	local remaining = {}
	for _, player in self.Queue do
		if not takenSet[player] then
			table.insert(remaining, player)
		end
	end
	self.Queue = remaining
	self:_publish()
	return taken, mode
end

-- Pure match picker (no Roblox calls, so it is unit-tested with fake players). `queue` is in join order.
-- 1) Players sharing a non-empty partyOf id form one group (a party); every other player is a group of one.
-- 2) Groups are taken largest first (ties: join order) while the whole group still fits in `max`: parties stay
--    whole and solos fill the last seats.
-- 3) A party larger than `max` can never fit whole. It is the only case that is split: its first members (join
--    order) fill the seats left over.
-- Returns the chosen players in join order.
function MatchmakingService.PickForMatch(queue: {any}, max: number, partyOf: ((any) -> any)?): {any}
	local groups = {}
	local partyGroup = {}
	for index, player in queue do
		local id = nil
		if partyOf then
			id = partyOf(player)
		end
		if typeof(id) == "string" and id ~= "" then
			local group = partyGroup[id]
			if group == nil then
				group = { first = index, members = {} }
				partyGroup[id] = group
				table.insert(groups, group)
			end
			table.insert(group.members, { index = index, player = player })
		else
			table.insert(groups, { first = index, members = { { index = index, player = player } } })
		end
	end
	table.sort(groups, function(a, b)
		if #a.members ~= #b.members then
			return #a.members > #b.members
		end
		return a.first < b.first
	end)

	local picked = {}
	local room = max
	local oversized = {}
	for _, group in groups do
		if #group.members <= room then
			for _, m in group.members do
				table.insert(picked, m)
			end
			room -= #group.members
		elseif #group.members > max then
			table.insert(oversized, group)
		end
	end
	for _, group in oversized do
		for _, m in group.members do
			if room <= 0 then
				break
			end
			table.insert(picked, m)
			room -= 1
		end
	end

	table.sort(picked, function(a, b)
		return a.index < b.index
	end)
	local out = {}
	for _, m in picked do
		table.insert(out, m.player)
	end
	return out
end

-- Pure team planner (no Roblox calls, so it can be unit-tested with fake players).
-- partyOf(player) returns the party id, or nil / "" for a solo player (partyOf may be nil = everyone solo).
-- 1) Players sharing a non-empty party id form a group. A party bigger than `size` is split into chunks
--    of `size`; the remainder is its own group.
-- 2) Groups are placed largest first (ties keep first-seen order) into the first team with room.
-- 3) Solo players fill the remaining slots in join order, then new teams are opened.
function MatchmakingService.PlanTeams(players: {any}, size: number, partyOf: ((any) -> any)?): {{any}}
	local solo = {}
	local partyOrder = {}
	local partyMembers = {}
	for _, player in players do
		local id = nil
		if partyOf then
			id = partyOf(player)
		end
		if typeof(id) == "string" and id ~= "" then
			if partyMembers[id] == nil then
				partyMembers[id] = {}
				table.insert(partyOrder, id)
			end
			table.insert(partyMembers[id], player)
		else
			table.insert(solo, player)
		end
	end

	local groups = {}
	for _, id in partyOrder do
		local members = partyMembers[id]
		local index = 1
		while #members - index + 1 > size do
			table.insert(groups, table.move(members, index, index + size - 1, 1, {}))
			index += size
		end
		if index <= #members then
			table.insert(groups, table.move(members, index, #members, 1, {}))
		end
	end

	-- Stable largest-first order: sort on (size desc, original position).
	local order = {}
	for i, group in groups do
		table.insert(order, { group = group, index = i })
	end
	table.sort(order, function(a, b)
		if #a.group ~= #b.group then
			return #a.group > #b.group
		end
		return a.index < b.index
	end)

	local teams = {}
	for _, entry in order do
		local placed = false
		for _, team in teams do
			if #team + #entry.group <= size then
				for _, player in entry.group do
					table.insert(team, player)
				end
				placed = true
				break
			end
		end
		if not placed then
			table.insert(teams, table.move(entry.group, 1, #entry.group, 1, {}))
		end
	end

	for _, player in solo do
		local placed = false
		for _, team in teams do
			if #team < size then
				table.insert(team, player)
				placed = true
				break
			end
		end
		if not placed then
			table.insert(teams, { player })
		end
	end

	return teams
end

-- Splits players into teams of 1, 2 or 4 (Solo: join order, unchanged). Duo/Squad keep parties together
-- (see PlanTeams). Sets TeamId on each player. Returns teams keyed 1..n.
function MatchmakingService:BuildTeams(players, mode)
	local size = TEAM_SIZE[mode] or 1
	local present = {}
	for _, player in players do
		if player:IsDescendantOf(Players) then
			table.insert(present, player)
		end
	end
	local partyOf = nil
	if size > 1 then
		partyOf = function(player: any)
			return player:GetAttribute("PartyId")
		end
	end
	local teams = MatchmakingService.PlanTeams(present, size, partyOf)
	for teamId, members in teams do
		for _, player in members do
			player:SetAttribute(self.PA.TeamId, teamId)
		end
	end
	return teams
end

function MatchmakingService:Start()
	local queueEvent = self.Net.Event("RequestQueue")
	local voteEvent = self.Net.Event("RequestModeVote")
	local modes = self.Constants.Modes
	local modeList = { modes.Solo, modes.Duo, modes.Squad }

	queueEvent.OnServerEvent:Connect(function(player, queued)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			return
		end
		if not self.Validate.boolean(queued) then
			return
		end
		if not self.QueueLimiter:Check(player) then
			return
		end
		if not self:_isQueueable(player) then
			return
		end
		if queued then
			if not table.find(self.Queue, player) then
				table.insert(self.Queue, player)
			end
			player:SetAttribute(self.PA.Queued, true)
		else
			local index = table.find(self.Queue, player)
			if index then
				table.remove(self.Queue, index)
			end
			player:SetAttribute(self.PA.Queued, false)
		end
		self:_publish()
	end)

	voteEvent.OnServerEvent:Connect(function(player, mode)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			return
		end
		if not self.Validate.oneOf(mode, modeList) then
			return
		end
		if not self.VoteLimiter:Check(player) then
			return
		end
		player:SetAttribute(self.PA.ModeVote, mode)
	end)

	Players.PlayerRemoving:Connect(function(player)
		local index = table.find(self.Queue, player)
		if index then
			table.remove(self.Queue, index)
		end
		self.QueueLimiter:Remove(player)
		self.VoteLimiter:Remove(player)
		self:_publish()
	end)

	self:_publish()
end

return MatchmakingService
