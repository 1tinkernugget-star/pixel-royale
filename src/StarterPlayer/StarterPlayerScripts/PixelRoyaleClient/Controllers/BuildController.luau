-- BuildController (Priority 85)
-- Build mode: BuildToggle enters and leaves it, material select, a ghost preview of the wall under the
-- aim, and RequestBuild while Fire is held on a valid edge. Contract: ARCHITECTURE.md section 26.
-- Side effects only in Init/Start, so require is safe in Edit mode.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local CollectionService = game:GetService("CollectionService")

local BuildController = {
	Name = "BuildController",
	Priority = 85,
	ShowPreview = true,
}

local VALID_COLOR = Color3.fromRGB(80, 220, 100)
local INVALID_COLOR = Color3.fromRGB(230, 70, 70)
local GHOST_TRANSPARENCY = 0.55
local OVERLAP_RECHECK = 0.25          -- seconds between overlap queries for the same edge
local SLOT_ACTIONS = { Slot1 = 1, Slot2 = 2, Slot3 = 3, Slot4 = 4, Slot5 = 5, Slot6 = 6 }
local MATERIAL_SLOTS = 3              -- Slot1..3 select Wood/Brick/Metal while building

local function flatDist(a, b)
	local dx, dz = a.X - b.X, a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

local function ensureFxFolder()
	local fx = Workspace:FindFirstChild("PR_ClientFX")
	if not fx then
		fx = Instance.new("Folder")
		fx.Name = "PR_ClientFX"
		fx.Parent = Workspace
	end
	return fx
end

function BuildController:Init(registry)
	self.Registry = registry
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	self.PR = pr
	self.Signal = require(pr:WaitForChild("Util", 10):WaitForChild("Signal", 10))
	self.Constants = require(pr:WaitForChild("Constants", 10))
	self.Settings = require(pr:WaitForChild("SettingsState", 10))
	self.BuildModeChanged = self.Signal.new()
	self.MaterialChanged = self.Signal.new()
	self.building = false
	self.material = nil
	self.Config = nil
	self.Grid = nil
	self.Remote = {}
	self.Ghost = nil
	self.Fx = nil
	self.Input = nil
	self.wallConns = {}      -- wall part -> Edge attribute connection
	self.wallEdgeOf = {}     -- wall part -> edge string it is counted under
	self.wallEdgeCount = {}  -- edge string -> number of PR_Wall parts on it
	self.lastPlaceAt = 0
	self.overlapEdge = nil
	self.overlapAt = 0
	self.overlapBlocked = false
	self.preview = { edge = nil, valid = false, reason = "", material = nil }
end

function BuildController:Start()
	local pr = self.PR

	local okCfg, cfg = pcall(function()
		return require(pr:WaitForChild("Config", 10):WaitForChild("BuildConfig", 10))
	end)
	if okCfg and type(cfg) == "table" then
		self.Config = cfg
		self.material = cfg.MaterialOrder[1]
	else
		warn("[BuildController] BuildConfig unavailable: " .. tostring(cfg))
	end

	local okGrid, grid = pcall(function()
		return require(pr:WaitForChild("BuildGrid", 10))
	end)
	if okGrid and type(grid) == "table" then
		self.Grid = grid
	else
		warn("[BuildController] BuildGrid unavailable: " .. tostring(grid))
	end

	local Net = require(pr:WaitForChild("Net", 10))
	local okBuild, buildRemote = pcall(Net.Event, "RequestBuild")
	local okEquip, equipRemote = pcall(Net.Event, "RequestEquip")
	self.Remote.Build = okBuild and buildRemote or nil
	self.Remote.Equip = okEquip and equipRemote or nil

	self.Fx = ensureFxFolder()
	local ghost = Instance.new("Part")
	ghost.Name = "PR_BuildGhost"
	ghost.Anchored = true
	ghost.CanCollide = false
	ghost.CanQuery = false
	ghost.CanTouch = false
	ghost.CastShadow = false
	ghost.Material = Enum.Material.Neon
	ghost.Transparency = GHOST_TRANSPARENCY
	ghost.Color = VALID_COLOR
	ghost.Size = Vector3.one
	self.Ghost = ghost

	local tag = self.Constants.Tags.Wall or "PR_Wall"
	for _, inst in CollectionService:GetTagged(tag) do
		self:_trackWall(inst)
	end
	CollectionService:GetInstanceAddedSignal(tag):Connect(function(inst)
		self:_trackWall(inst)
	end)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(function(inst)
		self:_untrackWall(inst)
	end)

	self.Input = self.Registry.InputController
	if self.Input and self.Input.ActionBegan then
		self.Input.ActionBegan:Connect(function(action)
			self:_onAction(action)
		end)
	end

	RunService.RenderStepped:Connect(function()
		self:_onRender()
	end)
