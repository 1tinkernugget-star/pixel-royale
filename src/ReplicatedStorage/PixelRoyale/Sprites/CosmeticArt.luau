-- CosmeticArt (ARCHITECTURE section 44): procedural pixel art and effect specs for cosmetics.
-- Pure and shared: no side effects at require, so it is safe on server and client and in Edit.
-- Builders return sprite sets { key, width, height, anims = { default = { buffer, ... } } }: RGBA buffers,
-- row-major, top row first, alpha 0 or 255, outlined with Palettes.Outline like the rest of the art.
-- Effect specs are plain data read by UI.PixelFx (see the spec format comments below).
local Palettes = require(script.Parent.Palettes)

local CosmeticArt = {}

local OUTLINE = Palettes.Outline
local cache = {}
-- Fixed seed: the same art and effect layout every session.
local rng = Random.new(20260)

local function rgb(r, g, b)
	return Color3.fromRGB(r, g, b)
end

local function memo(key, build)
	local hit = cache[key]
	if hit then
		return hit
	end
	local set = build()
	cache[key] = set
	return set
end

-- Canvas: w x h grid of Color3 or false (transparent). Coordinates are 1-based pixels.
local Canvas = {}
Canvas.__index = Canvas

local function newCanvas(w, h)
	return setmetatable({ w = w, h = h, px = table.create(w * h, false) }, Canvas)
end

function Canvas:get(x, y)
	if x < 1 or y < 1 or x > self.w or y > self.h then
		return false
	end
	return self.px[(y - 1) * self.w + x]
end

function Canvas:put(x, y, color)
	if x >= 1 and y >= 1 and x <= self.w and y <= self.h then
		self.px[(y - 1) * self.w + x] = color
	end
end

function Canvas:rect(x, y, w, h, color)
	for yy = y, y + h - 1 do
		for xx = x, x + w - 1 do
			self:put(xx, yy, color)
		end
	end
end

-- Point in polygon (ray casting); poly = { {u, v}, ... } in normalised coordinates (-1..1).
local function inPoly(poly, u, v)
	local inside = false
	local j = #poly
	for i = 1, #poly do
		local xi, yi = poly[i][1], poly[i][2]
		local xj, yj = poly[j][1], poly[j][2]
		if (yi > v) ~= (yj > v) and u < (xj - xi) * (v - yi) / (yj - yi) + xi then
			inside = not inside
		end
		j = i
	end
	return inside
end

local STAR = {}
for i = 0, 9 do
	local a = math.rad(-90 + i * 36)
	local r = if i % 2 == 0 then 1 else 0.45
	STAR[i + 1] = { r * math.cos(a), r * math.sin(a) }
end
local BOLT = { { 0.3, -1 }, { -0.6, 0.2 }, { -0.05, 0.2 }, { -0.35, 1 }, { 0.6, -0.25 }, { 0.05, -0.25 } }
local CROWN = { { -1, 0.7 }, { -1, -0.5 }, { -0.45, 0.1 }, { 0, -0.9 }, { 0.45, 0.1 }, { 1, -0.5 }, { 1, 0.7 } }
local FLAME = {
	{ 0, -1 }, { 0.35, -0.45 }, { 0.7, -0.05 }, { 0.75, 0.5 }, { 0.45, 0.95 },
	{ 0, 1 }, { -0.45, 0.95 }, { -0.75, 0.5 }, { -0.7, -0.05 }, { -0.35, -0.45 },
}
local GEM = { { -0.6, -0.9 }, { 0.6, -0.9 }, { 1, -0.2 }, { 0, 1 }, { -1, -0.2 } }

local SHAPE_TEST = {
	square = function(u, v)
		return math.abs(u) <= 1 and math.abs(v) <= 1
	end,
	circle = function(u, v)
		return u * u + v * v <= 1
	end,
	diamond = function(u, v)
		return math.abs(u) + math.abs(v) <= 1
	end,
	heart = function(u, v)
		local x, y = u * 1.15, -v * 1.1
		local a = x * x + y * y - 1
		return a * a * a - x * x * y * y * y <= 0
	end,
	star = function(u, v)
		return inPoly(STAR, u, v)
	end,
	bolt = function(u, v)
		return inPoly(BOLT, u, v)
	end,
	crown = function(u, v)
		return inPoly(CROWN, u, v)
	end,
	flame = function(u, v)
		return inPoly(FLAME, u, v)
	end,
	gem = function(u, v)
		return inPoly(GEM, u, v)
	end,
}

-- Fills a shape centred at (cx, cy) with radii (rx, ry), in pixel units. Pixels down-right of centre take `shade`,
-- pixels up-left take `light` (the same 2-tone rule as SpriteForge).
function Canvas:shape(kind, cx, cy, rx, ry, color, shade, light)
	local test = if type(kind) == "function" then kind else SHAPE_TEST[kind]
	for y = 1, self.h do
		for x = 1, self.w do
			local u = (x - 0.5 - cx) / rx
			local v = (y - 0.5 - cy) / ry
			if test(u, v) then
				local s = 0.6 * u + v
				local c = color
				if shade and s > 0.4 then
					c = shade
				elseif light and s < -0.6 then
					c = light
				end
				self:put(x, y, c)
			end
		end
	end
end

-- A shaded shape in one base colour: shade and light come from Palettes.Ramp.
local function paint(c, kind, cx, cy, rx, ry, color)
	local ramp = Palettes.Ramp(color)
	c:shape(kind, cx, cy, rx, ry, ramp.base, ramp.shade, ramp.light)
end

local function writePixel(buf, idx, color, alpha)
	buffer.writeu8(buf, idx, math.round(color.R * 255))
	buffer.writeu8(buf, idx + 1, math.round(color.G * 255))
	buffer.writeu8(buf, idx + 2, math.round(color.B * 255))
	buffer.writeu8(buf, idx + 3, alpha)
end

-- Outline pass: transparent pixels 4-adjacent to a filled pixel become the outline colour (when outline is true).
function Canvas:toSet(key, outline)
	local w, h = self.w, self.h
	local buf = buffer.create(w * h * 4)
	for y = 1, h do
		for x = 1, w do
			local idx = ((y - 1) * w + (x - 1)) * 4
			local c = self:get(x, y)
			if c then
				writePixel(buf, idx, c, 255)
			elseif outline and (self:get(x - 1, y) or self:get(x + 1, y) or self:get(x, y - 1) or self:get(x, y + 1)) then
				writePixel(buf, idx, OUTLINE, 255)
			end
		end
	end
	return { key = key, width = w, height = h, anims = { default = { buf } } }
end

-- Small 3x5 pixel font for the "HI!" bubble.
local FONT = {
	H = { "X.X", "X.X", "XXX", "X.X", "X.X" },
	I = { "XXX", ".X.", ".X.", ".X.", "XXX" },
	["!"] = { "X", "X", "X", ".", "X" },
	G = { "XXX", "X..", "X.X", "X.X", "XXX" },
	A = { ".X.", "X.X", "XXX", "X.X", "X.X" },
}

local function drawText(c, text, x, y, color)
	for i = 1, #text do
		local glyph = FONT[string.sub(text, i, i)]
		for row = 1, 5 do
			local line = glyph[row]
			for col = 1, #line do
				if string.sub(line, col, col) == "X" then
					c:put(x + col - 1, y + row - 1, color)
				end
			end
		end
		x += #glyph[1] + 1
	end
end

-- Pixel width of a line in the bubble font (glyph widths and 1 px gaps).
local function textWidth(text)
	local w = 0
	for i = 1, #text do
		w += #FONT[string.sub(text, i, i)][1] + 1
	end
	return w - 1
end

-- Eighth note, drawn at (ox, oy) in a canvas.
local function drawNote(c, ox, oy, color)
	paint(c, "circle", ox + 2.5, oy + 5.5, 2.5, 2, color)
	c:rect(ox + 4, oy + 1, 1, 6, color)
	c:put(ox + 5, oy + 1, color)
	c:put(ox + 6, oy + 2, color)
	c:put(ox + 6, oy + 3, color)
end

-- ---------------------------------------------------------------------------------------------
-- Sprite shapes (BuildShape): particles for PixelFx and small glyphs.
-- ---------------------------------------------------------------------------------------------
-- "bubble:GG" -> "bubble", "GG". A shape without a colon has no argument.
local function splitShape(shape)
	local base, arg = string.match(shape, "^(%a+):(.+)$")
	if base then
		return base, arg
	end
	return shape, nil
end

local SHAPE_KINDS = {
	square = true, heart = true, star = true, coin = true, note = true, bolt = true, crown = true,
	bubble = true, hand = true,
	flame = true, spark = true, soap = true, foxfire = true, foxface = true, blade = true, slash = true, halo = true,
	sun = true, bird = true,
}

-- Map sprite: rows of characters (one per pixel, '.' = transparent), colours from a char -> Color3 table.
local function mapSprite(c, rows, colors)
	for y, row in rows do
		for x = 1, #row do
			local col = colors[string.sub(row, x, x)]
			if col then
				c:put(x, y, col)
			end
		end
	end
end

-- Ring arc between radii r0..r1 and angles a0..a1 (degrees, 0 = up, 90 = right). The end at a1 is `tip`.
local function arcFill(c, cx, cy, r0, r1, a0, a1, color, tip)
	for y = 1, c.h do
		for x = 1, c.w do
			local dx, dy = x - 0.5 - cx, y - 0.5 - cy
			local d = math.sqrt(dx * dx + dy * dy)
			local a = math.deg(math.atan2(dx, -dy))
			if d >= r0 and d <= r1 and a >= a0 and a <= a1 then
				c:put(x, y, if (a - a0) / (a1 - a0) > 0.6 then tip else color)
			end
		end
	end
end

-- Extra particle and emote shapes (BuildShape). Each returns a canvas and whether it gets the outline.
local SHAPE_DRAW = {}

SHAPE_DRAW.flame = function(color)
	local c = newCanvas(9, 11)
	paint(c, "flame", 4.5, 5.5, 3.2, 4, color)
	c:put(4, 7, rgb(255, 240, 160))
	c:put(5, 7, rgb(255, 240, 160))
	return c, true
end

SHAPE_DRAW.spark = function(color)
	local c = newCanvas(5, 5)
	for i = 1, 5 do
		c:put(3, i, color)
		c:put(i, 3, color)
	end
	c:put(3, 3, rgb(255, 255, 255))
	return c, false
end

SHAPE_DRAW.soap = function(color)
	local c = newCanvas(9, 9)
	paint(c, "circle", 4.5, 4.5, 3.8, 3.8, color)
	c:put(3, 3, rgb(255, 255, 255))
	c:put(4, 3, rgb(230, 250, 255))
	return c, true
end

SHAPE_DRAW.foxfire = function(color)
	local c = newCanvas(7, 7)
	paint(c, "circle", 3.5, 3.5, 2.9, 2.9, color)
	c:put(4, 4, rgb(255, 255, 255))
	return c, true
end

-- Fox face in a blue flame (colour `color` is the flame).
SHAPE_DRAW.foxface = function(color)
	local c = newCanvas(11, 11)
	mapSprite(c, {
		"...........",
		"..B.....B..",
		".BOB...BOB.",
		".BOOBBBOOB.",
		"BOOOOOOOOOB",
		"BOKOOOOOKOB",
		"BOOOWWWOOOB",
		"BOOWWWWWOOB",
		".BOWWWWWOB.",
		"..BBBBBBB..",
		"...........",
	}, { B = color, O = rgb(255, 140, 40), W = rgb(255, 250, 240), K = rgb(40, 24, 50) })
	return c, true
end

-- Cyan swoosh of a blade (the tip is lighter).
SHAPE_DRAW.blade = function(color)
	local c = newCanvas(13, 13)
	arcFill(c, 6.5, 6.5, 4.6, 6.2, -75, 75, color, rgb(230, 255, 255))
	return c, false
