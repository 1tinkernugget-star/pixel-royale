-- Transitions (screen, ARCHITECTURE section 35): full-screen pixel wipe between lobby and match.
-- Idle = ScreenGui disabled and every cell hidden, so it never blocks input.
-- Side effects only in Init/Start, so require is safe in Edit mode.
-- API: Transitions:Wipe(midpoint) - cells fill in a diagonal sweep (0.22 s), midpoint runs (pcall),
-- then the cells clear (0.22 s). Overlapping calls queue and run one after another.

local Transitions = { Name = "Transitions" }

local COLS, ROWS = 16, 9
local COVER_TIME = 0.2            -- fast grow, Quad In
local CLEAR_TIME = 0.3            -- long dissolve, Quad Out

-- Clear order: cells shuffled within each diagonal band, so the clear reads as a dissolve, not a hard edge.
local function clearOrder(bands)
	local out = {}
	for _, band in ipairs(bands) do
		local copy = table.clone(band)
		for i = #copy, 2, -1 do
			local j = math.random(1, i)
			copy[i], copy[j] = copy[j], copy[i]
		end
		for _, cell in ipairs(copy) do
			table.insert(out, cell)
		end
	end
	return out
end
local DISPLAY_ORDER = 60          -- above the lobby (10), HUD (5), end (20), toasts (50)
local BACKDROP = Color3.fromRGB(20, 14, 42)

function Transitions:Init(registry, playerGui)
	self.Registry = registry
	self.Queue = {}
	self.Running = false

	local gui = Instance.new("ScreenGui")
	gui.Name = "PR_Transitions"
	gui.DisplayOrder = DISPLAY_ORDER
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.None
	pcall(function()
		gui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	 end)
	gui.Enabled = false

	local root = Instance.new("Frame")
	root.Name = "Grid"
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.Active = false
	root.Size = UDim2.fromScale(1, 1)
	root.Parent = gui

	-- Cells ordered by diagonal (row + col), then row: the sweep runs top-left to bottom-right.
	local specs = {}
	for r = 0, ROWS - 1 do
		for c = 0, COLS - 1 do
			table.insert(specs, { r = r, c = c })
		end
	end
	table.sort(specs, function(a, b)
		local da, db = a.r + a.c, b.r + b.c
		if da ~= db then
			return da < db
		end
		return a.r < b.r
	end)

	self.Cells = {}
	local bands, lastDiag = {}, nil
	for _, spec in ipairs(specs) do
		local cell = Instance.new("Frame")
		cell.Name = "Cell"
		cell.BackgroundColor3 = BACKDROP
		cell.BorderSizePixel = 0
		cell.Active = false
		cell.Size = UDim2.new(1 / COLS, 1, 1 / ROWS, 1)   -- +1 px so neighbouring cells leave no seams
		cell.Position = UDim2.new(spec.c / COLS, 0, spec.r / ROWS, 0)
		cell.Visible = false
		cell.ZIndex = 1
		cell.Parent = root
		table.insert(self.Cells, cell)
		local diag = spec.r + spec.c
		if diag ~= lastDiag then
			table.insert(bands, {})
			lastDiag = diag
		end
		table.insert(bands[#bands], cell)
	end

	self.Bands = bands
	gui.Parent = playerGui
	self.Gui = gui
end

function Transitions:Start()
	-- Nothing to start: the grid is driven by Wipe calls.
end

-- Idle screens stay disabled. SetVisible(true) only has an effect while a wipe is running.
function Transitions:SetVisible(value)
	if self.Gui then
		self.Gui.Enabled = (value == true) and self.Running == true
	end
end

local function callMidpoint(fn)
	if type(fn) ~= "function" then
		return
	end
	local ok, err = pcall(fn)
	if not ok then
		warn("[PixelRoyale] Transitions midpoint failed: " .. tostring(err))
	end
end

-- Runs step(p) for p from 0 to 1 over duration seconds, once per frame.
local function animate(duration, step)
	local t0 = os.clock()
	while true do
		local p = math.min((os.clock() - t0) / duration, 1)
		step(p)
		if p >= 1 then
			return
		end
		task.wait()
	end
end

function Transitions:_run(midpoint)
	local cells = self.Cells
	local n = #cells
	self.Gui.Enabled = true

	-- Cover: reveal cells along the diagonal (fast grow, Quad In).
	local shown = 0
	animate(COVER_TIME, function(p)
		local target = math.floor(p * p * n + 0.5)
		for i = shown + 1, target do
			cells[i].Visible = true
		end
		shown = math.max(shown, target)
	end)

	shown = n
	callMidpoint(midpoint)
	task.wait() -- hold full cover for one frame while the midpoint runs

	-- Clear: long dissolve (Quad Out) in a randomised order within each diagonal band.
	local order = clearOrder(self.Bands)
	local cleared = 0
	animate(CLEAR_TIME, function(p)
		local eased = 1 - (1 - p) * (1 - p)
		local target = math.floor(eased * n + 0.5)
		for i = cleared + 1, target do
			order[i].Visible = false
		end
		cleared = math.max(cleared, target)
	end)
	for _, cell in ipairs(cells) do
		cell.Visible = false
	end
end

function Transitions:Wipe(midpoint)
	if not self.Gui then
		callMidpoint(midpoint)
		return
	end
	table.insert(self.Queue, midpoint or false)
	if self.Running then
		return
	end
	self.Running = true
	task.spawn(function()
		while #self.Queue > 0 do
			local mid = table.remove(self.Queue, 1)
			self:_run(mid or nil)
		end
		self.Running = false
		self.Gui.Enabled = false
	end)
end

return Transitions
