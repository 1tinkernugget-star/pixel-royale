-- TouchEditor (client, UI; ARCHITECTURE 74): full-screen editor of the touch layout, opened by TouchControls:BeginEdit.
-- Every control can be dragged. It stays on the screen, and a control dropped on another one goes back to where it was.
--   TouchEditor.Open(playerGui, items, onDone) -> close()
--   items: { { name, text, color, size (effective px), cx, cy (centre, px from the right and from the bottom), dx, dy (default) } }
--   onDone('save', map): map = { [name] = { x, y } }, or nil when every control is on its default; onDone('cancel').
-- Side effects only inside Open. Positions are effective px; the ScreenGui UIScale is divided out.
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local UserInputService = game:GetService('UserInputService')

local UIKit = require(script.Parent.UIKit)
local PageKit = require(script.Parent.PageKit)
local Theme = require(script.Parent.Theme)
local Colors = Theme.Colors

local GAP = 6 -- px between two controls that do not overlap

local TouchEditor = {}

function TouchEditor.Open(playerGui: Instance, items, onDone)
	local gui, scale = UIKit.ScreenGui('PR_TouchEdit', playerGui)
	gui.ClipToDeviceSafeArea = false
	gui.DisplayOrder = 80 -- above the settings menu (59) and the transitions (60)
	local phone = UIKit.IsPhone()
	local G = if phone then { title = 26, big = 26, btn = 80, gap = 12, bw = 380 } else { title = 20, big = 20, btn = 48, gap = 10, bw = 240 }
	local conns = {}
	local done = false
	local dragging = nil

	local function factor(): number
		return if scale and scale.Scale > 0 then scale.Scale else 1
	end

	local function finish(action: string, map)
		if done then return end
		done = true
		for _, c in conns do c:Disconnect() end
		gui:Destroy()
		if onDone then pcall(onDone, action, map) end
	end

	local ls = UIKit.LogicalSize(gui)
	-- Reaches past the safe area on every side.
	local dim = UIKit.Frame({ Name = 'Dim', Position = UDim2.fromOffset(-400, -300), Size = UDim2.new(1, 800, 1, 600), Color = Colors.Shadow, Transparency = 0.35, ZIndex = 1, Parent = gui })
	dim.Active = true
	PageKit.Label(gui, { name = 'Title', text = 'DRAG THE BUTTONS WHERE YOU WANT THEM', size = G.title, color = Colors.Gold, x = 0, y = 8, w = ls.X, h = G.title + 14, align = 'Center', z = 20 })

	local state, frames, sizes = {}, {}, {}

	local function place(i: number)
		local st, f = state[i], frames[i]
		local k = factor()
		f.Size = UDim2.fromOffset(st.size / k, st.size / k)
		f.Position = UDim2.new(1, -st.cx / k, 1, -st.cy / k)
	end

	-- Keeps the centre so the whole control is on the screen.
	local function clamp(i: number, cx: number, cy: number): (number, number)
		local vp = gui.AbsoluteSize -- the area under the Roblox top bar
		local h = state[i].size / 2
		return math.clamp(cx, h, math.max(h, vp.X - h)), math.clamp(cy, h, math.max(h, vp.Y - h))
	end

	-- True when control i at (cx, cy) would touch another control.
	local function overlaps(i: number, cx: number, cy: number): boolean
		local hi = state[i].size / 2
		for j, sj in state do
			if j ~= i then
				local lim = hi + sj.size / 2 + GAP
				if math.abs(cx - sj.cx) < lim and math.abs(cy - sj.cy) < lim then return true end
			end
		end
		return false
	end

	local function mapOf()
		local map, changed = {}, false
		for i, it in items do
			local x, y = math.floor(state[i].cx + 0.5), math.floor(state[i].cy + 0.5)
			map[it.name] = { x, y }
			if x ~= math.floor(it.dx + 0.5) or y ~= math.floor(it.dy + 0.5) then changed = true end
		end
		return if changed then map else nil
	end

	local function resetToDefaults()
		for i, it in items do
			state[i].cx, state[i].cy = clamp(i, it.dx, it.dy)
			place(i)
		end
	end

	for i, it in items do
		state[i] = { cx = it.cx, cy = it.cy, size = it.size }
		local f = Instance.new('TextButton')
		f.Name = 'Ctl_' .. it.name
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.Text = ''
		f.AutoButtonColor = false
		f.BorderSizePixel = 0
		f.BackgroundColor3 = it.color or Colors.Purple
		f.Active = true
		f.ZIndex = 10
		f.Parent = gui
		UIKit.Stroke(f, Colors.BorderDark, 3)
		UIKit.TextLabel({ Name = 'Glyph', Text = it.text or '', TextColor = Colors.White, MaxTextSize = 20, Size = UDim2.fromScale(1, 1), ZIndex = 11, Parent = f })
		frames[i] = f
		place(i)

		-- Drag with the mouse (held button) or one finger. A drop that overlaps a control goes back to the start.
		f.InputBegan:Connect(function(input)
			local kind = input.UserInputType
			if kind ~= Enum.UserInputType.MouseButton1 and kind ~= Enum.UserInputType.Touch then return end
			if dragging then return end
			local st = state[i]
			local sx, sy = input.Position.X, input.Position.Y
			local cx0, cy0 = st.cx, st.cy
			dragging = input
			local move, release
			local function stop()
				if move then move:Disconnect(); move = nil end
				if release then release:Disconnect(); release = nil end
				dragging = nil
			end
			move = UserInputService.InputChanged:Connect(function(other)
				if dragging ~= input then return end
				local follows = other == input or (kind == Enum.UserInputType.MouseButton1 and other.UserInputType == Enum.UserInputType.MouseMovement)
				if not follows then return end
				-- Screen y grows downwards; cy counts up from the bottom.
				local cx, cy = clamp(i, cx0 - (other.Position.X - sx), cy0 - (other.Position.Y - sy))
				st.cx, st.cy = cx, cy
				place(i)
			end)
			release = UserInputService.InputEnded:Connect(function(other)
				if dragging ~= input then return end
				local ended = other == input or (kind == Enum.UserInputType.MouseButton1 and other.UserInputType == Enum.UserInputType.MouseButton1)
				if not ended then return end
				if overlaps(i, st.cx, st.cy) then
					st.cx, st.cy = cx0, cy0
					place(i)
				end
				stop()
			end)
			table.insert(conns, move)
			table.insert(conns, release)
		end)
	end

	table.insert(conns, UserInputService.InputBegan:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.ButtonB and not dragging then finish('cancel') end
	end))

	-- Buttons under the title: SAVE LAYOUT, DEFAULT LAYOUT, CANCEL.
	local buttons = {
		{ id = 'save', text = 'SAVE LAYOUT', color = Colors.Green },
		{ id = 'default', text = 'DEFAULT LAYOUT', color = Colors.Blue },
		{ id = 'cancel', text = 'CANCEL', color = Colors.Red },
	}
	local totalW = #buttons * G.bw + (#buttons - 1) * G.gap
	local x0 = math.floor((ls.X - totalW) / 2)
	local by = 8 + G.title + 14 + 8
	for i, b in buttons do
		PageKit.Button(gui, { name = 'Btn_' .. b.id, x = x0 + (i - 1) * (G.bw + G.gap), y = by, w = G.bw, h = G.btn, text = b.text, size = G.big, color = b.color, z = 20,
			onPress = function()
				if b.id == 'save' then
					finish('save', mapOf())
				elseif b.id == 'default' then
					resetToDefaults()
				else
					finish('cancel')
				end
			end })
	end

	return function()
		finish('cancel')
	end
end

return TouchEditor
