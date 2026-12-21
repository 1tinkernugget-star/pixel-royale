-- SettingsRows (client, UI; ARCHITECTURE 74): the rows of the settings menu. Each builder draws one row into a parent (the
-- scrolling list of SettingsScreen) and returns { Frame, Height, Refresh, Focus, Trove }. Values are read through ctx at every
-- Refresh: nothing about a value is kept here. Builders only draw; they connect input only for their own controls.
-- ctx (made by SettingsScreen):
--   G (Rows.Metrics), Phone, Width (row width, logical px), Read(key), Forced(key), Performable(key), Set(key, value) -> bool,
--   Cue(name), SetScrolling(bool), Keys(id, device) -> { names }, Changed(id, device) -> bool,
--   Capturing(id, device) -> bool, Capture(id, device, face), ResetKey(id), EditTouch().
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local UserInputService = game:GetService('UserInputService')

local UIKit = require(script.Parent.UIKit)
local PageKit = require(script.Parent.PageKit)
local Theme = require(script.Parent.Theme)
local Trove = require(ReplicatedStorage.PixelRoyale.Util.Trove)

local Colors = Theme.Colors
local HINT_COLOR = Color3.fromRGB(200, 192, 232)
local ROW_COLOR = Color3.fromRGB(32, 26, 66) -- the plate of a row, darker than the panel
local FORCED_COLOR = Color3.fromRGB(150, 142, 182) -- rows and options that performance mode decides
local PERF_NOTE = 'SET BY PERFORMANCE MODE'

local Rows = {}

-- Metrics (logical px). Desktop: names 20, hints 14, buttons 48 high. Phone (UIScale 0.55): names and values 26, hints 20,
-- buttons 80 high (= 44 px on the screen), ARCHITECTURE 38a and 74.
local DESKTOP = {
	title = 28, name = 20, hint = 14, value = 20, big = 20, sec = 20, gap = 10, pad = 12, btn = 48, rowMin = 72, bar = 8,
	trackW = 230, trackH = 22, toggleW = 180, cellW = 300, choicePad = 16, choiceMin = 120, touchW = 320, grantW = 440,
	headerH = 56, footerH = 72, tabH = 44, closeW = 48, resetW = 260, applyW = 180, dlgBtnMin = 170,
}
local PHONE = {
	title = 30, name = 26, hint = 20, value = 26, big = 26, sec = 26, gap = 10, pad = 10, btn = 80, rowMin = 104, bar = 10,
	trackW = 260, trackH = 36, toggleW = 240, cellW = 420, choicePad = 24, choiceMin = 160, touchW = 560, grantW = 620,
	headerH = 88, footerH = 96, tabH = 80, closeW = 80, resetW = 400, applyW = 240, dlgBtnMin = 220,
}

function Rows.Metrics(phone: boolean)
	return if phone then PHONE else DESKTOP
end

local function keyNames()
	local mod = script.Parent:FindFirstChild('KeyNames')
	if mod and mod:IsA('ModuleScript') then
		local ok, m = pcall(require, mod)
		if ok and type(m) == 'table' then return m end
	end
	return nil
end

-- Short label of one key name ("E", "LMB", "RT"); the raw name when UI.KeyNames is missing.
function Rows.KeyShort(name: string): string
	local KN = keyNames()
	if KN and KN.Short then return KN.Short(name) end
	return string.upper(name)
end

-- Text of a key list: the long names ("LEFT SHIFT / MOUSE 2"), the short ones when the long ones do not fit width; "-" for none.
function Rows.KeyText(list: { string }, width: number, size: number): string
	if #list == 0 then return '-' end
	local KN = keyNames()
	local longs, shorts = {}, {}
	for _, n in ipairs(list) do
		table.insert(longs, (KN and KN.Long) and KN.Long(n) or string.upper(n))
		table.insert(shorts, (KN and KN.Short) and KN.Short(n) or string.upper(n))
	end
	local text = table.concat(longs, ' / ')
	if PageKit.TextW(text, size) > width then text = table.concat(shorts, ' / ') end
	return text
