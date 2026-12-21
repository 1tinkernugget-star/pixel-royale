-- SpriteRenderer (client): shows SpriteForge buffers (ARCHITECTURE section 5).
-- Primary path: one EditableImage per (set key, anim, frame), cached and shared by every label.
-- Fallback (EditableImage unavailable): run-merged Frames in a scale-sized container.
-- Requires no work at require time, so it is safe to load in Edit.
local AssetService = game:GetService("AssetService")

local SpriteRenderer = {}

local imageCache = {} -- frameKey -> EditableImage, or false when creation failed
local runCache = {}   -- frameKey -> list of { x, y, len, color } for the mosaic fallback
local warnedFallback = false
-- Set once the platform refuses the EditableImage API ("not accessible" / Security). Then CreateEditableImage is never
-- called again this session and every frame goes straight to the mosaic.
local imageApiOff = false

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

-- Returns a shared EditableImage, or nil if the platform refuses (then the mosaic is used).
local function getEditableImage(set, animName, frameIndex)
	local key = frameKey(set, animName, frameIndex)
	local cached = imageCache[key]
	if cached ~= nil then
		return cached or nil
	end
	if imageApiOff then
		return nil
	end
	local buf = getBuffer(set, animName, frameIndex)
	local size = Vector2.new(set.width, set.height)
	local ok, result = pcall(function()
		local image = AssetService:CreateEditableImage({ Size = size })
		if image == nil then
			error("EditableImage budget exhausted")
		end
		image:WritePixelsBuffer(Vector2.zero, size, buf)
		return image
	end)
	if ok then
		imageCache[key] = result
		return result
	end
	imageCache[key] = false
	local reason = tostring(result)
	local lower = string.lower(reason)
	if string.find(lower, "not accessible", 1, true) or string.find(lower, "security", 1, true) then
		imageApiOff = true
		warn("[SpriteRenderer] Image API is off for this experience: turn on Allow Mesh / Image APIs (Experience Settings > Security). Using the slow Frame mosaic until then.")
	elseif not warnedFallback then
		warnedFallback = true
		warn("[SpriteRenderer] EditableImage unavailable, using Frame mosaic: " .. reason)
	end
	return nil
end

-- Run-merged horizontal spans of opaque pixels.
local function getRuns(set, animName, frameIndex)
	local key = frameKey(set, animName, frameIndex)
	local cached = runCache[key]
	if cached then
		return cached
	end
	local buf = getBuffer(set, animName, frameIndex)
	local w, h = set.width, set.height
	local runs = {}
	for y = 0, h - 1 do
		local x = 0
		while x < w do
			local px = buffer.readu32(buf, (y * w + x) * 4)
			if bit32.rshift(px, 24) == 0 then
				x += 1
			else
				local len = 1
				while x + len < w and buffer.readu32(buf, (y * w + x + len) * 4) == px do
					len += 1
				end
				runs[#runs + 1] = {
					x = x,
					y = y,
					len = len,
					alpha = bit32.rshift(px, 24),
					color = Color3.fromRGB(bit32.band(px, 255), bit32.band(bit32.rshift(px, 8), 255), bit32.band(bit32.rshift(px, 16), 255)),
				}
				x += len
			end
		end
	end
	runCache[key] = runs
	return runs
end

function SpriteRenderer.Mount(parent, set, animName, frameIndex)
	frameIndex = frameIndex or 1

	local root = Instance.new("Frame")
	root.Name = "PR_Sprite"
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.Size = UDim2.fromScale(1, 1)
	root.Parent = parent

	local label = nil   -- ImageLabel when EditableImage works
	local mosaic = nil  -- Frame holding run Frames when it does not
	local curAnim, curFrame = nil, nil
	local destroyed = false

	local handle = {}

	local function showImage(img)
		if mosaic then
			mosaic:Destroy()
			mosaic = nil
		end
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

	local function showMosaic(set, runs)
		if label then
			label.Visible = false
		end
		if mosaic == nil then
			mosaic = Instance.new("Frame")
			mosaic.Name = "Mosaic"
			mosaic.BackgroundTransparency = 1
			mosaic.BorderSizePixel = 0
			mosaic.Size = UDim2.fromScale(1, 1)
			mosaic.Parent = root
		else
			mosaic:ClearAllChildren()
		end
		local w, h = set.width, set.height
		for _, run in runs do
			local f = Instance.new("Frame")
			f.BorderSizePixel = 0
			f.BackgroundColor3 = run.color
			f.BackgroundTransparency = 1 - (run.alpha or 255) / 255 -- soft (see-through) SkinArt pixels
			f.Position = UDim2.fromScale(run.x / w, run.y / h)
			f.Size = UDim2.fromScale(run.len / w, 1 / h)
			f.Parent = mosaic
		end
	end

	function handle:SetFrame(newAnim, newFrame)
		if destroyed then
			return
		end
		if newAnim == curAnim and newFrame == curFrame then
			return
		end
		curAnim, curFrame = newAnim, newFrame
		local img = getEditableImage(set, newAnim, newFrame)
		if img then
			showImage(img)
		else
			showMosaic(set, getRuns(set, newAnim, newFrame))
		end
	end

	function handle:Destroy()
		if destroyed then
			return
		end
		destroyed = true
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
function SpriteRenderer.MountFrames(parent, set, animName)
	local list = set.anims[animName]
	if list == nil then
		error("[SpriteRenderer] no anim '" .. tostring(animName) .. "' in " .. tostring(set.key), 2)
	end
	local handles = table.create(#list)
	local function show(i, on)
		local root = handles[i].Root
		local img = root:FindFirstChild("Image")
		if img and img.Visible then
			img.ImageTransparency = if on then 0 else 1
		else
			root.Visible = on
		end
	end
	for i = 1, #list do
		handles[i] = SpriteRenderer.Mount(parent, set, animName, i)
	end
	for i = 2, #list do
		show(i, false)
	end
	local current = 1
	local shown = true
	local destroyed = false
	local stack = { Count = #list }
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
