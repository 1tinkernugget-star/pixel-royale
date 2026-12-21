-- PixelFx (client, ARCHITECTURE section 44): pixel particle effects for cosmetics.
--   PixelFx.Play(parent: GuiObject, spec, opts) -> handle            (screen effect inside a GuiObject)
--   PixelFx.PlayWorld(position: Vector3, spec, opts) -> handle       (BillboardGui in workspace.PR_ClientFX)
--   PixelFx.PlayEmote(target, emoteKey, opts) -> handle              (sprite moves and flips, plus props)
--   handle:Stop(), handle.Finished:Connect(function(reason) ... end) with reason "finished" | "stopped" | "lost".
-- Specs come from Sprites.CosmeticArt (ElimEffects, VictoryEffects, Emotes). Rules: updates step at 30 Hz, positions
-- and sizes snap to whole effect pixels (no sub-pixel drift), particle frames are pooled, one shared Heartbeat
-- connection serves every effect, at most 40 particles per effect and 160 in total, and everything is cleaned up on
-- Stop, on finish and when the host is removed. Requires nothing at require time that touches the local player.
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local PR = ReplicatedStorage.PixelRoyale
local Signal = require(PR.Util.Signal)
local CosmeticArt = require(PR.Sprites.CosmeticArt)
local SpriteRenderer = require(PR.Sprites.SpriteRenderer)
local GameConfig = require(PR.Config.GameConfig)
local SettingsState = require(PR.SettingsState)

local PixelFx = {}

local STEP = 1 / 30
local MAX_PER_EFFECT = 40
local MAX_LIVE = 160
local POOL_MAX = 96
local DEFAULT_PIXEL = 3
local DEFAULT_EXTENT = 40
local DEFAULT_RING = 20
local FOLDER_NAME = "PR_ClientFX"

local rng = Random.new()
local Handle = {}
Handle.__index = Handle

local active = {}      -- effect records being stepped
local pool = {}        -- free particle frames
local liveCount = 0    -- live particles across all effects
local connection = nil -- the one shared Heartbeat connection
local accumulator = 0
local fxFolder = nil

local function range(r)
	return r[1] + (r[2] - r[1]) * rng:NextNumber()
end

