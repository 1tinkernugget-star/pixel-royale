-- PR_Loading (LocalScript in ReplicatedFirst). Plain instances only: NO requires.
-- Contract: ARCHITECTURE.md section 35. Shows the loading screen, then pixel-dissolves it away.
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

pcall(function()
	ReplicatedFirst:RemoveDefaultLoadingScreen()
end)

local TIMEOUT = 25            -- seconds before the screen dissolves anyway
local SEGMENTS = 12          -- segments in the pixel progress bar
local SEGMENT_STEP = 0.08    -- seconds between bar steps
local TIP_INTERVAL = 2.5     -- seconds per tip
local DISSOLVE_TIME = 0.4    -- seconds for the pixel dissolve
local COLS, ROWS = 24, 14    -- dissolve grid

local BACKDROP = Color3.fromRGB(20, 14, 42)
local BACKDROP_LOW = Color3.fromRGB(44, 24, 84)
local PURPLE = Color3.fromRGB(122, 76, 217)
local GOLD = Color3.fromRGB(255, 213, 74)
local BORDER_GOLD = Color3.fromRGB(232, 185, 47)
local BORDER_DARK = Color3.fromRGB(18, 12, 36)
local TRACK = Color3.fromRGB(58, 47, 120)
local WHITE = Color3.fromRGB(255, 255, 255)

local TIPS = {
	"TIP: PRESS Q TO BUILD WALLS",
	"TIP: HOLD E TO OPEN CHESTS - ODDS ARE SHOWN ON THE CHEST",
	"TIP: HARVEST TREES, ROCKS AND SCRAP WITH YOUR PICKAXE",
}

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local gui = Instance.new("ScreenGui")
gui.Name = "PR_Loading"
gui.DisplayOrder = 1000
gui.IgnoreGuiInset = true
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.ScreenInsets = Enum.ScreenInsets.None
pcall(function()
	gui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
end)
gui.Parent = playerGui

-- Background: a checker of Backdrop cells. Dissolving the cells reveals the game.
local cells = {}
for row = 0, ROWS - 1 do
	for col = 0, COLS - 1 do
		local cell = Instance.new("Frame")
		cell.Name = "Cell"
		cell.BackgroundColor3 = if (row + col) % 2 == 0 then BACKDROP else BACKDROP_LOW
		cell.BorderSizePixel = 0
		cell.Size = UDim2.new(1 / COLS, 1, 1 / ROWS, 1)
		cell.Position = UDim2.new(col / COLS, 0, row / ROWS, 0)
		cell.ZIndex = 1
		cell.Parent = gui
		table.insert(cells, cell)
	end
end

local content = Instance.new("Frame")
content.Name = "Content"
content.BackgroundTransparency = 1
content.BorderSizePixel = 0
content.Size = UDim2.fromScale(1, 1)
content.ZIndex = 5
content.Parent = gui

local function makeLabel(name, text, size, pos, color, parent)
	local l = Instance.new("TextLabel")
	l.Name = name
	l.BackgroundTransparency = 1
	l.BorderSizePixel = 0
	l.AnchorPoint = Vector2.new(0.5, 0.5)
	l.Position = pos
	l.Size = size
	l.FontFace = Font.fromEnum(Enum.Font.Arcade)
	l.Text = text
	l.TextColor3 = color
	l.TextStrokeColor3 = BORDER_DARK
	l.TextStrokeTransparency = 0
	l.TextScaled = true
	l.ZIndex = 6
	l.Parent = parent
	return l
end

-- Title: purple drop shadow under gold Arcade letters.
makeLabel("TitleShadow", "PIXEL ROYALE", UDim2.fromScale(0.6, 0.12), UDim2.new(0.5, 5, 0.34, 5), PURPLE, content)
makeLabel("Title", "PIXEL ROYALE", UDim2.fromScale(0.6, 0.12), UDim2.fromScale(0.5, 0.34), GOLD, content)

-- Segmented pixel progress bar.
local barRoot = Instance.new("Frame")
barRoot.Name = "Bar"
barRoot.AnchorPoint = Vector2.new(0.5, 0.5)
barRoot.Position = UDim2.fromScale(0.5, 0.54)
barRoot.Size = UDim2.fromScale(0.4, 0.045)
barRoot.BackgroundColor3 = BORDER_DARK
barRoot.BorderSizePixel = 0
barRoot.ZIndex = 6
barRoot.Parent = content
local barStroke = Instance.new("UIStroke")
barStroke.Color = BORDER_GOLD
barStroke.Thickness = 3
barStroke.LineJoinMode = Enum.LineJoinMode.Miter
barStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
barStroke.Parent = barRoot

local segments = {}
for i = 1, SEGMENTS do
	local seg = Instance.new("Frame")
	seg.Name = "Seg" .. i
	seg.BackgroundColor3 = TRACK
	seg.BorderSizePixel = 0
	seg.Position = UDim2.new((i - 1) / SEGMENTS, 3, 0, 3)
	seg.Size = UDim2.new(1 / SEGMENTS, -6, 1, -6)
	seg.ZIndex = 7
	seg.Parent = barRoot
	table.insert(segments, seg)
end

local status = makeLabel("Status", "LOADING", UDim2.fromScale(0.4, 0.04), UDim2.fromScale(0.5, 0.62), GOLD, content)
local tip = makeLabel("Tip", TIPS[1], UDim2.fromScale(0.7, 0.04), UDim2.fromScale(0.5, 0.88), WHITE, content)

local filled = 0
local function paint()
	for i, seg in ipairs(segments) do
		seg.BackgroundColor3 = if i <= filled then GOLD else TRACK
	end
end

-- Progress target: 4 once game:IsLoaded(), 8 once ReplicatedStorage.PixelRoyale exists, all once PR_ClientReady.
local function targetFor(): number
	local target = 0
	if game:IsLoaded() then
		target = 4
	end
	if ReplicatedStorage:FindFirstChild("PixelRoyale") then
		target = math.max(target, 8)
	end
	if player:GetAttribute("PR_ClientReady") == true then
		target = SEGMENTS
	end
	return target
end

local finished = false
task.spawn(function()
	local i = 1
	while not finished do
		tip.Text = TIPS[i]
		i = i % #TIPS + 1
		task.wait(TIP_INTERVAL)
	end
end)

local deadline = os.clock() + TIMEOUT
local timedOut = false
while true do
	local target = targetFor()
	if filled < target then
		filled += 1
		paint()
	end
	if filled < 4 then
		status.Text = "LOADING WORLD"
	elseif filled < SEGMENTS then
		status.Text = "STARTING CONTROLLERS"
	else
		status.Text = "READY"
	end
	if filled >= SEGMENTS and player:GetAttribute("PR_ClientReady") == true then
		break
	end
	if os.clock() >= deadline then
		timedOut = true
		break
	end
	task.wait(SEGMENT_STEP)
end

if timedOut then
	warn("[PixelRoyale] loading screen timed out after " .. TIMEOUT .. " s; continuing")
end

-- Dissolve: hide the content, then hide the background cells in random order over DISSOLVE_TIME.
finished = true
status.Text = "READY"
task.wait(0.15)
content.Visible = false

local order = {}
for i, cell in ipairs(cells) do
	order[i] = cell
end
for i = #order, 2, -1 do
	local j = math.random(1, i)
	order[i], order[j] = order[j], order[i]
end
local n = #order
for rank, cell in ipairs(order) do
	task.delay(DISSOLVE_TIME * rank / n, function()
		cell.Visible = false
	end)
end

task.wait(DISSOLVE_TIME + 0.05)
gui:Destroy()