end

-- Where the text and the control of a row go. The control sits on the right; below the text when there is no room for both
-- (unless noStack). Returns the geometry; H is the row height (at least Metrics.rowMin).
local function layoutOf(def, ctx, ctlW: number, ctlH: number, note: string?, noStack: boolean?)
	local G = ctx.G
	local pad, W = G.pad, ctx.Width
	local full = W - 2 * pad - ctlW - 2 * G.gap
	local stack = (noStack ~= true) and full < 320
	local textW = if stack then W - 2 * pad else math.max(full, 160)
	local hasHint = def.hint ~= nil and def.hint ~= ''
	local nameH = PageKit.TextH(def.name, G.name, textW)
	local hintH = if hasHint then PageKit.TextH(def.hint, G.hint, textW) else 0
	local noteH = if note then PageKit.TextH(note, G.hint, textW) else 0
	local textH = nameH
	if hasHint then textH += G.gap // 2 + hintH end
	if note then textH += G.gap // 2 + noteH end
	local H = math.max(G.rowMin, textH + 2 * pad, (if stack then textH + G.gap + ctlH else ctlH) + 2 * pad)
	return {
		H = H, stack = stack, textX = pad, textW = textW, nameH = nameH, hintH = hintH, noteH = noteH, hasHint = hasHint,
		textY = if stack then pad else math.floor((H - textH) / 2),
		ctlX = if stack then pad else W - pad - ctlW,
		ctlY = if stack then pad + textH + G.gap else math.floor((H - ctlH) / 2),
	}
end

-- Name, hint and (optional) note of a row. Returns the name label and the note label (hidden until used).
local function drawText(frame: Frame, def, ctx, lay, note: string?)
	local G = ctx.G
	local y = lay.textY
	local nameLabel = PageKit.Label(frame, { name = 'Name', text = def.name, size = G.name, wrap = true, color = Colors.White, x = lay.textX, y = y, w = lay.textW, h = lay.nameH, z = 8 })
	y += lay.nameH
	if lay.hasHint then
		y += G.gap // 2
		PageKit.Label(frame, { name = 'Hint', text = def.hint, size = G.hint, wrap = true, color = HINT_COLOR, x = lay.textX, y = y, w = lay.textW, h = lay.hintH, z = 8 })
		y += lay.hintH
	end
	local noteLabel = nil
	if note then
		y += G.gap // 2
		noteLabel = PageKit.Label(frame, { name = 'Note', text = note, size = G.hint, wrap = true, color = Colors.Gold, x = lay.textX, y = y, w = lay.textW, h = lay.noteH, z = 8 })
		noteLabel.Visible = false
	end
	return nameLabel, noteLabel
end

local function newFrame(parent: Instance, name: string, ctx, lay, order: number?): Frame
	return UIKit.Frame({ Name = name, Size = UDim2.fromOffset(ctx.Width, lay.H), Color = ROW_COLOR, LayoutOrder = order, ZIndex = 7, Parent = parent })
end

local function rowObject(frame: Frame, lay, refresh, focus, trove)
	return { Frame = frame, Height = lay.H, Refresh = refresh, Focus = focus, Trove = trove }
end

local function performNote(ctx, key: string): string?
	return if ctx.Performable(key) then PERF_NOTE else nil
end

