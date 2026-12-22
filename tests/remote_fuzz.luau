-- Client, during Play in Studio only. Malformed requests to every client -> server remote, slow enough that the rate limits
-- do not hide the argument checks. RequestRobuxPrompt is left out: it could open a real purchase window.
assert(game:GetService("RunService"):IsStudio(), "Studio only")
local PR = game:GetService("ReplicatedStorage").PixelRoyale
local SKIP = { RequestRobuxPrompt = true }
local remotes = {}
for _, r in PR.Remotes:GetChildren() do
	if r.Name:find("^Request") and not SKIP[r.Name] then
		table.insert(remotes, r)
	end
end
local function deep(n)
	local root = {}
	local cur = root
	for _ = 1, n do
		local x = {}
		cur[1] = x
		cur = x
	end
	return root
end
local nan, inf = 0 / 0, math.huge
local corpus = {
	{ n = 0 }, { true }, { false }, { 0 }, { -1 }, { 0.5 }, { 2 ^ 31 }, { 2 ^ 53 + 1 }, { inf }, { -inf }, { nan },
	{ "" }, { " " }, { string.rep("A", 10000) }, { string.char(0, 1, 2, 255, 254) }, { "__index" }, { "../" },
	{ {} }, { { 1, 2, 3 } }, { { a = 1 } }, { deep(40) }, { table.create(5000, 1) }, { { Name = "Price", Value = 0 } },
	{ workspace.Terrain }, { game:GetService("Players").LocalPlayer }, { CFrame.new(nan, 0, 0) }, { Color3.new(1, 1, 1) }, { Enum.KeyCode.A },
	{ Vector3.new(nan, 0, 0), 1 }, { Vector3.new(1e30, 0, 1e30), 1 }, { Vector3.zero, 1 }, { Vector3.new(1, 0, 0), nan },
	{ "Wood", -1 }, { "H:999999:999999", "Wood" }, { "H:nan:0", "Brick" }, { "H:0:0", "Gold" }, { "PlayerSkin", "skin_not_real" }, { "skin_not_real", true },
	{ "bundle", "nope", "Gems", 0 }, { "item", "skin_gold", "Coins", -5 }, { "item", "skin_gold", "Coins", nan }, { "daily", "daily" },
	{ "free", 1e9 }, { "premium", nan }, { { MasterVolume = nan, HudScale = 1e9, Keys = deep(20), [string.rep("k", 500)] = 1 } }, { 1, 2, 3, 4, 5, 6, 7, 8 },
}
local sent, done, errors, slow = 0, 0, {}, {}
for _, r in remotes do
	task.spawn(function()
		for i, args in corpus do
			local n = args.n or #args
			if r:IsA("RemoteFunction") then
				local t = os.clock()
				local ok, err = pcall(function()
					return r:InvokeServer(table.unpack(args, 1, n))
				end)
				if not ok then
					errors[r.Name .. " #" .. i .. ": " .. tostring(err):sub(1, 120)] = true
				end
				if os.clock() - t > 1.5 then
					slow[r.Name] = os.clock() - t
				end
			else
				pcall(function()
					r:FireServer(table.unpack(args, 1, n))
				end)
			end
			sent += 1
			task.wait(0.35)
		end
		done += 1
	end)
end
local t0 = os.clock()
while done < #remotes and os.clock() - t0 < 150 do
	task.wait(0.5)
end
-- Bursts: far over every rate limit.
local burst = 0
for _, r in remotes do
	if not r:IsA("RemoteFunction") then
		for _ = 1, 150 do
			r:FireServer(Vector3.new(1, 0, 0), 1)
			burst += 1
		end
	end
end
local out = { ("remotes %d, sent %d, finished %d in %d s, burst %d"):format(#remotes, sent, done, os.clock() - t0, burst) }
for e in errors do
	table.insert(out, "ERROR " .. e)
end
for name, s in slow do
	table.insert(out, ("SLOW %s %.1f s"):format(name, s))
end
return table.concat(out, "\n")