end

-- Magenta slash, diagonal.
SHAPE_DRAW.slash = function(color)
	local c = newCanvas(11, 8)
	for i = 0, 8 do
		local x = 2 + i
		local y = 7 - math.floor(i * 0.6 + 0.5)
		c:put(x, y, color)
		c:put(x, y - 1, if i > 1 and i < 7 then rgb(255, 210, 255) else color)
	end
	return c, false
end

-- Halo of a rising sun: a ring with 8 rays, hollow inside so the player shows through. arg = size 1..3.
SHAPE_DRAW.halo = function(color, arg)
	local R = 5 + 3 * (tonumber(arg) or 1)
	local side = 2 * R + 5
	local c = newCanvas(side, side)
	local mid = side / 2
	local light = rgb(255, 236, 150)
	for y = 1, side do
		for x = 1, side do
			local dx, dy = x - 0.5 - mid, y - 0.5 - mid
			local d = math.sqrt(dx * dx + dy * dy)
			if d <= R and d >= R - 3 then
				c:put(x, y, if d > R - 1.2 then color else light)
			elseif d >= R + 0.5 and d <= R + 2.2 then
				local a = math.deg(math.atan2(dx, -dy))
				if math.abs(a - 45 * math.round(a / 45)) < 6 then
					c:put(x, y, light)
				end
			end
		end
	end
	return c, false
end

-- Full sun disc with rays (15x15).
SHAPE_DRAW.sun = function(color)
	local c = newCanvas(15, 15)
	paint(c, "circle", 7.5, 7.5, 4.8, 4.8, color)
	for k = 0, 7 do
		local a = math.rad(k * 45)
		for r = 6, 7 do
			c:put(math.floor(7.5 + r * math.sin(a)) + 1, math.floor(7.5 - r * math.cos(a)) + 1, color)
		end
	end
	return c, true
end

-- A bird in flight (9x5), `color` is its ink.
SHAPE_DRAW.bird = function(color)
	local c = newCanvas(9, 5)
	mapSprite(c, { ".........", "X.......X", ".XX...XX.", "...XXX...", "........." }, { X = color })
	return c, false
end

local function drawShape(shape, color, arg)
	if shape == "square" then
		local c = newCanvas(5, 5)
		c:rect(1, 1, 5, 5, color)
		return c, false
	elseif shape == "heart" then
		local c = newCanvas(7, 7)
		paint(c, "heart", 3.5, 3.5, 3.4, 3.2, color)
		return c, true
	elseif shape == "star" then
		local c = newCanvas(7, 7)
		paint(c, "star", 3.5, 3.5, 3.5, 3.5, color)
		return c, true
	elseif shape == "coin" then
		local c = newCanvas(6, 6)
		paint(c, "circle", 3, 3, 3, 3, color)
		return c, true
	elseif shape == "note" then
		local c = newCanvas(7, 8)
		drawNote(c, 0, 0, color)
		return c, true
	elseif shape == "bolt" then
		local c = newCanvas(6, 7)
		paint(c, "bolt", 3, 3.5, 3, 3.5, color)
		return c, true
	elseif shape == "crown" then
		local c = newCanvas(7, 6)
		paint(c, "crown", 3.5, 3, 3.5, 3, color)
		return c, true
	elseif shape == "bubble" then
		-- Speech bubble with "HI!" in ink. `color` is the bubble fill.
		local c = newCanvas(13, 9)
		c:rect(2, 1, 11, 7, color)
		c:rect(1, 2, 13, 5, color)
		c:rect(3, 8, 2, 1, color)
		drawText(c, arg or "HI!", math.floor((13 - textWidth(arg or "HI!")) / 2) + 1, 2, rgb(40, 28, 60))
		return c, true
	elseif shape == "hand" then
		-- Waving hand, skin colour `color`, darker heel.
		local ramp = Palettes.Ramp(color)
		local c = newCanvas(9, 9)
		c:rect(3, 5, 5, 3, color)
		c:rect(3, 8, 5, 1, ramp.shade)
		c:rect(3, 2, 1, 4, color)
		c:rect(4, 1, 1, 5, color)
		c:rect(5, 1, 1, 5, color)
		c:rect(6, 2, 1, 4, color)
		c:rect(2, 6, 1, 2, color)
		return c, true
	end
	local extra = SHAPE_DRAW[shape]
	if extra then
		return extra(color, arg)
	end
	error("[CosmeticArt] unknown shape " .. tostring(shape), 3)
end

-- BuildShape(shape, color) -> sprite set. shape: square | heart | star | coin | note | bolt | crown | bubble | hand |
-- flame | spark | soap | foxfire | foxface | blade | slash | halo:1-3 | sun | bird. `bubble:TEXT` writes TEXT in the bubble
-- (letters G, A, H, I and !), and halo:N picks the size.
-- `color` is the main colour (the bubble fill for bubble, the skin tone for hand).
function CosmeticArt.BuildShape(shape: string, color: Color3)
	local base, arg = splitShape(shape)
	assert(SHAPE_KINDS[base], "[CosmeticArt] unknown shape " .. tostring(shape))
	assert(typeof(color) == "Color3", "[CosmeticArt] BuildShape needs a Color3")
	local key = "shape:" .. shape .. ":" .. color:ToHex()
	return memo(key, function()
		local c, outline = drawShape(base, color, arg)
		return c:toSet(key, outline)
	end)
end

-- ---------------------------------------------------------------------------------------------
-- Icons (BuildIcon, 12x12): profile icons. Initial is a plain square; the UI overlays the letter.
-- ---------------------------------------------------------------------------------------------
-- Profile icons drawn from pixel maps (12x12). Each row is one line of the picture.
local ICON_MAPS = {
	Dragon = {
		rows = {
			"............", "...ddRRdd...", "..dRRYYRRd..", ".dRYyYYYYRd.", "dRYYYKKYYYRd", "dRYYYKKYYYRd",
			"RRYYYKKYYYRR", "dRYYYKKYYYRd", ".dRYYYYYYRd.", "..dRRYYRRd..", "...ddRRdd...", "............",
		},
		colors = { R = rgb(222, 62, 76), d = rgb(120, 20, 38), Y = rgb(255, 200, 60), y = rgb(255, 246, 190), K = rgb(20, 14, 30) },
	},
	Oni = {
		rows = {
			"GG........GG", "GG.RRRRRR.GG", ".GRRRRRRRRG.", "..RRWKRRKWRR", ".RRRWKRRKWRR", "RRRRRRRRRRRR",
			"RRRrWWWWrRRR", ".RRWRrrRWRR.", "..RRRRRRRR..", "...rRRRRr...", "....rr......", "............",
		},
		colors = { R = rgb(222, 62, 76), r = rgb(120, 20, 38), G = rgb(250, 192, 48), W = rgb(255, 255, 255), K = rgb(20, 14, 30) },
	},
	Fox = {
		rows = {
			"WW........WW", "WWW......WWW", "WWWW....WWWW", "WWRWWWWWWRWW", "WRRWWWWWWRRW", "WWWWKWWKWWWW",
			"WWWWWKKWWWWW", "WWWWWWWWWWWW", ".gWWWWWWWWg.", "..gWWWWWWg..", "....gggg....", "............",
		},
		colors = { W = rgb(255, 255, 255), g = rgb(196, 200, 214), R = rgb(222, 62, 76), K = rgb(20, 14, 30) },
	},
	Tv = {
		rows = {
			"..k.....k...", "...k...k....", ".SSSSSSSSSS.", ".SGGGGGGGGS.", ".SGGKGGKGGS.", ".SGGGGGGGGS.",
			".SGKGGGGKGS.", ".SGGKKKKGGS.", ".SGGGGGGGGS.", ".SSSSSSSSSS.", ".ssssssssss.", "............",
		},
		colors = { S = rgb(150, 156, 172), s = rgb(100, 106, 122), k = rgb(100, 106, 122), G = rgb(90, 210, 110), K = rgb(20, 14, 30) },
	},
	Sun = {
		rows = {
			"............", ".....YY.....", "..Y......Y..", "Y...YYYY...Y", "...YYYYYY...", "..YYYYYYYY..",
			".YYYYYYYYYY.", ".OOOOOOOOOO.", "..OOOOOOOO..", "............", "............", "............",
		},
		colors = { Y = rgb(255, 220, 60), O = rgb(255, 140, 40) },
	},
	Skull = {
		rows = {
			"............", "...WWWWWW...", "..WWWWWWWW..", ".WWWWWWWWWW.", ".WWKKWWKKWW.", ".WWKKWWKKWW.",
			".WWWWWKKWWW.", "..WWWWWWWW..", "..WKWGWKWW..", "...WWWWWW...", "............", "............",
		},
		colors = { W = rgb(240, 236, 224), K = rgb(20, 14, 30), G = rgb(255, 200, 50) },
	},
	Trophy = {
		rows = {
			"..gGGGGGGg..", ".GGGGGGGGGG.", ".GGGGYYGGGG.", ".GGYYYYYYGG.", ".GGGYYYYGGG.", "..GGGGGGGG..",
			"...gGGGGg...", "...gGGGGg...", "..gggggggg..", ".gggggggggg.", "............", "............",
		},
		colors = { G = rgb(250, 192, 48), g = rgb(170, 92, 18), Y = rgb(255, 250, 180) },
	},
	Mushroom = {
		rows = {
			"...RRRRRR...", ".RRWWRRWWRR.", ".RRRRRRRRRR.", ".RWWRRRRWWR.", ".RRRRRRRRRR.", "..wwwwwwww..",
			"...wKwwKw...", "..pwwwwwwp..", "...wwwwww...", "............", "............", "............",
		},
		colors = { R = rgb(222, 62, 76), W = rgb(255, 255, 255), w = rgb(250, 240, 220), K = rgb(20, 14, 30), p = rgb(255, 140, 180) },
	},
	Ghost = {
		rows = {
			"...WWWWWW...", "..WWWWWWWW..", ".WWWWWWWWWW.", ".WWKWWWWKWW.", ".WWWWWWWWWW.", ".pWWWWWWWWp.",
			".WWWWOOWWWW.", ".WWWWWWWWWW.", ".WWWWWWWWWW.", ".W.WW.WW.WW.", "............", "............",
		},
		colors = { W = rgb(250, 250, 255), K = rgb(20, 14, 30), O = rgb(20, 14, 30), p = rgb(255, 140, 180) },
	},
	Cat = {
		rows = {
			"OO........OO", "OOO......OOO", ".OOOOOOOOOO.", ".OKKKOOKKKO.", ".OKwKOOKwKO.", ".OKKKOOKKKO.",
			".OOOOOOOOOO.", ".OOOOpOOOOO.", "..OOOOOOOO..", "...OOOOOO...", "............", "............",
		},
		colors = { O = rgb(255, 170, 80), K = rgb(30, 28, 40), w = rgb(120, 200, 255), p = rgb(255, 140, 180) },
	},
	Vip = {
		rows = {
			"....KKKK....", "....KYYK....", "....KYWK....", "KKKKKYYKKKKK",
			".KYYYYYYYYK.", "..KYYYYYYK..", "...KYYYYK...", "..KYYKKYYK..",
			".KYK....KYK.", ".KK......KK.", "............", "............",
		},
		colors = { K = rgb(20, 14, 30), Y = rgb(255, 206, 60), W = rgb(255, 250, 230) },
	},
}

