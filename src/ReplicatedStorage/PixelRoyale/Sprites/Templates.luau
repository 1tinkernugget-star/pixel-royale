-- Pixel grids for the PIXEL ROYALE sprite system (ARCHITECTURE section 5).
-- Every grid is an array of equal-length strings. '.' = transparent, letters = palette slots.
-- Hand-drawn hero rows use run-length text ("7.10H7." = 7 transparent, 10 H, 7 transparent).
-- Prop grids are generated from geometry below, into the same string-grid format.
local Templates = {}

-- Build a w x h grid from fn(x, y) -> letter | nil (nil = transparent).
local function build(w: number, h: number, fn)
	local rows = table.create(h)
	for y = 1, h do
		local chars = table.create(w)
		for x = 1, w do
			chars[x] = fn(x, y) or "."
		end
		rows[y] = table.concat(chars)
	end
	return rows
end

-- Expand run-length text, e.g. "3.2P1Q" -> "..PPQ".
local function rle(spec: string): string
	local out = {}
	for count, ch in string.gmatch(spec, "(%d+)(.)") do
		out[#out + 1] = string.rep(ch, tonumber(count))
	end
	return table.concat(out)
end

local function mirrorRows(rows)
	local out = {}
	for i, row in rows do
		out[i] = string.reverse(row)
	end
	return out
end

---------------------------------------------------------------------------
-- Character: 24 x 32 chibi hero (upper 24 rows + 4 leg variants of 8 rows)
---------------------------------------------------------------------------
-- Slots: S skin, H hair, P outfit primary, Q outfit secondary / pants trim,
-- B boots, E eyes, W white highlight, A belt accent.
local UPPER = {
	rle("24."),
	rle("7.10H7."),
	rle("5.14H5."),
	rle("4.16H4."),
	rle("4.16H4."),
	rle("4.16H4."),
	rle("4.5H6S5H4."),
	rle("4.2H2S1W1E4S1W1E2S2H4."),
	rle("4.2H2S2E4S2E2S2H4."),
	rle("4.2H12S2H4."),
	rle("4.2H5S2E5S2H4."),
	rle("4.3H10S3H4."),
	rle("4.4H8S4H4."),
	rle("5.5P4S5P5."),
	rle("3.2P2Q10P2Q2P3."),
	rle("3.2P1Q12P1Q2P3."),
	rle("3.2P1Q12P1Q2P3."),
	rle("3.2P14A2P3."),
	rle("3.2S1Q12P1Q2S3."),
	rle("3.2S1Q12P1Q2S3."),
	rle("5.1Q12P1Q5."),
	rle("5.1Q12P1Q5."),
	rle("5.14Q5."),
	rle("6.12Q6."),
}

local PANTS = rle("7.4Q2.4Q7.")
local BOOTS = rle("6.5B2.5B6.")
local EMPTY_ROW = rle("24.")

-- Variant 1 and 3: standing.
local LEGS_STAND = { PANTS, PANTS, PANTS, PANTS, BOOTS, BOOTS, BOOTS, EMPTY_ROW }
-- Variant 2: left foot forward (left boot low and left, right boot lifted).
local LEGS_LEFT_FWD = {
	rle("7.4Q2.4Q7."),
	rle("7.4Q2.4Q7."),
	rle("6.4Q3.4Q7."),
	rle("6.4Q3.4Q7."),
	rle("6.5B2.4Q7."),
	rle("6.5B2.5B6."),
	rle("6.5B13."),
	EMPTY_ROW,
}
-- Variant 4: right foot forward = mirror of variant 2.
local LEGS_RIGHT_FWD = mirrorRows(LEGS_LEFT_FWD)

-- Sprint and slide legs (24 x 8 like the walk legs). Drawn facing right; the _flip anims mirror them.
-- Run contact: left leg reaching down and out, right foot already lifted.
local LEGS_RUN_L = {
	rle("7.4Q2.4Q7."),
	rle("6.4Q3.4Q7."),
	rle("6.4Q3.4Q7."),
	rle("5.4Q4.5B6."),
	rle("4.5B4.5B6."),
	rle("4.5B15."),
	rle("3.6B15."),
	EMPTY_ROW,
}
local LEGS_RUN_R = mirrorRows(LEGS_RUN_L)
-- Run passing: right knee driven high (boot tucked up), left leg planted.
local LEGS_KNEE_R = {
	rle("7.4Q2.4Q7."),
	rle("7.4Q2.5Q6."),
	rle("7.4Q2.5B6."),
	rle("7.4Q2.5B6."),
	rle("6.5B13."),
	rle("6.5B13."),
	rle("6.5B13."),
	EMPTY_ROW,
}
local LEGS_KNEE_L = mirrorRows(LEGS_KNEE_R)
-- Crouch (slide entry and exit): knees bent out, boots wide.
local LEGS_CROUCH = {
	rle("7.4Q2.4Q7."),
	rle("6.5Q2.5Q6."),
	rle("5.5Q4.5Q5."),
	rle("5.4Q6.4Q5."),
	rle("4.5B6.5B4."),
	rle("4.5B6.5B4."),
	rle("3.6B6.6B3."),
	EMPTY_ROW,
}
-- Slide: under an upper body lowered 5 px. Lead leg out flat toward the slide, back leg folded under.
local LEGS_SLIDE = {
	EMPTY_ROW,
	EMPTY_ROW,
	EMPTY_ROW,
	EMPTY_ROW,
	rle("18.3Q3."),
	rle("7.4Q3.7Q2B1."),
	rle("5.6B9.3B1."),
	EMPTY_ROW,
}

-- Arm poses: { x1, x2, row, letter } edits on UPPER (left arm x4-5, right arm x20-21, hands on rows 19-20).
local ARMS = {
	-- left arm pumped forward: foreshortened, hand up at the chest
	LeftFwd = { { 4, 5, 17, "S" }, { 4, 5, 18, "S" }, { 4, 5, 19, "." }, { 4, 5, 20, "." } },
	-- left arm swung back and out
	LeftBack = { { 3, 3, 18, "P" }, { 4, 5, 19, "." }, { 4, 5, 20, "." }, { 2, 3, 19, "S" }, { 2, 3, 20, "S" } },
	-- right hand raised to hold the item up (sprint "gun up")
	RightHold = { { 20, 21, 17, "S" }, { 20, 21, 18, "S" }, { 20, 21, 19, "." }, { 20, 21, 20, "." } },
}

-- Motion anims, one table per frame: legs, dy = upper body down, dx = upper body toward the facing side (lean),
-- lift = whole frame up (airborne), arms = ARMS keys. SpriteForge also gives each frame its grip offset
-- (dx, dy - lift) so the held item follows the hands.
local MOTION = {
	-- 6-frame sprint: contact (low), knee up, airborne, then the other side. Leans 1 px into the run; the left arm
	-- pumps against the knees while the right hand holds the item up.
	run = {
		{ legs = LEGS_RUN_L, dy = 1, dx = 1, arms = { "RightHold" } },
		{ legs = LEGS_KNEE_R, dy = 0, dx = 1, arms = { "RightHold", "LeftFwd" } },
		{ legs = LEGS_KNEE_R, dy = 0, dx = 1, lift = 1, arms = { "RightHold", "LeftFwd" } },
		{ legs = LEGS_RUN_R, dy = 1, dx = 1, arms = { "RightHold" } },
		{ legs = LEGS_KNEE_L, dy = 0, dx = 1, arms = { "RightHold", "LeftBack" } },
		{ legs = LEGS_KNEE_L, dy = 0, dx = 1, lift = 1, arms = { "RightHold", "LeftBack" } },
	},
	-- slide: drop into a crouch, hold the low slide pose, rise through the crouch
	slidein = { { legs = LEGS_CROUCH, dy = 3 } },
	slide = { { legs = LEGS_SLIDE, dy = 5, arms = { "LeftBack" } } },
	slideout = { { legs = LEGS_CROUCH, dy = 2 } },
}

---------------------------------------------------------------------------
-- Props
---------------------------------------------------------------------------
local function tree()
	return build(32, 40, function(x, y)
		local dx = (x - 16.5) / 12.5
		local dy = (y - 14) / 12
		if dx * dx + dy * dy <= 1 then
			-- 3x3 leaf clusters: light on the top-left, dark toward the bottom-right.
			local cl = (x // 3 + (y // 3) * 2) % 5
			if y <= 11 and x <= 22 and (cl == 0 or cl == 1) then return "L" end
			if y >= 19 and (cl == 3 or cl == 4) then return "D" end
			if cl == 2 and x >= 8 and x <= 24 then return "D" end
			return "G"
		end
		if x >= 14 and x <= 19 and y >= 25 and y <= 38 then return "T" end
		return nil
	end)
end

local PINE_LAYERS = {
	{ top = 2, bottom = 15, w0 = 1, w1 = 9 },
	{ top = 9, bottom = 24, w0 = 2, w1 = 11.5 },
	{ top = 17, bottom = 32, w0 = 3, w1 = 13 },
}

local function pine()
	return build(28, 40, function(x, y)
		local cx = 14.5
		local result = nil
		for _, layer in PINE_LAYERS do
			if y >= layer.top and y <= layer.bottom then
				local t = (y - layer.top) / (layer.bottom - layer.top)
				local half = layer.w0 + t * (layer.w1 - layer.w0)
				if math.abs(x - cx) <= half then
					if x < cx then
						result = if y - layer.top <= 1 then "L" else "M"
					else
						result = "N"
					end
				end
			end
		end
		if result == nil and x >= 13 and x <= 16 and y >= 33 and y <= 38 then
			result = "T"
		end
		return result
	end)
end

local function rock()
	return build(24, 16, function(x, y)
		local dx = (x - 12.5) / 10.5
		local dy = (y - 9) / 6
		if dx * dx + dy * dy > 1 then return nil end
		if x <= 10 and y <= 7 then return "L" end
		if (x == 14 and y == 10) or (x == 15 and y == 11) or (x == 15 and y == 12) then return "D" end
		if x >= 16 and y >= 9 then return "D" end
		return "R"
	end)
end

local BERRIES = { ["8,11"] = true, ["13,8"] = true, ["17,12"] = true, ["11,14"] = true, ["16,15"] = true }

local function bush()
	return build(24, 18, function(x, y)
		local dx = (x - 12.5) / 10.5
		local dy = (y - 10) / 7
		if dx * dx + dy * dy > 1 then return nil end
		if BERRIES[x .. "," .. y] then return "A" end
		local n = (x * 5 + y * 7) % 8
		if y <= 9 and (n == 0 or n == 3) then return "L" end
		if y >= 13 and n == 6 then return "D" end
		return "G"
	end)
end

local function crate()
	return build(18, 18, function(x, y)
		if x < 2 or x > 17 or y < 2 or y > 17 then return nil end
		local u, v = x - 2, y - 2
		if x == 2 or x == 17 or y == 2 or y == 17 then return "D" end
		if (x == 4 or x == 15) and (y == 4 or y == 15) then return "L" end
		if y == 6 or y == 11 then return "D" end
		if u == v or u == 15 - v then return "D" end
		return "K"
	end)
end

-- Chest body (shared by both frames). Lock is 'M' in the middle.
local function chestBody(x, y)
	if x == 3 or x == 18 or y == 14 then return "D" end
	if x >= 9 and x <= 10 and y >= 9 and y <= 11 then return "M" end
	return "K"
end

local function chestClosed()
	return build(20, 16, function(x, y)
		if y == 3 then
			if x >= 5 and x <= 16 then return "K" end
			return nil
		end
		if y == 4 then
			if x >= 4 and x <= 17 then return "K" end
			return nil
		end
		if y == 5 then
			if x >= 3 and x <= 18 then return "K" end
			return nil
		end
		if y == 6 then
			if x >= 3 and x <= 18 then return "D" end
			return nil
		end
		if y >= 7 and y <= 14 and x >= 3 and x <= 18 then return chestBody(x, y) end
		return nil
	end)
end

local function chestOpen()
	return build(20, 16, function(x, y)
		if y == 2 then
			if x >= 6 and x <= 15 then return "K" end
			return nil
		end
		if y == 3 then
			if x >= 4 and x <= 17 then return "K" end
			return nil
		end
		if y == 4 then
			if x >= 3 and x <= 18 then return "D" end
			return nil
		end
		if y == 5 or y == 6 then
			if x >= 4 and x <= 17 then return "G" end
			return nil
		end
		if y == 7 then
			if x >= 3 and x <= 18 then return "D" end
			return nil
		end
		if y >= 8 and y <= 14 and x >= 3 and x <= 18 then return chestBody(x, y) end
		return nil
	end)
end

---------------------------------------------------------------------------
-- Item icons (ARCHITECTURE section 17): painted with rectangles and discs, 1-px transparent margin.
-- Later paint overwrites earlier. Outline and shading are added by SpriteForge.
---------------------------------------------------------------------------
local function painter(w: number, h: number)
	local cells = table.create(h)
	for y = 1, h do
		cells[y] = table.create(w, ".")
	end
	local p = {}
	function p.rect(x0: number, y0: number, x1: number, y1: number, ch: string)
		for y = y0, y1 do
			for x = x0, x1 do
				if cells[y] and x >= 1 and x <= w then
					cells[y][x] = ch
				end
			end
		end
	end
	function p.px(x: number, y: number, ch: string)
		p.rect(x, y, x, y, ch)
	end
	function p.disc(cx: number, cy: number, r: number, ch: string)
		for y = 1, h do
			for x = 1, w do
				if (x - cx) ^ 2 + (y - cy) ^ 2 <= r * r then
					cells[y][x] = ch
				end
			end
		end
	end
	function p.rows(): { string }
		local out = table.create(h)
		for y = 1, h do
			out[y] = table.concat(cells[y])
		end
		return out
	end
	return p
end

-- Blasters: five distinct silhouettes. R = rarity-coloured trim.
local function pixelPistol()
	local p = painter(20, 12)
	p.rect(4, 4, 15, 5, "M") -- slide
	p.rect(16, 4, 18, 5, "K") -- barrel
	p.rect(4, 6, 15, 6, "R") -- trim
	p.px(16, 3, "K") -- front sight
	p.px(18, 5, "G") -- muzzle glow
	p.rect(10, 7, 12, 7, "K") -- trigger guard
	p.rect(5, 7, 9, 9, "K") -- grip
	p.rect(5, 10, 8, 10, "K")
	return p.rows()
end

local function rapidRepeater()
	local p = painter(24, 12)
	p.rect(2, 4, 3, 5, "K") -- stock
	p.rect(4, 4, 15, 5, "M") -- receiver
	p.rect(4, 6, 15, 6, "R") -- trim
	p.rect(16, 5, 21, 5, "K") -- barrel
	p.px(22, 5, "G") -- muzzle glow
	p.rect(9, 7, 11, 10, "K") -- long magazine
	p.rect(6, 7, 8, 8, "K") -- grip
	return p.rows()
end

local function burstBlaster()
	local p = painter(26, 12)
	p.rect(2, 4, 3, 6, "K") -- butt
	p.rect(4, 4, 19, 5, "M") -- rifle body
	p.rect(6, 6, 17, 6, "R") -- trim
	p.rect(20, 5, 23, 5, "K") -- barrel
	p.px(22, 4, "G") -- burst chamber glow
	p.px(24, 5, "G") -- muzzle glow
	p.rect(11, 7, 13, 9, "K") -- magazine
	p.rect(7, 7, 9, 9, "K") -- grip
	return p.rows()
end

local function scatterCannon()
	local p = painter(26, 12)
	p.rect(3, 4, 4, 8, "K") -- stock
	p.rect(5, 3, 22, 4, "M") -- top barrel
	p.rect(5, 6, 22, 7, "M") -- bottom barrel
	p.rect(5, 5, 22, 5, "K") -- seam
	p.rect(22, 3, 23, 7, "K") -- muzzle plate
	p.px(24, 4, "G") -- openings
	p.px(24, 6, "G")
	p.rect(12, 8, 19, 9, "K") -- body block
	p.rect(12, 8, 19, 8, "R") -- trim
	p.rect(9, 8, 11, 10, "K") -- grip
	return p.rows()
end

local function longLaser()
	local p = painter(30, 10)
	p.rect(2, 5, 4, 7, "K") -- stock
	p.rect(4, 5, 12, 7, "M") -- body
	p.rect(6, 5, 7, 7, "R") -- trim band
	p.rect(8, 3, 12, 4, "K") -- scope
	p.px(12, 3, "G") -- scope lens
	p.rect(13, 6, 27, 6, "M") -- thin barrel
	p.rect(27, 5, 28, 7, "K") -- muzzle
	p.px(28, 6, "G") -- beam glow
	p.rect(9, 8, 10, 8, "K") -- grip
	return p.rows()
end

local function pickaxe()
	local p = painter(16, 16)
	for t = 0, 8 do
		p.rect(4 + t, 14 - t, 5 + t, 14 - t, "H") -- wooden handle
	end
	p.rect(3, 3, 6, 4, "M") -- left spike
	p.rect(7, 2, 12, 4, "M") -- head
	p.rect(13, 3, 13, 4, "M") -- right tip
	p.rect(12, 5, 13, 5, "H") -- collar
	return p.rows()
end

local function bandage()
	local p = painter(14, 14)
	p.disc(7, 7, 4.5, "C")
	p.disc(7, 7, 3.2, "K")
	p.disc(7, 7, 1.8, "C")
	p.rect(10, 9, 12, 12, "C") -- loose tail
	return p.rows()
end

local function medKit()
	local p = painter(16, 14)
	p.rect(5, 2, 10, 2, "D") -- handle
	p.rect(5, 3, 5, 4, "D")
	p.rect(10, 3, 10, 4, "D")
	p.rect(2, 5, 13, 12, "K") -- red box
	p.rect(2, 5, 13, 5, "D") -- lid seam
	p.rect(7, 7, 8, 10, "W") -- white cross
	p.rect(5, 8, 10, 9, "W")
	return p.rows()
end

local function flask(w: number, h: number, cx: number, cy: number, r: number, neckX0: number, neckX1: number)
	local p = painter(w, h)
	p.disc(cx, cy, r, "B") -- liquid body
	p.rect(neckX0, 3, neckX1, 4, "G") -- glass neck
	p.rect(neckX0, 2, neckX1, 2, "C") -- cork
	p.px(cx - r + 1, math.floor(cy) - 1, "W") -- highlight
	p.px(cx - r + 1, math.floor(cy), "W")
	return p
end

local function miniShield()
	local p = flask(12, 14, 6, 8.5, 4, 5, 6)
	return p.rows()
end

local function shieldPotion()
	local p = flask(14, 16, 7, 10, 5, 6, 7)
	return p.rows()
end

-- Ammo boxes: grey box with a coloured label (Light yellow, Medium green, Shells red, Heavy blue).
local function ammoBox()
	local p = painter(14, 10)
	p.rect(2, 3, 11, 8, "M")
	p.rect(2, 3, 11, 3, "K") -- lid rim
	p.rect(4, 5, 9, 7, "L") -- label
	p.rect(4, 6, 9, 6, "K") -- label stripe
	return p.rows()
end

-- Material icons (14x14): wood log stack, brick pair, steel plate with hazard band.
local function woodIcon()
	local p = painter(14, 14)
	local logs = { { 3, 12, 3, 5 }, { 2, 11, 7, 9 }, { 1, 12, 11, 13 } }
	for _, l in logs do
		local x0, x1, y0, y1 = l[1], l[2], l[3], l[4]
		p.rect(x0, y0, x1, y1, "A")
		p.rect(x0, y0, x1, y0, "L")
		p.rect(x0, y1, x1, y1, "S")
		p.rect(x1, y0, x1, y1, "F")
		p.px(x0 + 3, y0 + 1, "G")
	end
	return p.rows()
end

local function brickIcon()
	local p = painter(14, 14)
	p.rect(1, 4, 6, 9, "T")
	p.rect(1, 4, 6, 4, "h")
	p.rect(1, 9, 6, 9, "k")
	p.rect(8, 4, 13, 9, "U")
	p.rect(8, 4, 13, 4, "h")
	p.rect(8, 9, 13, 9, "k")
	p.rect(1, 10, 13, 10, "M")
	return p.rows()
end

local function metalIcon()
	local p = painter(14, 14)
	p.rect(1, 2, 12, 11, "M")
	p.rect(1, 2, 12, 2, "H")
	p.rect(1, 11, 12, 11, "K")
	for y = 5, 8 do
		for x = 1, 12 do
			p.px(x, y, ((x + y) // 2) % 2 == 0 and "Y" or "Z")
		end
	end
	for _, c in { { 3, 3 }, { 10, 3 }, { 3, 10 }, { 10, 10 } } do
		p.px(c[1], c[2], "V")
	end
	return p.rows()
end

-- MetalScrap prop (26x18): plates, a rusty plate and a pipe.
local function metalScrap()
	local p = painter(26, 18)
	p.rect(2, 11, 11, 15, "M")
	p.rect(2, 11, 11, 11, "L")
	p.rect(2, 15, 11, 15, "D")
	p.rect(10, 8, 18, 13, "R")
	p.rect(10, 8, 18, 8, "L")
	p.rect(10, 13, 18, 13, "D")
	p.rect(15, 12, 24, 16, "K")
	p.rect(15, 12, 24, 12, "L")
	p.rect(15, 16, 24, 16, "D")
	p.rect(4, 3, 22, 5, "P")
	p.rect(4, 3, 22, 3, "L")
	p.rect(21, 2, 23, 6, "D")
	p.px(9, 4, "D")
	p.px(17, 4, "D")
	p.px(5, 13, "D")
	p.px(20, 14, "D")
	return p.rows()
end

-- Walls (ARCHITECTURE section 25). Faces are 40x32, caps 40x6, drawn with flat letters and a 1-px
-- outline ring. Damage: cracks ('X') and missing chunks ('.') on the top edge; dmg2 is heavier than dmg1.
local function pointSet(list)
	local set = {}
	for _, pt in list do
		set[pt[1] .. "," .. pt[2]] = true
	end
	return set
end

local function flatten(lists)
	local out = {}
	for _, l in lists do
		for _, pt in l do
			table.insert(out, pt)
		end
	end
	return out
end

local CRACK_A = { { 12, 5 }, { 13, 6 }, { 13, 7 }, { 14, 8 }, { 14, 9 }, { 15, 10 }, { 16, 11 } }
local CRACK_B = { { 30, 18 }, { 29, 19 }, { 28, 20 }, { 28, 21 }, { 27, 22 } }
local CRACK_C = { { 6, 14 }, { 7, 15 }, { 7, 16 }, { 8, 17 }, { 9, 18 }, { 9, 19 } }
local CRACK_D = { { 22, 8 }, { 23, 9 }, { 23, 10 }, { 24, 11 } }
local CRACK_E = { { 34, 22 }, { 35, 23 }, { 35, 24 } }

local FACE_CRACKS = {
	intact = {},
	dmg1 = pointSet(flatten({ CRACK_A, CRACK_B })),
	dmg2 = pointSet(flatten({ CRACK_A, CRACK_B, CRACK_C, CRACK_D, CRACK_E })),
}
-- {x0, x1, depth}: transparent for x0..x1 and y <= depth.
local FACE_CHUNKS = {
	intact = {},
	dmg1 = { { 9, 12, 2 }, { 25, 29, 3 }, { 34, 35, 1 } },
	dmg2 = { { 3, 6, 3 }, { 9, 13, 3 }, { 16, 17, 1 }, { 19, 24, 4 }, { 30, 35, 3 }, { 37, 38, 2 } },
}

local CAP_CRACKS = {
	intact = {},
	dmg1 = pointSet({ { 12, 3 }, { 13, 3 }, { 13, 4 }, { 14, 4 }, { 26, 3 }, { 26, 4 } }),
	dmg2 = pointSet({ { 12, 3 }, { 13, 3 }, { 13, 4 }, { 14, 4 }, { 26, 3 }, { 26, 4 }, { 6, 4 }, { 7, 3 }, { 7, 4 }, { 32, 3 }, { 33, 4 }, { 34, 4 } }),
}
local CAP_CHUNKS = {
	intact = {},
	dmg1 = { { 17, 18, 1 } },
	dmg2 = { { 5, 7, 1 }, { 17, 18, 1 }, { 24, 27, 1 }, { 33, 36, 1 } },
}

local function chunkAt(chunks, x: number, y: number): boolean
	for _, c in chunks do
		if x >= c[1] and x <= c[2] and y <= c[3] then
			return true
		end
	end
	return false
end

local function wallFaceRows(state: string, baseCell)
	local cracks = FACE_CRACKS[state]
	local chunks = FACE_CHUNKS[state]
	return build(40, 32, function(x, y)
		if chunkAt(chunks, x, y) then return nil end
		if x == 1 or x == 40 or y == 1 or y == 32 then return "O" end
		if cracks[x .. "," .. y] then return "X" end
		return baseCell(x, y)
	end)
end

local function wallCapRows(state: string, baseCell)
	local cracks = CAP_CRACKS[state]
	local chunks = CAP_CHUNKS[state]
	return build(40, 6, function(x, y)
		if chunkAt(chunks, x, y) then return nil end
		if x == 1 or x == 40 or y == 1 or y == 6 then return "O" end
		if cracks[x .. "," .. y] then return "X" end
		return baseCell(x, y)
	end)
end

-- Wood face: four 8-row planks, light top edge, dark seam, staggered butt joints, grain, nails.
local JOINTS = { 13, 27, 7, 21 }
local function woodFaceCell(x: number, y: number): string
	local p = (y - 1) // 8
	local r = (y - 1) % 8 + 1
	if r == 8 then return "S" end
	if r == 1 then return "L" end
	if x == JOINTS[p + 1] then return "S" end
	if (r == 3 or r == 6) and (x * 5 + p * 11) % 13 < 4 then return "G" end
	if r == 4 and (x == 4 or x == 35) then return "N" end
	return if p % 2 == 0 then "A" else "B"
end

local function woodCapCell(x: number, y: number): string
	if y == 2 then return "L" end
	if y == 5 then return "S" end
	local offset = if y == 3 then 0 else 5
	if (x + offset) % 10 == 0 then return "S" end
	if y == 4 and (x * 3) % 11 < 3 then return "G" end
	return if (x // 10) % 2 == 0 then "A" else "B"
end

-- Brick face: running bond, 4-row courses (3 brick rows + mortar), 10-px bricks, offset every other course.
local function brickFaceCell(x: number, y: number): string
	local c = (y - 1) // 4
	local r = (y - 1) % 4 + 1
	if r == 4 then return "M" end
	local offset = (c % 2) * 5
	local pos = (x - 1 + offset) % 10
	if pos == 0 then return "M" end
	if r == 1 then return "h" end
	if r == 3 then return "k" end
	local bi = (x - 1 + offset) // 10 + c * 7
	return if bi % 3 == 0 then "r" else "R"
end

local function brickCapCell(x: number, y: number): string
	if y == 2 then return "h" end
	if y == 5 then return "k" end
	if (x - 1) % 10 == 0 then return "M" end
	return if ((x - 1) // 10) % 2 == 0 then "R" else "r"
end

-- Metal face: two plate rows around a yellow/black hazard band (rows 13..18), rivets, staggered seams.
local function metalFaceCell(x: number, y: number): string
	if y >= 13 and y <= 18 then
		return if ((x + y) // 3) % 2 == 0 then "Y" else "Z"
	end
	local upper = y <= 12
	local top = if upper then 2 else 19
	local bottom = if upper then 12 else 31
	if y == top then return "H" end
	if y == bottom then return "K" end
	if x == 20 or x == (if upper then 10 else 30) then return "S" end
	if (y == top + 2 or y == bottom - 2) and (x == 4 or x == 16 or x == 24 or x == 36) then return "V" end
	return "M"
end

local function metalCapCell(x: number, y: number): string
	if y == 2 then return "H" end
	if y == 5 then return "K" end
	if x == 10 or x == 20 or x == 30 then return "S" end
	if (y == 3 or y == 4) and (x == 5 or x == 35) then return "V" end
	return "M"
end

Templates.Items = {
	PixelPistol = { width = 20, height = 12, flip = true, frames = { pixelPistol() } },
	RapidRepeater = { width = 24, height = 12, flip = true, frames = { rapidRepeater() } },
	BurstBlaster = { width = 26, height = 12, flip = true, frames = { burstBlaster() } },
	ScatterCannon = { width = 26, height = 12, flip = true, frames = { scatterCannon() } },
	LongLaser = { width = 30, height = 10, flip = true, frames = { longLaser() } },
	Pickaxe = { width = 16, height = 16, flip = true, frames = { pickaxe() } },
	Bandage = { width = 14, height = 14, frames = { bandage() } },
	MedKit = { width = 16, height = 14, frames = { medKit() } },
	MiniShield = { width = 12, height = 14, frames = { miniShield() } },
	ShieldPotion = { width = 14, height = 16, frames = { shieldPotion() } },
	Ammo_Light = { width = 14, height = 10, frames = { ammoBox() } },
	Ammo_Medium = { width = 14, height = 10, frames = { ammoBox() } },
	Ammo_Shells = { width = 14, height = 10, frames = { ammoBox() } },
	Ammo_Heavy = { width = 14, height = 10, frames = { ammoBox() } },
	Mat_Wood = { width = 14, height = 14, frames = { woodIcon() } },
	Mat_Brick = { width = 14, height = 14, frames = { brickIcon() } },
	Mat_Metal = { width = 14, height = 14, frames = { metalIcon() } },
}

---------------------------------------------------------------------------
-- SupplyDrop prop (24 x 30): frame 1 = crate under a parachute, frame 2 = open crate with glow.
---------------------------------------------------------------------------
-- Crate body from row `top` to row 27. openTop: interior visible, no top trim.
local function drawCrate(p, top: number, openTop: boolean)
	p.rect(5, top, 18, 27, "K")
	p.rect(5, top, 5, 27, "G")
	p.rect(18, top, 18, 27, "G")
	p.rect(5, 27, 18, 27, "D")
	p.rect(5, 21, 18, 21, "G")
	p.rect(11, 20, 12, 22, "G") -- lock
	if openTop then
		p.rect(6, top, 17, top + 1, "D") -- interior
	else
		p.rect(5, top, 18, top, "G") -- top trim
	end
end

local function supplyDropClosed()
	local p = painter(24, 30)
	for y = 2, 9 do
		local t = (y - 9) / 7
		local half = 10 * math.sqrt(math.max(0, 1 - t * t))
		for x = 1, 24 do
			if math.abs(x - 12.5) <= half then
				p.px(x, y, ((x - 2) // 3) % 2 == 0 and "P" or "W")
			end
		end
	end
	for y = 10, 15 do
		p.px(5, y, "D")
		p.px(12, y, "D")
		p.px(19, y, "D")
	end
	drawCrate(p, 16, false)
	return p.rows()
end

local function supplyDropOpen()
	local p = painter(24, 30)
	for y = 4, 15 do
		for x = 2, 23 do
			local dx = (x - 12.5) / 9
			local dy = (y - 15) / 11
			local d = dx * dx + dy * dy
			if d <= 0.3 then
				p.px(x, y, "G") -- solid core glow
			elseif d <= 1 and (x + y) % 2 == 0 then
				p.px(x, y, "G") -- dithered halo
			end
		end
	end
	p.rect(9, 12, 14, 14, "W") -- bright core
	p.rect(2, 13, 4, 15, "K") -- open flaps
	p.rect(19, 13, 21, 15, "K")
	p.rect(2, 13, 4, 13, "G")
	p.rect(19, 13, 21, 13, "G")
	drawCrate(p, 16, true)
	return p.rows()
end

Templates.Character = {
	Default = {
		width = 24,
		height = 32,
		upper = UPPER,
		legs = { LEGS_STAND, LEGS_LEFT_FWD, LEGS_STAND, LEGS_RIGHT_FWD },
		arms = ARMS,
		motion = MOTION,
	},
}

Templates.Props = {
	Tree = { width = 32, height = 40, frames = { tree() } },
	PineTree = { width = 28, height = 40, frames = { pine() } },
	Rock = { width = 24, height = 16, frames = { rock() } },
	Bush = { width = 24, height = 18, frames = { bush() } },
	Crate = { width = 18, height = 18, frames = { crate() } },
	Chest = { width = 20, height = 16, frames = { chestClosed(), chestOpen() } },
	SupplyDrop = { width = 24, height = 30, frames = { supplyDropClosed(), supplyDropOpen() } },
	MetalScrap = { width = 26, height = 18, frames = { metalScrap() } },
}

-- Wall grids: Templates.Walls.Face[material](state) -> 40x32 rows, Templates.Walls.Cap[material](state) -> 40x6 rows.
Templates.Walls = {
	Face = {
		Wood = function(state: string) return wallFaceRows(state, woodFaceCell) end,
		Brick = function(state: string) return wallFaceRows(state, brickFaceCell) end,
		Metal = function(state: string) return wallFaceRows(state, metalFaceCell) end,
	},
	Cap = {
		Wood = function(state: string) return wallCapRows(state, woodCapCell) end,
		Brick = function(state: string) return wallCapRows(state, brickCapCell) end,
		Metal = function(state: string) return wallCapRows(state, metalCapCell) end,
	},
}

return Templates
