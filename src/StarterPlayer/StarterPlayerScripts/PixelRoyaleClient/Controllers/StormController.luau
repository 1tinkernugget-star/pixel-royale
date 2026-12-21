-- StormController (client, Priority 50): draws the storm wall and the in-storm overlay from State attributes.
--
-- The wall is drawn only where the camera can see it: an arc of StormConfig.WallSegments pieces around the point of
-- the circle nearest the camera's ground focus (the whole ring once the circle is small). Each piece is a stack of
-- pixel-style colour bands: a white-hot ground line, a bright base, a glowing middle and a flickering stepped "flame"
-- top with a bright edge, plus a faint back layer for depth. Flat glow bands on the ground outside the wall fade out
-- in hard steps, so from the near-top-down camera the storm side reads at a glance. A glow wave runs round the ring, storm pixels rise off
-- it and lightning flickers down it. Pieces sit on a fixed angular grid so the flames stay put while you walk.
-- Client only, built once and reused, parts only (no textures or asset ids), moved with BulkMoveTo.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local StormController = {
	Name = "StormController",
	Priority = 50,
}

local TWO_PI = math.pi * 2
local FX_FOLDER_NAME = "PR_ClientFX"
local VIEW_HALF_ARC = 150 -- studs of wall drawn either side of the point nearest the camera
local BAND_THICKNESS = 0.4
local BACK_OFFSET = 2.5 -- the faint back layer sits this far out into the storm
local PIXEL_COUNT = 40
local PIXEL_RATE = 30 -- rising storm pixels per second
local BOLT_PARTS = 5
local LAYERS = { "line", "low", "mid", "top", "edge", "back", "haze1", "haze2", "haze3" }
-- Ground glow outside the wall: { inner offset, width (studs), transparency }, brightest next to the wall.
local HAZE = { { 0.3, 2.5, 0.5 }, { 2.8, 3.5, 0.7 }, { 6.3, 5, 0.85 } }

local function newPart(color: Color3, transparency: number): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.Color = color
	p.Transparency = transparency
	p.Size = Vector3.new(1, 1, 1)
	return p
end

function StormController:Init(registry)
	self.Registry = registry
	local shared = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	self.Constants = require(shared.Constants)
	self.StormConfig = require(shared.Config.StormConfig)
	self.SA = self.Constants.StateAttr
	self.PA = self.Constants.PlayerAttr
	self.Player = Players.LocalPlayer
	local base = self.StormConfig.Color or Color3.fromRGB(170, 60, 230)
	self.Pal = {
		core = Color3.fromRGB(255, 232, 255),
		bright = base:Lerp(Color3.new(1, 1, 1), 0.4),
		body = base,
		deep = base:Lerp(Color3.new(0, 0, 0), 0.45),
	}
	self.WallHeight = self.StormConfig.WallHeight or 18
	self.Segments = math.clamp(math.floor(self.StormConfig.WallSegments or 40), 8, 96)
	self.Rng = Random.new()
	self.GroundY = nil
	self.SpawnDebt = 0
	self.NextBoltAt = 0
	self.SettingsState = require(shared.SettingsState)
	self.AudioCue = require(shared.AudioCue)
	self.Rate = 1 -- PixelArt setting (SpriteRate), kept current by Start
	self.AppliedRate = 1
	self.ReducedFlashing = false -- kept current by Start
end