local ICON_DRAW = {
	Initial = function(c)
		c:rect(2, 2, 10, 10, rgb(86, 112, 176))
	end,
	Heart = function(c)
		paint(c, "heart", 6, 6, 5, 4.6, rgb(230, 60, 84))
	end,
	Star = function(c)
		paint(c, "star", 6, 6, 5.5, 5.5, rgb(255, 206, 60))
	end,
	Bolt = function(c)
		paint(c, "bolt", 6, 6, 5.6, 5, rgb(255, 226, 70))
	end,
	Diamond = function(c)
		paint(c, "gem", 6, 6, 5, 4.5, rgb(170, 84, 240))
	end,
	Crown = function(c)
		paint(c, "crown", 6, 6, 5, 4.5, rgb(250, 190, 50))
	end,
	Phoenix = function(c)
		paint(c, "flame", 6, 6, 5, 5.5, rgb(226, 64, 40))
		paint(c, "flame", 6, 7.2, 2.8, 3.2, rgb(255, 206, 70))
	end,
}

for name, m in ICON_MAPS do
	ICON_DRAW[name] = function(c)
		mapSprite(c, m.rows, m.colors)
	end
end

function CosmeticArt.BuildIcon(key: string)
	local draw = ICON_DRAW[key]
	assert(draw, "[CosmeticArt] unknown icon " .. tostring(key))
	local skey = "icon:" .. key
	return memo(skey, function()
		local c = newCanvas(12, 12)
		draw(c)
		return c:toSet(skey, true)
	end)
end

-- ---------------------------------------------------------------------------------------------
-- Banners (BuildBanner, w x h, no outline: they fill the whole card). Aurora has 4 frames.
-- ---------------------------------------------------------------------------------------------
-- Banner helpers. Units: one banner pixel-height is one unit, so every shape keeps its proportions at any size.
local function hash01(a, b)
	local n = (a * 92821 + b * 68917 + 1237) % 16777
	return n / 16777
end

