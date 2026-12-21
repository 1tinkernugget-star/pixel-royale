-- MapService (Priority 20)
-- Builds Workspace.Map at runtime: arena ground (pixel biomes, build grid, border), lobby plaza and
-- scattered props. Prop parts are invisible collision/query proxies; the sprites are drawn on the client.
-- All side effects happen in Init/Build, so require() is safe in Edit mode.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local MapService = {}
MapService.Name = "MapService"
MapService.Priority = 20

-- Contract defaults. Real MapConfig / GameConfig / Constants override these when present.
local DEFAULT_MAP = {
	ArenaCenter = Vector3.new(0, 0, 0),
	ArenaSize = 640,
	GroundY = 0,
	TileSize = 8,
	LobbyCenter = Vector3.new(0, 0, -520),
	LobbySize = 96,
	MinSpawnSeparation = 40,
	PropCounts = { Tree = 140, PineTree = 60, Rock = 90, MetalScrap = 50, Bush = 110, Crate = 40, Chest = 30 },
	Seed = nil,
}

local PROP_ORDER = { "Tree", "PineTree", "Rock", "MetalScrap", "Bush", "Crate", "Chest" }
-- scale: draws the prop's sprite bigger (each sprite pixel becomes PixelSize * scale studs) and grows its collision
-- proxy to match. Farmables are scaled up so trees tower over players (a player sprite is 6.4 studs tall).
local PROP_INFO = {
	Tree = { size = Vector3.new(3, 8, 3), scale = 1.6, collide = true, resource = "Wood", hp = 150, palette = "Tree" }, -- 12.8 studs tall
	PineTree = { size = Vector3.new(3, 8, 3), scale = 1.6, collide = true, resource = "Wood", hp = 150, palette = "PineTree" },
	Rock = { size = Vector3.new(4.5, 3, 3.5), scale = 1.5, collide = true, resource = "Brick", hp = 210, palette = "Rock" },
	MetalScrap = { size = Vector3.new(4.5, 2.5, 3.5), scale = 1.5, collide = true, resource = "Metal", hp = 180, palette = "MetalScrap" },
	Bush = { size = Vector3.new(4, 2, 4), collide = false, palette = "Bush" },
	Crate = { size = Vector3.new(3.6, 3.6, 3.6), scale = 1.25, collide = true, resource = "Wood", hp = 100, palette = "Crate" },
	Chest = { size = Vector3.new(4, 3, 3), collide = true, palette = "Chest" },
}
local CHEST_WEIGHTS = { { "ChestCommon", 55 }, { "ChestRare", 28 }, { "ChestEpic", 13 }, { "ChestLegendary", 4 } }

local PROP_MARGIN = 16
local SPAWN_CLEARANCE = 6
local CHUNK_SIZE = 120
local GRID_Y = 0.44
local ARENA_WALL_HEIGHT = 60
local LOBBY_WALL_HEIGHT = 30

local GRASS = Color3.fromRGB(110, 190, 80)
local DARK_GRASS = Color3.fromRGB(90, 165, 65)
local SAND = Color3.fromRGB(232, 206, 140)
local DIRT = Color3.fromRGB(160, 112, 70)
local WATER = Color3.fromRGB(70, 150, 230)
local WATER_RIM = Color3.fromRGB(150, 205, 250)
local BORDER = Color3.fromRGB(40, 30, 60)
local GRID_COLOR = Color3.fromRGB(92, 158, 66)
local TILE_A = Color3.fromRGB(200, 170, 130)
local TILE_B = Color3.fromRGB(185, 150, 115)
local TRIM = Color3.fromRGB(70, 40, 110)
local LOBBY_BASE = Color3.fromRGB(90, 70, 60)
local SIGN_COLOR = Color3.fromRGB(60, 40, 100)
local GOLD = Color3.fromRGB(255, 213, 74)
local STROKE = Color3.fromRGB(18, 12, 36)

