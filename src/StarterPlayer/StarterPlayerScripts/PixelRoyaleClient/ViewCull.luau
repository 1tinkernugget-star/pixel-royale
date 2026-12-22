-- ViewCull (ARCHITECTURE section 80): only what the camera can see exists.
-- A key with a ground position (X, Z) is shown while it is within `show` studs (plus its radius) of the
-- view rectangle, and hidden once it is farther than `hide` (plus its radius).
-- Test seam, tests only, never called by the game: ViewCull._setRect(minX, minZ, maxX, maxZ), ViewCull._step().

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local okMap, MapConfig = pcall(function()
	return require(ReplicatedStorage:WaitForChild("PixelRoyale", 10):WaitForChild("Config", 10):WaitForChild("MapConfig", 10))
end)
local GROUND_Y = (okMap and MapConfig.GroundY) or 0

local CELL = 32
local REFRESH_INTERVAL = 0.1 -- the rectangle is refreshed at most 10 times a second
local MOVED_STUDS = 4        -- ... and when the camera has moved more than this
local JUMP_STUDS = 60        -- a rectangle centre this far from the previous one counts as a jump
local BURST_BUDGET = 40      -- shows per frame after a jump, until the queue is empty

local ViewCull = {}
local Group = {}
Group.__index = Group

local S = {
	hasRect = false,
	minX = 0, minZ = 0, maxX = 0, maxZ = 0,
	rectVersion = 0,
	lastT = -math.huge,
	lastPos = Vector3.zero,
	lastLook = Vector3.zero,
	lastFov = 0,
	lastOrtho = 0,
	lastVp = Vector2.zero,
	testMode = false,
	groups = {},
	groupCount = 0,
	conn = nil,
}

local function byDistance(a, b)
	return a.d < b.d
end

local function cellId(cx, cz)
	return cx * 65536 + cz
end

-- Ground distance from (x, z) to the view rectangle (0 inside it). Huge while there is no rectangle.
local function distToRect(x, z)
	if not S.hasRect then
		return math.huge
	end
	local dx, dz = 0, 0
	if x < S.minX then
		dx = S.minX - x
	elseif x > S.maxX then
		dx = x - S.maxX
	end
	if z < S.minZ then
		dz = S.minZ - z
	elseif z > S.maxZ then
		dz = z - S.maxZ
	end
	return math.sqrt(dx * dx + dz * dz)
end

-- Ground area under the four viewport corners, or nil when a ray does not go down onto the ground.
local function computeRect(cam)
	local vs = cam.ViewportSize
	if vs.X <= 0 or vs.Y <= 0 then
		return nil
	end
	local minX, minZ, maxX, maxZ = math.huge, math.huge, -math.huge, -math.huge
	for i = 1, 4 do
		local px = if i % 2 == 1 then 0 else vs.X
		local py = if i <= 2 then 0 else vs.Y
		local ray = cam:ViewportPointToRay(px, py, 0)
		local dir = ray.Direction
		if dir.Y >= -0.01 then
			return nil
		end
		local t = (GROUND_Y - ray.Origin.Y) / dir.Y
		if t <= 0 then
			return nil
		end
		local hit = ray.Origin + dir * t
		minX = math.min(minX, hit.X)
		maxX = math.max(maxX, hit.X)
		minZ = math.min(minZ, hit.Z)
		maxZ = math.max(maxZ, hit.Z)
	end
	return minX, minZ, maxX, maxZ
end

local function applyRect(minX, minZ, maxX, maxZ)
	local jump = not S.hasRect
	if S.hasRect then
		local dx = (minX + maxX) * 0.5 - (S.minX + S.maxX) * 0.5
		local dz = (minZ + maxZ) * 0.5 - (S.minZ + S.maxZ) * 0.5
		jump = dx * dx + dz * dz > JUMP_STUDS * JUMP_STUDS
	end
	S.minX, S.minZ, S.maxX, S.maxZ = minX, minZ, maxX, maxZ
	S.hasRect = true
	S.rectVersion = S.rectVersion + 1
	if jump then
		for g in pairs(S.groups) do
			g.burst = true
		end
	end
end