end

-- Public API ---------------------------------------------------------------

function BuildController:IsBuilding()
	return self.building
end

function BuildController:GetMaterial()
	return self.material
end

-- Copy of the last preview evaluation: { edge, valid, reason, material } (reason "" when valid).
function BuildController:GetPreview()
	return table.clone(self.preview)
end

-- Wall tracking (PR_Wall parts, keyed by their Edge attribute) ----------------

function BuildController:_setWallEdge(inst, edge)
	local old = self.wallEdgeOf[inst]
	if edge == old then
		return
	end
	if old then
		local n = (self.wallEdgeCount[old] or 1) - 1
		self.wallEdgeCount[old] = if n > 0 then n else nil
	end
	if type(edge) == "string" then
		self.wallEdgeOf[inst] = edge
		self.wallEdgeCount[edge] = (self.wallEdgeCount[edge] or 0) + 1
	else
		self.wallEdgeOf[inst] = nil
	end
end

function BuildController:_trackWall(inst)
	if not inst:IsA("BasePart") or self.wallConns[inst] then
		return
	end
	local attr = self.Constants.WallAttr.Edge
	self.wallConns[inst] = inst:GetAttributeChangedSignal(attr):Connect(function()
		self:_setWallEdge(inst, inst:GetAttribute(attr))
	end)
	self:_setWallEdge(inst, inst:GetAttribute(attr))
end

function BuildController:_untrackWall(inst)
	local conn = self.wallConns[inst]
	if conn then
		conn:Disconnect()
		self.wallConns[inst] = nil
	end
	self:_setWallEdge(inst, nil)
end

-- Validity helpers ----------------------------------------------------------

function BuildController:_isInMatch()
	local player = Players.LocalPlayer
	if player:GetAttribute(self.Constants.PlayerAttr.Alive) ~= true then
		return false
	end
	local state = self.PR:FindFirstChild("State")
	return state ~= nil and state:GetAttribute(self.Constants.StateAttr.Phase) == self.Constants.Phases.InProgress
end

function BuildController:_materialCount(mat)
	local inv = self.Registry.InventoryController
	local snap = inv and inv:GetSnapshot()
	local mats = snap and snap.materials
	return (type(mats) == "table" and tonumber(mats[mat])) or 0
end

function BuildController:_overlapBlocked(edge)
	-- Same rule as the server (BuildService calls GetOverlapParts(edge, {})): the only client parts skipped are the
	-- ghost and the PR_ClientFX folder that holds it. The builder's own character blocks the wall, as on the server.
	local ignore = { self.Ghost, self.Fx }
	local ok, parts = pcall(self.Grid.GetOverlapParts, edge, ignore)
	if not ok or type(parts) ~= "table" then
		return true
	end
	return #parts > 0
end

-- Aim angle in degrees, the same priority as CombatController (virtual -> right stick -> mouse). Falls back to the
-- InputController virtual aim directly when CombatController is missing.
function BuildController:_aimAngle()
	local combat = self.Registry.CombatController
	if combat and type(combat.GetAimAngle) == "function" then
		return combat:GetAimAngle()
	end
	local input = self.Input or self.Registry.InputController
	local vdir = input and input:GetVirtualAimDirection()
	if vdir then
		return math.deg(math.atan2(-vdir.Z, vdir.X)) % 360
	end
	return 0
end