-- State
local building = false
local built = false
local settings = nil
local tags = { Prop = "PR_Prop", Harvestable = "PR_Harvestable" }
local propAttr = { SpriteId = "SpriteId", PaletteId = "PaletteId", PixelSize = "PixelSize" }
local pixelSize = 0.2
local arenaCenter = DEFAULT_MAP.ArenaCenter
local arenaSize = DEFAULT_MAP.ArenaSize
local half = DEFAULT_MAP.ArenaSize / 2
local groundY = DEFAULT_MAP.GroundY
local tileSize = DEFAULT_MAP.TileSize
local lobbyCenter = DEFAULT_MAP.LobbyCenter
local lobbySize = DEFAULT_MAP.LobbySize
local minSpawnSep = DEFAULT_MAP.MinSpawnSeparation
local blockers = {} -- { x, z, r } collidable prop footprints (world XZ)
local ponds = {} -- { x0, z0, x1, z1 } pond footprints incl. rim (world XZ)
local propsFolder = nil
local harvestOriginal = {} -- [prop part] = { collide, query } as created, restored when the match returns to Waiting
local createdCount = 0

local function requireRS(name, inConfig)
	local ok, result = pcall(function()
		local root = ReplicatedStorage:FindFirstChild("PixelRoyale")
		if not root then
			return nil
		end
		local parent = root
		if inConfig then
			parent = root:FindFirstChild("Config")
		end
		local module = parent and parent:FindFirstChild(name)
		if module and module:IsA("ModuleScript") then
			return require(module)
		end
		return nil
	end)
	if ok and type(result) == "table" then
		return result
	end
	if not ok then
		warn("[MapService] could not require " .. name .. ": " .. tostring(result))
	end
	return nil
end

local function resolveConfig()
	local map = {}
	for k, v in pairs(DEFAULT_MAP) do
		map[k] = v
	end
	local mc = requireRS("MapConfig", true)
	if mc then
		for k, v in pairs(mc) do
			map[k] = v
		end
	end
	if type(map.PropCounts) ~= "table" then
		map.PropCounts = DEFAULT_MAP.PropCounts
	end
	settings = map

	local gc = requireRS("GameConfig", true)
	if gc and type(gc.PixelSize) == "number" then
		pixelSize = gc.PixelSize
	end

	local cs = requireRS("Constants", false)
	if cs then
		if cs.Tags then
			tags.Prop = cs.Tags.Prop or tags.Prop
			tags.Harvestable = cs.Tags.Harvestable or tags.Harvestable
		end
		if cs.PropAttr then
			propAttr.SpriteId = cs.PropAttr.SpriteId or propAttr.SpriteId
			propAttr.PaletteId = cs.PropAttr.PaletteId or propAttr.PaletteId
			propAttr.PixelSize = cs.PropAttr.PixelSize or propAttr.PixelSize
		end
	end

	arenaCenter = map.ArenaCenter
	arenaSize = map.ArenaSize
	half = arenaSize / 2
	groundY = map.GroundY
	tileSize = map.TileSize
	lobbyCenter = map.LobbyCenter
	lobbySize = map.LobbySize
	minSpawnSep = map.MinSpawnSeparation
end

local function ensureConfig()
	if not settings then
		resolveConfig()
	end
end

local function newFolder(name, parent)
	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = parent
	return folder
end

-- Every created part counts towards the chunk budget; yield once per CHUNK_SIZE parts.
local function makePart(parent, name, size, cframe, color, collide, query)
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.CanCollide = collide
	part.CanQuery = query
	part.CanTouch = false
	part.CastShadow = false
	part.Parent = parent
	createdCount = createdCount + 1
	if createdCount % CHUNK_SIZE == 0 then
		task.wait()
	end
	return part
end

local function tileOriginX()
	return arenaCenter.X - half
end

local function tileOriginZ()
	return arenaCenter.Z - half