-- Builds every wall part once; afterwards the wall is shown and hidden by parenting its folder.
function StormController:_buildWall()
	local P = self.Pal
	local folder = Instance.new("Folder")
	folder.Name = "PR_StormWall"
	self.Segs = {}
	for i = 1, self.Segments do
		local s = {
			line = newPart(P.core, 0),
			low = newPart(P.bright, 0.2),
			mid = newPart(P.body, 0.45),
			top = newPart(P.deep, 0.6),
			edge = newPart(P.bright, 0.1),
			back = newPart(P.deep, 0.78),
			haze1 = newPart(P.body, HAZE[1][3]),
			haze2 = newPart(P.body, HAZE[2][3]),
			haze3 = newPart(P.deep, HAZE[3][3]),
			flame = -1,
			len = -1,
		}
		for _, key in LAYERS do
			s[key].Parent = folder
		 end
		self.Segs[i] = s
	end
	self.Pixels = {}
	for i = 1, PIXEL_COUNT do
		local p = newPart(P.bright, 1)
		local size = (i % 3 == 0) and 0.8 or 0.5
		p.Size = Vector3.new(size, size, size)
		p.Parent = folder
		self.Pixels[i] = { part = p, alive = false }
	end
	self.Bolt = { parts = {}, t0 = -1 }
	for i = 1, BOLT_PARTS do
		local p = newPart(P.core, 1)
		p.Parent = folder
		self.Bolt.parts[i] = p
	end
	self.WallFolder = folder
	self.MoveParts, self.MoveCFrames = {}, {}
end

-- Ground height under the arena, found once by a downward ray that skips sprites, players and effects.
function StormController:_groundY(at: Vector3): number
	if self.GroundY then
		return self.GroundY
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore = { self.FX }
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(ignore, p.Character)
		end
	end
	for _ = 1, 6 do
		params.FilterDescendantsInstances = ignore
		local hit = workspace:Raycast(Vector3.new(at.X, 200, at.Z), Vector3.new(0, -400, 0), params)
		if not hit then
			break
		end
		if hit.Instance.Transparency < 1 then
			self.GroundY = hit.Position.Y
			return self.GroundY
		end
		table.insert(ignore, hit.Instance) -- invisible prop proxies and walls
	end
	return 0
end

-- Where the camera's view meets the ground (the middle of the screen).
function StormController:_focus(gy: number): Vector3?
	local cam = workspace.CurrentCamera
	if not cam then
		return nil
	end
	local cf = cam.CFrame
	local look = cf.LookVector
	if look.Y < -0.05 then
		return cf.Position + look * ((gy - cf.Position.Y) / look.Y)
	end
	return cf.Position
end

function StormController:_state()
	if not self.StateFolder then
		local shared = ReplicatedStorage:FindFirstChild("PixelRoyale")
		self.StateFolder = shared and shared:FindFirstChild("State")
	end
	return self.StateFolder
end

-- Same formula as the server StormService. Returns (centerXZ Vector3, radius) or nil when inactive.
function StormController:_readCircle(now: number)
	local state = self:_state()
	if not state then
		return nil
	end
	local phase = state:GetAttribute(self.SA.StormPhase)
	if typeof(phase) ~= "number" or phase <= 0 then
		return nil
	end
	local s0 = state:GetAttribute(self.SA.StormShrinkStart) or 0
	local s1 = state:GetAttribute(self.SA.StormShrinkEnd) or 0
	local a = 0
	if s1 > s0 then
		a = math.clamp((now - s0) / (s1 - s0), 0, 1)
	end
	local c0x = state:GetAttribute(self.SA.StormCenterX) or 0
	local c0z = state:GetAttribute(self.SA.StormCenterZ) or 0
	local r0 = state:GetAttribute(self.SA.StormRadius) or 0
	local c1x = state:GetAttribute(self.SA.StormTargetX) or c0x
	local c1z = state:GetAttribute(self.SA.StormTargetZ) or c0z
	local r1 = state:GetAttribute(self.SA.StormTargetRadius) or r0
	local cx = c0x + (c1x - c0x) * a
	local cz = c0z + (c1z - c0z) * a
	local r = r0 + (r1 - r0) * a
	return Vector3.new(cx, 0, cz), r
end

function StormController:GetCircle()
	return self:_readCircle(workspace:GetServerTimeNow())
end

-- Stepped flame height (0..1) of the wall piece at grid index k: two slow waves, snapped to 6 steps (pixel look).
local function flameStep(k: number, t: number): number
	local f = 0.5 + 0.3 * math.sin(k * 1.37 + t * 3.3) + 0.2 * math.sin(k * 0.53 - t * 2.1)
	return math.floor(math.clamp(f, 0, 1) * 5 + 0.5) / 5