-- Recomputes preview.edge / valid / reason. Returns the wall CFrame and size (nil when no edge).
function BuildController:_evaluate(hrp, now)
	local cfg, grid = self.Config, self.Grid
	local rad = math.rad(self:_aimAngle())
	local aimDir = Vector3.new(math.cos(rad), 0, -math.sin(rad))
	local edge = grid.EdgeFromAim(hrp.Position, aimDir)
	local mat = self.material
	local p = self.preview
	p.edge = edge
	p.material = mat
	p.valid = false
	p.reason = "INVALID"
	if grid.Parse(edge) == nil then
		return nil, nil
	end
	local okc, cf, size = pcall(grid.EdgeToCFrame, edge)
	if not okc or cf == nil then
		return nil, nil
	end

	local reason = nil
	local def = cfg.Materials[mat]
	if not grid.IsInsideArena(edge) then
		reason = "OUTSIDE ARENA"
	elseif flatDist(cf.Position, hrp.Position) > cfg.MaxBuildDistance then
		reason = "OUT OF RANGE"
	elseif self.wallEdgeCount[edge] then
		reason = "WALL HERE"
	elseif def == nil or self:_materialCount(mat) < def.cost then
		reason = "NOT ENOUGH " .. (def and def.name or "MATERIAL")
	else
		if edge ~= self.overlapEdge or now - self.overlapAt >= OVERLAP_RECHECK then
			self.overlapEdge = edge
			self.overlapAt = now
			self.overlapBlocked = self:_overlapBlocked(edge)
		end
		if self.overlapBlocked then
			reason = "BLOCKED"
		end
	end

	p.valid = reason == nil
	p.reason = reason or ""
	return cf, size
end

-- Per-frame: preview update, placement while Fire is held, exit when the match state is gone.
function BuildController:_onRender()
	if not self.building then
		return
	end
	local ghost = self.Ghost
	if not self:_isInMatch() then
		self:_exit()
		return
	end
	local char = Players.LocalPlayer.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if not hrp or not self.Config or not self.Grid then
		ghost.Parent = nil
		return
	end

	local now = os.clock()
	local cf, size = self:_evaluate(hrp, now)
	local p = self.preview
	-- BuildPreview setting off: no ghost. Building works the same; the banner still names the material.
	if self.ShowPreview and cf and self.Settings.Get("BuildPreview") ~= false then
		ghost.CFrame = cf
		ghost.Size = size
		ghost.Color = if p.valid then VALID_COLOR else INVALID_COLOR
		ghost.Parent = self.Fx
	else
		ghost.Parent = nil
	end

	if p.valid and self.Remote.Build and self.Input and self.Input:IsDown("Fire") then
		local interval = self.Config.PlaceInterval or 0.15
		if now - self.lastPlaceAt >= interval then
			self.lastPlaceAt = now
			self.Remote.Build:FireServer(p.edge, p.material)
		end
	end
end

-- Mode and material ---------------------------------------------------------

function BuildController:_setMaterial(mat)
	if mat == self.material then
		return
	end
	self.material = mat
	self.MaterialChanged:Fire(mat)
end

function BuildController:_cycleMaterial(step)
	local order = self.Config.MaterialOrder
	local idx = 1
	for i, m in ipairs(order) do
		if m == self.material then
			idx = i
		end
	end
	self:_setMaterial(order[(idx - 1 + step) % #order + 1])
end

function BuildController:_enter()
	if self.building or not self.Config or not self.Grid or not self.Remote.Build then
		return
	end
	if not self:_isInMatch() then
		return
	end
	self.building = true
	self.overlapEdge = nil
	self.BuildModeChanged:Fire(true)
end

function BuildController:_exit()
	if not self.building then
		return
	end
	self.building = false
	if self.Ghost then
		self.Ghost.Parent = nil
	end
	self.preview.valid = false
	self.preview.reason = ""
	self.BuildModeChanged:Fire(false)
end

function BuildController:_onAction(action)
	if action == "BuildToggle" then
		if self.building then
			self:_exit()
		else
			self:_enter()
		end
		return
	end
	if not self.building or not self.Config then
		return
	end
	if action == "MaterialNext" then
		self:_cycleMaterial(1)
	elseif action == "MaterialPrev" then
		self:_cycleMaterial(-1)
	elseif SLOT_ACTIONS[action] then
		local slot = SLOT_ACTIONS[action]
		if slot <= MATERIAL_SLOTS then
			local mat = self.Config.MaterialOrder[slot]
			if mat then
				self:_setMaterial(mat)
			end
		else
			-- Slots 4..6 leave build mode; CombatController sends the single RequestEquip for that slot.
			self:_exit()
		end
	end
end

return BuildController