end

-- Axis-aligned rectangle snapped to the tile grid. topOffset = height of the top face above GroundY.
local function tileRect(parent, name, i0, j0, w, h, topOffset, thickness, color, collide, query)
	local cx = tileOriginX() + (i0 + w / 2) * tileSize
	local cz = tileOriginZ() + (j0 + h / 2) * tileSize
	local cy = groundY + topOffset - thickness / 2
	return makePart(parent, name, Vector3.new(w * tileSize, thickness, h * tileSize), CFrame.new(cx, cy, cz), color, collide, query)
end

local function rectOverlaps(list, i0, j0, w, h, pad)
	for _, r in ipairs(list) do
		if i0 < r[1] + r[3] + pad and r[1] < i0 + w + pad and j0 < r[2] + r[4] + pad and r[2] < j0 + h + pad then
			return true
		end
	end
	return false
end

local function buildGround(ground, rng)
	local n = math.floor(arenaSize / tileSize + 0.5)

	makePart(ground, "Base", Vector3.new(arenaSize + 16, 4, arenaSize + 16), CFrame.new(arenaCenter.X, groundY - 2, arenaCenter.Z), GRASS, true, true)

	-- Pond placement (tile rects, outer rim included), decided first so patches can avoid them.
	local pondTiles = {}
	local wantPonds = rng:NextInteger(2, 3)
	local tries = 0
	while #pondTiles < wantPonds and tries < 300 do
		tries = tries + 1
		local w = rng:NextInteger(4, 6)
		local h = rng:NextInteger(4, 6)
		local i0 = rng:NextInteger(2, n - 2 - w)
		local j0 = rng:NextInteger(2, n - 2 - h)
		if not rectOverlaps(pondTiles, i0, j0, w, h, 3) then
			table.insert(pondTiles, { i0, j0, w, h })
		end
	end

	local function layerRects(count, minS, maxS, color, layerTop, name)
		for k = 1, count do
			local w = rng:NextInteger(minS, maxS)
			local h = rng:NextInteger(minS, maxS)
			local i0 = rng:NextInteger(2, n - 2 - w)
			local j0 = rng:NextInteger(2, n - 2 - h)
			tileRect(ground, name .. k, i0, j0, w, h, layerTop, 0.05, color, false, false)
		end
	end

	-- Layer 1 and 2: darker grass, sand (0.05 steps to avoid z-fighting)
	layerRects(5, 4, 9, DARK_GRASS, 0.05, "DarkGrass")
	layerRects(4, 5, 10, SAND, 0.10, "Sand")

	-- Layer 3: dirt paths, L-shaped, 2 tiles wide
	for k = 1, rng:NextInteger(2, 3) do
		local ax = rng:NextInteger(8, n - 8)
		local ay = rng:NextInteger(8, n - 8)
		local bx = rng:NextInteger(8, n - 8)
		local by = rng:NextInteger(8, n - 8)
		tileRect(ground, "DirtH" .. k, math.min(ax, bx), ay, math.abs(bx - ax) + 2, 2, 0.15, 0.05, DIRT, false, false)
		tileRect(ground, "DirtV" .. k, bx, math.min(ay, by), 2, math.abs(by - ay) + 2, 0.15, 0.05, DIRT, false, false)
	end

	-- Layer 4: ponds. Lighter 1-tile rim, then a 0.4 stud water blocker inside it.
	for idx, t in ipairs(pondTiles) do
		local i0, j0, w, h = t[1], t[2], t[3], t[4]
		tileRect(ground, "PondRim" .. idx, i0, j0, w, h, 0.2, 0.05, WATER_RIM, false, false)
		tileRect(ground, "Pond" .. idx, i0 + 1, j0 + 1, w - 2, h - 2, 0.4, 0.4, WATER, false, true)
		-- Flat water is only 0.4 studs, which a humanoid steps over. Collision comes from an invisible 6-stud blocker.
		local pondBlocker = tileRect(ground, "PondBlocker" .. idx, i0 + 1, j0 + 1, w - 2, h - 2, 6, 6, WATER, true, false)
		pondBlocker.Transparency = 1
		table.insert(ponds, {
			x0 = tileOriginX() + i0 * tileSize,
			z0 = tileOriginZ() + j0 * tileSize,
			x1 = tileOriginX() + (i0 + w) * tileSize,
			z1 = tileOriginZ() + (j0 + h) * tileSize,
		})
	end

	-- Layer 5: visible 2-tile dark border strip inside the arena edge
	tileRect(ground, "BorderS", 0, 0, n, 2, 0.25, 0.05, BORDER, false, false)
	tileRect(ground, "BorderN", 0, n - 2, n, 2, 0.25, 0.05, BORDER, false, false)
	tileRect(ground, "BorderW", 0, 2, 2, n - 4, 0.25, 0.05, BORDER, false, false)
	tileRect(ground, "BorderE", n - 2, 2, 2, n - 4, 0.25, 0.05, BORDER, false, false)

	-- Invisible collision walls on all four sides (inner face on the arena edge)
	local wallY = groundY + ARENA_WALL_HEIGHT / 2
	local span = arenaSize + 16
	local walls = {
		{ "WallN", Vector3.new(span, ARENA_WALL_HEIGHT, 8), Vector3.new(arenaCenter.X, wallY, arenaCenter.Z + half + 4) },
		{ "WallS", Vector3.new(span, ARENA_WALL_HEIGHT, 8), Vector3.new(arenaCenter.X, wallY, arenaCenter.Z - half - 4) },
		{ "WallE", Vector3.new(8, ARENA_WALL_HEIGHT, span), Vector3.new(arenaCenter.X + half + 4, wallY, arenaCenter.Z) },
		{ "WallW", Vector3.new(8, ARENA_WALL_HEIGHT, span), Vector3.new(arenaCenter.X - half - 4, wallY, arenaCenter.Z) },
	}
	for _, w in ipairs(walls) do
		local wall = makePart(ground, w[1], w[2], CFrame.new(w[3]), BORDER, true, true)
		wall.Transparency = 1
	end