end

function StormController:_drawWall(center: Vector3, radius: number, now: number, dt: number)
	if not self.WallFolder then
		self:_buildWall()
	end
	if self.WallFolder.Parent ~= self.FX then
		self.WallFolder.Parent = self.FX
	end
	if self.AppliedRate ~= self.Rate then
		self:_applyRate()
	end
	local gy = self:_groundY(center)
	local focus = self:_focus(gy) or center
	local n = self.Segments
	local span = math.min(TWO_PI, 2 * VIEW_HALF_ARC / math.max(radius, 1))
	local full = span >= TWO_PI - 1e-3
	local dTheta = span / n
	local theta0 = math.atan2(focus.Z - center.Z, focus.X - center.X)
	local k0 = full and 0 or math.floor((theta0 - span / 2) / dTheta)
	local half = math.sin(dTheta / 2)
	local segLen = 2 * radius * half + 0.12 -- chord plus a hair of overlap so no light leaks between pieces
	local backLen = 2 * (radius + BACK_OFFSET) * half + 0.12
	local H = self.WallHeight
	local lowTop = math.max(1, math.floor(H * 0.18 + 0.5))
	local midTop = math.max(lowTop + 1, math.floor(H * 0.45 + 0.5))
	local resize = math.abs(segLen - (self.LastLen or -1)) > 0.01
	if resize then
		self.LastLen = segLen
	end
	local parts, cfs = self.MoveParts, self.MoveCFrames
	table.clear(parts)
	table.clear(cfs)
	local function put(p, cf)
		parts[#parts + 1] = p
		cfs[#cfs + 1] = cf
	end
	for i = 1, n do
		local s = self.Segs[i]
		local k = k0 + i - 1
		local a = (k + 0.5) * dTheta
		local cs, sn = math.cos(a), math.sin(a)
		local tangent = Vector3.new(-sn, 0, cs)
		local outward = Vector3.new(cs, 0, sn)
		local base = Vector3.new(center.X + radius * cs, gy, center.Z + radius * sn)
		local rot = CFrame.fromMatrix(Vector3.zero, tangent, Vector3.yAxis)
		local flameTop = math.floor(midTop + (H - midTop) * (0.35 + 0.65 * flameStep(k, now * self.Rate)) + 0.5)
		if resize then
			s.line.Size = Vector3.new(segLen, 0.5, 0.55)
			s.low.Size = Vector3.new(segLen, lowTop, BAND_THICKNESS)
			s.mid.Size = Vector3.new(segLen, midTop - lowTop, BAND_THICKNESS)
			s.edge.Size = Vector3.new(segLen, 0.5, BAND_THICKNESS + 0.15)
			s.back.Size = Vector3.new(backLen, math.floor(H * 0.7 + 0.5), BAND_THICKNESS)
			for h, band in HAZE do
				local mid = radius + band[1] + band[2] / 2
				s["haze" .. h].Size = Vector3.new(2 * mid * half + 0.12, 0.1, band[2])
			end
		end
		if resize or s.flame ~= flameTop then
			s.flame = flameTop
			s.top.Size = Vector3.new(segLen, flameTop - midTop, BAND_THICKNESS)
		end
		put(s.line, rot + base + Vector3.new(0, 0.25, 0))
		put(s.low, rot + base + Vector3.new(0, lowTop / 2, 0))
		put(s.mid, rot + base + Vector3.new(0, (lowTop + midTop) / 2, 0))
		put(s.top, rot + base + Vector3.new(0, (midTop + flameTop) / 2, 0))
		put(s.edge, rot + base + Vector3.new(0, flameTop, 0))
		put(s.back, rot + base + outward * BACK_OFFSET + Vector3.new(0, H * 0.35, 0))
		for h, band in HAZE do
			-- each band a hair higher than the last so they never z-fight with the floor or each other
			put(s["haze" .. h], rot + base + outward * (band[1] + band[2] / 2) + Vector3.new(0, 0.06 + 0.02 * h, 0))
		end
		-- glow wave running round the ring (stepped so it reads as pixels, not a gradient)
		local wave = math.floor((0.5 + 0.5 * math.sin(k * 0.45 - now * 4 * self.Rate)) * 3 + 0.5) / 3
		s.low.Transparency = 0.32 - 0.22 * wave
		s.mid.Transparency = 0.55 - 0.15 * wave
	end
	workspace:BulkMoveTo(parts, cfs, Enum.BulkMoveMode.FireCFrameChanged)

	self:_updatePixels(center, radius, gy, k0, dTheta, n, dt)
	self:_updateBolt(center, radius, gy, k0, dTheta, n, now)
end

-- PixelArt setting: Medium keeps the second haze layer, Low keeps only the first. The wall itself is unchanged.
function StormController:_applyRate()
	self.AppliedRate = self.Rate
	for _, s in self.Segs do
		s.haze2.Transparency = if self.Rate >= 0.5 then HAZE[2][3] else 1
		s.haze3.Transparency = if self.Rate >= 1 then HAZE[3][3] else 1
	end
end

-- Storm pixels rising off the visible stretch of wall. Particles setting scales the rate (0 = none).
function StormController:_updatePixels(center, radius, gy, k0, dTheta, n, dt)
	local P = self.Pal
	local rng = self.Rng
	self.SpawnDebt = math.min(self.SpawnDebt + dt * PIXEL_RATE * self.SettingsState.ParticleScale(), 6)
	while self.SpawnDebt >= 1 do
		self.SpawnDebt -= 1
		for _, px in self.Pixels do
			if not px.alive then
				local a = (k0 + rng:NextNumber(0, n)) * dTheta
				local r = radius + rng:NextNumber(-0.5, 4)
				px.pos = Vector3.new(center.X + r * math.cos(a), gy + rng:NextNumber(0.5, self.WallHeight * 0.4), center.Z + r * math.sin(a))
				px.vel = Vector3.new(math.cos(a), 0, math.sin(a)) * rng:NextNumber(0, 2) + Vector3.new(0, rng:NextNumber(6, 12), 0)
				px.life = rng:NextNumber(0.8, 1.4)
				px.age = 0
				px.alive = true
				local roll = rng:NextNumber()
				px.part.Color = roll < 0.25 and P.core or (roll < 0.7 and P.bright or P.body)
				break
			end
		end
	end
	local parts, cfs = {}, {}
	for _, px in self.Pixels do
		if px.alive then
			px.age += dt
			local k = px.age / px.life
			if k >= 1 then
				px.alive = false
				px.part.Transparency = 1
			else
				px.pos += px.vel * dt
				parts[#parts + 1] = px.part
				cfs[#cfs + 1] = CFrame.new(px.pos)
				px.part.Transparency = math.floor(k * 3) / 3 * 0.9 -- fades in three hard steps
			end
		end
	end
	if #parts > 0 then
		workspace:BulkMoveTo(parts, cfs, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

-- A jagged lightning bolt down the wall every second or so: on 3 frames, off 2, on 3.
function StormController:_updateBolt(center, radius, gy, k0, dTheta, n, now)
	local bolt = self.Bolt
	local rng = self.Rng
	if now >= self.NextBoltAt then
		self.NextBoltAt = now + rng:NextNumber(0.6, 1.8)
		local a = (k0 + n * rng:NextNumber(0.2, 0.8)) * dTheta
		local cs, sn = math.cos(a), math.sin(a)
		local tangent = Vector3.new(-sn, 0, cs)
		local base = Vector3.new(center.X + radius * cs, gy, center.Z + radius * sn)
		local top = self.WallHeight + 3
		local prev = base + Vector3.new(0, top, 0)
		for i = 1, BOLT_PARTS do
			local y = top * (1 - i / BOLT_PARTS)
			local nextP = base + Vector3.new(0, y, 0) + tangent * (i < BOLT_PARTS and rng:NextNumber(-1.6, 1.6) or 0)
			local p = bolt.parts[i]
			p.Size = Vector3.new(0.35, 0.35, (nextP - prev).Magnitude + 0.3)
			p.CFrame = CFrame.lookAt((prev + nextP) / 2, nextP)
			prev = nextP
		end
		bolt.t0 = now
		self.AudioCue.Play("Thunder", base) -- one thunder per bolt, at the bolt
	end
	local age = now - bolt.t0
	local on, dim
	if self.ReducedFlashing then
		-- No flicker: one steady, dim bolt for half a second.
		on = age >= 0 and age < 0.5
		dim = 0.7
	else
		on = (age >= 0 and age < 0.05) or (age >= 0.085 and age < 0.135)
		dim = 0
	end
	for _, p in bolt.parts do
		p.Transparency = if on then dim else 1
	end
end

function StormController:_hideWall()
	if self.WallFolder and self.WallFolder.Parent then
		self.WallFolder.Parent = nil
		for _, px in self.Pixels do
			px.alive = false
			px.part.Transparency = 1
		end
	end
end

function StormController:_render(dt: number)
	local now = workspace:GetServerTimeNow()
	local center, radius = self:_readCircle(now)
	if center and radius > 0.5 then
		self:_drawWall(center, radius, os.clock(), dt)
	else
		self:_hideWall()
	end

	local outside = false
	local alive = self.Player:GetAttribute(self.PA.Alive) == true
	local character = self.Player.Character
	local hrp = character and character:FindFirstChild("HumanoidRootPart")
	if center and alive and hrp then
		local dx = hrp.Position.X - center.X
		local dz = hrp.Position.Z - center.Z
		outside = math.sqrt(dx * dx + dz * dz) > radius
	end
	if self.Overlay then
		self.Overlay.Visible = outside
	end
end

function StormController:_buildOverlay(playerGui: Instance): Frame
	local gui = playerGui:FindFirstChild("PR_StormOverlay")
	if not gui then
		gui = Instance.new("ScreenGui")
		gui.Name = "PR_StormOverlay"
		gui.IgnoreGuiInset = true
		gui.ResetOnSpawn = false
		gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
		gui.DisplayOrder = 2 -- tint only: above name tags (0), below the HUD (5-20)
		pcall(function()
			gui.ScreenInsets = Enum.ScreenInsets.None -- full-screen tint
		end)
		gui.Parent = playerGui
	end
	local tint = gui:FindFirstChild("Tint")
	if not tint then
		tint = Instance.new("Frame")
		tint.Name = "Tint"
		tint.Size = UDim2.fromScale(1, 1)
		tint.Position = UDim2.fromScale(0, 0)
		tint.BackgroundColor3 = Color3.fromRGB(150, 50, 220)
		tint.BackgroundTransparency = 0.75
		tint.BorderSizePixel = 0
		tint.Visible = false
		tint.Parent = gui

		-- No label here: the HUD draws the single "IN THE STORM!" warning (ARCHITECTURE 38).
	end
	return tint
end

function StormController:Start()
	self.SettingsState.Observe("PixelArt", function()
		self.Rate = self.SettingsState.SpriteRate()
	end)
	self.SettingsState.Observe("ReducedFlashing", function(v)
		self.ReducedFlashing = v == true
	end)
	local fx = workspace:FindFirstChild(FX_FOLDER_NAME)
	if not fx then
		fx = Instance.new("Folder")
		fx.Name = FX_FOLDER_NAME
		fx.Parent = workspace
	end
	self.FX = fx

	local playerGui = self.Player:WaitForChild("PlayerGui")
	self.Overlay = self:_buildOverlay(playerGui)

	RunService.RenderStepped:Connect(function(dt)
		self:_render(math.min(dt, 0.1))
	end)
end

return StormController