local function updateRect(now)
	local cam = Workspace.CurrentCamera
	if not cam or now - S.lastT < REFRESH_INTERVAL then
		return
	end
	local cf = cam.CFrame
	local pos, look = cf.Position, cf.LookVector
	local fov, ortho, vp = cam.FieldOfView, cam.OrthographicSize, cam.ViewportSize
	local changed = (not S.hasRect)
		or (pos - S.lastPos).Magnitude > MOVED_STUDS
		or (look - S.lastLook).Magnitude > 0.001
		or fov ~= S.lastFov
		or ortho ~= S.lastOrtho
		or vp ~= S.lastVp
	if not changed then
		return
	end
	S.lastT = now
	S.lastPos, S.lastLook, S.lastFov, S.lastOrtho, S.lastVp = pos, look, fov, ortho, vp
	local minX, minZ, maxX, maxZ = computeRect(cam)
	if minX then
		applyRect(minX, minZ, maxX, maxZ)
	end
end

local function reportFailure(g, what, err)
	if not g.warned then
		g.warned = true
		warn("[ViewCull] " .. g.name .. " " .. what .. " failed: " .. tostring(err))
	end
end

local function callHide(g, key)
	local ok, err = pcall(g.onHide, key)
	if not ok then
		reportFailure(g, "onHide", err)
	end
end

local function cellAdd(g, e)
	local id = cellId(math.floor(e.x / CELL), math.floor(e.z / CELL))
	e.cell = id
	local t = g.cells[id]
	if not t then
		t = {}
		g.cells[id] = t
	end
	t[e.key] = e
end

local function cellRemove(g, e)
	local t = g.cells[e.cell]
	if t then
		t[e.key] = nil
		if next(t) == nil then
			g.cells[e.cell] = nil
		end
	end
end

local function step(now)
	if not S.testMode then
		updateRect(now)
	end
	for g in pairs(S.groups) do
		g:_tick()
	end
end

function Group:_hidePass()
	for key in pairs(self.Shown) do
		local e = self.keys[key]
		if e == nil or distToRect(e.x, e.z) > self.hide + e.r then
			self.Shown[key] = nil
			self.shownCount = self.shownCount - 1
			if e == nil or not e.showing then
				callHide(self, key)
			end
		end
	end
end

function Group:_scan()
	self.queue = {}
	self.qHead = 1
	self.qTail = 0
	if not S.hasRect then
		return
	end
	local q = self.queue
	local n = 0
	local m = self.show + self.maxRadius
	local cx0, cx1 = math.floor((S.minX - m) / CELL), math.floor((S.maxX + m) / CELL)
	local cz0, cz1 = math.floor((S.minZ - m) / CELL), math.floor((S.maxZ + m) / CELL)
	for cx = cx0, cx1 do
		for cz = cz0, cz1 do
			local cell = self.cells[cellId(cx, cz)]
			if cell then
				for key, e in pairs(cell) do
					if not self.Shown[key] then
						local d = distToRect(e.x, e.z)
						if d <= self.show + e.r then
							e.d = d
							n = n + 1
							q[n] = e
						end
					end
				end
			end
		end
	end
	table.sort(q, byDistance)
	self.qTail = n
end

-- Shows up to `budget` keys: urgent (Add inside the view) first, then the nearest queued keys.
function Group:_drain(budget)
	local n = 0
	while n < budget do
		local e
		if self.uHead <= self.uTail then
			e = self.urgent[self.uHead]
			self.urgent[self.uHead] = nil
			self.uHead = self.uHead + 1
		elseif self.qHead <= self.qTail then
			e = self.queue[self.qHead]
			self.queue[self.qHead] = nil
			self.qHead = self.qHead + 1
		else
			break
		end
		if not e.dead and not self.Shown[e.key] and distToRect(e.x, e.z) <= self.show + e.r then
			self:_showEntry(e)
			n = n + 1
		end
	end
	if self.uHead > self.uTail then
		self.uHead, self.uTail = 1, 0
	end
	if self.qHead > self.qTail then
		self.qHead, self.qTail = 1, 0
	end
end

function Group:_showEntry(e)
	self.Shown[e.key] = true
	self.shownCount = self.shownCount + 1
	e.showing = true
	local ok, err = pcall(self.onShow, e.key)
	e.showing = false
	if not ok then
		reportFailure(self, "onShow", err)
	end
	-- Removed while onShow ran: Remove left the onHide call to here.
	if e.dead then
		callHide(self, e.key)
	end
end

function Group:_tick()
	if self.busy then
		return
	end
	if self.rectVersion ~= S.rectVersion then
		self.rectVersion = S.rectVersion
		self.dirty = true
	end
	self.busy = true
	if self.dirty then
		self.dirty = false
		self:_hidePass()
		self:_scan()
	end
	self:_drain(if self.burst then BURST_BUDGET else self.perFrame)
	self.busy = false
	if self.uHead > self.uTail and self.qHead > self.qTail then
		self.burst = false
	end
