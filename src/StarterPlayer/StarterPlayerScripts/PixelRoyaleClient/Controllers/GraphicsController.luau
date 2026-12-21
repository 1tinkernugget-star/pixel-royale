-- GraphicsController (Priority 36, ARCHITECTURE section 73): the PixelArt setting for the Lighting post effects.
-- High = the place as it is. Medium = Bloom only (SunRays and DepthOfField off). Low = all three off.
-- The Enabled value each effect has in the place is remembered and restored; nothing else in Lighting is touched.
-- Client only, changed at run time on this client. Side effects only in Init/Start, so require is safe in Edit mode.
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GraphicsController = {
	Name = "GraphicsController",
	Priority = 36,
}

-- Effect name -> class in Lighting.
local CLASSES = {
	Bloom = "BloomEffect",
	SunRays = "SunRaysEffect",
	DepthOfField = "DepthOfFieldEffect",
}

-- Which effects may stay on at each PixelArt level (an effect is on only when the place has it on as well).
local KEEP = {
	High = { Bloom = true, SunRays = true, DepthOfField = true },
	Medium = { Bloom = true },
	Low = {},
}

function GraphicsController:Init(registry)
	self.Registry = registry
	local pr = ReplicatedStorage:WaitForChild("PixelRoyale", 10)
	self.SettingsState = require(pr:WaitForChild("SettingsState", 10))
	self.Effects = {} -- name -> { obj, enabled }: the place's own Enabled value
end

function GraphicsController:_apply(level)
	local keep = KEEP[level] or KEEP.High
	for name, rec in self.Effects do
		local on = keep[name] == true and rec.enabled
		if rec.obj.Enabled ~= on then
			rec.obj.Enabled = on
		end
	end
end

function GraphicsController:Start()
	for name, className in CLASSES do
		local obj = Lighting:FindFirstChildWhichIsA(className)
		if obj then
			self.Effects[name] = { obj = obj, enabled = obj.Enabled }
		end
	end
	self.StopObserve = self.SettingsState.Observe("PixelArt", function(level)
		self:_apply(level)
	end)
end

return GraphicsController
