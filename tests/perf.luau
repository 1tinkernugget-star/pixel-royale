-- Client, during Play. Defines shared.PR_FT and shared.PR_PROFILE for later calls in the same playtest.
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

shared.PR_FT = function(title, seconds)
	local list, sum = {}, 0
	local c = RunService.Heartbeat:Connect(function(dt)
		table.insert(list, dt * 1000)
		sum += dt * 1000
	end)
	task.wait(seconds or 5)
	c:Disconnect()
	table.sort(list)
	local n = #list
	local frames, boards, surfaces, parts = 0, 0, 0, 0
	for _, d in Workspace:GetDescendants() do
		if d:IsA("Frame") then
			frames += 1
		elseif d:IsA("BillboardGui") then
			boards += 1
		elseif d:IsA("SurfaceGui") then
			surfaces += 1
		elseif d:IsA("BasePart") then
			parts += 1
		end
	end
	return string.format(
		"%s: %d frames avg %.2f p95 %.2f p99 %.2f max %.2f ms | Frames %d Billboards %d SurfaceGuis %d Parts %d | luaKB %d",
		title, n, sum / n, list[math.ceil(n * 0.95)], list[math.ceil(n * 0.99)], list[n], frames, boards, surfaces, parts, gcinfo()
	)
end

shared.PR_PROFILE = function(title, top)
	local LibMP = require("@rbx/LibMP")
	LibMP.Control:SetFrameLimit(128)
	LibMP.Control:EnableProfiler(true)
	LibMP.Control:EnableCapture(true)
	task.wait(2.5)
	local s = LibMP.Session.OpenFromBuffer(LibMP.Control:CaptureToBufferSync())
	local names, threads = {}, {}
	for _, id in s:FindTimerIds("*") do
		names[id] = s:FetchTimerDesc(id).TimerName
	end
	for _, id in s:FindThreadIds("*") do
		threads[id] = s:FetchThreadDesc(id).ThreadName
	end
	local iter = s:CreateLogIterator()
	iter:Configure({ SkipGpuThreads = true, SkipEvents = true })
	local st = iter:GetState()
	iter:RewindTo(0, 0)
	local total, own, count, child, seen = {}, {}, {}, {}, {}
	while iter:Step() do
		if st:IsExit() and not st:ThreadStackIsUnderflowed() and not st:ThreadStackWasOverflowed() then
			local d = st:ThreadStackDepth()
			local el = iter:GetCurrentThreadStackElement(d)
			if el then
				local tid = st:ThreadId()
				local dt = (st:Timestamp() - el:EnterTimestamp()) / 1e6
				local key = threads[tid]:gsub("%d+$", ""):sub(1, 18) .. "/" .. (names[st:TimerId()] or "?")
				seen[st:FrameId()] = true
				local cs = child[tid] or {}
				child[tid] = cs
				local ch = cs[d + 1] or 0
				cs[d + 1] = 0
				cs[d] = (cs[d] or 0) + dt
				total[key] = (total[key] or 0) + dt
				own[key] = (own[key] or 0) + math.max(0, dt - ch)
				count[key] = (count[key] or 0) + 1
			end
		end
	end
	iter:Dispose()
	s:Dispose()
	LibMP.Control:EnableCapture(false)
	local nf = 0
	for _ in seen do
		nf += 1
	end
	local keys = {}
	for k in total do
		local l = k:lower()
		if not (l:find("sleep") or l:find("wait") or l:find("idle")) then
			table.insert(keys, k)
		end
	end
	table.sort(keys, function(a, b)
		return own[a] > own[b]
	end)
	local out = { title .. " frames " .. nf }
	for i = 1, top or 30 do
		local k = keys[i]
		if k and nf > 0 then
			table.insert(out, string.format("%6.2f self %6.2f total x%.1f  %s", own[k] / nf, total[k] / nf, count[k] / nf, k))
		end
	end
	return table.concat(out, "\n")
end

return "PR_FT and PR_PROFILE ready"
