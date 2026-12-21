-- Collects cleanup work and runs it all at once.
-- Add(thing): Instance -> Destroy, RBXScriptConnection -> Disconnect, function -> call,
-- thread -> task.cancel, table with Destroy/Disconnect -> call it. Returns the thing.
-- Clean() / Destroy() run everything in reverse order; each item is pcall-protected.
local Trove = {}
Trove.__index = Trove

function Trove.new()
	return setmetatable({ _objects = {} }, Trove)
end

function Trove:Add(thing)
	table.insert(self._objects, thing)
	return thing
end

local function cleanOne(thing)
	local t = typeof(thing)
	if t == "Instance" then
		thing:Destroy()
	elseif t == "RBXScriptConnection" then
		thing:Disconnect()
	elseif t == "function" then
		thing()
	elseif t == "thread" then
		task.cancel(thing)
	elseif t == "table" then
		if typeof(thing.Destroy) == "function" then
			thing:Destroy()
		elseif typeof(thing.Disconnect) == "function" then
			thing:Disconnect()
		end
	end
end

function Trove:Clean()
	local objects = self._objects
	self._objects = {}
	for i = #objects, 1, -1 do
		local ok, err = pcall(cleanOne, objects[i])
		if not ok then
			warn("[PixelRoyale] Trove cleanup failed: " .. tostring(err))
		end
	end
end

function Trove:Destroy()
	self:Clean()
end

return Trove
