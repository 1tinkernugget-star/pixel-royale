-- SpriteRenderer (client): shows SpriteForge buffers (ARCHITECTURE sections 5 and 79).
-- Image mode (EditableImage API on): one EditableImage per (set key, anim, frame), shared by every handle that shows it.
--   Each key counts its users; when more than IMAGE_LIMIT exist, unused ones are destroyed, oldest first.
-- Mosaic mode (Image API off): greedy rectangles. A handle keeps the frames it has shown under its root and only
--   switches Visible (moving a frame in and out of the tree costs about 1.7 ms, Visible almost nothing). Hidden frames
--   of all handles share one limit (HIDDEN_LIMIT rectangles, the longest hidden go first).
--   Moving, turning or resizing a parent lays out its hidden frames too: draw animated sprites on a fixed canvas.
--   Building a frame costs milliseconds, so a handle that already shows something waits for its turn (BUILD_BUDGET).
-- Requires no work at require time, so it is safe to load in Edit.
local AssetService = game:GetService("AssetService")
local RunService = game:GetService("RunService")

local SpriteRenderer = {}

local IMAGE_LIMIT = 600
local IMAGE_LOW = 540
local RECT_LIMIT = 200
local RECT_LOW = 170
local HIDDEN_LIMIT = 60000 -- rectangles in hidden mosaic frames, all handles together
local BUILD_BUDGET = 0.002 -- seconds per frame for the mosaic frames that wait for their turn (at least one is built)
local OFF_WARNING = "[SpriteRenderer] Image API is off for this experience: turn on Allow Mesh / Image APIs (Experience Settings > Security). Using the slow Frame mosaic until then."

local imageEntries = {} -- frameKey -> { key, image = EditableImage | false, users, tick }
local liveImages = 0
local tickCounter = 0
local warnedFallback = false
-- Set once the platform refuses the EditableImage API ("not accessible" / Security). No EditableImage is made after that.
local imageApiOff = false
local probeResult = nil

-- Small LRU: entries carry a tick; trimming removes the oldest down to `low`.
local function newCache(limit, low, onEvict)
	return { map = {}, count = 0, tick = 0, limit = limit, low = low, onEvict = onEvict }
end

local function cacheGet(c, key)
	local e = c.map[key]
	if e == nil then
		return nil
	end
	c.tick += 1
	e.tick = c.tick
	return e.value
end