end

local function buildGrid(gridFolder)
	local n = math.floor(arenaSize / tileSize + 0.5)
	local y = groundY + GRID_Y
	local x0 = tileOriginX()
	local z0 = tileOriginZ()
	for i = 0, n do
		local lineX = makePart(gridFolder, "GridX" .. i, Vector3.new(0.12, 0.02, arenaSize), CFrame.new(x0 + i * tileSize, y, arenaCenter.Z), GRID_COLOR, false, false)
		lineX.Transparency = 0.55
		local lineZ = makePart(gridFolder, "GridZ" .. i, Vector3.new(arenaSize, 0.02, 0.12), CFrame.new(arenaCenter.X, y, z0 + i * tileSize), GRID_COLOR, false, false)
		lineZ.Transparency = 0.55
	end
end

-- Creates one prop proxy part: invisible, anchored, bottom on the ground, tagged and attributed.
local function makeProp(parent, spriteId, x, z, rng, harvestable)
	local info = PROP_INFO[spriteId]
	local scale = info.scale or 1
	local size = info.size * scale
	local paletteId = info.palette
	if spriteId == "Chest" then
		local roll = rng:NextInteger(1, 100)
		local acc = 0
		for _, entry in ipairs(CHEST_WEIGHTS) do
			acc = acc + entry[2]
			if roll <= acc then
				paletteId = entry[1]
				break
			end
		end
	end

	local part = Instance.new("Part")
	part.Name = spriteId
	part.Anchored = true
	part.Transparency = 1
	part.CanQuery = true
	part.CanCollide = info.collide
	part.CastShadow = false
	part.Material = Enum.Material.SmoothPlastic
	part.Size = size
	part.CFrame = CFrame.new(x, groundY + size.Y / 2, z)

	CollectionService:AddTag(part, tags.Prop)
	part:SetAttribute(propAttr.SpriteId, spriteId)
	part:SetAttribute(propAttr.PaletteId, paletteId)
	part:SetAttribute(propAttr.PixelSize, pixelSize * scale)
	if harvestable and info.resource then
		CollectionService:AddTag(part, tags.Harvestable)
		part:SetAttribute("ResourceType", info.resource)
		part:SetAttribute("ResourceHP", info.hp)
		part:SetAttribute("MaxResourceHP", info.hp)
		part:SetAttribute("Destroyed", false)
		harvestOriginal[part] = { collide = info.collide, query = true }
	end

	part.Parent = parent
	createdCount = createdCount + 1
	if createdCount % CHUNK_SIZE == 0 then
		task.wait()
	end
	return part