-- Slider: [-] [track] [+] value. Drag or click on the track (mouse, touch), left / right on a controller when the track is selected.
function Rows.Slider(parent: Instance, def, ctx, order: number?)
	local G, key = ctx.G, def.key
	local trove = Trove.new()
	local btn = G.btn
	local valueW = PageKit.TextW('100%', G.value) + 12 -- the same for every slider, so they line up
	local ctlW = btn + G.gap + G.trackW + G.gap + btn + G.gap + valueW
	local note = performNote(ctx, key)
	local lay = layoutOf(def, ctx, ctlW, btn, note)
	local frame = newFrame(parent, 'Row_' .. key, ctx, lay, order)
	trove:Add(frame)
	local nameLabel, noteLabel = drawText(frame, def, ctx, lay, note)

	local step, setValue, fromX
	local cy = lay.ctlY
	local minus, minusFace = PageKit.Button(frame, { name = 'Minus', x = lay.ctlX, y = cy, w = btn, h = btn, text = '-', size = G.big, color = Colors.Purple, z = 9, trove = trove, onPress = function() step(-1) end })
	local trackX = lay.ctlX + btn + G.gap
	local segments = math.clamp(math.floor((def.max - def.min) / def.step), 2, 20)
	local bar, fill = UIKit.Bar({ Name = 'Bar', Size = UDim2.fromOffset(G.trackW, G.trackH), Position = UDim2.fromOffset(trackX, cy + (btn - G.trackH) // 2), Color = Colors.BorderGold, Segments = segments, ZIndex = 9, Parent = frame })
	local track = bar:FindFirstChild('Track')
	local handle = UIKit.Frame({ Name = 'Handle', AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(12, G.trackH + 10), Color = Colors.White, ZIndex = 12, Parent = bar })
	UIKit.Stroke(handle, Colors.BorderDark, 2)
	local hit = Instance.new('TextButton')
	hit.Name = 'Hit'
	hit.Text = ''
	hit.AutoButtonColor = false
	hit.BackgroundTransparency = 1
	hit.BorderSizePixel = 0
	hit.Size = UDim2.new(1, 0, 0, btn)
	hit.Position = UDim2.new(0, 0, 0.5, -(btn // 2))
	hit.ZIndex = 13
	hit.Selectable = true
	hit.Parent = bar
	local plusX = trackX + G.trackW + G.gap
	local plus, plusFace = PageKit.Button(frame, { name = 'Plus', x = plusX, y = cy, w = btn, h = btn, text = '+', size = G.big, color = Colors.Purple, z = 9, trove = trove, onPress = function() step(1) end })
	local valueLabel = PageKit.Label(frame, { name = 'Value', text = '', size = G.value, x = plusX + btn + G.gap, y = cy, w = valueW, h = btn, align = 'Left', color = Colors.Gold, z = 9 })

	local function value(): number
		local v = ctx.Read(key)
		if type(v) ~= 'number' then v = def.default end
		return math.clamp(v, def.min, def.max)
	end

	setValue = function(v: number)
		if ctx.Forced(key) then return end
		local snapped = def.min + math.floor((math.clamp(v, def.min, def.max) - def.min) / def.step + 0.5) * def.step
		snapped = math.clamp(snapped, def.min, def.max)
		if snapped == value() then return end
		if ctx.Set(key, snapped) then ctx.Cue('UiSlider') end
	end
	step = function(d: number)
		setValue(value() + d * def.step)
	end
	fromX = function(x: number)
		if track == nil or track.AbsoluteSize.X <= 0 then return end
		local frac = math.clamp((x - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1)
		setValue(def.min + frac * (def.max - def.min))
	end

	-- Drag: the press starts it, moves follow (the mouse moves count while the button is held), the release ends it.
	-- The parent list does not scroll meanwhile.
	local drag, moveConn, endConn = nil, nil, nil
	local function endDrag()
		if moveConn then moveConn:Disconnect(); moveConn = nil end
		if endConn then endConn:Disconnect(); endConn = nil end
		if drag then
			drag = nil
			ctx.SetScrolling(true)
		end
	end
	trove:Add(endDrag)
	hit.InputBegan:Connect(function(input)
		local kind = input.UserInputType
		if kind ~= Enum.UserInputType.MouseButton1 and kind ~= Enum.UserInputType.Touch then return end
		if ctx.Forced(key) then return end
		endDrag()
		drag = input
		ctx.SetScrolling(false)
		fromX(input.Position.X)
		moveConn = UserInputService.InputChanged:Connect(function(other)
			if drag == nil then return end
			local mouseMove = drag.UserInputType == Enum.UserInputType.MouseButton1 and other.UserInputType == Enum.UserInputType.MouseMovement
			if other == drag or mouseMove then fromX(other.Position.X) end
		end)
		endConn = UserInputService.InputEnded:Connect(function(other)
			if drag == nil then return end
			local released = other == drag or (drag.UserInputType == Enum.UserInputType.MouseButton1 and other.UserInputType == Enum.UserInputType.MouseButton1)
			if released then endDrag() end
		end)
	end)

	-- Controller: while the track is selected, left / right change the value; Roblox does not move the selection sideways.
	local padConn = nil
	local function dropPad()
		if padConn then padConn:Disconnect(); padConn = nil end
	end
	trove:Add(dropPad)
	hit.SelectionGained:Connect(function()
		if padConn == nil then
			padConn = UserInputService.InputBegan:Connect(function(input)
				if input.KeyCode == Enum.KeyCode.DPadLeft then
					step(-1)
				elseif input.KeyCode == Enum.KeyCode.DPadRight then
					step(1)
				end
			end)
		end
	end)
	hit.SelectionLost:Connect(dropPad)
	hit.NextSelectionLeft = hit
	hit.NextSelectionRight = hit
	minusFace.NextSelectionRight = hit
	plusFace.NextSelectionLeft = hit

	local function refresh()
		local v = value()
		local frac = (v - def.min) / (def.max - def.min)
		UIKit.SetBar(fill, frac, true)
		handle.Position = UDim2.new(0, 3 + frac * (G.trackW - 6), 0.5, 0)
		valueLabel.Text = PageKit.Commas(v) .. (def.suffix or '')
		local forced = ctx.Forced(key)
		UIKit.SetButtonDisabled(minus, forced)
		UIKit.SetButtonDisabled(plus, forced)
		hit.Active = not forced
		nameLabel.TextColor3 = if forced then FORCED_COLOR else Colors.White
		valueLabel.TextColor3 = if forced then FORCED_COLOR else Colors.Gold
		if noteLabel then noteLabel.Visible = forced end
	end
	refresh()
	return rowObject(frame, lay, refresh, hit, trove)
end

-- Toggle: ON (green) / OFF (purple).
function Rows.Toggle(parent: Instance, def, ctx, order: number?)
	local G, key = ctx.G, def.key
	local trove = Trove.new()
	local note = performNote(ctx, key)
	local lay = layoutOf(def, ctx, G.toggleW, G.btn, note)
	local frame = newFrame(parent, 'Row_' .. key, ctx, lay, order)
	trove:Add(frame)
	local nameLabel, noteLabel = drawText(frame, def, ctx, lay, note)
	local box, face = PageKit.Button(frame, { name = 'Toggle', x = lay.ctlX, y = lay.ctlY, w = G.toggleW, h = G.btn, text = 'OFF', size = G.big, color = Colors.Purple, z = 9, trove = trove, sound = 'UiToggle',
		onPress = function() ctx.Set(key, not (ctx.Read(key) == true)) end })
	local function refresh()
		local on = ctx.Read(key) == true
		local forced = ctx.Forced(key)
		UIKit.SetButtonColor(box, if on then Colors.Green else Colors.Purple)
		face.Text = if on then 'ON' else 'OFF'
		UIKit.SetButtonDisabled(box, forced)
		nameLabel.TextColor3 = if forced then FORCED_COLOR else Colors.White
		if noteLabel then noteLabel.Visible = forced end
	end
	refresh()
	return rowObject(frame, lay, refresh, face, trove)
end

-- Choice: every option as a button, the current one gold.
function Rows.Choice(parent: Instance, def, ctx, order: number?)
	local G, key = ctx.G, def.key
	local trove = Trove.new()
	local widths, total = {}, 0
	for i, o in ipairs(def.options) do
		local w = math.max(G.choiceMin, PageKit.TextW(o.name, G.big) + 2 * G.choicePad)
		widths[i] = w
		total += w
	end
	total += G.gap * (#def.options - 1)
	local note = performNote(ctx, key)
	local lay = layoutOf(def, ctx, total, G.btn, note)
	local frame = newFrame(parent, 'Row_' .. key, ctx, lay, order)
	trove:Add(frame)
	local nameLabel, noteLabel = drawText(frame, def, ctx, lay, note)
	local buttons = {}
	local x = lay.ctlX
	for i, o in ipairs(def.options) do
		local c, face = PageKit.Button(frame, { name = 'Opt_' .. o.id, x = x, y = lay.ctlY, w = widths[i], h = G.btn, text = o.name, size = G.big, color = Colors.Purple, textColor = Colors.White, z = 9, trove = trove, sound = 'UiToggle',
			onPress = function() if not ctx.Forced(key) then ctx.Set(key, o.id) end end })
		buttons[i] = { id = o.id, container = c, face = face }
		x += widths[i] + G.gap
	end
	local function refresh()
		local v = ctx.Read(key)
		local forced = ctx.Forced(key)
		for _, b in ipairs(buttons) do
			local on = v == b.id
			UIKit.SetButtonColor(b.container, if on then Colors.Gold else Colors.Purple)
			b.face.TextColor3 = if forced then (if on then Colors.Gold else FORCED_COLOR) elseif on then Colors.BorderDark else Colors.White
			b.face.TextStrokeTransparency = if on and not forced then 1 else 0
			UIKit.SetButtonDisabled(b.container, forced)
		end
		nameLabel.TextColor3 = if forced then FORCED_COLOR else Colors.White
		if noteLabel then noteLabel.Visible = forced end
	end
	refresh()
	return rowObject(frame, lay, refresh, buttons[1] and buttons[1].face or nil, trove)
end

-- One key-binding row: a key cell per device column ("-" for none, "PRESS A KEY" while capturing) and a reset button that shows
-- only when a key differs from the default. columns = the list of device columns of the whole menu; an action without a
-- controller key leaves its controller cell empty.
function Rows.KeyRow(parent: Instance, action, columns, ctx, order: number?)
	local G = ctx.G
	local n = #columns
	local ctlW = n * G.cellW + n * G.gap + G.btn
	local lay = layoutOf(action, ctx, ctlW, G.btn, nil, true)
	local frame = newFrame(parent, 'Key_' .. action.id, ctx, lay, order)
	local trove = Trove.new()
	trove:Add(frame)
	local nameLabel = drawText(frame, action, ctx, lay, nil)
	local cells = {}
	local x = lay.ctlX
	for _, col in ipairs(columns) do
		if col.device == 'kb' or action.pad ~= false then
			local device = col.device
			local _, face = PageKit.Button(frame, { name = 'Key_' .. device, x = x, y = lay.ctlY, w = G.cellW, h = G.btn, text = '-', size = G.big, color = Colors.InnerFill, textColor = Colors.White, z = 9, trove = trove,
				onPress = function(_, f) ctx.Capture(action.id, device, f) end })
			table.insert(cells, { device = device, face = face })
		end
		x += G.cellW + G.gap
	end
	local resetC = PageKit.Button(frame, { name = 'Reset', x = x, y = lay.ctlY, w = G.btn, h = G.btn, text = '<', size = G.big, color = Colors.Blue, z = 9, trove = trove,
		onPress = function() ctx.ResetKey(action.id) end })
	local function refresh()
		local changed = false
		for _, cell in ipairs(cells) do
			local text
			if ctx.Capturing(action.id, cell.device) then
				text = if cell.device == 'pad' then 'PRESS A BUTTON' else 'PRESS A KEY'
			else
				text = Rows.KeyText(ctx.Keys(action.id, cell.device), G.cellW - 24, G.big)
			end
			cell.face.Text = text
			cell.face.TextSize = PageKit.Fit(text, G.big, G.big - 6, G.cellW - 24)
			if ctx.Changed(action.id, cell.device) then changed = true end
		end
		resetC.Visible = changed
	end
	refresh()
	return rowObject(frame, lay, refresh, cells[1] and cells[1].face or nil, trove)
end

-- Column heads above the key rows (same geometry as Rows.KeyRow).
function Rows.Heads(parent: Instance, columns, ctx, order: number?)
	local G = ctx.G
	local h = G.sec + G.gap * 2
	local frame = UIKit.Frame({ Name = 'KeyHeads', Size = UDim2.fromOffset(ctx.Width, h), Transparency = 1, LayoutOrder = order, ZIndex = 7, Parent = parent })
	local ctlW = #columns * G.cellW + #columns * G.gap + G.btn
	PageKit.Label(frame, { name = 'Action', text = 'ACTION', size = G.sec, color = Colors.Gold, x = G.pad, y = G.gap // 2, w = ctx.Width - ctlW - 3 * G.pad, h = G.sec + G.gap, z = 8 })
	local x = ctx.Width - G.pad - ctlW
	for _, col in ipairs(columns) do
		PageKit.Label(frame, { name = 'Col_' .. col.device, text = if col.device == 'pad' then 'CONTROLLER' else 'KEYBOARD + MOUSE', size = G.sec, color = Colors.Gold, x = x, y = G.gap // 2, w = G.cellW, h = G.sec + G.gap, align = 'Center', z = 8 })
		x += G.cellW + G.gap
	end
	return rowObject(frame, { H = h }, function() end, nil, nil)
end

-- Group title with a gold rule under it.
function Rows.Section(parent: Instance, text: string, ctx, order: number?)
	local G = ctx.G
	local h = G.sec + G.gap * 2
	local frame = UIKit.Frame({ Name = 'Section', Size = UDim2.fromOffset(ctx.Width, h), Transparency = 1, LayoutOrder = order, ZIndex = 7, Parent = parent })
	PageKit.Label(frame, { name = 'Title', text = text, size = G.sec, color = Colors.Gold, x = G.pad, y = G.gap // 2, w = ctx.Width - 2 * G.pad, h = G.sec + G.gap, z = 8 })
	UIKit.Frame({ Name = 'Rule', Position = UDim2.fromOffset(G.pad, h - 3), Size = UDim2.fromOffset(ctx.Width - 2 * G.pad, 2), Color = Colors.BorderGold, ZIndex = 8, Parent = frame })
	return rowObject(frame, { H = h }, function() end, nil, nil)
end

-- Touch layout: one button that opens the editor (UI.TouchEditor through TouchControls).
function Rows.Touch(parent: Instance, ctx, order: number?)
	local G = ctx.G
	local def = { name = 'TOUCH LAYOUT', hint = 'Drag the aim stick and the buttons where you want them. They always stay on the screen.' }
	local lay = layoutOf(def, ctx, G.touchW, G.btn, nil)
	local frame = newFrame(parent, 'Row_TouchLayout', ctx, lay, order)
	local trove = Trove.new()
	trove:Add(frame)
	drawText(frame, def, ctx, lay, nil)
	local _, face = PageKit.Button(frame, { name = 'EditTouch', x = lay.ctlX, y = lay.ctlY, w = G.touchW, h = G.btn, text = 'EDIT TOUCH LAYOUT', size = G.big, color = Colors.Blue, z = 9, trove = trove,
		onPress = function() ctx.EditTouch() end })
	return rowObject(frame, lay, function() end, face, trove)
end

Rows.Layout = layoutOf
Rows.DrawText = drawText
Rows.NewRow = newFrame
Rows.Object = rowObject

return Rows