end

function Group:Add(key, pos, radius)
	if self.keys[key] then
		self:Remove(key)
	end
	local r = radius or 0
	local e = { key = key, x = pos.X, z = pos.Z, r = r, cell = nil, d = 0, dead = false, showing = false }
	self.keys[key] = e
	self.total = self.total + 1
	if r > self.maxRadius then
		self.maxRadius = r
	end
	cellAdd(self, e)
	if distToRect(e.x, e.z) <= self.show + r then
		self.uTail = self.uTail + 1
		self.urgent[self.uTail] = e
	end
end

function Group:Move(key, pos)
	local e = self.keys[key]
	if not e then
		return
	end
	local x, z = pos.X, pos.Z
	if x == e.x and z == e.z then
		return
	end
	cellRemove(self, e)
	e.x, e.z = x, z
	cellAdd(self, e)
	self.dirty = true
end

function Group:Remove(key)
	local e = self.keys[key]
	if not e then
		return
	end
	self.keys[key] = nil
	self.total = self.total - 1
	e.dead = true
	cellRemove(self, e)
	if self.Shown[key] then
		self.Shown[key] = nil
		self.shownCount = self.shownCount - 1
		if not e.showing then
			callHide(self, key)
		end
	end
end

function Group:IsShown(key)
	return self.Shown[key] == true
end

-- Everything now, without a budget.
function Group:Refresh()
	if self.busy then
		self.dirty = true
		return
	end
	self.busy = true
	self.dirty = false
	self:_hidePass()
	self:_scan()
	self:_drain(math.huge)
	self.burst = false
	self.busy = false
end

function Group:Destroy()
	if self.destroyed then
		return
	end
	self.destroyed = true
	local list = {}
	for key in pairs(self.Shown) do
		table.insert(list, key)
	end
	for _, key in ipairs(list) do
		local e = self.keys[key]
		self.Shown[key] = nil
		self.shownCount = self.shownCount - 1
		if e then
			e.dead = true
		end
		if not (e and e.showing) then
			callHide(self, key)
		end
	end
	for _, e in pairs(self.keys) do
		e.dead = true
	end
	self.keys = {}
	self.total = 0
	self.cells = {}
	self.urgent, self.uHead, self.uTail = {}, 1, 0
	self.queue, self.qHead, self.qTail = {}, 1, 0
	S.groups[self] = nil
	S.groupCount = S.groupCount - 1
	if S.groupCount == 0 and S.conn then
		S.conn:Disconnect()
		S.conn = nil
	end
end

-- One RenderStepped connection serves every group; it is made by the first new and dropped with the last Destroy.
function ViewCull.new(opts)
	opts = opts or {}
	local g = setmetatable({
		name = opts.name or "group",
		show = opts.show or 16,
		hide = opts.hide or 30,
		perFrame = opts.perFrame or 6,
		onShow = opts.onShow or function() end,
		onHide = opts.onHide or function() end,
		Shown = {},
		shownCount = 0,
		keys = {},
		total = 0,
		cells = {},
		maxRadius = 0,
		urgent = {}, uHead = 1, uTail = 0,
		queue = {}, qHead = 1, qTail = 0,
		rectVersion = -1,
		dirty = true,
		burst = true,
		busy = false,
		warned = false,
		destroyed = false,
	}, Group)
	S.groups[g] = true
	S.groupCount = S.groupCount + 1
	if not S.conn then
		S.conn = RunService.RenderStepped:Connect(function()
			step(os.clock())
		end)
	end
	return g
end

-- Ground rectangle under the view, or nothing while there is none yet.
function ViewCull.GetRect()
	if not S.hasRect then
		return nil
	end
	return S.minX, S.minZ, S.maxX, S.maxZ
end

function ViewCull.InView(pos, margin)
	if not S.hasRect then
		return false
	end
	return distToRect(pos.X, pos.Z) <= (margin or 0)
end

function ViewCull.Stats()
	local out = {}
	for g in pairs(S.groups) do
		out[g.name] = { total = g.total, shown = g.shownCount }
	end
	return out
end

-- Test seam (tests only): set the view rectangle directly, and run one frame by hand.
function ViewCull._setRect(minX, minZ, maxX, maxZ)
	S.testMode = true
	applyRect(minX, minZ, maxX, maxZ)
end

function ViewCull._step()
	step(os.clock())
end

return ViewCull
