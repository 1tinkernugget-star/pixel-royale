-- Server bootstrap for PixelRoyale. Contract: ARCHITECTURE.md section 11.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage:WaitForChild("PixelRoyale"):WaitForChild("Net"))
Net.Setup() -- must run before any service touches a remote

local servicesFolder = script.Parent:WaitForChild("Services")

-- 1. Require every service module (each load is pcall-protected).
local registry = {}
local modules = {}
for _, child in ipairs(servicesFolder:GetChildren()) do
	if child:IsA("ModuleScript") then
		local ok, mod = pcall(require, child)
		if not ok then
			warn("[PixelRoyale] failed to require service " .. child.Name .. ": " .. tostring(mod))
		elseif type(mod) ~= "table" then
			warn("[PixelRoyale] service " .. child.Name .. " did not return a table")
		else
			mod.Name = mod.Name or child.Name
			registry[mod.Name] = mod
			table.insert(modules, mod)
		end
	end
end

-- 2. Sort by Priority (lower first, default 100), then Init each.
table.sort(modules, function(a, b)
	local pa, pb = a.Priority or 100, b.Priority or 100
	if pa ~= pb then
		return pa < pb
	end
	return a.Name < b.Name
end)

for _, mod in ipairs(modules) do
	if type(mod.Init) == "function" then
		local ok, err = pcall(mod.Init, mod, registry)
		if not ok then
			warn("[PixelRoyale] Init failed for " .. mod.Name .. ": " .. tostring(err))
		end
	end
end

-- 3. Start each service on its own thread, in the same order.
for _, mod in ipairs(modules) do
	if type(mod.Start) == "function" then
		task.spawn(function()
			local ok, err = pcall(mod.Start, mod)
			if not ok then
				warn("[PixelRoyale] Start failed for " .. mod.Name .. ": " .. tostring(err))
			end
		end)
	end
end

print("[PixelRoyale] server ready (" .. #modules .. " services)")