local function lerpC(a, b, t)
	t = math.round(math.clamp(t, 0, 1) * 7) / 7 -- 8 solid bands instead of a smooth blend: pixel art
	t = math.clamp(t, 0, 1)
	return Color3.new(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
end

local function segDist(px, py, ax, ay, bx, by)
	local vx, vy = bx - ax, by - ay
	local t = math.clamp(((px - ax) * vx + (py - ay) * vy) / (vx * vx + vy * vy), 0, 1)
	local dx, dy = px - ax - vx * t, py - ay - vy * t
	return math.sqrt(dx * dx + dy * dy)
end

-- Overlay helper: fills the pixels of a disc (centre cx, cy and radius r in height units) with colorOf(dx, dy),
-- where dx, dy are measured from the centre in the same units. Used by the per-frame overlays (BANNER_PREP).
local function overlayDisc(buf, w, h, cx, cy, r, colorOf)
	local x0, x1 = math.max(1, math.floor((cx - r) * h)), math.min(w, math.ceil((cx + r) * h) + 1)
	local y0, y1 = math.max(1, math.floor((cy - r) * h)), math.min(h, math.ceil((cy + r) * h) + 1)
	for y = y0, y1 do
		local dy = (y - 0.5) / h - cy
		for x = x0, x1 do
			local dx = (x - 0.5) / h - cx
			if dx * dx + dy * dy <= r * r then
				writePixel(buf, ((y - 1) * w + (x - 1)) * 4, colorOf(dx, dy), 255)
			end
		end
	end
end

-- Palm silhouettes for Synthwave: a mask for one banner size, built once (BANNER_PREP).
local function palmMask(w, h)
	local W = w / h
	local segs = {}
	for side = 0, 1 do
		local sign = if side == 0 then 1 else -1
		local bx = if side == 0 then 0.12 * W else 0.88 * W
		local prev = { bx, 0.66 }
		for i = 1, 6 do
			local t = i / 6
			local nx, ny = bx + 0.07 * sign * t * t, 0.66 - 0.55 * t
			table.insert(segs, { prev[1], prev[2], nx, ny, 0.022 })
			prev = { nx, ny }
		end
		for _, ang in { -150, -115, -60, -10, 30 } do
			local a = math.rad(ang * sign)
			local ex, ey = prev[1] + 0.24 * math.sin(a), prev[2] - 0.24 * math.cos(a) + 0.1
			table.insert(segs, { prev[1], prev[2], ex, ey, 0.02 })
		end
	end
	local mask = table.create(w * h, false)
	for y = 1, h do
		for x = 1, w do
			local px, py = (x - 0.5) / h, (y - 0.5) / h
			for _, s in segs do
				if segDist(px, py, s[1], s[2], s[3], s[4]) < s[5] then
					mask[(y - 1) * w + x] = true
					break
				end
			end
		end
	end
	return mask
end

-- Cloud blobs as { x as a fraction of the banner width, y, radius } in height units.
local CLOUD_BACK = {
	{ 0.05, 0.25, 0.07 }, { 0.11, 0.22, 0.09 }, { 0.17, 0.27, 0.06 },
	{ 0.46, 0.18, 0.08 }, { 0.53, 0.15, 0.10 }, { 0.60, 0.21, 0.07 },
	{ 0.80, 0.28, 0.07 }, { 0.86, 0.23, 0.09 }, { 0.92, 0.29, 0.06 },
}
local CLOUD_FRONT = {
	{ 0.20, 0.64, 0.14 }, { 0.29, 0.57, 0.18 }, { 0.38, 0.65, 0.12 },
	{ 0.66, 0.67, 0.15 }, { 0.75, 0.58, 0.19 }, { 0.86, 0.68, 0.12 },
}

-- Cloud blobs are drawn by the frame overlay (BANNER_PREP.Clouds), wrapping around the banner width.

-- Invaders: two leg poses of a 9x7 bug, and a 9x5 ship.
local BUG_FRAMES = {
	{ "..#...#..", "...#####.", "..#######", ".##.#.##.", "#########", "#.#####.#", "#.#...#.#" },
	{ "..#...#..", "...#####.", "..#######", ".##.#.##.", "#########", "###...###", ".#.....#." },
}
local BUG_COLORS = { rgb(255, 90, 120), rgb(120, 240, 140), rgb(110, 200, 255) }
local SHIP_ROWS = { "....#....", "...###...", "..#####..", "#########", "#.#####.#" }

local BANNER_PAINT = {
	NightSky = function(x, y, f, w, h)
		local t = y / h
		local base = if t < 0.4 then rgb(20, 26, 64) elseif t < 0.75 then rgb(30, 36, 88) else rgb(42, 48, 112)
		if (x * 31 + y * 17) % 47 == 0 then
			return rgb(255, 250, 220)
		end
		return base
	end,
	Sunset = function(x, y, f, w, h)
		local bands = { rgb(255, 150, 70), rgb(240, 108, 96), rgb(200, 70, 140), rgb(120, 50, 130) }
		local i = math.clamp(math.floor((y - 1) / h * 4) + 1, 1, 4)
		return bands[i]
	end,
	Checker = function(x, y, f, w, h)
		if (math.floor((x - 1) / 4) + math.floor((y - 1) / 4)) % 2 == 0 then
			return rgb(124, 64, 204)
		end
		return rgb(60, 110, 220)
	end,
	Circuit = function(x, y, f, w, h)
		local hor = y % 6 == 3
		local ver = x % 10 == 5
		if hor and ver then
			return rgb(200, 255, 200)
		elseif hor or ver then
			return rgb(46, 170, 96)
		end
		return rgb(18, 34, 34)
	end,
	Royal = function(x, y, f, w, h)
		local dx = (x - 1) % 8 - 3.5
		local dy = (y - 1) % 8 - 3.5
		local d = math.abs(dx) + math.abs(dy)
		if d <= 2.5 then
			return rgb(250, 200, 70)
		elseif d <= 3.5 then
			return rgb(170, 110, 30)
		end
		return rgb(74, 28, 112)
	end,
	Aurora = function(x, y, f, w, h)
		local phase = (f - 1) * math.pi / 2
		local yBand = h * 0.35 + 3 * math.sin(x / 9 - phase)
		if math.abs(y - yBand) < 1.5 then
			return rgb(80, 240, 160)
		elseif math.abs(y - (yBand + 3.5)) < 1.2 then
			return rgb(60, 200, 220)
		elseif math.abs(y - (yBand - 3.5)) < 1.2 then
			return rgb(150, 90, 240)
		end
		return rgb(14, 18, 40)
	end,
	Synthwave = function(x, y, f, w, h, st)
		local u, v = (x - 0.5) / h, (y - 0.5) / h
		local W = w / h
		if st.palms[(y - 1) * w + x] then
			return rgb(18, 4, 34)
		end
		local hz = 0.6
		if v >= hz then
			local dz = v - hz + 0.002
			local depth = 0.12 / dz
			if (depth + (f - 1) / 6) % 1 < 0.14 or ((u - W / 2) / dz * 2) % 1 < 0.06 then
				return st.grid[y]
			end
			return st.floor[y]
		end
		local sx, sy = u - W / 2, v - 0.36
		local sky = st.sky[y]
		if math.sqrt(sx * sx + sy * sy) < 0.3 then
			if sy > 0 and (sy * 16) % 1 < math.min(0.9, 0.1 + 3 * sy) then
				return sky
			end
			return st.sun[y]
		end
		return sky
	end,
	Moon = function(x, y, f, w, h)
		local u, v = (x - 0.5) / h, (y - 0.5) / h
		local W = w / h
		-- spirit flames are drawn by the frame overlay (BANNER_PREP.Moon)
		local mx, my = W * 0.7, 0.4
		local mdx, mdy = u - mx, v - my
		if mdx * mdx + mdy * mdy < 0.13 then
			if (mdx + 0.08) ^ 2 + (mdy + 0.1) ^ 2 < 0.006 or (mdx - 0.1) ^ 2 + (mdy + 0.02) ^ 2 < 0.004 then
				return rgb(200, 198, 208)
			end
			return lerpC(rgb(252, 248, 230), rgb(208, 206, 222), (mdx + mdy + 0.4) / 0.8)
		end
		if v > 0.9 then
			return rgb(12, 12, 28)
		end
		local tx = W * 0.36
		if v > 0.58 and (math.abs(u - (tx - 0.22)) < 0.035 or math.abs(u - (tx + 0.22)) < 0.035) then
			return rgb(170, 28, 40)
		end
		if v > 0.56 and v < 0.64 and math.abs(u - tx) < 0.34 then
			return rgb(190, 34, 44)
		end
		if v > 0.7 and v < 0.74 and math.abs(u - tx) < 0.2 then
			return rgb(150, 24, 34)
		end
		if hash01(x, y) > 0.994 then
			return rgb(230, 236, 255)
		end
		return lerpC(rgb(8, 14, 44), rgb(34, 56, 128), v)
	end,
	Veteran = function(x, y, f, w, h)
		local u, v = (x - 0.5) / h, (y - 0.5) / h
		local W = w / h
		if x <= 2 or y <= 2 or x > w - 2 or y > h - 2 then
			return rgb(60, 66, 80)
		end
		for _, ry in { 0.12, 0.88 } do
			local ru, rv = (u % 0.4) - 0.2, v - ry
			if ru * ru + rv * rv < 0.0013 then
				return if ru + rv < -0.01 then rgb(236, 240, 248) else rgb(70, 76, 92)
			end
		end
		local c = lerpC(rgb(196, 204, 218), rgb(104, 112, 128), v + hash01(x, y) * 0.07)
		local sdv = v - (0.5 + (u - W / 2) * 0.35)
		if math.abs(sdv) < 0.09 then
			c = if math.abs(sdv) > 0.07 then rgb(116, 20, 30) else rgb(196, 40, 52)
		end
		local cdx = math.abs(u - W * 0.8)
		if cdx < 0.13 then
			for k = 0, 2 do
				local vy = 0.3 + k * 0.17 + 0.9 * cdx
				if math.abs(v - vy) < 0.028 then
					return if v < vy then rgb(255, 214, 96) else rgb(176, 118, 26)
				end
			end
		end
		for j = 0, 2 do
			if math.abs(v - (0.12 + 0.09 * j + 0.5 * u)) < 0.007 and u > 0.05 * W and u < 0.6 * W and hash01(j, math.floor(u * 30)) > 0.15 then
				return rgb(64, 70, 84)
			end
		end
		return c
	end,
	Vip = function(x, y, f, w, h)
		local u, v = (x - 0.5) / h, (y - 0.5) / h
		local W = w / h
		if x <= 2 or y <= 2 or x > w - 2 or y > h - 2 then
			return rgb(246, 196, 64)
		end
		local s = 0.2
		local fu, fv = (u % s) / s - 0.5, (v % s) / s - 0.5
		local m = math.abs(fu) + math.abs(fv)
		local c = if m < 0.3 then rgb(232, 180, 64) elseif m < 0.36 then rgb(120, 84, 24) else rgb(24, 14, 30)
		local uc, vc = (u - W / 2) / 0.22, (v - 0.5) / 0.3
		if math.abs(uc) <= 1 and math.abs(vc) <= 1 and inPoly(CROWN, uc, vc) then
			c = if vc > 0.3 then rgb(190, 130, 30) else rgb(252, 210, 84)
			if uc * uc + (vc - 0.2) ^ 2 < 0.02 then
				c = rgb(230, 60, 80)
			end
		end
		if math.abs((u + v * 0.5) - ((f - 1) / 6 * (W + 0.6) - 0.3)) < 0.05 then
			c = lerpC(c, rgb(255, 250, 220), 0.55)
		end
		return c
	end,
	Clouds = function(x, y, f, w, h)
		local u, v = (x - 0.5) / h, (y - 0.5) / h
		local W = w / h
		-- clouds are drawn by the frame overlay (BANNER_PREP.Clouds)
		return lerpC(rgb(104, 176, 244), rgb(184, 226, 255), v)
	end,
}

local BANNER_FRAMES = { Aurora = 4, Dragon = 4, Synthwave = 6, Moon = 4, Dawn = 6, Vip = 6, Clouds = 4, Lava = 8, Invaders = 4 }

-- Per-size preparation for painters that need a mask: BANNER_PREP[key](w, h) -> state passed as the last argument.
local BANNER_PREP = {
	-- Clouds: two layers of blobs, wrapping around the width; the back layer moves half as fast as the front.
	Clouds = function(w, h)
		local W = w / h
		local function layer(list, speed, shade, light)
			return function(f, buf)
				local off = (f - 1) / 4 * speed * W
				for _, c in list do
					local cx = (c[1] * W + off) % W
					for k = -1, 1 do
						local px = cx + k * W
						if px + c[3] > 0 and px - c[3] < W then
							overlayDisc(buf, w, h, px, c[2], c[3], function(dx, dy)
								if dy > c[3] * 0.35 then
									return shade
								end
								return light
							end)
						end
					end
				end
			end
		end
		local back = layer(CLOUD_BACK, 1, rgb(196, 220, 244), rgb(236, 248, 255))
		local front = layer(CLOUD_FRONT, 2, rgb(196, 218, 242), rgb(255, 255, 255))
		return {
			draw = function(f, buf)
				back(f, buf)
				front(f, buf)
			end,
		}
	end,
	-- Moon: five spirit flames rise in the overlay.
	Moon = function(w, h)
		local W = w / h
		return {
			draw = function(f, buf)
				for i = 1, 5 do
					local p = ((f - 1) / 4 + hash01(i, 7)) % 1
					local fx = W * (0.1 + 0.2 * (i - 1)) + 0.04 * math.sin(p * 6.2832 + i)
					local fy = 0.95 - p * 0.9
					overlayDisc(buf, w, h, fx, fy, 0.04, function(dx, dy)
						if dx * dx + dy * dy < 0.0004 then
							return rgb(240, 250, 255)
						end
						return rgb(90, 190, 255)
					end)
				end
			end,
		}
	end,
	Synthwave = function(w, h)
		local hz = 0.6
		local sky, grid, floor, sun = {}, {}, {}, {}
		for y = 1, h do
			local v = (y - 0.5) / h
			sky[y] = lerpC(rgb(70, 22, 120), rgb(230, 96, 110), v / hz)
			local dz = v - hz + 0.002
			grid[y] = lerpC(rgb(255, 120, 214), rgb(200, 40, 150), dz / 0.5)
			floor[y] = lerpC(rgb(70, 14, 100), rgb(20, 4, 44), dz / 0.4)
			sun[y] = lerpC(rgb(255, 232, 110), rgb(255, 84, 150), (v - 0.06) / 0.5)
		end
		return { palms = palmMask(w, h), sky = sky, grid = grid, floor = floor, sun = sun }
	end,
}

-- Banners on a cell grid: one cell = p whole pixels (about 40 cells high), so thin lines survive at every size.
-- CELL_BANNER[key](w, h, g) returns at(X, Y, f) -> colour for the 0-based cell X, Y; g = { p, w, h, c, put, rect, frame }.
local function cellGrid(w, h)
	local p = math.max(1, h // 40)
	local g = { p = p, w = math.ceil(w / p), h = math.ceil(h / p), c = {} }
	function g.put(X, Y, col)
		if X >= 0 and Y >= 0 and X < g.w and Y < g.h then
			g.c[Y * g.w + X] = col
		end
	end
	function g.rect(X, Y, W, H, col)
		for yy = Y, Y + H - 1 do
			for xx = X, X + W - 1 do
				g.put(xx, yy, col)
			end
		end
	end
	function g.frame(X, Y, W, H, col)
		g.rect(X, Y, W, 1, col)
		g.rect(X, Y + H - 1, W, 1, col)
		g.rect(X, Y, 1, H, col)
		g.rect(X + W - 1, Y, 1, H, col)
	end
	return g
end

-- Row bands: n solid colours from top to bottom.
local function bandRows(h, list)
	local rows = {}
	for y = 0, h - 1 do
		rows[y] = math.clamp(math.floor(y / h * #list) + 1, 1, #list)
	end
	return rows
end

local BUG_A = { -- one-eyed jelly
	"....l....", "....#....", "..#####..", ".##www##.", ".##wkw##.", ".#######.", "..#####..", ".#..#..#.",
}
local BUG_B = { -- spotted beetle
	"..#...#..", "...###...", ".##lkl##.", "##w#k#w##", "####k####", "#w##k##w#", ".###k###.", "..#...#..",
}
local BUG_C = { -- moth
	"#.......#", "##..#..##", "#l#w#w#l#", "#l##k##l#", ".###k###.", "..##k##..", ".##.#.##.", "....#....",
}

local CELL_BANNER = {
	Dawn = function(_, _, g)
		local W, H = g.w, g.h
		local cx, hy, R = W // 2, math.floor(H * 0.74), math.floor(H * 0.44)
		local sky = {
			rgb(52, 28, 112), rgb(84, 38, 146), rgb(138, 48, 166), rgb(200, 62, 154), rgb(242, 100, 124), rgb(255, 150, 96),
			rgb(255, 200, 104), rgb(255, 228, 150),
		}
		local rows = bandRows(hy, { 1, 2, 3, 4, 5, 6, 7 })
		local far, near = {}, {}
		for X = 0, W - 1 do
			local n = X // 4
			local d = math.abs(X - cx) / (W / 2)
			far[X] = hy - 1 - math.floor(d * H * 0.2) - math.floor(hash01(n, 3) * 4)
			near[X] = hy + math.floor(H * 0.12) - math.floor(d * H * 0.16) - math.floor(hash01(n, 11) * 3)
		end
		return function(X, Y, f)
			if Y >= near[X] then
				return if Y == near[X] then rgb(112, 50, 148) else rgb(38, 18, 74)
			elseif Y >= far[X] then
				return if Y == far[X] then rgb(255, 150, 170) else rgb(122, 48, 146)
			end
			for i = 0, 2 do -- birds
				local bx = cx - R - 14 + i * 7 + f
				local by = 6 + (i * 3) % 5
				local dx = math.abs(X - bx)
				if dx <= 2 and Y == by - (if (f + i) % 2 == 0 then dx // 2 else 1 - dx // 2) then
					return rgb(44, 20, 70)
				end
			end
			local dx, dy = X - cx + 0.5, Y - hy + 0.5
			local d2 = dx * dx + dy * dy
			if d2 < R * R then
				local k = (Y - (hy - R)) / R
				return if k < 0.36 then rgb(255, 253, 220) elseif k < 0.7 then rgb(255, 236, 138) else rgb(255, 204, 84)
			elseif d2 < (R + 2) * (R + 2) then
				return rgb(255, 222, 130)
			end
			local row = rows[Y]
			local a = (math.atan2(dx, -dy) / math.pi * 10 + (f - 1) / 3) % 2
			if a < 1 then
				return sky[math.min(row + 1, 8)]
			end
			if row <= 2 and hash01(X, Y) > 0.985 then
				return rgb(236, 220, 255)
			end
			return sky[row]
		end
	end,
	Lava = function(_, _, g)
		local W, H = g.w, g.h
		local n = math.max(4, W // 24)
		local near = {}
		local blobs = {}
		for i = 1, n do
			blobs[i] = {
				x = (i - 0.5) * W / n + (hash01(i, 5) - 0.5) * 8,
				r = 5 + hash01(i, 9) * 4,
				mid = H * (0.36 + 0.3 * hash01(i, 2)),
				amp = H * (0.16 + 0.14 * hash01(i, 7)),
				ph = hash01(i, 4) * 6.283,
			}
		end
		for X = 0, W - 1 do
			near[X] = {}
			for _, b in blobs do
				if math.abs(b.x - X) < 26 then
					table.insert(near[X], b)
				end
			end
		end
		local bg = { rgb(44, 12, 78), rgb(62, 14, 92), rgb(84, 18, 100), rgb(112, 24, 100), rgb(144, 32, 92) }
		local rows = bandRows(H, bg)
		return function(X, Y, f)
			local v = (5 / (H + 1 - Y)) ^ 2 + (3.5 / (Y + 2)) ^ 2
			for _, b in near[X] do
				local dx = X - b.x
				local dy = Y - (b.mid + b.amp * math.sin(b.ph + f * 0.7854))
				v += b.r * b.r / (dx * dx + dy * dy + 1)
			end
			if v > 2.7 then
				return rgb(255, 244, 166)
			elseif v > 1.6 then
				return rgb(255, 178, 56)
			elseif v > 1.08 then
				return rgb(250, 108, 44)
			elseif v > 0.92 then
				return rgb(196, 40, 70)
			end
			return bg[rows[Y]]
		end
	end,
	Dragon = function(_, _, g)
		local W, H = g.w, g.h
		local cx, cy, R = W // 2, math.floor(H * 0.48), 17
		local icon = CosmeticArt.BuildIcon("Dragon")
		local buf = icon.anims.default[1]
		return function(X, Y, f)
			local dx, dy = X - cx + 0.5, Y - cy + 0.5
			local d2 = dx * dx + dy * dy
			if d2 < R * R then
				if d2 >= (R - 2) * (R - 2) then
					return if dx + dy < -6 then rgb(255, 240, 160) elseif dx + dy < 10 then rgb(250, 190, 60) else rgb(184, 112, 28)
				end
				local ix, iy = (X - cx + icon.width) // 2, (Y - cy + icon.height) // 2
				if ix >= 0 and iy >= 0 and ix < icon.width and iy < icon.height then
					local o = (iy * icon.width + ix) * 4
					if buffer.readu8(buf, o + 3) > 0 then
						return rgb(buffer.readu8(buf, o), buffer.readu8(buf, o + 1), buffer.readu8(buf, o + 2))
					end
				end
				return if d2 < 110 then rgb(86, 14, 30) else rgb(52, 8, 22)
			end
			local n = X // 3
			local flame = 4 + math.floor(3 * math.sin(n * 1.7 + f * 1.571) + 3.4 * hash01(n, f))
			local up = H - 1 - Y
			if up < flame then
				return if up < flame - 5 then rgb(255, 240, 150) elseif up < flame - 2 then rgb(255, 178, 50) else rgb(246, 96, 34)
			end
			local row = Y // 5
			local ox, oy = (X + (row % 2) * 5) % 10 - 4.5, Y % 5
			local r2 = ox * ox + oy * oy * 1.1
			if r2 > 21 then
				return rgb(70, 8, 22)
			elseif r2 > 12 then
				return rgb(206, 48, 38)
			end
			return if oy < 2 and ox < 0 then rgb(176, 32, 36) else rgb(142, 20, 32)
		end
	end,
	Blueprint = function(_, _, g)
		local W, H = g.w, g.h
		local cx, cy = W // 2, H // 2
		local white, pale, gold = rgb(240, 248, 255), rgb(170, 206, 246), rgb(255, 204, 90)
		local function merlons(x0, y, count)
			for i = 0, count - 1 do
				g.frame(x0 + i * 6, y - 3, 4, 4, white)
			end
		end
		g.frame(cx - 30, cy - 4, 61, 17, white)
		merlons(cx - 16, cy - 4, 6)
		for _, tx in { cx - 32, cx + 19 } do
			g.rect(tx, cy - 11, 14, 24, rgb(30, 80, 152))
			g.frame(tx, cy - 11, 14, 24, white)
			merlons(tx, cy - 11, 3)
			g.frame(tx + 5, cy - 5, 4, 6, pale)
		end
		g.frame(cx - 4, cy + 3, 9, 10, gold)
		g.put(cx + 2, cy + 8, gold)
		for i = 0, 5 do
			g.rect(cx - 16 + i * 5 + (i % 2) * 2, cy - 1 + (i % 3) * 4, 3, 1, pale)
		end
		g.rect(cx - 32, cy + 16, 65, 1, pale)
		for _, ax in { cx - 32, cx + 32 } do
			g.rect(ax, cy + 14, 1, 5, pale)
		end
		for _, side in { -1, 1 } do -- details beside the fort; wide banners show more of them
			local a = cx + side * 48
			for i = 0, 15 do
				local t = i / 16 * 6.2832
				g.put(a + math.round(7 * math.cos(t)), cy + math.round(7 * math.sin(t)), white)
			end
			if side == 1 then
				g.rect(a, cy - 5, 1, 11, pale)
				for i = 0, 3 do
					g.rect(a - i // 2, cy - 5 + i, 1 + i // 2 * 2, 1, gold)
				end
			else
				g.rect(a - 6, cy, 13, 1, pale)
				g.rect(a, cy - 6, 1, 13, pale)
				g.frame(a - 2, cy - 2, 5, 5, gold)
			end
			for k = 0, 2 do
				local x0 = cx + side * (78 + k * 30) - 11
				g.frame(x0, cy - 10, 23, 20, white)
				for r = 1, 3 do
					g.rect(x0, cy - 10 + r * 5, 23, 1, pale)
					g.rect(x0 + (if r % 2 == 0 then 6 else 12), cy - 10 + (r - 1) * 5, 1, 5, pale)
				end
				g.rect(x0, cy + 13, 23, 1, gold)
			end
		end
		return function(X, Y)
			local c = g.c[Y * W + X]
			if c then
				return c
			end
			if X % 32 == 4 or Y % 32 == 4 then
				return rgb(74, 126, 200)
			elseif X % 8 == 4 or Y % 8 == 4 then
				return rgb(42, 94, 168)
			end
			return rgb(30, 80, 152)
		end
	end,
	Invaders = function(_, _, g)
		local W, H = g.w, g.h
		local kinds = {
			{ BUG_A, { ["#"] = rgb(70, 214, 190), l = rgb(255, 240, 130), w = rgb(255, 255, 255), k = rgb(20, 22, 50) } },
			{ BUG_B, { ["#"] = rgb(255, 104, 104), l = rgb(255, 206, 160), w = rgb(70, 20, 50), k = rgb(70, 20, 50) } },
			{ BUG_C, { ["#"] = rgb(168, 116, 255), l = rgb(255, 170, 240), w = rgb(255, 240, 130), k = rgb(74, 40, 140) } },
		}
		local cols = (W - 6) // 13
		local x0 = (W - cols * 13 + 4) // 2 - 1
		local y0 = (H - 3 * 12 + 4) // 2
		local rows = bandRows(H, { 1, 2, 3, 4 })
		local bg = { rgb(10, 10, 34), rgb(14, 14, 44), rgb(20, 18, 56), rgb(30, 22, 70) }
		return function(X, Y, f)
			local px = X - x0 - (if f == 3 then 2 elseif f == 1 then 0 else 1)
			local c = px // 13
			if c >= 0 and c < cols then
				local py = Y - y0 + (c + f) % 2
				local r = py // 12
				if r >= 0 and r < 3 then
					local kind = kinds[r + 1]
					local line = kind[1][py % 12 + 1]
					local ch = if line then string.sub(line, px % 13 + 1, px % 13 + 1) else ""
					local col = kind[2][ch]
					if col then
						return col
					end
				end
			end
			local star = hash01(X * 3, Y * 7)
			if star > 0.985 then
				return if (math.floor(star * 5000) + f) % 4 == 0 then rgb(255, 255, 255) else rgb(112, 112, 176)
			end
			return bg[rows[Y]]
		end
	end,
}
for key, make in CELL_BANNER do
	BANNER_PREP[key] = function(w, h)
		local g = cellGrid(w, h)
		return { p = g.p, at = make(w, h, g) }
	end
	BANNER_PAINT[key] = function(x, y, f, _, _, st)
		return st.at((x - 1) // st.p, (y - 1) // st.p, f)
	end
end

function CosmeticArt.BuildBanner(key: string, w: number, h: number)
	local paint = BANNER_PAINT[key]
	assert(paint, "[CosmeticArt] unknown banner " .. tostring(key))
	assert(w >= 2 and h >= 2 and w <= 512 and h <= 512, "[CosmeticArt] banner size out of range")
	w = math.floor(w)
	h = math.floor(h)
	local skey = "banner:" .. key .. ":" .. w .. "x" .. h
	return memo(skey, function()
		local frames = {}
		local st = if BANNER_PREP[key] then BANNER_PREP[key](w, h) else nil
		for f = 1, BANNER_FRAMES[key] or 1 do
			local buf = buffer.create(w * h * 4)
			for y = 1, h do
				for x = 1, w do
					writePixel(buf, ((y - 1) * w + (x - 1)) * 4, paint(x, y, f, w, h, st), 255)
				end
			end
			if st and st.draw then
				st.draw(f, buf)
			end
			frames[f] = buf
		end
		return { key = skey, width = w, height = h, anims = { default = frames } }
	end)
end

-- ---------------------------------------------------------------------------------------------
-- Effect icons (BuildEffectIcon(kind, key), 16x16) for locker cards.
-- ---------------------------------------------------------------------------------------------
local SKIN = rgb(240, 186, 140)
local GOLD = rgb(255, 200, 50)
local RED = rgb(240, 70, 90)
local PINK = rgb(255, 140, 180)
local YELLOW = rgb(255, 230, 70)
local GREEN = rgb(90, 210, 110)
local BLUE = rgb(70, 150, 255)
local PURPLE = rgb(160, 90, 230)
local CYAN = rgb(90, 220, 240)
local ORANGE = rgb(255, 140, 40)

-- Copies the set pixels of canvas `src` onto `dst` at offset (ox, oy).
local function blit(dst, src, ox, oy)
	for y = 1, src.h do
		for x = 1, src.w do
			local col = src:get(x, y)
			if col then
				dst:put(x + ox, y + oy, col)
			end
		end
	end
end

local EMOTE_ICON = {
	Wave = function(c)
		local ramp = Palettes.Ramp(SKIN)
		c:rect(5, 9, 7, 5, SKIN)
		c:rect(5, 13, 7, 1, ramp.shade)
		c:rect(5, 5, 2, 5, SKIN)
		c:rect(7, 4, 2, 6, SKIN)
		c:rect(9, 5, 2, 5, SKIN)
		c:rect(3, 10, 2, 3, SKIN)
		c:put(13, 4, YELLOW)
		c:put(14, 6, YELLOW)
		c:put(13, 8, YELLOW)
	end,
	Hop = function(c)
		for y = 2, 8 do
			local hw = y - 2
			c:rect(8 - hw, y, 2 * hw + 1, 1, GREEN)
		end
		c:rect(6, 9, 4, 4, GREEN)
		c:put(2, 14, rgb(190, 190, 200))
		c:put(4, 13, rgb(190, 190, 200))
		c:put(12, 13, rgb(190, 190, 200))
		c:put(14, 14, rgb(190, 190, 200))
	end,
	Spin = function(c)
		for y = 1, 16 do
			for x = 1, 16 do
				local d = math.sqrt((x - 8.5) ^ 2 + (y - 8.5) ^ 2)
				if d >= 5.5 and d <= 7 then
					c:put(x, y, PURPLE)
				end
			end
		end
		paint(c, "star", 8, 8, 3.2, 3.2, GOLD)
	end,
	Groove = function(c)
		drawNote(c, 4, 3, PINK)
		drawNote(c, 9, 7, CYAN)
	end,
	PixelParty = function(c)
		drawNote(c, 4, 4, PINK)
		local dots = { { 11, 2, YELLOW }, { 13, 5, CYAN }, { 12, 10, GREEN }, { 2, 12, PURPLE }, { 9, 13, ORANGE }, { 14, 13, PINK }, { 7, 1, BLUE } }
		for _, d in dots do
			c:rect(d[1], d[2], 1, 2, d[3])
		end
	end,
	BladeDance = function(c)
		arcFill(c, 7.5, 7.5, 5, 6.8, -90, 90, CYAN, rgb(230, 255, 255))
		for i = 0, 8 do
			c:put(4 + i, 12 - i, rgb(230, 60, 220))
		end
		c:put(8, 8, rgb(255, 255, 255))
	end,
	Sunrise = function(c)
		paint(c, "circle", 8, 11, 4.8, 4.8, GOLD)
		c:rect(1, 12, 16, 1, rgb(255, 120, 60))
		for k = -2, 2 do
			local a = math.rad(k * 35)
			for r = 6, 7 do
				c:put(math.floor(8 + r * math.sin(a)) + 1, math.floor(11 - r * math.cos(a)) + 1, GOLD)
			end
		end
		c:put(2, 4, GOLD)
		c:put(14, 3, GOLD)
	end,
	GG = function(c)
		paint(c, "circle", 8, 7, 6.4, 5, YELLOW)
		c:rect(4, 11, 2, 2, YELLOW)
		drawText(c, "GG", 5, 5, rgb(40, 28, 60))
	end,
	Laugh = function(c)
		local ink = rgb(40, 28, 60)
		paint(c, "circle", 8, 8, 6.5, 6.5, YELLOW)
		c:put(4, 6, ink)
		c:put(5, 5, ink)
		c:put(6, 6, ink)
		c:put(10, 6, ink)
		c:put(11, 5, ink)
		c:put(12, 6, ink)
		c:rect(5, 9, 7, 3, ink)
		c:rect(6, 11, 5, 1, PINK)
		c:put(2, 9, BLUE)
		c:put(14, 9, BLUE)
	end,
}

local ELIM_ICON = {
	Poof = function(c)
		local grey = rgb(176, 180, 192)
		paint(c, "circle", 5, 9, 3.5, 3, grey)
		paint(c, "circle", 10, 8, 4, 3.5, grey)
		paint(c, "circle", 8, 11, 3.5, 3, grey)
	end,
	PixelPop = function(c)
		local dots = { { 2, 3, RED }, { 6, 2, YELLOW }, { 12, 3, CYAN }, { 3, 8, GREEN }, { 13, 8, PURPLE }, { 7, 7, ORANGE }, { 5, 12, PINK }, { 11, 12, BLUE } }
		for _, d in dots do
			c:rect(d[1], d[2], 2, 2, d[3])
		end
	end,
	Hearts = function(c)
		paint(c, "heart", 5, 6, 3.5, 3.2, RED)
		paint(c, "heart", 11, 10, 3.5, 3.2, PINK)
		paint(c, "heart", 9, 2.5, 2.2, 2, rgb(255, 180, 200))
	end,
	Lightning = function(c)
		paint(c, "bolt", 8, 8, 5.5, 7, YELLOW)
	end,
	CoinBurst = function(c)
		paint(c, "circle", 4, 5, 2.6, 2.6, GOLD)
		paint(c, "circle", 11, 4, 2.4, 2.4, GOLD)
		paint(c, "circle", 8, 10, 3.2, 3.2, GOLD)
		paint(c, "circle", 3, 12, 2, 2, GOLD)
	end,
	BlackHole = function(c)
		paint(c, "circle", 8, 8, 6.5, 6.5, rgb(60, 24, 90))
		for i = 0, 11 do
			local a = math.rad(i * 30)
			c:put(math.floor(8.5 + 6 * math.cos(a)), math.floor(8.5 + 6 * math.sin(a)), PURPLE)
		end
		for i = 0, 5 do
			local a = math.rad(i * 60 + 30)
			c:put(math.floor(8.5 + 3 * math.cos(a)), math.floor(8.5 + 3 * math.sin(a)), rgb(230, 200, 255))
		end
	end,
	Inferno = function(c)
		paint(c, "flame", 8, 8, 5, 7, ORANGE)
		paint(c, "flame", 8, 10, 2.8, 4.5, YELLOW)
		c:put(2, 3, YELLOW)
		c:put(14, 4, ORANGE)
		c:put(3, 12, RED)
		c:put(13, 11, YELLOW)
	end,
	Spirit = function(c)
		blit(c, SHAPE_DRAW.foxface(BLUE), 3, 0)
		for i = 0, 11 do
			c:put(8 + math.floor(3 * math.sin(i * 0.9) + 0.5), 15 - math.floor(i * 0.5), if i % 2 == 0 then BLUE else rgb(235, 250, 255))
		end
	end,
	Sunburst = function(c)
		for k = 0, 7 do
			local a = math.rad(k * 45)
			for r = 5, 7 do
				c:put(math.floor(8 + r * math.sin(a)) + 1, math.floor(8 - r * math.cos(a)) + 1, GOLD)
			end
		end
		paint(c, "circle", 8, 8, 4, 4, rgb(255, 224, 110))
		c:put(3, 3, rgb(255, 255, 255))
		c:put(13, 13, rgb(255, 255, 255))
	end,
	Bubbles = function(c)
		local soap = rgb(150, 225, 255)
		blit(c, SHAPE_DRAW.soap(soap), 0, 0)
		blit(c, SHAPE_DRAW.soap(soap), 6, 6)
		c:put(13, 2, rgb(200, 240, 255))
		c:put(2, 14, rgb(200, 240, 255))
		c:put(13, 14, rgb(200, 240, 255))
	end,
}

local VICTORY_ICON = {
	GoldRain = function(c)
		paint(c, "circle", 3, 4, 1.6, 1.6, GOLD)
		paint(c, "circle", 8, 2, 1.6, 1.6, GOLD)
		paint(c, "circle", 12, 6, 1.6, 1.6, GOLD)
		paint(c, "circle", 5, 10, 1.6, 1.6, GOLD)
		paint(c, "circle", 10, 12, 1.6, 1.6, GOLD)
		paint(c, "circle", 14, 11, 1.4, 1.4, GOLD)
	end,
	Confetti = function(c)
		local bits = {
			{ 2, 2, RED }, { 6, 1, YELLOW }, { 10, 3, GREEN }, { 14, 2, BLUE }, { 4, 6, PURPLE }, { 8, 6, PINK },
			{ 12, 8, ORANGE }, { 2, 10, CYAN }, { 6, 12, YELLOW }, { 10, 11, RED }, { 14, 13, GREEN }, { 8, 14, BLUE },
		}
		for _, b in bits do
			c:rect(b[1], b[2], 1, 2, b[3])
		end
	end,
	Fireworks = function(c)
		c:put(8, 8, rgb(255, 240, 160))
		for k = 0, 7 do
			local a = math.rad(k * 45)
			local col = if k % 2 == 0 then ORANGE else RED
			for r = 3, 6 do
				c:put(math.floor(8.5 + r * math.cos(a)), math.floor(8.5 + r * math.sin(a)), col)
			end
		end
	end,
	Rainbow = function(c)
		local bands = { rgb(255, 70, 70), rgb(255, 150, 50), YELLOW, GREEN, BLUE }
		for k = 1, 5 do
			local radius = 3 + (k - 1) * 1.2
			for deg = 180, 360, 6 do
				local a = math.rad(deg)
				c:put(math.floor(8.5 + radius * math.cos(a)), math.floor(12.5 + radius * math.sin(a)), bands[k])
			end
		end
	end,
	CrownFall = function(c)
		paint(c, "crown", 8, 8, 6.5, 5, GOLD)
	end,
	Supernova = function(c)
		paint(c, "star", 8, 8, 6.5, 6.5, GOLD)
		for i = 0, 11 do
			local a = math.rad(i * 30)
			c:put(math.floor(8.5 + 7.5 * math.cos(a)), math.floor(8.5 + 7.5 * math.sin(a)), ORANGE)
		end
	end,
	NewDawn = function(c)
		paint(c, "circle", 8, 8, 4.4, 4.4, GOLD)
		for k = 0, 7 do
			local a = math.rad(k * 45)
			for r = 6, 7 do
				c:put(math.floor(8 + r * math.sin(a)) + 1, math.floor(8 - r * math.cos(a)) + 1, YELLOW)
			end
		end
		c:put(3, 3, rgb(40, 28, 60))
		c:put(4, 4, rgb(40, 28, 60))
		c:put(5, 3, rgb(40, 28, 60))
		c:put(12, 2, rgb(40, 28, 60))
		c:put(13, 3, rgb(40, 28, 60))
	end,
	Bubbles = function(c)
		local soap = rgb(150, 225, 255)
		blit(c, SHAPE_DRAW.soap(soap), 5, 0)
		blit(c, SHAPE_DRAW.soap(soap), 0, 6)
		blit(c, SHAPE_DRAW.soap(soap), 7, 8)
		c:put(2, 2, rgb(200, 240, 255))
		c:put(14, 13, rgb(200, 240, 255))
	end,
}

local EFFECT_ICON = { Emote = EMOTE_ICON, Elim = ELIM_ICON, Victory = VICTORY_ICON }

function CosmeticArt.BuildEffectIcon(kind: string, key: string)
	local group = EFFECT_ICON[kind]
	local draw = group and group[key]
	assert(draw, "[CosmeticArt] unknown effect icon " .. tostring(kind) .. "." .. tostring(key))
	local skey = "effect:" .. kind .. ":" .. key
	return memo(skey, function()
		local c = newCanvas(16, 16)
		draw(c)
		return c:toSet(skey, true)
	end)
end

-- ---------------------------------------------------------------------------------------------
-- Effect specs (plain data, read by UI.PixelFx). Units: effect px (sprite pixels), seconds, degrees.
--   spec = { duration, extent (effect px, optional), ring (effect px, for from = "ring"), loop (optional),
--            bursts = { burst... }, flash = { t, color, size, life } (optional) }
--   burst = { t, count (<= 40 alive per effect), shape = "square"|"heart"|"star"|"coin"|"note"|"bolt"|"crown",
--             size = { min, max } (square side or sprite width in effect px), colors = { Color3 }, speed = { min, max },
--             angle = { min, max } (0 = up, 90 = right, 180 = down), gravity (px/s^2, positive = falls),
--             life = { min, max }, from = "center"|"top"|"left"|"ring", inward = bool (ring only) }
--   Emote spec = { duration (2-3 s), steps = { { t, dy (sprite px, up positive), flip (bool) } },
--                  props = { { shape, t0, t1, dx, dy, sway, period, color } } (optional, sway = px amplitude),
--                  bursts = { burst... } }
-- ---------------------------------------------------------------------------------------------
local function steps(list)
	local out = {}
	for i, s in list do
		out[i] = { t = s[1], dy = s[2], flip = s[3] or false }
	end
	return out
end

local function beatSteps(count, interval)
	local out = {}
	for i = 0, count - 1 do
		out[#out + 1] = { t = i * interval, dy = if i % 2 == 0 then 1 else 0, flip = i % 2 == 1 }
	end
	return out
end

local CONFETTI = { rgb(255, 90, 90), rgb(255, 220, 80), rgb(90, 200, 255), rgb(170, 110, 255), rgb(120, 230, 130) }
local NOTES = { PINK, CYAN }

CosmeticArt.Emotes = {
	Wave = {
		duration = 2.4,
		steps = steps({ { 0, 0 }, { 0.3, 1 }, { 0.6, 0 }, { 0.9, 1 }, { 1.2, 0 }, { 1.5, 1 }, { 1.8, 0 } }),
		props = {
			{ shape = "hand", t0 = 0, t1 = 2.4, dx = 15, dy = -10, sway = 2, period = 0.6, color = SKIN },
			{ shape = "bubble", t0 = 0.3, t1 = 2.0, dx = -6, dy = -27, sway = 0, period = 1, color = rgb(255, 255, 255) },
		},
		bursts = {},
	},
	Hop = {
		duration = 2.2,
		steps = steps({ { 0, 0 }, { 0.2, 3 }, { 0.45, 0 }, { 0.65, 3 }, { 0.9, 0 }, { 1.1, 3 }, { 1.35, 0 } }),
		bursts = {
			{ t = 0.45, count = 5, shape = "square", size = { 1, 1 }, colors = { rgb(210, 200, 180), rgb(170, 160, 150) }, speed = { 20, 40 }, angle = { 150, 210 }, gravity = 90, life = { 0.3, 0.45 }, from = "center" },
			{ t = 0.9, count = 5, shape = "square", size = { 1, 1 }, colors = { rgb(210, 200, 180), rgb(170, 160, 150) }, speed = { 20, 40 }, angle = { 150, 210 }, gravity = 90, life = { 0.3, 0.45 }, from = "center" },
			{ t = 1.35, count = 5, shape = "square", size = { 1, 1 }, colors = { rgb(210, 200, 180), rgb(170, 160, 150) }, speed = { 20, 40 }, angle = { 150, 210 }, gravity = 90, life = { 0.3, 0.45 }, from = "center" },
		},
	},
	Spin = {
		duration = 2.4,
		steps = (function()
			local out = {}
			for i = 0, 23 do
				out[#out + 1] = { t = i * 0.1, dy = 0, flip = i % 2 == 1 }
			end
			return out
		end)(),
		bursts = {
			{ t = 0.2, count = 4, shape = "star", size = { 3, 4 }, colors = { GOLD }, speed = { 12, 24 }, angle = { -25, 25 }, gravity = -18, life = { 0.7, 1.0 }, from = "center" },
			{ t = 0.8, count = 4, shape = "star", size = { 3, 4 }, colors = { GOLD }, speed = { 12, 24 }, angle = { -25, 25 }, gravity = -18, life = { 0.7, 1.0 }, from = "center" },
			{ t = 1.4, count = 4, shape = "star", size = { 3, 4 }, colors = { GOLD }, speed = { 12, 24 }, angle = { -25, 25 }, gravity = -18, life = { 0.7, 1.0 }, from = "center" },
		},
	},
	Groove = {
		duration = 2.8,
		steps = beatSteps(8, 0.35),
		bursts = {
			{ t = 0, count = 1, shape = "note", size = { 3, 3 }, colors = NOTES, speed = { 14, 26 }, angle = { -35, 35 }, gravity = -14, life = { 0.9, 1.2 }, from = "top" },
			{ t = 0.7, count = 1, shape = "note", size = { 3, 3 }, colors = NOTES, speed = { 14, 26 }, angle = { -35, 35 }, gravity = -14, life = { 0.9, 1.2 }, from = "top" },
			{ t = 1.4, count = 1, shape = "note", size = { 3, 3 }, colors = NOTES, speed = { 14, 26 }, angle = { -35, 35 }, gravity = -14, life = { 0.9, 1.2 }, from = "top" },
			{ t = 2.1, count = 1, shape = "note", size = { 3, 3 }, colors = NOTES, speed = { 14, 26 }, angle = { -35, 35 }, gravity = -14, life = { 0.9, 1.2 }, from = "top" },
		},
	},
	PixelParty = {
		duration = 3.0,
		steps = beatSteps(8, 0.35),
		bursts = {
			{ t = 0, count = 1, shape = "note", size = { 3, 3 }, colors = NOTES, speed = { 14, 26 }, angle = { -35, 35 }, gravity = -14, life = { 0.9, 1.2 }, from = "top" },
			{ t = 1.4, count = 1, shape = "note", size = { 3, 3 }, colors = NOTES, speed = { 14, 26 }, angle = { -35, 35 }, gravity = -14, life = { 0.9, 1.2 }, from = "top" },
			{ t = 0, count = 2, shape = "square", size = { 1, 2 }, colors = CONFETTI, speed = { 18, 32 }, angle = { 165, 195 }, gravity = 30, life = { 1.2, 1.7 }, from = "top" },
			{ t = 0.7, count = 2, shape = "square", size = { 1, 2 }, colors = CONFETTI, speed = { 18, 32 }, angle = { 165, 195 }, gravity = 30, life = { 1.2, 1.7 }, from = "top" },
			{ t = 1.4, count = 2, shape = "square", size = { 1, 2 }, colors = CONFETTI, speed = { 18, 32 }, angle = { 165, 195 }, gravity = 30, life = { 1.2, 1.7 }, from = "top" },
			{ t = 2.1, count = 2, shape = "square", size = { 1, 2 }, colors = CONFETTI, speed = { 18, 32 }, angle = { 165, 195 }, gravity = 30, life = { 1.2, 1.7 }, from = "top" },
		},
	},
	BladeDance = {
		duration = 2.6,
		steps = steps({ { 0, 0 }, { 0.4, 1, true }, { 0.8, 0 }, { 1.2, 1, true }, { 1.6, 0 }, { 2.0, 1, true }, { 2.3, 0 } }),
		props = {
			{ shape = "blade", t0 = 0, t1 = 2.6, dx = 14, dy = -14, sway = 1, period = 0.5, color = rgb(120, 240, 255) },
			{ shape = "slash", t0 = 0.4, t1 = 1.2, dx = -12, dy = -12, sway = 0, period = 0.4, color = rgb(255, 80, 220) },
			{ shape = "slash", t0 = 1.2, t1 = 2.0, dx = 12, dy = -10, sway = 0, period = 0.4, color = rgb(255, 80, 220) },
		},
		bursts = {
			{ t = 0.4, count = 4, shape = "spark", size = { 2, 2 }, colors = { rgb(255, 80, 220) }, speed = { 10, 25 }, angle = { -60, 60 }, gravity = 0, life = { 0.4, 0.6 }, from = "center" },
			{ t = 1.2, count = 4, shape = "spark", size = { 2, 2 }, colors = { rgb(255, 80, 220) }, speed = { 10, 25 }, angle = { -60, 60 }, gravity = 0, life = { 0.4, 0.6 }, from = "center" },
		},
	},
	Sunrise = {
		duration = 3.0,
		steps = steps({ { 0, 0 }, { 0.6, 1 }, { 1.2, 2 }, { 1.8, 3 }, { 2.4, 3 } }),
		props = {
			{ shape = "halo:2", t0 = 0, t1 = 3.0, dx = 0, dy = -22, sway = 0, period = 1, color = rgb(255, 200, 80) },
			{ shape = "spark", t0 = 0.5, t1 = 2.8, dx = 14, dy = -24, sway = 2, period = 0.8, color = rgb(255, 230, 120) },
			{ shape = "spark", t0 = 1.0, t1 = 2.9, dx = -14, dy = -20, sway = 2, period = 0.9, color = rgb(255, 230, 120) },
		},
		bursts = {
			{ t = 0.5, count = 3, shape = "spark", size = { 2, 2 }, colors = { rgb(255, 230, 120) }, speed = { 6, 14 }, angle = { -10, 10 }, gravity = -4, life = { 1.0, 1.5 }, from = "center" },
			{ t = 1.5, count = 3, shape = "spark", size = { 2, 2 }, colors = { rgb(255, 230, 120) }, speed = { 6, 14 }, angle = { -10, 10 }, gravity = -4, life = { 1.0, 1.5 }, from = "center" },
			{ t = 2.4, count = 3, shape = "spark", size = { 2, 2 }, colors = { rgb(255, 230, 120) }, speed = { 6, 14 }, angle = { -10, 10 }, gravity = -4, life = { 1.0, 1.5 }, from = "center" },
		},
	},
	GG = {
		duration = 2.2,
		steps = steps({ { 0, 0 }, { 0.2, 3 }, { 0.45, 0 }, { 0.7, 3 }, { 0.95, 0 } }),
		props = {
			{ shape = "bubble:GG", t0 = 0.1, t1 = 2.0, dx = 12, dy = -30, sway = 0, period = 1, color = rgb(255, 255, 255) },
		},
		bursts = {},
	},
	Laugh = {
		duration = 2.4,
		steps = beatSteps(12, 0.2),
		props = {
			{ shape = "bubble:HA", t0 = 0.2, t1 = 1.2, dx = -22, dy = -26, sway = 0, period = 1, color = rgb(255, 255, 255) },
			{ shape = "bubble:HA", t0 = 0.6, t1 = 1.6, dx = 22, dy = -26, sway = 0, period = 1, color = rgb(255, 255, 255) },
			{ shape = "bubble:HA", t0 = 1.2, t1 = 2.2, dx = -20, dy = -34, sway = 0, period = 1, color = rgb(255, 255, 255) },
			{ shape = "bubble:HA", t0 = 1.4, t1 = 2.3, dx = 20, dy = -34, sway = 0, period = 1, color = rgb(255, 255, 255) },
		},
		bursts = {},
	},
}

-- Elimination effects: each under 1 s, not looping. extent 40 effect px (8 studs at GameConfig.PixelSize).
CosmeticArt.ElimEffects = {
	Poof = {
		duration = 0.6, extent = 40,
		bursts = {
			{ t = 0, count = 14, shape = "square", size = { 1, 2 }, colors = { rgb(150, 154, 166), rgb(190, 194, 204), rgb(120, 124, 136) }, speed = { 10, 30 }, angle = { 0, 360 }, gravity = 0, life = { 0.3, 0.5 }, from = "center" },
		},
	},
	PixelPop = {
		duration = 0.8, extent = 40,
		bursts = {
			{ t = 0, count = 30, shape = "square", size = { 1, 2 }, colors = CONFETTI, speed = { 40, 90 }, angle = { 0, 360 }, gravity = 60, life = { 0.4, 0.7 }, from = "center" },
		},
	},
	Hearts = {
		duration = 0.9, extent = 40,
		bursts = {
			{ t = 0, count = 8, shape = "heart", size = { 3, 4 }, colors = { rgb(255, 80, 110), rgb(255, 140, 170) }, speed = { 15, 35 }, angle = { -30, 30 }, gravity = -20, life = { 0.6, 0.9 }, from = "center" },
		},
	},
	Lightning = {
		duration = 0.5, extent = 40,
		flash = { t = 0, color = rgb(255, 240, 120), size = 12, life = 0.12 },
		bursts = {
			{ t = 0, count = 4, shape = "bolt", size = { 3, 4 }, colors = { YELLOW }, speed = { 10, 30 }, angle = { 0, 360 }, gravity = 0, life = { 0.3, 0.4 }, from = "center" },
		},
	},
	CoinBurst = {
		duration = 0.9, extent = 40,
		bursts = {
			{ t = 0, count = 16, shape = "coin", size = { 2, 3 }, colors = { GOLD, rgb(255, 230, 120) }, speed = { 40, 80 }, angle = { 0, 360 }, gravity = 140, life = { 0.6, 0.85 }, from = "center" },
		},
	},
	BlackHole = {
		duration = 0.9, extent = 40, ring = 20,
		bursts = {
			{ t = 0, count = 24, shape = "square", size = { 1, 2 }, colors = { PURPLE, rgb(120, 60, 200) }, speed = { 40, 60 }, angle = { 0, 360 }, gravity = 0, life = { 0.5, 0.85 }, from = "ring", inward = true },
		},
	},
	Inferno = {
		duration = 0.9, extent = 40, ring = 20,
		bursts = {
			{ t = 0, count = 10, shape = "flame", size = { 3, 5 }, colors = { ORANGE, YELLOW }, speed = { 20, 30 }, angle = { -10, 10 }, gravity = -40, life = { 0.4, 0.6 }, from = "center" },
			{ t = 0.4, count = 16, shape = "spark", size = { 1, 2 }, colors = { ORANGE, YELLOW }, speed = { 30, 50 }, angle = { 0, 360 }, gravity = 0, life = { 0.3, 0.5 }, from = "ring" },
		},
	},
	Spirit = {
		duration = 0.9, extent = 40,
		bursts = {
			{ t = 0, count = 12, shape = "foxfire", size = { 2, 3 }, colors = { rgb(90, 170, 255), rgb(240, 250, 255) }, speed = { 15, 30 }, angle = { 0, 360 }, gravity = -30, life = { 0.5, 0.8 }, from = "center" },
			{ t = 0.5, count = 1, shape = "foxface", size = { 4, 4 }, colors = { rgb(255, 200, 80) }, speed = { 0, 4 }, angle = { -10, 10 }, gravity = -20, life = { 0.6, 0.8 }, from = "center" },
		},
	},
	Sunburst = {
		duration = 0.9, extent = 40, ring = 14,
		flash = { t = 0, color = rgb(255, 240, 160), size = 12, life = 0.15 },
		bursts = {
			{ t = 0, count = 16, shape = "square", size = { 1, 3 }, colors = { GOLD }, speed = { 40, 60 }, angle = { 0, 360 }, gravity = 0, life = { 0.4, 0.6 }, from = "center" },
			{ t = 0.1, count = 8, shape = "spark", size = { 2, 2 }, colors = { GOLD, rgb(255, 240, 160) }, speed = { 20, 40 }, angle = { 0, 360 }, gravity = 0, life = { 0.4, 0.5 }, from = "ring" },
		},
	},
	Bubbles = {
		duration = 0.9, extent = 40,
		bursts = {
			{ t = 0, count = 20, shape = "soap", size = { 2, 3 }, colors = { rgb(200, 235, 255), rgb(160, 220, 255), rgb(255, 255, 255) }, speed = { 10, 25 }, angle = { -20, 20 }, gravity = -30, life = { 0.6, 0.9 }, from = "center" },
			{ t = 0.5, count = 8, shape = "square", size = { 1, 1 }, colors = { rgb(255, 255, 255) }, speed = { 20, 40 }, angle = { 0, 360 }, gravity = 0, life = { 0.2, 0.3 }, from = "center" },
		},
	},
}

-- Victory effects loop while the end screen shows them.
CosmeticArt.VictoryEffects = {
	GoldRain = {
		duration = 2.4, extent = 60, loop = true,
		bursts = {
			{ t = 0, count = 6, shape = "coin", size = { 1, 2 }, colors = { GOLD }, speed = { 0, 10 }, angle = { 170, 190 }, gravity = 40, life = { 1.5, 2.2 }, from = "top" },
			{ t = 0.4, count = 6, shape = "coin", size = { 1, 2 }, colors = { GOLD }, speed = { 0, 10 }, angle = { 170, 190 }, gravity = 40, life = { 1.5, 2.2 }, from = "top" },
			{ t = 0.8, count = 6, shape = "coin", size = { 1, 2 }, colors = { GOLD }, speed = { 0, 10 }, angle = { 170, 190 }, gravity = 40, life = { 1.5, 2.2 }, from = "top" },
			{ t = 1.2, count = 6, shape = "coin", size = { 1, 2 }, colors = { GOLD }, speed = { 0, 10 }, angle = { 170, 190 }, gravity = 40, life = { 1.5, 2.2 }, from = "top" },
			{ t = 1.6, count = 6, shape = "coin", size = { 1, 2 }, colors = { GOLD }, speed = { 0, 10 }, angle = { 170, 190 }, gravity = 40, life = { 1.5, 2.2 }, from = "top" },
			{ t = 2.0, count = 6, shape = "coin", size = { 1, 2 }, colors = { GOLD }, speed = { 0, 10 }, angle = { 170, 190 }, gravity = 40, life = { 1.5, 2.2 }, from = "top" },
		},
	},
	Confetti = {
		duration = 2.0, extent = 60, loop = true,
		bursts = {
			{ t = 0, count = 8, shape = "square", size = { 1, 2 }, colors = CONFETTI, speed = { 10, 30 }, angle = { 165, 195 }, gravity = 30, life = { 1.5, 2 }, from = "top" },
			{ t = 0.5, count = 8, shape = "square", size = { 1, 2 }, colors = CONFETTI, speed = { 10, 30 }, angle = { 165, 195 }, gravity = 30, life = { 1.5, 2 }, from = "top" },
			{ t = 1.0, count = 8, shape = "square", size = { 1, 2 }, colors = CONFETTI, speed = { 10, 30 }, angle = { 165, 195 }, gravity = 30, life = { 1.5, 2 }, from = "top" },
			{ t = 1.5, count = 8, shape = "square", size = { 1, 2 }, colors = CONFETTI, speed = { 10, 30 }, angle = { 165, 195 }, gravity = 30, life = { 1.5, 2 }, from = "top" },
		},
	},
	Fireworks = {
		duration = 2.4, extent = 60, loop = true,
		flash = { t = 0.2, color = rgb(255, 250, 220), size = 10, life = 0.15 },
		bursts = {
			{ t = 0.2, count = 24, shape = "square", size = { 1, 2 }, colors = { rgb(255, 90, 90), GOLD, rgb(90, 200, 255) }, speed = { 40, 70 }, angle = { 0, 360 }, gravity = 50, life = { 0.6, 0.9 }, from = "center" },
			{ t = 1.0, count = 24, shape = "square", size = { 1, 2 }, colors = { rgb(255, 90, 90), GOLD, rgb(90, 200, 255) }, speed = { 40, 70 }, angle = { 0, 360 }, gravity = 50, life = { 0.6, 0.9 }, from = "center" },
			{ t = 1.7, count = 24, shape = "square", size = { 1, 2 }, colors = { rgb(255, 90, 90), GOLD, rgb(90, 200, 255) }, speed = { 40, 70 }, angle = { 0, 360 }, gravity = 50, life = { 0.6, 0.9 }, from = "center" },
		},
	},
	Rainbow = {
		duration = 2.4, extent = 60, loop = true,
		bursts = {
			{ t = 0, count = 4, shape = "square", size = { 2, 2 }, colors = { rgb(255, 70, 70), rgb(255, 150, 50), YELLOW, GREEN, BLUE }, speed = { 30, 50 }, angle = { 90, 90 }, gravity = 0, life = { 1.0, 1.5 }, from = "left" },
			{ t = 0.6, count = 4, shape = "square", size = { 2, 2 }, colors = { rgb(255, 70, 70), rgb(255, 150, 50), YELLOW, GREEN, BLUE }, speed = { 30, 50 }, angle = { 90, 90 }, gravity = 0, life = { 1.0, 1.5 }, from = "left" },
			{ t = 1.2, count = 4, shape = "square", size = { 2, 2 }, colors = { rgb(255, 70, 70), rgb(255, 150, 50), YELLOW, GREEN, BLUE }, speed = { 30, 50 }, angle = { 90, 90 }, gravity = 0, life = { 1.0, 1.5 }, from = "left" },
			{ t = 1.8, count = 4, shape = "square", size = { 2, 2 }, colors = { rgb(255, 70, 70), rgb(255, 150, 50), YELLOW, GREEN, BLUE }, speed = { 30, 50 }, angle = { 90, 90 }, gravity = 0, life = { 1.0, 1.5 }, from = "left" },
		},
	},
	CrownFall = {
		duration = 2.4, extent = 60, loop = true,
		bursts = {
			{ t = 0, count = 4, shape = "crown", size = { 3, 4 }, colors = { GOLD }, speed = { 10, 20 }, angle = { 170, 190 }, gravity = 50, life = { 1.6, 2.2 }, from = "top" },
			{ t = 0.8, count = 4, shape = "crown", size = { 3, 4 }, colors = { GOLD }, speed = { 10, 20 }, angle = { 170, 190 }, gravity = 50, life = { 1.6, 2.2 }, from = "top" },
			{ t = 1.6, count = 4, shape = "crown", size = { 3, 4 }, colors = { GOLD }, speed = { 10, 20 }, angle = { 170, 190 }, gravity = 50, life = { 1.6, 2.2 }, from = "top" },
		},
	},
	Supernova = {
		duration = 1.8, extent = 60, loop = true,
		flash = { t = 0, color = rgb(255, 240, 180), size = 14, life = 0.25 },
		bursts = {
			{ t = 0, count = 30, shape = "star", size = { 2, 3 }, colors = { GOLD, ORANGE }, speed = { 50, 90 }, angle = { 0, 360 }, gravity = 0, life = { 0.6, 0.9 }, from = "center" },
			{ t = 0.2, count = 20, shape = "square", size = { 1, 1 }, colors = { ORANGE }, speed = { 60, 80 }, angle = { 0, 360 }, gravity = 0, life = { 0.5, 0.7 }, from = "ring", inward = false },
		},
	},
	NewDawn = {
		duration = 2.4, extent = 60, loop = true,
		bursts = {
			{ t = 0, count = 5, shape = "square", size = { 1, 3 }, colors = { GOLD, rgb(255, 220, 120) }, speed = { 30, 40 }, angle = { 0, 360 }, gravity = 0, life = { 1.0, 1.4 }, from = "center" },
			{ t = 0.8, count = 5, shape = "square", size = { 1, 3 }, colors = { GOLD, rgb(255, 220, 120) }, speed = { 30, 40 }, angle = { 0, 360 }, gravity = 0, life = { 1.0, 1.4 }, from = "center" },
			{ t = 1.6, count = 5, shape = "square", size = { 1, 3 }, colors = { GOLD, rgb(255, 220, 120) }, speed = { 30, 40 }, angle = { 0, 360 }, gravity = 0, life = { 1.0, 1.4 }, from = "center" },
			{ t = 0, count = 1, shape = "sun", size = { 6, 6 }, colors = { rgb(255, 210, 70) }, speed = { 0, 4 }, angle = { -5, 5 }, gravity = -4, life = { 1.6, 2.0 }, from = "center" },
			{ t = 0.2, count = 6, shape = "square", size = { 1, 2 }, colors = CONFETTI, speed = { 10, 30 }, angle = { 165, 195 }, gravity = 30, life = { 1.5, 2 }, from = "top" },
			{ t = 1.0, count = 6, shape = "square", size = { 1, 2 }, colors = CONFETTI, speed = { 10, 30 }, angle = { 165, 195 }, gravity = 30, life = { 1.5, 2 }, from = "top" },
			{ t = 1.8, count = 6, shape = "square", size = { 1, 2 }, colors = CONFETTI, speed = { 10, 30 }, angle = { 165, 195 }, gravity = 30, life = { 1.5, 2 }, from = "top" },
			{ t = 0.6, count = 2, shape = "bird", size = { 3, 3 }, colors = { rgb(40, 40, 60) }, speed = { 14, 18 }, angle = { 80, 100 }, gravity = -2, life = { 1.6, 2.0 }, from = "left" },
		},
	},
	Bubbles = {
		duration = 2.4, extent = 60, loop = true,
		bursts = {
			{ t = 0, count = 8, shape = "soap", size = { 2, 3 }, colors = { rgb(200, 235, 255), rgb(160, 220, 255), rgb(255, 255, 255) }, speed = { 8, 16 }, angle = { -30, 30 }, gravity = -12, life = { 1.6, 2.2 }, from = "center" },
			{ t = 0.5, count = 8, shape = "soap", size = { 2, 3 }, colors = { rgb(200, 235, 255), rgb(160, 220, 255), rgb(255, 255, 255) }, speed = { 8, 16 }, angle = { -30, 30 }, gravity = -12, life = { 1.6, 2.2 }, from = "center" },
			{ t = 1.0, count = 8, shape = "soap", size = { 2, 3 }, colors = { rgb(200, 235, 255), rgb(160, 220, 255), rgb(255, 255, 255) }, speed = { 8, 16 }, angle = { -30, 30 }, gravity = -12, life = { 1.6, 2.2 }, from = "center" },
			{ t = 1.5, count = 8, shape = "soap", size = { 2, 3 }, colors = { rgb(200, 235, 255), rgb(160, 220, 255), rgb(255, 255, 255) }, speed = { 8, 16 }, angle = { -30, 30 }, gravity = -12, life = { 1.6, 2.2 }, from = "center" },
		},
	},
}

-- Banner keys -> number of frames (Aurora animates). Banners are built with BuildBanner(key, w, h).
CosmeticArt.Banners = {
	NightSky = { frames = 1 },
	Sunset = { frames = 1 },
	Checker = { frames = 1 },
	Circuit = { frames = 1 },
	Royal = { frames = 1 },
	Aurora = { frames = 4 },
	Dragon = { frames = 4 },
	Synthwave = { frames = 6 },
	Moon = { frames = 4 },
	Dawn = { frames = 6 },
	Veteran = { frames = 1 },
	Blueprint = { frames = 1 },
	Vip = { frames = 6 },
	Clouds = { frames = 4 },
	Lava = { frames = 8 },
	Invaders = { frames = 4 },
}

-- Profile icon keys -> glyph description (BuildIcon(key) draws them, 12x12).
CosmeticArt.Icons = {
	Initial = { glyph = "square" },
	Heart = { glyph = "heart" },
	Star = { glyph = "star" },
	Bolt = { glyph = "bolt" },
	Diamond = { glyph = "gem" },
	Crown = { glyph = "crown" },
	Phoenix = { glyph = "flame" },
	Dragon = { glyph = "dragon" },
	Oni = { glyph = "oni" },
	Fox = { glyph = "fox" },
	Tv = { glyph = "tv" },
	Sun = { glyph = "sun" },
	Skull = { glyph = "skull" },
	Trophy = { glyph = "trophy" },
	Vip = { glyph = "vip" },
	Mushroom = { glyph = "mushroom" },
	Ghost = { glyph = "ghost" },
	Cat = { glyph = "cat" },
}

return CosmeticArt