end

local function isFreeForProp(x, z, r, placed)
	for _, pond in ipairs(ponds) do
		if x > pond.x0 - r - 1 and x < pond.x1 + r + 1 and z > pond.z0 - r - 1 and z < pond.z1 + r + 1 then
			return false
		end
	end
	for _, o in ipairs(placed) do
		local dx, dz = x - o.x, z - o.z
		local need = r + o.r + 2
		if dx * dx + dz * dz < need * need then
			return false
		end
	end
	return true
end

-- Scatter props with the seeded rng. Returns the number of props that could not be placed.
local function scatter(folder, rng)
	local lo = -half + PROP_MARGIN
	local hi = half - PROP_MARGIN
	local placed = {}
	local missed = 0
	for _, spriteId in ipairs(PROP_ORDER) do
		local info = PROP_INFO[spriteId]
		local count = settings.PropCounts[spriteId] or 0
		local r = math.max(info.size.X, info.size.Z) * (info.scale or 1) / 2
		for _ = 1, count do
			local ok = false
			for attempt = 1, 300 do
				local x = arenaCenter.X + rng:NextNumber(lo, hi)
				local z = arenaCenter.Z + rng:NextNumber(lo, hi)
				if isFreeForProp(x, z, r, placed) then
					table.insert(placed, { x = x, z = z, r = r })
					if info.collide then
						table.insert(blockers, { x = x, z = z, r = r })
					end
					makeProp(folder, spriteId, x, z, rng, true)
					ok = true
					break
				end
			end
			if not ok then
				missed = missed + 1
			end
		end
	end
	return missed
end

