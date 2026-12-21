-- Wall-grid math (ARCHITECTURE section 22). Pure functions, shared by server and client.
-- Edge strings: "H:i:k" = wall along X on z = k*G spanning x in [i*G, (i+1)*G];
-- "V:i:k" = wall along Z on x = i*G spanning z in [k*G, (k+1)*G].
local CollectionService = game:GetService("CollectionService")
local BuildConfig = require(script.Parent.Config.BuildConfig)
local MapConfig = require(script.Parent.Config.MapConfig)

local BuildGrid = {}

local PATTERN = "^([HV]):(%-?%d+):(%-?%d+)$"
local MAX_INDEX = 100
local LOOT_TAG = "PR_Loot"
local WALL_TAG = "PR_Wall"

-- Strict parse. Returns kind ("H"|"V"), i, k or nil for anything invalid or out of range.
function BuildGrid.Parse(edge: any): (string?, number?, number?)
	if type(edge) ~= "string" then
		return nil
	end
	local kind, si, sk = string.match(edge, PATTERN)
	if kind == nil then
		return nil
	end
	local i = tonumber(si)
	local k = tonumber(sk)
	if i == nil or k == nil then
		return nil
	end
	if math.abs(i) > MAX_INDEX or math.abs(k) > MAX_INDEX then
		return nil
	end
	return kind, i, k
end

-- Edge string from a player's position and aim direction (flat). Default aim is screen-up (-Z).
function BuildGrid.EdgeFromAim(hrpPos: Vector3, aimDir: Vector3): string
	local G = BuildConfig.GridSize
	local dir = Vector3.new(aimDir.X, 0, aimDir.Z)
	if dir.Magnitude < 1e-6 then
		dir = Vector3.new(0, 0, -1)
	end
	dir = dir.Unit
	local target = hrpPos + dir * BuildConfig.PlaceDistance
	if math.abs(dir.X) > math.abs(dir.Z) then
		local i = math.round(target.X / G)
		local k = math.floor(target.Z / G)
		return string.format("V:%d:%d", i, k)
	end
	local k = math.round(target.Z / G)
	local i = math.floor(target.X / G)
	return string.format("H:%d:%d", i, k)
end

-- Centre point of the wall on the ground-level grid (Y = GroundY + WallHeight / 2), or nil for a bad edge.
function BuildGrid.EdgeCenter(edge: string): Vector3?
	local kind, i, k = BuildGrid.Parse(edge)
	if kind == nil then
		return nil
	end
	local G = BuildConfig.GridSize
	local y = MapConfig.GroundY + BuildConfig.WallHeight / 2
	if kind == "H" then
		return Vector3.new(i * G + G / 2, y, k * G)
	end
	return Vector3.new(i * G, y, k * G + G / 2)
end

-- CFrame and size of the wall box for an edge, or nil, nil for a bad edge.
function BuildGrid.EdgeToCFrame(edge: string): (CFrame?, Vector3?)
	local kind = BuildGrid.Parse(edge)
	if kind == nil then
		return nil, nil
	end
	local centre = BuildGrid.EdgeCenter(edge)
	local G = BuildConfig.GridSize
	local H = BuildConfig.WallHeight
	local T = BuildConfig.WallThickness
	if kind == "H" then
		return CFrame.new(centre), Vector3.new(G, H, T)
	end
	return CFrame.new(centre), Vector3.new(T, H, G)
end

-- True when the whole wall (including half its thickness) lies inside the arena square.
function BuildGrid.IsInsideArena(edge: string): boolean
	local kind, i, k = BuildGrid.Parse(edge)
	if kind == nil then
		return false
	end
	local G = BuildConfig.GridSize
	local half = BuildConfig.WallThickness / 2
	local x0, x1, z0, z1
	if kind == "H" then
		x0, x1 = i * G, (i + 1) * G
		z0, z1 = k * G, k * G
	else
		x0, x1 = i * G, i * G
		z0, z1 = k * G, (k + 1) * G
	end
	local c = MapConfig.ArenaCenter
	local arenaHalf = MapConfig.ArenaSize / 2
	return x0 - half >= c.X - arenaHalf and x1 + half <= c.X + arenaHalf
		and z0 - half >= c.Z - arenaHalf and z1 + half <= c.Z + arenaHalf
end

local function isExcluded(part: BasePart, ground: Instance?, gridLines: Instance?, loot: Instance?): boolean
	if ground and part:IsDescendantOf(ground) then
		return true
	end
	if gridLines and part:IsDescendantOf(gridLines) then
		return true
	end
	if loot and part:IsDescendantOf(loot) then
		return true
	end
	-- Walls are ignored too: two walls meeting at a corner must not block each other (edge map prevents duplicates).
	return CollectionService:HasTag(part, LOOT_TAG) or CollectionService:HasTag(part, WALL_TAG)
end

-- Parts blocking a wall at this edge. The box is shrunk by 0.3 studs on each side, arena ground,
-- grid lines and loot drops are ignored. ignoreList (optional) is excluded from the query.
function BuildGrid.GetOverlapParts(edge: string, ignoreList: { Instance }?): { BasePart }
	local out = {}
	local cf, size = BuildGrid.EdgeToCFrame(edge)
	if cf == nil or size == nil then
		return out
	end
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.RespectCanCollide = true
	params.FilterDescendantsInstances = ignoreList or {}
	local shrunk = size - Vector3.new(0.6, 0.6, 0.6)
	local map = workspace:FindFirstChild("Map")
	local ground = if map then map:FindFirstChild("Ground") else nil
	local gridLines = if map then map:FindFirstChild("GridLines") else nil
	local loot = workspace:FindFirstChild("LootDrops")
	for _, part in workspace:GetPartBoundsInBox(cf, shrunk, params) do
		if not isExcluded(part, ground, gridLines, loot) then
			table.insert(out, part)
		end
	end
	return out
end

return BuildGrid