local function cacheTrim(c)
	local list = {}
	for k, e in c.map do
		list[#list + 1] = { key = k, tick = e.tick }
	end
	table.sort(list, function(a, b)
		return a.tick < b.tick
	end)
	local i = 1
	while c.count > c.low do
		local k = list[i].key
		i += 1
		local e = c.map[k]
		c.map[k] = nil
		c.count -= 1
		if c.onEvict then
			c.onEvict(e.value)
		end
	end
end

local function cachePut(c, key, value)
	c.tick += 1
	if c.map[key] == nil then
		c.count += 1
	end
	c.map[key] = { value = value, tick = c.tick }
	if c.count > c.limit then
		cacheTrim(c)
	end
end

local rectCache = newCache(RECT_LIMIT, RECT_LOW)

local function frameKey(set, animName, frameIndex)
	return set.key .. "|" .. animName .. "|" .. tostring(frameIndex)
end

local function getBuffer(set, animName, frameIndex)
	local frames = set.anims[animName]
	if frames == nil then
		error("[SpriteRenderer] no anim '" .. tostring(animName) .. "' in " .. tostring(set.key), 3)
	end
	local buf = frames[frameIndex]
	if buf == nil then
		error("[SpriteRenderer] anim '" .. tostring(animName) .. "' has no frame " .. tostring(frameIndex), 3)
	end
	return buf
end

-- Greedy rectangles: at the next unvisited opaque pixel, extend right while the u32 is equal and unvisited, then
-- down while the whole row matches. Every opaque pixel is covered exactly once, by its own colour.
local function buildRects(buf, w, h)
	local visited = buffer.create(w * h)
	local rects = {}
	for y = 0, h - 1 do
		local x = 0
		while x < w do
			local i = y * w + x
			local step = 1
			if buffer.readu8(visited, i) == 0 then
				local px = buffer.readu32(buf, i * 4)
				local alpha = bit32.rshift(px, 24)
				if alpha ~= 0 then
					local rw = 1
					while x + rw < w and buffer.readu8(visited, i + rw) == 0 and buffer.readu32(buf, (i + rw) * 4) == px do
						rw += 1
					end
					local rh = 1
					while y + rh < h do
						local row = i + rh * w
						local same = true
						for k = 0, rw - 1 do
							if buffer.readu8(visited, row + k) ~= 0 or buffer.readu32(buf, (row + k) * 4) ~= px then
								same = false
								break
							end
						end
						if not same then
							break
						end
						rh += 1
					end
					for yy = 0, rh - 1 do
						local base = i + yy * w
						for k = 0, rw - 1 do
							buffer.writeu8(visited, base + k, 1)
						end
					end
					rects[#rects + 1] = {
						x = x,
						y = y,
						w = rw,
						h = rh,
						alpha = alpha,
						color = Color3.fromRGB(bit32.band(px, 255), bit32.band(bit32.rshift(px, 8), 255), bit32.band(bit32.rshift(px, 16), 255)),
					}
					step = rw
				end
			end
			x += step
		end
	end
	return rects
end
SpriteRenderer._rects = buildRects

local function getRects(set, animName, frameIndex)
	local key = frameKey(set, animName, frameIndex)
	local rects = cacheGet(rectCache, key)
	if rects == nil then
		rects = buildRects(getBuffer(set, animName, frameIndex), set.width, set.height)
		cachePut(rectCache, key, rects)
	end
	return rects
end

local pixelProto = nil -- the Frame every mosaic rectangle is cloned from

local function buildFrame(set, animName, frameIndex)
	local rects = getRects(set, animName, frameIndex)
	local w, h = set.width, set.height
	local frame = Instance.new("Frame")
	frame.Name = "Mosaic"
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Size = UDim2.fromScale(1, 1)
	if pixelProto == nil then
		pixelProto = Instance.new("Frame")
		pixelProto.BorderSizePixel = 0
	end
	for _, r in rects do
		local f = pixelProto:Clone()
		f.BackgroundColor3 = r.color
		if r.alpha < 255 then
			f.BackgroundTransparency = 1 - r.alpha / 255 -- soft (see-through) SkinArt pixels
		end
		f.Position = UDim2.fromScale(r.x / w, r.y / h)
		f.Size = UDim2.fromScale(r.w / w, r.h / h)
		f.Parent = frame
	end
	return frame, #rects + 1
end

-- Mosaic frames under the handles' roots: { key, frame, cost, owner, hidden, older, newer }. owner is the handle's own
-- table by key. The entries that are not on show form a linked list, longest hidden first: dropping the oldest one or
-- two at a time costs little, clearing thousands of rectangles at once was a visible hitch.
local oldest, newest = nil, nil
local hiddenCost = 0
local sources = {} -- frameKey -> a living entry of that key: cloning it is cheaper than building from rectangles

local function unlinkHidden(e)
	if not e.hidden then
		return
	end
	e.hidden = false
	hiddenCost -= e.cost
	if e.older then
		e.older.newer = e.newer
	else
		oldest = e.newer
	end
	if e.newer then
		e.newer.older = e.older
	else
		newest = e.older
	end
	e.older, e.newer = nil, nil
end

local function dropEntry(e)
	unlinkHidden(e)
	if e.owner[e.key] == e then
		e.owner[e.key] = nil
	end
	if sources[e.key] == e then
		sources[e.key] = nil
	end
	e.frame:Destroy()
end

local function hideEntry(e)
	e.frame.Visible = false
	e.hidden = true
	e.older, e.newer = newest, nil
	if newest then
		newest.newer = e
	else
		oldest = e
	end
	newest = e
	hiddenCost += e.cost
	while hiddenCost > HIDDEN_LIMIT and oldest ~= nil do
		dropEntry(oldest)
	end
end

local function newFrameEntry(key, set, animName, frameIndex, owner, root)
	local src = sources[key]
	local frame, cost
	if src and src.frame.Parent ~= nil then -- a frame that was destroyed with its GUI has no parent and no pixels
		frame, cost = src.frame:Clone(), src.cost
		frame.Visible = true
	else
		frame, cost = buildFrame(set, animName, frameIndex)
	end
	frame.Parent = root
	local e = { key = key, frame = frame, cost = cost, owner = owner, hidden = false, older = nil, newer = nil }
	owner[key] = e
	if src == nil or src.frame.Parent == nil then
		sources[key] = e
	end
	return e
end

-- Handles that wait for a new mosaic frame, one job each (returns true when it built something). First come, first
-- served, by one Heartbeat connection that only lives while there is work.
local waiting = {}
local waitingHead, waitingTail = 1, 0
local waitingConn = nil

local function buildWaiting()
	local t0 = os.clock()
	while waitingHead <= waitingTail do
		local job = waiting[waitingHead]
		waiting[waitingHead] = nil
		waitingHead += 1
		if job() and os.clock() - t0 > BUILD_BUDGET then
			return
		end
	end
	waitingHead, waitingTail = 1, 0
	waitingConn:Disconnect()
	waitingConn = nil
end

local function enqueueBuild(job)
	waitingTail += 1
	waiting[waitingTail] = job
	if waitingConn == nil then
		waitingConn = RunService.Heartbeat:Connect(buildWaiting)
	end
end

local function probeImageApi()
	local ok, result = pcall(function()
		return AssetService:CreateEditableImage({ Size = Vector2.new(1, 1) })
	end)
	if ok then
		if result then
			result:Destroy()
		end
		return true -- a nil result is a budget problem: keys fall back one by one
	end
	local lower = string.lower(tostring(result))
	if string.find(lower, "not accessible", 1, true) or string.find(lower, "security", 1, true) then
		imageApiOff = true
		warn(OFF_WARNING)
		return false
	end
	return true
end

-- True when handles should use EditableImages. Probed once.
function SpriteRenderer.UsesImages()
	if imageApiOff then
		return false
	end
	if probeResult == nil then
		probeResult = probeImageApi()
	end
	return probeResult and not imageApiOff
end

local function newEntry(key, set, animName, frameIndex)
	local e = { key = key, image = false, users = 0, tick = 0 }
	if imageApiOff then
		return e
	end
	local buf = getBuffer(set, animName, frameIndex)
	local size = Vector2.new(set.width, set.height)
	local ok, result = pcall(function()
		local image = AssetService:CreateEditableImage({ Size = size })
		if image == nil then
			error("EditableImage budget exhausted", 0)
		end
		local wrote, err = pcall(function()
			image:WritePixelsBuffer(Vector2.zero, size, buf)
		end)
		if not wrote then
			image:Destroy()
			error(err, 0)
		end
		return image
	end)
	if ok then
		e.image = result
		liveImages += 1
		return e
	end
	local reason = tostring(result)
	local lower = string.lower(reason)
	if string.find(lower, "not accessible", 1, true) or string.find(lower, "security", 1, true) then
		imageApiOff = true
		warn(OFF_WARNING)
	elseif not warnedFallback then
		warnedFallback = true
		warn("[SpriteRenderer] EditableImage unavailable, using Frame mosaic: " .. reason)
	end
	return e -- this key only: it stays on the mosaic
end

local function sweepImages()
	local cand = {}
	for _, e in imageEntries do
		if e.image and e.users == 0 then
			cand[#cand + 1] = e
		end
	end
	table.sort(cand, function(a, b)
		return a.tick < b.tick
	end)
	for _, e in cand do
		if liveImages <= IMAGE_LOW then
			break
		end
		imageEntries[e.key] = nil
		e.image:Destroy()
		e.image = false
		liveImages -= 1
	end
end

-- Takes one user of the key. Returns the shared EditableImage, or nil (mosaic for this key).
local function acquireImage(key, set, animName, frameIndex)
	local e = imageEntries[key]
	if e == nil then
		e = newEntry(key, set, animName, frameIndex)
		imageEntries[key] = e
		e.users = 1 -- in use before the sweep, so it cannot sweep itself
		if liveImages > IMAGE_LIMIT then
			sweepImages() -- only when an image was added: a frame change of a known image never pays for it
		end
	else
		e.users += 1
	end
	tickCounter += 1
	e.tick = tickCounter
	return e.image or nil
end

local function releaseImage(key)
	local e = imageEntries[key]
	if e and e.users > 0 then
		e.users -= 1
	end
end

function SpriteRenderer.Stats()
	local free = 0
	for _, e in imageEntries do
		if e.image and e.users == 0 then
			free += 1
		end
	end
	return {
		images = liveImages,
		imagesFree = free,
		rects = rectCache.count,
		hidden = hiddenCost, -- rectangles in hidden mosaic frames
		waiting = waitingTail - waitingHead + 1, -- mosaic frames waiting for their turn
		mode = if SpriteRenderer.UsesImages() then "image" else "mosaic",
	}
end

function SpriteRenderer.Mount(parent, set, animName, frameIndex)
	frameIndex = frameIndex or 1

	local root = Instance.new("Frame")
	root.Name = "PR_Sprite"
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.Size = UDim2.fromScale(1, 1)
	root.Parent = parent

	local label = nil     -- ImageLabel (image mode)
	local entries = {}    -- frameKey -> mosaic entry under this root
	local active = nil    -- the mosaic entry on show
	local queued = false  -- waiting for a build turn
	local imageKey = nil  -- key this handle holds in the image cache
	local curAnim, curFrame = nil, nil
	local destroyed = false

	local handle = {}

	local function hideActive()
		if active then
			local e = active
			active = nil
			hideEntry(e)
		end
	end

	local function showImage(img)
		hideActive()
		if label == nil then
			label = Instance.new("ImageLabel")
			label.Name = "Image"
			label.BackgroundTransparency = 1
			label.BorderSizePixel = 0
			label.Size = UDim2.fromScale(1, 1)
			label.ResampleMode = Enum.ResamplerMode.Pixelated
			label.Parent = root
		end
		label.Visible = true
		label.ImageContent = Content.fromObject(img)
	end

	local function putOnShow(e)
		unlinkHidden(e)
		e.frame.Visible = true -- new one on, then the old one off
		hideActive()
		active = e
	end

	-- Builds the frame this handle wants NOW (it may have changed while the handle was waiting).
	local function buildWanted()
		queued = false
		if destroyed or curAnim == nil or root.Parent == nil then
			return false
		end
		local key = frameKey(set, curAnim, curFrame)
		if active == nil or active.key == key or entries[key] then
			return false -- shown another way meanwhile (image mode, or a known frame)
		end
		putOnShow(newFrameEntry(key, set, curAnim, curFrame, entries, root))
		return true
	end

	local function showMosaic(key, animName, frameIndex)
		if label then
			label.Visible = false
		end
		if active and active.key == key then
			return
		end
		local e = entries[key]
		if e then
			putOnShow(e)
		elseif active == nil then
			putOnShow(newFrameEntry(key, set, animName, frameIndex, entries, root))
		elseif not queued then
			queued = true
			enqueueBuild(buildWanted) -- the old frame stays on show until then
		end
	end

	function handle:SetFrame(newAnim, newFrame)
		if destroyed then
			return
		end
		if newAnim == curAnim and newFrame == curFrame then
			return
		end
		local key = frameKey(set, newAnim, newFrame)
		local img = nil
		local holds = nil
		if SpriteRenderer.UsesImages() then
			img = acquireImage(key, set, newAnim, newFrame)
			holds = key
		end
		if imageKey then
			releaseImage(imageKey)
		end
		imageKey = holds
		curAnim, curFrame = newAnim, newFrame
		if img then
			showImage(img)
		else
			showMosaic(key, newAnim, newFrame)
		end
	end

	function handle:Destroy()
		if destroyed then
			return
		end
		destroyed = true
		if imageKey then
			releaseImage(imageKey)
			imageKey = nil
		end
		active = nil
		local all = {}
		for _, e in entries do
			all[#all + 1] = e
		end
		for _, e in all do
			dropEntry(e)
		end
		root:Destroy()
	end

	handle.Root = root
	handle:SetFrame(animName, frameIndex)
	return handle
end

-- Every frame of one anim mounted at once (one stacked label per frame); SetFrame only changes which label is
-- opaque. Swapping ImageContent on a single label (Mount + SetFrame) draws it blank for a rendered frame, which
-- shows as flicker on looping animations; toggling transparency between loaded labels does not.
-- SetFrame accepts (index) or (animName, index), like a Mount handle.
-- Mosaic mode: one Mount handle that switches clones; SetShown toggles its Root.
function SpriteRenderer.MountFrames(parent, set, animName)
	local list = set.anims[animName]
	if list == nil then
		error("[SpriteRenderer] no anim '" .. tostring(animName) .. "' in " .. tostring(set.key), 2)
	end
	local count = #list
	local current = 1
	local shown = true
	local destroyed = false
	local stack = { Count = count }

	if not SpriteRenderer.UsesImages() then
		local handle = SpriteRenderer.Mount(parent, set, animName, 1)
		function stack:SetFrame(a, b)
			local i = if type(a) == "number" then a else b
			if destroyed or type(i) ~= "number" or i == current or i < 1 or i > count then
				return
			end
			current = i
			handle:SetFrame(animName, i)
		end
		function stack:SetShown(on)
			on = on and true or false
			if destroyed or on == shown then
				return
			end
			shown = on
			handle.Root.Visible = on
		end
		function stack:Destroy()
			if destroyed then
				return
			end
			destroyed = true
			handle:Destroy()
		end
		return stack
	end

	local handles = table.create(count)
	local function show(i, on)
		local root = handles[i].Root
		local img = root:FindFirstChild("Image")
		if img and img.Visible then
			img.ImageTransparency = if on then 0 else 1
		else
			root.Visible = on
		end
	end
	for i = 1, count do
		handles[i] = SpriteRenderer.Mount(parent, set, animName, i)
	end
	for i = 2, count do
		show(i, false)
	end
	function stack:SetFrame(a, b)
		local i = if type(a) == "number" then a else b
		if destroyed or type(i) ~= "number" or i == current or handles[i] == nil then
			return
		end
		if shown then
			show(i, true) -- the new frame goes opaque in the same step the old one hides: never a frame with neither
			show(current, false)
		end
		current = i
	end
	-- Hides or shows the whole stack (its current frame). SpriteAnimator's preload mode keeps one stack per anim
	-- and switches anims with this, so no label ever changes its image.
	function stack:SetShown(on)
		on = on and true or false
		if destroyed or on == shown then
			return
		end
		shown = on
		show(current, on)
	end
	function stack:Destroy()
		if destroyed then
			return
		end
		destroyed = true
		for _, h in handles do
			h:Destroy()
		end
	end
	return stack
end

return SpriteRenderer