local function buildLobby(mapF, rng)
	local lobby = newFolder("Lobby", mapF)
	local c = lobbyCenter
	local s = lobbySize
	local h = s / 2
	local n = math.floor(s / tileSize + 0.5)

	makePart(lobby, "LobbyBase", Vector3.new(s + 16, 4, s + 16), CFrame.new(c.X, groundY - 2, c.Z), LOBBY_BASE, true, true)

	-- Checkerboard plaza of 8-stud stone tiles
	local x0 = c.X - h
	local z0 = c.Z - h
	for i = 0, n - 1 do
		for j = 0, n - 1 do
			local color = ((i + j) % 2 == 0) and TILE_A or TILE_B
			makePart(lobby, "Tile" .. i .. "_" .. j, Vector3.new(tileSize, 0.2, tileSize), CFrame.new(x0 + (i + 0.5) * tileSize, groundY + 0.1, z0 + (j + 0.5) * tileSize), color, true, true)
		end
	end

	-- Dark purple trim around the plaza edge (4 studs wide)
	local t = 4
	local trimY = groundY + 0.15
	local trims = {
		{ "TrimN", Vector3.new(s, 0.3, t), Vector3.new(c.X, trimY, c.Z + h - t / 2) },
		{ "TrimS", Vector3.new(s, 0.3, t), Vector3.new(c.X, trimY, c.Z - h + t / 2) },
		{ "TrimE", Vector3.new(t, 0.3, s - 2 * t), Vector3.new(c.X + h - t / 2, trimY, c.Z) },
		{ "TrimW", Vector3.new(t, 0.3, s - 2 * t), Vector3.new(c.X - h + t / 2, trimY, c.Z) },
	}
	for _, tr in ipairs(trims) do
		local part = makePart(lobby, tr[1], tr[2], CFrame.new(tr[3]), TRIM, false, false)
		part.Transparency = 0
	end

	-- Invisible walls around the plaza
	local wallY = groundY + LOBBY_WALL_HEIGHT / 2
	local walls = {
		{ "WallN", Vector3.new(s + 4, LOBBY_WALL_HEIGHT, 2), Vector3.new(c.X, wallY, c.Z + h + 1) },
		{ "WallS", Vector3.new(s + 4, LOBBY_WALL_HEIGHT, 2), Vector3.new(c.X, wallY, c.Z - h - 1) },
		{ "WallE", Vector3.new(2, LOBBY_WALL_HEIGHT, s + 4), Vector3.new(c.X + h + 1, wallY, c.Z) },
		{ "WallW", Vector3.new(2, LOBBY_WALL_HEIGHT, s + 4), Vector3.new(c.X - h - 1, wallY, c.Z) },
	}
	for _, w in ipairs(walls) do
		local wall = makePart(lobby, w[1], w[2], CFrame.new(w[3]), LOBBY_BASE, true, true)
		wall.Transparency = 1
	end

	-- Decorative props around the edge (tagged as props, not harvestable)
	local decor = {
		{ "Tree", -40, -40 }, { "Tree", 40, -40 }, { "PineTree", -40, 40 }, { "PineTree", 40, 40 },
		{ "Bush", 0, -42 }, { "Bush", 0, 42 }, { "Bush", -42, 0 }, { "Bush", 42, 0 },
	}
	for _, d in ipairs(decor) do
		makeProp(lobby, d[1], c.X + d[2], c.Z + d[3], rng, false)
	end

	-- Flat centred sign with the title on its top face
	local sign = makePart(lobby, "Sign", Vector3.new(28, 0.3, 10), CFrame.new(c.X, groundY + 0.35, c.Z), SIGN_COLOR, false, false)
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Title"
	gui.Face = Enum.NormalId.Top
	gui.LightInfluence = 0
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 20
	gui.Parent = sign
	local label = Instance.new("TextLabel")
	label.Name = "Text"
	-- SurfaceGui axes are rotated relative to the part, so the label is turned to read across the plaza
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.5)
	label.Size = UDim2.fromOffset(560, 200)
	label.Rotation = 90
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.Arcade
	label.Text = "PIXEL ROYALE"
	label.TextColor3 = GOLD
	label.TextStrokeColor3 = STROKE
	label.TextStrokeTransparency = 0
	label.TextScaled = true
	label.Parent = gui
end

local function spawnClear(x, z, taken, sep)
	local sepSq = sep * sep
	for _, p in ipairs(taken) do
		local dx, dz = x - p.X, z - p.Z
		if dx * dx + dz * dz < sepSq then
			return false
		end
	end
	for _, b in ipairs(blockers) do
		local dx, dz = x - b.x, z - b.z
		local need = b.r + SPAWN_CLEARANCE
		if dx * dx + dz * dz < need * need then
			return false
		end
	end
	for _, pond in ipairs(ponds) do
		if x > pond.x0 - SPAWN_CLEARANCE and x < pond.x1 + SPAWN_CLEARANCE and z > pond.z0 - SPAWN_CLEARANCE and z < pond.z1 + SPAWN_CLEARANCE then
			return false
		end
	end
	return true
end

