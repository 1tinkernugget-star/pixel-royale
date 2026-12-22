-- Client, during Play in Studio, alive in a match. Moves the player's own character the way a cheat would and reports what the
-- server let through. Run ServerStorage.PR_DevHooks.Sec_State(userId) on the server afterwards to see the log.
assert(game:GetService("RunService"):IsStudio(), "Studio only")
local RunService = game:GetService("RunService")
local player = game:GetService("Players").LocalPlayer
local PR = game:GetService("ReplicatedStorage").PixelRoyale
local Remotes = PR.Remotes
local out = {}
local function root()
	return player.Character.HumanoidRootPart
end
local function flat(a, b)
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end
local function report(name, from, wanted)
	task.wait(1.2)
	local p = root().Position
	table.insert(out, ("%s: asked %.1f studs, ended %.1f studs from the start, height %.1f"):format(name, wanted, flat(p, from), p.Y))
	task.wait(1.5)
end
local tests = {
	teleport = function()
		local from = root().Position
		local to = from + Vector3.new(from.X > 0 and -120 or 120, 0, 0)
		root().CFrame = CFrame.new(to)
		report("teleport", from, 120)
	end,
	blink = function() -- jump to the nearest loot, ask for it, jump back within a frame or two
		local from = root().CFrame
		local best, bestD = nil, math.huge
		for _, d in workspace.LootDrops:GetChildren() do
			local dist = flat(d.Position, from.Position)
			if dist > 60 and dist < bestD then
				best, bestD = d, dist
			end
		end
		if not best then
			table.insert(out, "blink: no loot far enough")
			return
		end
		root().CFrame = CFrame.new(best.Position + Vector3.new(0, 1, 0))
		RunService.Heartbeat:Wait()
		RunService.Heartbeat:Wait()
		Remotes.RequestPickup:FireServer(best:GetAttribute("DropId"))
		task.wait(0.06)
		root().CFrame = from
		task.wait(1)
		table.insert(out, ("blink pickup at %.0f studs: %s"):format(bestD, best.Parent and "refused" or "TAKEN"))
		task.wait(1.5)
	end,
	reach = function()
		local from = root().Position
		local best, bestD = nil, 0
		for _, d in workspace.LootDrops:GetChildren() do
			local dist = flat(d.Position, from)
			if dist > bestD then
				best, bestD = d, dist
			end
		end
		if best then
			Remotes.RequestPickup:FireServer(best:GetAttribute("DropId"))
			task.wait(0.5)
			table.insert(out, ("reach pickup at %.0f studs: %s"):format(bestD, best.Parent and "refused" or "TAKEN"))
		end
		Remotes.RequestBuild:FireServer(("H:%d:%d"):format(from.X > 0 and -30 or 30, 0), "Wood")
	end,
	speed = function()
		local from = root().Position
		local dir = Vector3.new(from.X > 0 and -1 or 1, 0, 0)
		local t0 = os.clock()
		while os.clock() - t0 < 2 do
			local dt = RunService.Heartbeat:Wait()
			root().CFrame += dir * 60 * dt
		end
		report("speed 60 for 2 s", from, 120)
	end,
	hover = function()
		local from = root().Position
		local t0 = os.clock()
		local over = 0
		while os.clock() - t0 < 3 do
			RunService.Heartbeat:Wait()
			local r = root()
			if r.Position.Y > 6 then
				over += 1
			end
			r.CFrame = CFrame.new(r.Position.X, 9, r.Position.Z)
			r.AssemblyLinearVelocity = Vector3.zero
		end
		report("hover at 9 for 3 s", from, 0)
	end,
	sink = function()
		local from = root().Position
		local t0 = os.clock()
		while os.clock() - t0 < 2 do
			RunService.Heartbeat:Wait()
			root().CFrame = CFrame.new(root().Position.X, -4, root().Position.Z)
			root().AssemblyLinearVelocity = Vector3.zero
		end
		report("sink to -4 for 2 s", from, 0)
	end,
}
shared.PR_MOVE = function(name)
	out = {}
	tests[name]()
	return table.concat(out, "\n")
end
return "shared.PR_MOVE(name): teleport, blink, reach, speed, hover, sink"
