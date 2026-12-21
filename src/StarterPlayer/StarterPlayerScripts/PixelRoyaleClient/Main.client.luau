-- Client bootstrap for PixelRoyale. Contract: ARCHITECTURE.md section 11.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")

-- Hide default CoreGui pieces (keep Chat). Retry: SetCoreGuiEnabled errors until StarterGui is ready.
task.spawn(function()
	local coreTypes = {
		Enum.CoreGuiType.Health,
		Enum.CoreGuiType.Backpack,
		Enum.CoreGuiType.PlayerList,
		Enum.CoreGuiType.EmotesMenu,
	}
	for _ = 1, 30 do
		local ok = pcall(function()
			for _, coreType in ipairs(coreTypes) do
				StarterGui:SetCoreGuiEnabled(coreType, false)
			end
		end)
		if ok then
			return
		end
		task.wait(0.5)
	end
	warn("[PixelRoyale] could not disable default CoreGui after 30 tries")
end)

-- Studio only: the container of the test events (PR_DevClient). A ScreenGui with ResetOnSpawn off, because a plain
-- Folder in PlayerGui is thrown away every time the character spawns.
if game:GetService("RunService"):IsStudio() then
	local dev = Instance.new("ScreenGui")
	dev.Name = "PR_DevClient"
	dev.ResetOnSpawn = false
	dev.Enabled = false
	dev.Parent = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
end

local root = ReplicatedStorage:WaitForChild("PixelRoyale")
local remotes = root:WaitForChild("Remotes", 30)
if not remotes then
	warn("[PixelRoyale] Remotes folder did not appear; server bootstrap may have failed")
end

local controllersFolder = script.Parent:WaitForChild("Controllers")

-- 1. Require every controller module (each load is pcall-protected).
local registry = {}
local modules = {}
for _, child in ipairs(controllersFolder:GetChildren()) do
	if child:IsA("ModuleScript") then
		local ok, mod = pcall(require, child)
		if not ok then
			warn("[PixelRoyale] failed to require controller " .. child.Name .. ": " .. tostring(mod))
		elseif type(mod) ~= "table" then
			warn("[PixelRoyale] controller " .. child.Name .. " did not return a table")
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

-- 3. Start each controller on its own thread, in the same order.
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

print("[PixelRoyale] client ready (" .. #modules .. " controllers)")

-- Local-only flag: the loading screen (ReplicatedFirst.PR_Loading) waits for this before dissolving.
game:GetService("Players").LocalPlayer:SetAttribute("PR_ClientReady", true)