function MapService:Build()
	if built or building then
		return
	end
	building = true

	resolveConfig()

	local existing = Workspace:FindFirstChild("Map")
	if existing then
		if existing:GetAttribute("PRMapBuilt") then
			built = true
			building = false
			return
		end
		existing:Destroy()
	end

	blockers = {}
	ponds = {}
	harvestOriginal = {}
	local seed = settings.Seed
	if type(seed) ~= "number" then
		seed = os.time()
	end
	local rng = Random.new(math.floor(seed))

	local mapF = Instance.new("Folder")
	mapF.Name = "Map"
	mapF.Parent = Workspace

	buildGround(newFolder("Ground", mapF), rng)
	buildGrid(newFolder("GridLines", mapF))

	propsFolder = newFolder("Props", mapF)
	local missed = scatter(propsFolder, rng)

	buildLobby(mapF, rng)

	mapF:SetAttribute("PRMapBuilt", true)
	built = true
	building = false
	print(string.format("[MapService] built map: %d parts, %d props (%d collidable blockers), %d missed, %d ponds", createdCount, #propsFolder:GetChildren(), #blockers, missed, #ponds))
end

function MapService:GetArenaBounds()
	ensureConfig()
	return arenaCenter, arenaSize
end

function MapService:IsInsideArena(pos)
	ensureConfig()
	return math.abs(pos.X - arenaCenter.X) <= half and math.abs(pos.Z - arenaCenter.Z) <= half
end

function MapService:GetLobbySpawn()
	ensureConfig()
	local r = Random.new()
	local x = lobbyCenter.X + r:NextNumber(-36, 36)
	local z = lobbyCenter.Z + r:NextNumber(-36, 36)
	return CFrame.new(x, groundY + 3, z) * CFrame.Angles(0, r:NextNumber(0, math.pi * 2), 0)
end

function MapService:GetRandomSpawnPoint(rng, taken, minSeparation)
	ensureConfig()
	local r = rng or Random.new()
	local sep = minSeparation or minSpawnSep
	local list = taken or {}
	local lo = -half + PROP_MARGIN
	local hi = half - PROP_MARGIN
	local x, z = arenaCenter.X, arenaCenter.Z
	for attempt = 1, 400 do
		-- relax the separation by 20% after every 50 failed tries
		if attempt > 1 and (attempt - 1) % 50 == 0 then
			sep = sep * 0.8
		end
		x = arenaCenter.X + r:NextNumber(lo, hi)
		z = arenaCenter.Z + r:NextNumber(lo, hi)
		if spawnClear(x, z, list, sep) then
			return Vector3.new(x, groundY + 4, z)
		end
	end
	warn("[MapService] GetRandomSpawnPoint: no clear point found, returning an unchecked point")
	return Vector3.new(x, groundY + 4, z)
end

function MapService:GetPropFolder()
	return propsFolder
end

function MapService:Init(registry)
	self.Registry = registry
	self:Build()
end

-- Every harvestable prop back to full HP, not destroyed, original collision (run when a match returns to Waiting).
function MapService:RestoreHarvestables()
	for _, part in CollectionService:GetTagged(tags.Harvestable) do
		if part:IsA("BasePart") then
			local maxHP = part:GetAttribute("MaxResourceHP")
			if type(maxHP) == "number" then
				part:SetAttribute("ResourceHP", maxHP)
			end
			part:SetAttribute("Destroyed", false)
			local orig = harvestOriginal[part]
			if orig then
				part.CanCollide = orig.collide
				part.CanQuery = orig.query
			end
		end
	end
end

function MapService:Start()
	task.spawn(function()
		local root = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
		local state = root and root:WaitForChild("State", 30)
		if not state then
			warn("[MapService] State folder missing; harvestables will not reset between matches")
			return
		end
		state:GetAttributeChangedSignal("Phase"):Connect(function()
			if state:GetAttribute("Phase") == "Waiting" then
				self:RestoreHarvestables()
			end
		end)
	end)
end

return MapService
