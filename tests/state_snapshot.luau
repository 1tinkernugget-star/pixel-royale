-- Server, during Play. Everything a client request could change, as text. Compare before and after a fuzz run.
local HttpService = game:GetService("HttpService")
local hooks = game:GetService("ServerStorage"):FindFirstChild("PR_DevHooks")
local IGNORE = { AimAngle = true }
local out = {}
local function attributes(inst)
	local keys = {}
	for k in inst:GetAttributes() do
		if not IGNORE[k] then
			table.insert(keys, k)
		end
	end
	table.sort(keys)
	for i, k in keys do
		keys[i] = k .. "=" .. tostring(inst:GetAttribute(k))
	end
	return table.concat(keys, " ")
end
local function sorted(value)
	if type(value) ~= "table" then
		return tostring(value)
	end
	local keys = {}
	for k in value do
		table.insert(keys, k)
	end
	table.sort(keys, function(a, b)
		return tostring(a) < tostring(b)
	end)
	for i, k in keys do
		keys[i] = tostring(k) .. ":" .. sorted(value[k])
	end
	return "{" .. table.concat(keys, ",") .. "}"
end
for _, player in game:GetService("Players"):GetPlayers() do
	table.insert(out, "attributes " .. attributes(player))
	local c = player.Character
	local h = c and c:FindFirstChildOfClass("Humanoid")
	table.insert(out, "character " .. (c and attributes(c) or "none") .. " walk " .. tostring(h and h.WalkSpeed) .. " max " .. tostring(h and h.MaxHealth))
	local ok, text = pcall(function()
		return hooks.Data_Inspect:Invoke(player.UserId)
	end)
	local okJson, data = pcall(HttpService.JSONDecode, HttpService, ok and text or "{}")
	local record = okJson and type(data) == "table" and data.record
	table.insert(out, "profile " .. sorted(type(record) == "table" and record.Data or "?"))
end
table.insert(out, "walls " .. #workspace.Walls:GetChildren() .. " loot " .. #workspace.LootDrops:GetChildren())
return table.concat(out, "\n")