local function pick(list)
	return list[rng:NextInteger(1, #list)]
end

local function acquireFrame()
	local f
	local n = #pool
	if n > 0 then
		f = pool[n]
		pool[n] = nil
	else
		f = Instance.new("Frame")
		f.Name = "PR_Particle"
		f.BorderSizePixel = 0
	end
	f.BackgroundTransparency = 0
	f.Visible = true
	return f
end

-- Returns a frame to the pool (its sprite handle, if any, is destroyed first).
local function releaseFrame(f, handle)
	if handle then
		handle:Destroy()
	end
	-- A frame whose effect container was destroyed went with it (Parent nil and locked): never pool it, or the next
	-- effect that reuses it fails with "The Parent property of PR_Particle is locked".
	if f.Parent == nil then
		return
	end
	f.Parent = nil
	if #pool < POOL_MAX then
		pool[#pool + 1] = f
	else
		f:Destroy()
	end
end

local function releaseParticle(p)
	releaseFrame(p.frame, p.handle)
	p.frame = nil
	p.handle = nil
	liveCount -= 1
end

-- Layouts: effect coordinates are effect pixels with the origin at the centre, y down.
-- Each layout gives toPos(tlx, tly) and toSize(w, h) for a top-left pixel, and refresh() before every step.
local function screenLayout(e, container, pxFn, origin)
	e.container = container
	e.refresh = function()
		local abs = container.AbsoluteSize
		local px = pxFn()
		if px <= 0 then
			px = DEFAULT_PIXEL
		end
		e.px = px
		e.ox = math.round(origin.X.Scale * abs.X + origin.X.Offset)
		e.oy = math.round(origin.Y.Scale * abs.Y + origin.Y.Offset)
		e.W = abs.X / px
		e.H = abs.Y / px
	end
	e.toPos = function(tlx, tly)
		return UDim2.fromOffset(e.ox + tlx * e.px, e.oy + tly * e.px)
	end
	e.toSize = function(w, h)
		return UDim2.fromOffset(w * e.px, h * e.px)
	end
end

local function worldLayout(e, container, pixelStuds, extent)
	e.container = container
	e.px = pixelStuds
	e.W = extent
	e.H = extent
	e.refresh = function() end
	e.toPos = function(tlx, tly)
		return UDim2.fromScale((tlx + e.W / 2) / e.W, (tly + e.H / 2) / e.H)
	end
	e.toSize = function(w, h)
		return UDim2.fromScale(w / e.W, h / e.H)
	end
end

local function newEffect(spec, loop)
	local bursts = table.clone(spec.bursts or {})
	table.sort(bursts, function(a, b)
		return a.t < b.t
	end)
	return {
		spec = spec,
		loop = loop,
		duration = math.max(spec.duration or 1, STEP),
		t = 0,
		bursts = bursts,
		nextBurst = 1,
		ring = spec.ring or DEFAULT_RING,
		particles = {},
		props = {},
		finishing = false,
		done = false,
		flashOff = SettingsState.Get("ReducedFlashing") == true, -- read when the effect starts
	}
end

-- Spawns one burst. Sprite shapes draw at their natural size; squares use the sampled size.
local function spawnBurst(e, b)
	local shape = b.shape or "square"
	local from = b.from or "center"
	local colors = b.colors or { Color3.new(1, 1, 1) }
	local halfW, halfH = e.W / 2, e.H / 2
	-- Particles setting: 0 spawns nothing, the effect still runs its course and fires Finished.
	for _ = 1, SettingsState.ParticleCount(b.count or 0) do
		if #e.particles >= MAX_PER_EFFECT or liveCount >= MAX_LIVE then
			break
		end
		local speed = range(b.speed or { 0, 0 })
		local x, y, vx, vy
		if from == "ring" then
			local rad = math.rad(rng:NextNumber(0, 360))
			local sx, sy = math.sin(rad), -math.cos(rad)
			x, y = sx * e.ring, sy * e.ring
			local dir = if b.inward then -1 else 1
			vx, vy = sx * speed * dir, sy * speed * dir
		else
			if from == "top" then
				x, y = rng:NextNumber(-halfW, halfW), -halfH
			elseif from == "left" then
				x, y = -halfW, rng:NextNumber(-halfH, halfH)
			else
				x, y = 0, 0
			end
			local rad = math.rad(range(b.angle or { 0, 360 }))
			vx, vy = math.sin(rad) * speed, -math.cos(rad) * speed
		end
		local color = pick(colors)
		local w, h, handle, spriteSet
		if shape == "square" then
			local s = math.max(1, math.round(range(b.size or { 1, 1 })))
			w, h = s, s
		else
			spriteSet = CosmeticArt.BuildShape(shape, color)
			w, h = spriteSet.width, spriteSet.height
		end
		local f = acquireFrame()
		f.BackgroundColor3 = color
		if spriteSet then
			f.BackgroundTransparency = 1
			handle = SpriteRenderer.Mount(f, spriteSet, "default", 1)
		end
		liveCount += 1
		local p = {
			frame = f,
			handle = handle,
			x = x,
			y = y,
			vx = vx,
			vy = vy,
			g = b.gravity or 0,
			age = 0,
			life = range(b.life or { 0.5, 0.8 }),
			w = w,
			h = h,
		}
		e.toSize(w, h)
		f.Size = e.toSize(w, h)
		f.Parent = e.container
		e.particles[#e.particles + 1] = p
	end
end

local function renderParticle(e, p)
	local f = p.frame
	f.Position = e.toPos(math.round(p.x - p.w / 2), math.round(p.y - p.h / 2))
	f.Size = e.toSize(p.w, p.h)
	if p.handle == nil then
		-- Squares fade in one stepped jump over the last 30 % of their life.
		f.BackgroundTransparency = if p.age > p.life * 0.7 then 0.45 else 0
	end
end

local function stateAt(list, t)
	local s = list[1]
	for i = 2, #list do
		if list[i].t <= t then
			s = list[i]
		else
			break
		end
	end
	return s
end

-- Ends an effect once: releases every frame, restores what it changed, fires Finished. Safe to call twice.
local function finishEffect(e, reason)
	if e.done then
		return
	end
	e.done = true
	for _, p in e.particles do
		releaseParticle(p)
	end
	table.clear(e.particles)
	for _, pr in e.props do
		releaseFrame(pr.frame, pr.handle)
	end
	table.clear(e.props)
	if e.flashFrame then
		releaseFrame(e.flashFrame, nil)
		e.flashFrame = nil
	end
	if e.onFinish then
		e.onFinish(reason)
	end
	local handle = e.handle
	if handle then
		handle.Finished:Fire(reason)
		handle.Finished:DestroyAll()
	end
end

local function stepEffect(e)
	if e.container == nil or not e.container:IsDescendantOf(game) then
		finishEffect(e, "lost")
		return
	end
	e.refresh()
	e.t += STEP
	local spec = e.spec
	if e.t >= e.duration then
		if e.loop then
			e.t -= e.duration
			e.nextBurst = 1
		else
			e.finishing = true
		end
	end

	if not e.finishing then
		while e.nextBurst <= #e.bursts and e.bursts[e.nextBurst].t <= e.t do
			spawnBurst(e, e.bursts[e.nextBurst])
			e.nextBurst += 1
		end
	end

	-- Particles: integrate, age out, draw at the stepped position.
	local parts = e.particles
	local i = 1
	while i <= #parts do
		local p = parts[i]
		p.age += STEP
		if p.age >= p.life then
			releaseParticle(p)
			table.remove(parts, i)
		else
			p.vy += p.g * STEP
			p.x += p.vx * STEP
			p.y += p.vy * STEP
			renderParticle(e, p)
			i += 1
		end
	end

	-- Flash: one square of colour for a short window.
	local fl = spec.flash
	if fl and not e.flashOff then
		if e.t >= fl.t and e.t < fl.t + fl.life then
			if e.flashFrame == nil then
				local f = acquireFrame()
				f.BackgroundColor3 = fl.color
				f.Parent = e.container
				e.flashFrame = f
			end
			local s = fl.size
			e.flashFrame.Position = e.toPos(math.round(-s / 2), math.round(-s / 2))
			e.flashFrame.Size = e.toSize(s, s)
		elseif e.flashFrame then
			releaseFrame(e.flashFrame, nil)
			e.flashFrame = nil
		end
	end

	-- Emote: the sprite steps its height and flip; the props (hand, bubble) sway around it.
	local em = e.emote
	if em then
		local st = stateAt(em.steps, e.t)
		if st then
			local off = -math.round(st.dy * e.px)
			if em.lastOff ~= off then
				em.lastOff = off
				em.target.frame.Position = em.basePos + UDim2.fromOffset(0, off)
			end
			if st.flip ~= em.flip then
				em.flip = st.flip
				em.target.setFlip(st.flip)
			end
		end
	end
	if spec.props then
		for idx, pd in spec.props do
			local rec = e.props[idx]
			if e.t >= pd.t0 and e.t < pd.t1 then
				if rec == nil then
					local set = CosmeticArt.BuildShape(pd.shape, pd.color)
					local f = acquireFrame()
					f.BackgroundTransparency = 1
					f.Parent = e.container
					rec = { frame = f, handle = SpriteRenderer.Mount(f, set, "default", 1), set = set }
					e.props[idx] = rec
				end
				local phase = (e.t - pd.t0) / (pd.period or 1)
				local x = pd.dx + (pd.sway or 0) * math.sin(2 * math.pi * phase)
				local w, h = rec.set.width, rec.set.height
				rec.frame.Position = e.toPos(math.round(x - w / 2), math.round(pd.dy - h / 2))
				rec.frame.Size = e.toSize(w, h)
			elseif rec then
				releaseFrame(rec.frame, rec.handle)
				e.props[idx] = nil
			end
		end
	end

	if e.finishing and #e.particles == 0 and next(e.props) == nil and e.flashFrame == nil then
		finishEffect(e, "finished")
	end
end

local function prune()
	local j = 0
	for i = 1, #active do
		local e = active[i]
		if not e.done then
			j += 1
			active[j] = e
		end
	end
	for i = #active, j + 1, -1 do
		active[i] = nil
	end
end

local function onHeartbeat(dt)
	accumulator = math.min(accumulator + dt, 0.25)
	while accumulator >= STEP do
		accumulator -= STEP
		for i = 1, #active do
			local e = active[i]
			if not e.done then
				stepEffect(e)
			end
		end
		prune()
	end
	if #active == 0 and connection then
		connection:Disconnect()
		connection = nil
		accumulator = 0
	end
end

local function startEffect(e)
	local handle = setmetatable({ Finished = Signal.new(), _effect = e }, Handle)
	e.handle = handle
	table.insert(active, e)
	if connection == nil then
		connection = RunService.Heartbeat:Connect(onHeartbeat)
	end
	return handle
end

function Handle:Stop()
	local e = self._effect
	if e then
		finishEffect(e, "stopped")
	end
end

local function getFolder()
	if fxFolder == nil or fxFolder.Parent == nil then
		local folder = Workspace:FindFirstChild(FOLDER_NAME)
		if folder == nil then
			folder = Instance.new("Folder")
			folder.Name = FOLDER_NAME
			folder.Parent = Workspace
		end
		fxFolder = folder
	end
	return fxFolder
end

-- Screen effect inside a GuiObject. opts: pixel (screen px per effect px, default 3), loop, origin (UDim2, default
-- centre), zIndex.
function PixelFx.Play(parent: GuiObject, spec, opts)
	assert(typeof(parent) == "Instance" and parent:IsA("GuiObject"), "[PixelFx] Play needs a GuiObject parent")
	assert(type(spec) == "table", "[PixelFx] Play needs a spec")
	opts = opts or {}
	local container = Instance.new("Frame")
	container.Name = "PR_PixelFx"
	container.BackgroundTransparency = 1
	container.BorderSizePixel = 0
	container.Size = UDim2.fromScale(1, 1)
	container.ZIndex = opts.zIndex or (parent.ZIndex + 1)
	container.Parent = parent
	local px = opts.pixel or DEFAULT_PIXEL
	local e = newEffect(spec, opts.loop == true)
	screenLayout(e, container, function()
		return px
	end, opts.origin or UDim2.fromScale(0.5, 0.5))
	e.onFinish = function()
		container:Destroy()
	end
	return startEffect(e)
end

-- Client-only effect at a world position: a BillboardGui on an invisible anchor in workspace.PR_ClientFX.
-- One effect pixel = GameConfig.PixelSize studs. opts: loop, maxDistance.
function PixelFx.PlayWorld(position: Vector3, spec, opts)
	assert(type(spec) == "table", "[PixelFx] PlayWorld needs a spec")
	opts = opts or {}
	local ps = GameConfig.PixelSize or 0.2
	local extent = spec.extent or DEFAULT_EXTENT
	local anchor = Instance.new("Part")
	anchor.Name = "PR_FxAnchor"
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.CastShadow = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	anchor.Position = position
	anchor.Parent = getFolder()
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "PR_FxBillboard"
	billboard.Adornee = anchor
	billboard.Size = UDim2.fromScale(extent * ps, extent * ps)
	billboard.LightInfluence = 0
	billboard.AlwaysOnTop = false
	billboard.MaxDistance = opts.maxDistance or 300
	billboard.Parent = anchor
	local e = newEffect(spec, opts.loop == true)
	worldLayout(e, billboard, ps, extent)
	e.onFinish = function()
		anchor:Destroy()
	end
	return startEffect(e)
end

-- Emote on a sprite. target = { frame = sprite GuiObject, heightPx = 32, setFlip = function(bool), getFlip = optional
-- function(): bool, particleParent = optional GuiObject }. The sprite's Position and flip are restored on Stop/finish.
-- opts: loop. Unknown emote keys return a handle that finishes at once.
function PixelFx.PlayEmote(target, emoteKey, opts)
	opts = opts or {}
	local frame = type(target) == "table" and target.frame or nil
	local spec = CosmeticArt.Emotes[emoteKey]
	if spec == nil or typeof(frame) ~= "Instance" or not frame:IsA("GuiObject") then
		warn("[PixelFx] PlayEmote: unknown emote or no sprite frame: " .. tostring(emoteKey))
		return setmetatable({ Finished = Signal.new(), _effect = nil }, Handle)
	end
	local heightPx = target.heightPx or 32
	local container = Instance.new("Frame")
	container.Name = "PR_EmoteFx"
	container.BackgroundTransparency = 1
	container.BorderSizePixel = 0
	container.Size = UDim2.fromScale(1, 1)
	container.Parent = target.particleParent or frame
	local e = newEffect(spec, opts.loop == true)
	screenLayout(e, container, function()
		return frame.AbsoluteSize.Y / heightPx
	end, UDim2.fromScale(0.5, 0.5))
	local startFlip = target.getFlip ~= nil and target.getFlip() == true
	e.emote = {
		target = target,
		steps = spec.steps or {},
		basePos = frame.Position,
		flip = startFlip,
		startFlip = startFlip,
		lastOff = 0,
	}
	e.onFinish = function()
		frame.Position = e.emote.basePos
		if e.emote.flip ~= e.emote.startFlip and target.setFlip then
			target.setFlip(e.emote.startFlip)
		end
		container:Destroy()
	end
	return startEffect(e)
end

return PixelFx