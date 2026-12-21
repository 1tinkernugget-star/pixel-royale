-- ShopArt (ARCHITECTURE section 53): pixel icons and PixelFx effects for the item shop.
-- Pure and shared: nothing is created at require time, no services are used, no random numbers (every frame is
-- fixed), and every built set is memoised. Works on server, client and in Edit.
--   BuildIcon(key) -> { key = 'Shop_<key>', width, height, anims = { default = { buffer, ... } }, fps = { default = n } }
--   (nil for an unknown key). Buffers are RGBA, row-major, top row first, alpha 0 or 255, outlined in the dark
--   Palettes outline colour. Every sprite keeps a 1-pixel transparent margin so its outline is never cut off.
--   Fx = { CoinBurst, GemBurst, Unlock } in the PixelFx spec format (field list in CosmeticArt).
local ShopArt = {}

local OUTLINE = Color3.fromRGB(26, 16, 32)
local cache = {}

local function rgb(r, g, b)
    return Color3.fromRGB(r, g, b)
end

-- Tone ramps. d = shadow (bottom and right edges), m = mid, b = base, l = light (top and left edges), hi = specular.
local GOLD = { d = rgb(170, 92, 18), m = rgb(218, 132, 28), b = rgb(250, 192, 48), l = rgb(255, 230, 128), hi = rgb(255, 252, 226) }
local GOLD_FACE = { d = rgb(218, 132, 28), m = rgb(250, 192, 48), b = rgb(250, 192, 48), l = rgb(255, 230, 128), hi = rgb(255, 252, 226) }
local CYAN = { d = rgb(16, 84, 170), m = rgb(30, 138, 212), b = rgb(74, 200, 242), l = rgb(178, 240, 255), hi = rgb(255, 255, 255) }
local LEATHER = { d = rgb(80, 40, 24), m = rgb(124, 68, 36), b = rgb(170, 104, 56), l = rgb(210, 150, 92), hi = rgb(236, 200, 146) }
local BURLAP = { d = rgb(128, 98, 58), m = rgb(178, 146, 90), b = rgb(214, 184, 126), l = rgb(240, 220, 172), hi = rgb(255, 246, 214) }
local WOOD = { d = rgb(78, 44, 22), m = rgb(124, 72, 36), b = rgb(168, 108, 58), l = rgb(208, 152, 94), hi = rgb(236, 196, 136) }
local STEEL = { d = rgb(56, 64, 88), m = rgb(102, 112, 136), b = rgb(156, 166, 186), l = rgb(214, 220, 234), hi = rgb(255, 255, 255) }
local VIOLET = { d = rgb(66, 30, 132), m = rgb(108, 58, 190), b = rgb(150, 94, 232), l = rgb(204, 166, 255), hi = rgb(250, 240, 255) }
local RED = { d = rgb(120, 20, 38), m = rgb(176, 40, 56), b = rgb(222, 62, 76), l = rgb(255, 128, 126), hi = rgb(255, 220, 210) }
local ROYAL = { d = rgb(54, 28, 104), m = rgb(90, 52, 160), b = rgb(128, 84, 200), l = rgb(180, 144, 240), hi = rgb(240, 232, 255) }
local PARCH = { d = rgb(156, 122, 76), m = rgb(200, 168, 112), b = rgb(230, 206, 154), l = rgb(252, 240, 204), hi = rgb(255, 255, 240) }
local GREEN = { d = rgb(30, 110, 50), m = rgb(50, 160, 70), b = rgb(90, 210, 110), l = rgb(170, 240, 180), hi = rgb(240, 255, 240) }
local BRONZE = { d = rgb(92, 52, 24), m = rgb(140, 84, 40), b = rgb(184, 118, 64), l = rgb(222, 164, 104), hi = rgb(246, 216, 170) }
local INK = rgb(92, 58, 36)

-- ---------------------------------------------------------------------------------------------
-- Masks: boolean grids the size of a canvas. Shapes are sampled at pixel centres.
-- ---------------------------------------------------------------------------------------------
local Mask = {}
Mask.__index = Mask

local function newMask(w, h)
    return setmetatable({ w = w, h = h, cells = table.create(w * h, false) }, Mask)
end

function Mask:has(x, y)
    if x < 1 or y < 1 or x > self.w or y > self.h then
        return false
    end
    return self.cells[(y - 1) * self.w + x]
end

local function maskWhere(c, test)
    local m = newMask(c.w, c.h)
    for y = 1, c.h do
        for x = 1, c.w do
            if test(x - 0.5, y - 0.5) then
                m.cells[(y - 1) * c.w + x] = true
            end
        end
    end
    return m
end

local function ell(c, cx, cy, rx, ry)
    return maskWhere(c, function(px, py)
        local u = (px - cx) / rx
        local v = (py - cy) / ry
        return u * u + v * v <= 1
    end)
end

local function pol(c, pts)
    return maskWhere(c, function(px, py)
        local inside = false
        local j = #pts
        for i = 1, #pts do
            local xi, yi = pts[i][1], pts[i][2]
            local xj, yj = pts[j][1], pts[j][2]
            if (yi > py) ~= (yj > py) and px < (xj - xi) * (py - yi) / (yj - yi) + xi then
                inside = not inside
            end
            j = i
        end
        return inside
    end)
end

local function box(c, x, y, bw, bh)
    local m = newMask(c.w, c.h)
    for yy = y, y + bh - 1 do
        for xx = x, x + bw - 1 do
            if xx >= 1 and yy >= 1 and xx <= c.w and yy <= c.h then
                m.cells[(yy - 1) * c.w + xx] = true
            end
        end
    end
    return m
end

local function uni(a, b)
    local m = newMask(a.w, a.h)
    for i = 1, a.w * a.h do
        m.cells[i] = a.cells[i] or b.cells[i]
    end
    return m
end

local function sub(a, b)
    local m = newMask(a.w, a.h)
    for i = 1, a.w * a.h do
        m.cells[i] = a.cells[i] and not b.cells[i]
    end
    return m
end

-- ---------------------------------------------------------------------------------------------
-- Canvas: colour per pixel (false = transparent). Coordinates are 1-based.
-- ---------------------------------------------------------------------------------------------
local Canvas = {}
Canvas.__index = Canvas

local function newCanvas(w, h)
    return setmetatable({ w = w, h = h, px = table.create(w * h, false) }, Canvas)
end

function Canvas:put(x, y, color)
    if x >= 1 and y >= 1 and x <= self.w and y <= self.h then
        self.px[(y - 1) * self.w + x] = color
    end
end

function Canvas:get(x, y)
    if x < 1 or y < 1 or x > self.w or y > self.h then
        return false
    end
    return self.px[(y - 1) * self.w + x]
end

-- Paints a mask with a tone ramp. Pixels on the bottom or right edge take d, the next band in takes m,
-- pixels on the top or left edge take l, everything else b. Light comes from the top left.
local function paint(c, m, R)
    for y = 1, c.h do
        for x = 1, c.w do
            if m:has(x, y) then
                local color
                if not m:has(x, y + 1) or not m:has(x + 1, y) then
                    color = R.d
                elseif not m:has(x, y + 2) or not m:has(x + 2, y) then
                    color = R.m
                elseif not m:has(x, y - 1) or not m:has(x - 1, y) then
                    color = R.l
                else
                    color = R.b
                end
                c:put(x, y, color)
            end
        end
    end
end

-- Flat fill of a mask (no shading).
local function fill(c, m, color)
    for y = 1, c.h do
        for x = 1, c.w do
            if m:has(x, y) then
                c:put(x, y, color)
            end
        end
    end
end

-- Bresenham line; when a mask is given, only pixels inside it are drawn.
local function ln(c, m, x0, y0, x1, y1, color)
    x0, y0, x1, y1 = math.round(x0), math.round(y0), math.round(x1), math.round(y1)
    local dx = math.abs(x1 - x0)
    local dy = -math.abs(y1 - y0)
    local sx = if x0 < x1 then 1 else -1
    local sy = if y0 < y1 then 1 else -1
    local err = dx + dy
    local x, y = x0, y0
    while true do
        if m == nil or m:has(x, y) then
            c:put(x, y, color)
        end
        if x == x1 and y == y1 then
            break
        end
        local e2 = 2 * err
        if e2 >= dy then
            err += dy
            x += sx
        end
        if e2 <= dx then
            err += dx
            y += sy
        end
    end
end

-- A sparkle centred on (x, y): the centre pixel, plus four arms when arms is true.
local function sparkle(c, x, y, color, arms)
    c:put(x, y, color)
    if arms then
        c:put(x - 1, y, color)
        c:put(x + 1, y, color)
        c:put(x, y - 1, color)
        c:put(x, y + 1, color)
    end
end

-- Dark outline: every transparent pixel 4-adjacent to a drawn pixel. Computed once, after all drawing.
local function outline(c)
    local add = {}
    for y = 1, c.h do
        for x = 1, c.w do
            if not c:get(x, y) and (c:get(x - 1, y) or c:get(x + 1, y) or c:get(x, y - 1) or c:get(x, y + 1)) then
                table.insert(add, (y - 1) * c.w + x)
            end
        end
    end
    for _, i in ipairs(add) do
        c.px[i] = OUTLINE
    end
end

local function toBuffer(c)
    local w = c.w
    local buf = buffer.create(w * c.h * 4)
    for y = 1, c.h do
        for x = 1, w do
            local color = c:get(x, y)
            if color then
                local i = ((y - 1) * w + (x - 1)) * 4
                buffer.writeu8(buf, i, math.round(color.R * 255))
                buffer.writeu8(buf, i + 1, math.round(color.G * 255))
                buffer.writeu8(buf, i + 2, math.round(color.B * 255))
                buffer.writeu8(buf, i + 3, 255)
            end
        end
    end
    return buf
end

-- ---------------------------------------------------------------------------------------------
-- Drawing helpers for icons.
-- ---------------------------------------------------------------------------------------------
-- Faceted gem centred on (cx, cy) with half width s.
local function gemAt(c, cx, cy, s)
    local m = pol(c, { { cx - s, cy - 0.4 * s }, { cx - 0.5 * s, cy - s }, { cx + 0.5 * s, cy - s }, { cx + s, cy - 0.4 * s }, { cx, cy + 1.1 * s } })
    paint(c, m, CYAN)
    ln(c, m, cx - s, cy - 0.4 * s, cx + s, cy - 0.4 * s, CYAN.m)
    ln(c, m, cx, cy - 0.4 * s, cx, cy + 1.1 * s, CYAN.m)
    c:put(math.round(cx - 0.45 * s), math.round(cy - 0.75 * s), CYAN.hi)
    return m
end

-- ---------------------------------------------------------------------------------------------
-- Coin (16x16, 6 frames). The coin turns: full front, three quarter front, edge, three quarter back,
-- full back, edge. Width is |cos(angle)|; the face shows front while cos > 0.
-- ---------------------------------------------------------------------------------------------
local COIN_ANGLE = { 0, 50, 90, 130, 180, 270 }
local COIN_P = { 'XXX.', 'X..X', 'XXX.', 'X...', 'X...' }

local function drawCoin(c, f)
    local cs = math.cos(math.rad(COIN_ANGLE[f]))
    local rx = math.max(1.4, 6.4 * math.abs(cs))
    local ry = 6.4
    paint(c, ell(c, 8, 8, rx, ry), GOLD)
    if rx > 3 then
        paint(c, ell(c, 8, 8, rx - 1.6, ry - 1.6), GOLD_FACE)
        c:put(6, 5, GOLD.hi)
    end
    if cs > 0.9 then
        for gy = 1, 5 do
            for gx = 1, 4 do
                if string.sub(COIN_P[gy], gx, gx) == 'X' then
                    c:put(5 + gx, 4 + gy, GOLD.d)
                end
            end
        end
    elseif cs < -0.9 then
        fill(c, sub(ell(c, 8, 8, 3, 3), ell(c, 8, 8, 1.4, 1.4)), GOLD.d)
    elseif cs < -0.2 then
        ln(c, ell(c, 8, 8, rx - 1.6, ry - 1.6), 5, 9, 11, 9, GOLD.d)
    end
    if math.abs(cs) < 0.2 then
        -- Edge on: a ridge down the middle. Light when the front faces us, dark when the back does.
        ln(c, ell(c, 8, 8, rx, ry), 8, 3, 8, 13, if cs >= 0 then GOLD.l else GOLD.d)
    end
end

-- ---------------------------------------------------------------------------------------------
-- Gem (16x16, 4 frames of glint). Cut gem: flat crown, pointed pavilion, cyan (not the purple Diamond icon).
-- ---------------------------------------------------------------------------------------------
local function drawGem(c, f)
    local m = pol(c, { { 2.6, 5.4 }, { 5, 2.6 }, { 11, 2.6 }, { 13.4, 5.4 }, { 8, 14 } })
    paint(c, m, CYAN)
    for y = 3, 5 do
        for x = 1, c.w do
            if m:has(x, y) then
                c:put(x, y, CYAN.l)
            end
        end
    end
    ln(c, m, 3, 6, 13, 6, CYAN.m)
    ln(c, m, 5, 3, 8, 6, CYAN.m)
    ln(c, m, 8, 6, 11, 3, CYAN.m)
    ln(c, m, 8, 6, 8, 13, CYAN.m)
    ln(c, m, 3, 6, 8, 13, CYAN.d)
    ln(c, m, 13, 6, 8, 13, CYAN.d)
    if f == 1 then
        sparkle(c, 5, 5, CYAN.hi, true)
    elseif f == 2 then
        sparkle(c, 11, 4, CYAN.hi, true)
elseif f == 3 then
        sparkle(c, 3, 11, CYAN.hi, true)
    else
        sparkle(c, 8, 9, CYAN.hi, true)
    end
end

-- ---------------------------------------------------------------------------------------------
-- Gem packs (32x32, 1 frame). More gems each size: S 3, M 5, L 8, XL 12.
-- ---------------------------------------------------------------------------------------------
local function drawPackS(c)
    gemAt(c, 11, 10, 3.2)
    gemAt(c, 16, 8, 3.6)
    gemAt(c, 21, 10, 3.2)
    local bag = uni(ell(c, 16, 21, 9, 8.5), pol(c, { { 10, 15 }, { 22, 15 }, { 19, 11.5 }, { 13, 11.5 } }))
    paint(c, bag, LEATHER)
    fill(c, box(c, 12, 14, 8, 2), BURLAP.d)
    c:put(11, 19, LEATHER.hi)
end

local function drawPackM(c)
    gemAt(c, 9, 8, 3)
    gemAt(c, 16, 6, 3.3)
    gemAt(c, 23, 8, 3)
    gemAt(c, 12, 11, 2.8)
    gemAt(c, 20, 11, 2.8)
    local sack = uni(ell(c, 16, 21, 10, 9.5), pol(c, { { 10, 15 }, { 22, 15 }, { 19, 10.5 }, { 13, 10.5 } }))
    paint(c, sack, BURLAP)
    paint(c, box(c, 11, 13, 10, 2), LEATHER)
    c:put(10, 20, BURLAP.hi)
end

local function drawPackL(c)
    gemAt(c, 8, 11, 3)
    gemAt(c, 13, 8, 3.2)
    gemAt(c, 18, 7, 3.4)
    gemAt(c, 23, 10, 3.1)
    gemAt(c, 11, 15, 2.6)
    gemAt(c, 16, 13, 2.8)
    gemAt(c, 21, 15, 2.6)
    gemAt(c, 26, 14, 2.4)
    paint(c, box(c, 6, 16, 20, 11), WOOD)
    paint(c, box(c, 5, 13, 22, 3), WOOD)
    fill(c, box(c, 7, 15, 18, 1), INK)
    ln(c, nil, 6, 20, 25, 20, WOOD.d)
    ln(c, nil, 6, 23, 25, 23, WOOD.d)
    c:put(8, 18, WOOD.hi)
    c:put(23, 18, WOOD.hi)
end

local function drawPackXL(c)
    local gems = {
        { 8, 10, 3 }, { 13, 8, 3.2 }, { 18, 7, 3.4 }, { 23, 9, 3.2 }, { 27, 12, 3 }, { 11, 13, 3 },
        { 16, 12, 3.2 }, { 21, 13, 3 }, { 26, 16, 2.6 }, { 9, 16, 2.4 }, { 22, 17, 2.4 }, { 5, 15, 2.4 },
    }
    for _, g in ipairs(gems) do
        gemAt(c, g[1], g[2], g[3])
    end
    paint(c, box(c, 4, 14, 24, 14), STEEL)
    paint(c, box(c, 4, 14, 24, 2), GOLD)
    paint(c, box(c, 13, 19, 6, 5), GOLD)
    c:put(15, 21, INK)
    c:put(16, 22, INK)
    c:put(6, 17, STEEL.hi)
    c:put(25, 17, STEEL.hi)
    c:put(6, 25, STEEL.hi)
    c:put(25, 25, STEEL.hi)
end

-- ---------------------------------------------------------------------------------------------
-- Gift boxes (24x24, 2 frames: the bow bobs up one pixel on frame 2). Daily = gold box with a coin,
-- Weekly = violet box with a gem, Welcome = red box with a gold crown.
-- ---------------------------------------------------------------------------------------------
local GIFTS = {
    Daily = { box = GOLD, ribbon = RED, bow = RED, emblem = 'coin' },
    Weekly = { box = VIOLET, ribbon = GOLD, bow = GOLD, emblem = 'gem' },
    Welcome = { box = RED, ribbon = GOLD, bow = GOLD, emblem = 'crown' },
}

local function drawGift(c, f, g)
    local dy = 0
    if f == 2 then
        dy = -1
    end
    paint(c, box(c, 4, 13, 16, 9), g.box)
    paint(c, box(c, 3, 9, 18, 4), g.box)
    paint(c, box(c, 11, 9, 2, 13), g.ribbon)
    paint(c, uni(ell(c, 7.6, 5.8 + dy, 3.2, 2.0), ell(c, 16.4, 5.8 + dy, 3.2, 2.0)), g.bow)
    paint(c, box(c, 11, 7 + dy, 2, 2), g.bow)
    if g.emblem == 'coin' then
        fill(c, sub(ell(c, 12, 17, 2.6, 2.6), ell(c, 12, 17, 1.4, 1.4)), GOLD.d)
        c:put(12, 17, GOLD.hi)
    elseif g.emblem == 'gem' then
        gemAt(c, 12, 17, 2.8)
    else
        paint(c, pol(c, { { 6.5, 20 }, { 6, 13.5 }, { 9, 17 }, { 12, 12.8 }, { 15, 17 }, { 18, 13.5 }, { 17.5, 20 } }), GOLD)
        c:put(12, 18, CYAN.b)
    end
end

-- ---------------------------------------------------------------------------------------------
-- VIP (32x32, 4 frames): a purple badge with a gold ring and a gold crown. A light band sweeps the crown.
-- ---------------------------------------------------------------------------------------------
local function drawVip(c, f)
    paint(c, ell(c, 16, 16, 13, 13), ROYAL)
    local ring = sub(ell(c, 16, 16, 11, 11), ell(c, 16, 16, 9.5, 9.5))
    paint(c, ring, GOLD)
    local crown = pol(c, { { 9, 22 }, { 8, 12 }, { 12, 17 }, { 16, 10 }, { 20, 17 }, { 24, 12 }, { 23, 22 } })
    paint(c, crown, GOLD)
    c:put(16, 19, CYAN.b)
    c:put(11, 20, CYAN.b)
    c:put(21, 20, CYAN.b)
    local shine = ({ 20, 28, 36, 44 })[f]
    for y = 1, c.h do
        for x = 1, c.w do
            if crown:has(x, y) and math.abs((x + y) - shine) <= 1 then
                c:put(x, y, GOLD.hi)
            end
        end
    end
end

-- ---------------------------------------------------------------------------------------------
-- History (16x16): a rolled parchment scroll with ink lines.
-- ---------------------------------------------------------------------------------------------
local function drawHistory(c)
    paint(c, box(c, 4, 5, 9, 7), PARCH)
    paint(c, box(c, 3, 3, 11, 2), WOOD)
    paint(c, box(c, 3, 12, 11, 2), WOOD)
    ln(c, nil, 5, 6, 11, 6, INK)
    ln(c, nil, 5, 8, 10, 8, INK)
    ln(c, nil, 5, 10, 8, 10, INK)
end

-- ---------------------------------------------------------------------------------------------
-- Bundle (24x24): three stacked boxes with gold ribbons.
-- ---------------------------------------------------------------------------------------------
local function drawBundle(c)
    paint(c, box(c, 3, 15, 18, 7), RED)
    paint(c, box(c, 5, 10, 14, 5), VIOLET)
    paint(c, box(c, 7, 4, 10, 6), GOLD)
    paint(c, box(c, 11, 15, 2, 7), GOLD)
    paint(c, box(c, 11, 10, 2, 5), GOLD)
    paint(c, box(c, 11, 4, 2, 6), RED)
end

-- ---------------------------------------------------------------------------------------------
-- Points of a star (r1 = tips, r2 = inner corners) centred on (cx, cy), for pol().
local function starPts(cx, cy, r1, r2)
	local pts = {}
	for i = 0, 9 do
		local a = math.rad(-90 + i * 36)
		local r = if i % 2 == 0 then r1 else r2
		table.insert(pts, { cx + r * math.cos(a), cy + r * math.sin(a) })
	end
	return pts
end

-- Boost (16x16, 2 frames): an up arrow with a flame under it that flickers.
local function drawBoost(c, f)
	paint(c, pol(c, { { 8, 2 }, { 13, 7.5 }, { 10.5, 7.5 }, { 10.5, 11.5 }, { 5.5, 11.5 }, { 5.5, 7.5 }, { 3, 7.5 } }), CYAN)
	local tip = if f == 2 then 15.5 else 14
	paint(c, pol(c, { { 6, 12 }, { 10, 12 }, { 9, 13 }, { 8, tip }, { 7, 13 } }), GOLD)
	c:put(8, 13, GOLD.hi)
end

-- Diagonal glint: cells of mask m on the line x + y = k (2 px wide) turn white. Used by the animated frames.
local function glint(c, m, k)
    for y = 1, c.h do
        for x = 1, c.w do
            local d = x + y - k
            if (d == 0 or d == 1) and m:has(x, y) and c:get(x, y) then
                c:put(x, y, rgb(255, 255, 255))
            end
        end
    end
end

-- Hologram (16x16, 4 frames): a glowing wall block with brick lines and a scan line that runs down.
local function drawHologram(c, f)
    fill(c, box(c, 2, 2, 14, 14), rgb(14, 52, 112))
    local line = rgb(44, 148, 220)
    for _, y in { 6, 10 } do fill(c, box(c, 3, y, 12, 1), line) end
    for _, p in { { 8, 3, 3 }, { 5, 7, 3 }, { 12, 7, 3 }, { 8, 11, 4 } } do fill(c, box(c, p[1], p[2], 1, p[3]), line) end
    fill(c, sub(box(c, 2, 2, 14, 14), box(c, 3, 3, 12, 12)), rgb(96, 226, 255))
    local y = 3 + ((f - 1) * 3) % 12
    fill(c, box(c, 3, y, 12, 1), rgb(190, 248, 255))
    fill(c, box(c, 3, y + 1, 12, 1), rgb(64, 180, 240))
    for _, p in { { 2, 2 }, { 15, 2 }, { 2, 15 }, { 15, 15 } } do c:put(p[1], p[2], rgb(255, 255, 255)) end
end

-- CoinPile (24x24, 4 frames): three stacks of coins; a glint visits one stack after the other.
local function drawCoinPile(c, f)
    local function stack(x, base, n)
        for i = 0, n - 1 do
            local y = base - i * 3
            fill(c, box(c, x, y - 2, 8, 3), GOLD.b)
            fill(c, box(c, x, y, 8, 1), GOLD.d)
            fill(c, box(c, x + 6, y - 2, 2, 2), GOLD.m)
            fill(c, box(c, x, y - 2, 2, 2), GOLD.l)
            c:put(x + 3, y - 1, GOLD.d)
            c:put(x + 5, y - 1, GOLD.d)
        end
        local top = base - n * 3
        fill(c, box(c, x + 1, top - 1, 6, 1), GOLD.l)
        fill(c, box(c, x, top, 8, 1), GOLD.hi)
        fill(c, box(c, x + 2, top, 4, 1), GOLD.b)
        c:put(x, top + 1, GOLD.l)
    end
    stack(9, 18, 5)
    stack(2, 22, 3)
    stack(15, 22, 4)
    local spots = { { 5, 12 }, { 12, 3 }, { 19, 9 } }
    local p = spots[f]
    if p then sparkle(c, p[1], p[2], rgb(255, 255, 255), 1) end
end

-- Season 1 badge (28x28): a shield with the PIXEL DAWN picture (striped sky, rising sun, dark hills).
-- premium: gold rim with a crown, wings and a cyan gem, 4 frames with a glint; otherwise a steel rim and cold colours.
local function drawDawnBadge(c, f, premium)
    local shield = pol(c, { { 5, 5 }, { 23, 5 }, { 23, 16 }, { 14, 26.5 }, { 5, 16 } })
    local inner = pol(c, { { 7, 7 }, { 21, 7 }, { 21, 15.4 }, { 14, 23.8 }, { 7, 15.4 } })
    if premium then
        local wings = newMask(c.w, c.h)
        for _, w in { { 2, 8, 4, 2 }, { 3, 11, 3, 2 }, { 4, 14, 2, 2 }, { 24, 8, 4, 2 }, { 24, 11, 3, 2 }, { 24, 14, 2, 2 } } do
            wings = uni(wings, box(c, w[1], w[2], w[3], w[4]))
        end
        paint(c, wings, GOLD)
        local crown = uni(uni(box(c, 8, 3, 2, 3), box(c, 20, 3, 2, 3)), uni(box(c, 11, 4, 2, 2), box(c, 17, 4, 2, 2)))
        paint(c, crown, GOLD)
    end
    paint(c, sub(shield, inner), premium and GOLD or STEEL)
    local sky = premium
        and { rgb(78, 40, 150), rgb(120, 50, 178), rgb(186, 62, 176), rgb(240, 92, 142), rgb(255, 144, 92), rgb(255, 196, 92) }
        or { rgb(34, 60, 128), rgb(44, 84, 160), rgb(62, 118, 190), rgb(102, 160, 214), rgb(158, 200, 226), rgb(214, 228, 220) }
    for y = 7, 25 do
        for x = 1, c.w do
            if inner:has(x, y) then c:put(x, y, sky[math.clamp((y - 7) // 2 + 1, 1, 6)]) end
        end
    end
    local sun = ell(c, 14, 15, 4.4, 4.4)
    for y = 1, c.h do
        for x = 1, c.w do
            if sun:has(x, y) and inner:has(x, y) then
                c:put(x, y, y <= 12 and rgb(255, 252, 214) or (y <= 14 and rgb(255, 234, 128) or rgb(255, 204, 64)))
            end
        end
    end
    local ray = premium and rgb(255, 222, 130) or rgb(236, 244, 232)
    for _, p in { { 14, 9 }, { 15, 9 }, { 9, 11 }, { 20, 11 }, { 8, 14 }, { 21, 14 } } do
        if inner:has(p[1], p[2]) then c:put(p[1], p[2], ray) end
    end
    local hillTop = { 16, 16, 17, 17, 16, 16, 15, 15, 16, 17, 17, 16, 16, 16 }
    local far, near = premium and rgb(86, 38, 128) or rgb(40, 70, 120), premium and rgb(48, 22, 84) or rgb(24, 40, 82)
    for x = 8, 21 do
        local top = hillTop[x - 7] + 1
        for y = top, 25 do
            if inner:has(x, y) then c:put(x, y, (y == top) and far or near) end
        end
    end
    if premium then
        local g = { { 14, 2 }, { 15, 2 }, { 13, 3 }, { 14, 3 }, { 15, 3 }, { 16, 3 }, { 13, 4 }, { 14, 4 }, { 15, 4 }, { 16, 4 }, { 14, 5 }, { 15, 5 } }
        for i, p in g do c:put(p[1], p[2], i <= 4 and CYAN.l or (i <= 8 and CYAN.b or CYAN.m)) end
        c:put(14, 3, CYAN.hi)
        if f > 1 then glint(c, inner, 11 + f * 7) end
    end
end

local function drawPassBadge(c)
    drawDawnBadge(c, 1, false)
end

local function drawPassBadgePremium(c, f)
    drawDawnBadge(c, f, true)
end

local function drawQuestScroll(c)
	paint(c, box(c, 4, 4, 9, 9), PARCH)
	paint(c, box(c, 3, 3, 11, 2), WOOD)
	paint(c, box(c, 3, 12, 11, 2), WOOD)
	fill(c, box(c, 7, 6, 2, 4), RED.b)
	fill(c, box(c, 7, 11, 2, 1), RED.b)
end

-- Trophy (24x24): gold cup with handles, a stem, a base and a star.
local function drawTrophy(c)
	paint(c, pol(c, { { 5, 4 }, { 19, 4 }, { 18, 11 }, { 15, 15 }, { 9, 15 }, { 6, 11 } }), GOLD)
	paint(c, box(c, 10, 15, 4, 3), GOLD)
	paint(c, box(c, 7, 18, 10, 3), GOLD)
	paint(c, sub(ell(c, 4.5, 8, 2.5, 3), ell(c, 4.5, 8, 1.2, 1.6)), GOLD)
	paint(c, sub(ell(c, 19.5, 8, 2.5, 3), ell(c, 19.5, 8, 1.2, 1.6)), GOLD)
	fill(c, pol(c, starPts(12, 8.5, 3.4, 1.5)), GOLD.hi)
end

-- Lock (16x16): steel padlock with a keyhole.
local function drawLock(c)
	paint(c, sub(ell(c, 8, 6.5, 3.8, 4), ell(c, 8, 6.5, 2.2, 2.4)), STEEL)
	paint(c, box(c, 4, 8, 9, 6), STEEL)
	fill(c, box(c, 7, 9, 2, 3), rgb(40, 28, 50))
end

-- Gear (16x16): the settings gear: a round steel body, eight square teeth and a dark hole.
local function drawGear(c)
	local m = uni(ell(c, 8, 8, 5.2, 5.2), uni(box(c, 7, 2, 4, 14), box(c, 2, 7, 14, 4)))
	for _, p in ipairs({ { 3, 3 }, { 12, 3 }, { 3, 12 }, { 12, 12 } }) do
		m = uni(m, box(c, p[1], p[2], 3, 3))
	end
	local hole = ell(c, 8, 8, 2.3, 2.3)
	paint(c, sub(m, hole), STEEL)
	fill(c, hole, rgb(40, 28, 50))
end

-- Check (16x16): a green tick.
local function drawCheck(c)
	paint(c, pol(c, { { 2, 8 }, { 4, 6 }, { 7, 9 }, { 11, 4 }, { 13, 6 }, { 7, 13 } }), GREEN)
end

-- Star (16x16): a gold star.
local function drawStar(c)
	paint(c, pol(c, starPts(8, 8.5, 6.8, 3)), GOLD)
end

-- XP (16x16): a green crystal with a light core.
local function drawXP(c)
	paint(c, pol(c, { { 8, 2 }, { 13, 7 }, { 8, 14 }, { 3, 7 } }), GREEN)
	fill(c, ell(c, 8, 7, 2, 2), GREEN.hi)
end

-- Chests (24x24). Pixel = wood and blue steel; Royal = violet and gold with a crown. `open` lifts the lid.
-- Reward chests (24x24). style = { body ramp, band ramp, gem ramp, crown }. Closed: 4 frames, a glint runs over the bands.
-- Open: the lid is up, light and sparks come out.
local BLUE = { d = rgb(26, 48, 118), m = rgb(42, 80, 172), b = rgb(66, 122, 224), l = rgb(140, 190, 255), hi = rgb(236, 246, 255) }
local CHEST_PIXEL = { body = BLUE, band = STEEL, gem = GOLD, crown = false }
local CHEST_ROYAL = { body = VIOLET, band = GOLD, gem = CYAN, crown = true }

local function drawRewardChest(c, f, style, open)
    local body, band = style.body, style.band
    local function bands(y, h)
        for _, x in { 2, 6, 17, 21 } do paint(c, box(c, x, y, 2, h), band) end
    end
    paint(c, box(c, 2, 13, 21, 10), body)
    fill(c, box(c, 4, 16, 17, 1), body.m)
    fill(c, box(c, 4, 20, 17, 1), body.m)
    bands(13, 10)
    fill(c, box(c, 2, 22, 21, 1), band.d)
    if open then
        paint(c, box(c, 3, 2, 19, 4), body)
        fill(c, box(c, 3, 5, 19, 1), body.d)
        for _, x in { 6, 17 } do paint(c, box(c, x, 2, 2, 4), band) end
        fill(c, box(c, 3, 2, 19, 1), band.b)
        fill(c, box(c, 3, 6, 19, 7), rgb(44, 22, 34))
        fill(c, box(c, 4, 10, 17, 3), rgb(255, 196, 64))
        fill(c, box(c, 5, 8, 15, 3), rgb(255, 224, 110))
        fill(c, box(c, 7, 7, 11, 3), rgb(255, 244, 178))
        fill(c, box(c, 10, 6, 5, 4), rgb(255, 255, 240))
        fill(c, box(c, 2, 13, 21, 1), band.l)
        sparkle(c, 6, 8, rgb(255, 255, 255), 1)
        sparkle(c, 18, 9, rgb(255, 255, 255), 1)
        c:put(12, 4, style.gem.l)
        c:put(13, 4, style.gem.b)
    else
        paint(c, uni(box(c, 3, 6, 19, 1), box(c, 2, 7, 21, 5)), body)
        bands(7, 5)
        for _, x in { 6, 17 } do fill(c, box(c, x, 6, 2, 1), band.l) end
        fill(c, box(c, 2, 11, 21, 1), band.m)
        fill(c, box(c, 2, 12, 21, 1), rgb(26, 16, 32))
        if style.crown then
            paint(c, pol(c, { { 7, 6 }, { 7, 1.4 }, { 9.6, 4 }, { 12.5, 1 }, { 15.4, 4 }, { 18, 1.4 }, { 18, 6 } }), band)
            c:put(12, 4, CYAN.b)
            c:put(13, 4, CYAN.l)
        end
    end
    -- Lock plate with the gem.
    paint(c, box(c, 10, open and 14 or 10, 6, open and 5 or 7), band)
    local y = open and 15 or 12
    fill(c, box(c, 12, y, 2, 3), style.gem.b)
    c:put(12, y, style.gem.hi)
    c:put(13, y + 2, style.gem.d)
    if not open and f > 1 then glint(c, box(c, 2, 6, 21, 17), 6 + f * 8) end
end

local function drawChestPixel(c, open, f)
    drawRewardChest(c, f or 1, CHEST_PIXEL, open)
end

local function drawChestRoyal(c, open, f)
    drawRewardChest(c, f or 1, CHEST_ROYAL, open)
end

local function drawCrownIcon(c)
	paint(c, pol(c, { { 3, 11 }, { 3, 5 }, { 6, 8.5 }, { 8, 3 }, { 10, 8.5 }, { 13, 5 }, { 13, 11 } }), GOLD)
end

local function drawHeartIcon(c)
	paint(c, uni(uni(ell(c, 5.5, 6, 3.2, 3.2), ell(c, 10.5, 6, 3.2, 3.2)), pol(c, { { 2.5, 7.5 }, { 13.5, 7.5 }, { 8, 14 } })), RED)
end

local function drawBoltIcon(c)
	paint(c, pol(c, { { 9, 2 }, { 4, 9 }, { 7.5, 9 }, { 6, 14 }, { 12, 6.5 }, { 8.5, 6.5 } }), GOLD)
end

local function drawWallIcon(c)
	paint(c, box(c, 2, 3, 12, 10), RED)
	fill(c, box(c, 2, 7, 12, 1), RED.d)
	fill(c, box(c, 2, 10, 12, 1), RED.d)
	fill(c, box(c, 7, 3, 1, 4), RED.d)
	fill(c, box(c, 4, 7, 1, 3), RED.d)
	fill(c, box(c, 10, 10, 1, 3), RED.d)
end

local function drawPickIcon(c)
	fill(c, box(c, 7, 6, 2, 9), WOOD.m)
	paint(c, pol(c, { { 2, 4 }, { 8, 2 }, { 14, 4 }, { 12, 6 }, { 8, 4 }, { 4, 6 } }), STEEL)
end

local function drawWoodIcon(c)
	paint(c, ell(c, 8, 8, 6, 5), WOOD)
	fill(c, sub(ell(c, 8, 8, 3, 2.2), ell(c, 8, 8, 1, 1)), WOOD.hi)
end

local function drawDropIcon(c)
	paint(c, ell(c, 8, 4, 6, 3), RED)
	paint(c, box(c, 4, 8, 8, 6), WOOD)
	fill(c, box(c, 4, 10, 8, 1), STEEL.l)
end

local function drawFlameIcon(c)
	paint(c, pol(c, { { 8, 2 }, { 12, 7 }, { 13, 11 }, { 10, 15 }, { 6, 15 }, { 3, 11 }, { 4, 7 } }), RED)
	fill(c, pol(c, { { 6, 9 }, { 8, 6 }, { 10, 9 }, { 10, 13 }, { 6, 13 } }), GOLD.b)
end

-- Registry of icons: width, height, frame count, fps and the drawing function (c, frame).
-- ---------------------------------------------------------------------------------------------
local SPECS = {
    Coin = { w = 16, h = 16, frames = 6, fps = 8, draw = drawCoin },
    Gem = { w = 16, h = 16, frames = 4, fps = 6, draw = drawGem },
    GemPackS = { w = 32, h = 32, frames = 1, fps = 1, draw = function(c) drawPackS(c) end },
    GemPackM = { w = 32, h = 32, frames = 1, fps = 1, draw = function(c) drawPackM(c) end },
    GemPackL = { w = 32, h = 32, frames = 1, fps = 1, draw = function(c) drawPackL(c) end },
    GemPackXL = { w = 32, h = 32, frames = 1, fps = 1, draw = function(c) drawPackXL(c) end },
    GiftDaily = { w = 24, h = 24, frames = 2, fps = 3, draw = function(c, f) drawGift(c, f, GIFTS.Daily) end },
    GiftWeekly = { w = 24, h = 24, frames = 2, fps = 3, draw = function(c, f) drawGift(c, f, GIFTS.Weekly) end },
    GiftWelcome = { w = 24, h = 24, frames = 2, fps = 3, draw = function(c, f) drawGift(c, f, GIFTS.Welcome) end },
    Vip = { w = 32, h = 32, frames = 4, fps = 6, draw = drawVip },
    History = { w = 16, h = 16, frames = 1, fps = 1, draw = function(c) drawHistory(c) end },
    Bundle = { w = 24, h = 24, frames = 1, fps = 1, draw = function(c) drawBundle(c) end },
    Boost = { w = 16, h = 16, frames = 2, fps = 6, draw = drawBoost },
    Hologram = { w = 16, h = 16, frames = 4, fps = 6, draw = drawHologram },
    CoinPile = { w = 24, h = 24, frames = 4, fps = 6, draw = drawCoinPile },
    PassBadge = { w = 28, h = 28, frames = 1, fps = 1, draw = function(c) drawPassBadge(c) end },
    PassBadgePremium = { w = 28, h = 28, frames = 4, fps = 4, draw = drawPassBadgePremium },
    QuestScroll = { w = 16, h = 16, frames = 1, fps = 1, draw = function(c) drawQuestScroll(c) end },
    Trophy = { w = 24, h = 24, frames = 1, fps = 1, draw = function(c) drawTrophy(c) end },
    Lock = { w = 16, h = 16, frames = 1, fps = 1, draw = function(c) drawLock(c) end },
    Gear = { w = 16, h = 16, frames = 1, fps = 1, draw = function(c) drawGear(c) end },
    Check = { w = 16, h = 16, frames = 1, fps = 1, draw = function(c) drawCheck(c) end },
    Star = { w = 16, h = 16, frames = 1, fps = 1, draw = function(c) drawStar(c) end },
    XP = { w = 16, h = 16, frames = 1, fps = 1, draw = function(c) drawXP(c) end },
    ChestPixel = { w = 24, h = 24, frames = 4, fps = 5, draw = function(c, f) drawChestPixel(c, false, f) end },
    ChestPixelOpen = { w = 24, h = 24, frames = 1, fps = 1, draw = function(c) drawChestPixel(c, true) end },
    ChestRoyal = { w = 24, h = 24, frames = 4, fps = 5, draw = function(c, f) drawChestRoyal(c, false, f) end },
    ChestRoyalOpen = { w = 24, h = 24, frames = 1, fps = 1, draw = function(c) drawChestRoyal(c, true) end },
    -- Keys named by ShopConfig.Passes (ChestPixel and ChestRoyal are the chest sprites of ProgressConfig.Chests).
    ChestRare = { w = 24, h = 24, frames = 4, fps = 5, draw = function(c, f) drawChestPixel(c, false, f) end },
    ChestLegendary = { w = 24, h = 24, frames = 4, fps = 5, draw = function(c, f) drawChestRoyal(c, false, f) end },
    -- Lowercase keys named by ProgressConfig achievements.
    crown = { w = 16, h = 16, frames = 1, fps = 1, draw = drawCrownIcon },
    star = { w = 16, h = 16, frames = 1, fps = 1, draw = drawStar },
    heart = { w = 16, h = 16, frames = 1, fps = 1, draw = drawHeartIcon },
    bolt = { w = 16, h = 16, frames = 1, fps = 1, draw = drawBoltIcon },
    wall = { w = 16, h = 16, frames = 1, fps = 1, draw = drawWallIcon },
    pick = { w = 16, h = 16, frames = 1, fps = 1, draw = drawPickIcon },
    wood = { w = 16, h = 16, frames = 1, fps = 1, draw = drawWoodIcon },
    chest = { w = 24, h = 24, frames = 4, fps = 5, draw = function(c, f) drawChestPixel(c, false, f) end },
    drop = { w = 16, h = 16, frames = 1, fps = 1, draw = drawDropIcon },
    flame = { w = 16, h = 16, frames = 1, fps = 1, draw = drawFlameIcon },
    scroll = { w = 16, h = 16, frames = 1, fps = 1, draw = function(c) drawQuestScroll(c) end },
}

-- BuildIcon(key) -> sprite set, or nil for an unknown key. Memoised per key.
function ShopArt.BuildIcon(key)
    if typeof(key) ~= 'string' then
        return nil
    end
    local spec = SPECS[key]
    if spec == nil then
        return nil
    end
    local skey = 'Shop_' .. key
    local hit = cache[skey]
    if hit then
        return hit
    end
    local frames = {}
    for f = 1, spec.frames do
        local c = newCanvas(spec.w, spec.h)
        spec.draw(c, f)
        outline(c)
        frames[f] = toBuffer(c)
    end
    local set = { key = skey, width = spec.w, height = spec.h, anims = { default = frames }, fps = { default = spec.fps } }
    cache[skey] = set
    return set
end

-- ---------------------------------------------------------------------------------------------
-- PixelFx specs (units: effect pixels, seconds, degrees). Each under 1 s and at most 24 particles.
-- ---------------------------------------------------------------------------------------------
ShopArt.Fx = {
    CoinBurst = {
        duration = 0.9,
        bursts = {
            { t = 0, count = 14, shape = 'coin', size = { 2, 3 }, colors = { GOLD.b, GOLD.l }, speed = { 40, 80 }, angle = { 0, 360 }, gravity = 140, life = { 0.5, 0.8 }, from = 'center' },
        },
    },
    GemBurst = {
        duration = 0.9,
        flash = { t = 0, color = rgb(200, 250, 255), size = 10, life = 0.12 },
        bursts = {
            { t = 0, count = 10, shape = 'star', size = { 2, 3 }, colors = { CYAN.b, CYAN.l, CYAN.hi }, speed = { 30, 70 }, angle = { 0, 360 }, gravity = 40, life = { 0.5, 0.75 }, from = 'center' },
            { t = 0.1, count = 6, shape = 'square', size = { 1, 2 }, colors = { CYAN.m, CYAN.hi }, speed = { 20, 50 }, angle = { 0, 360 }, gravity = 60, life = { 0.4, 0.65 }, from = 'center' },
        },
    },
    Unlock = {
        duration = 0.9,
        flash = { t = 0, color = rgb(255, 250, 220), size = 12, life = 0.15 },
        bursts = {
            { t = 0, count = 12, shape = 'star', size = { 2, 3 }, colors = { GOLD.b, GOLD.hi }, speed = { 50, 90 }, angle = { 0, 360 }, gravity = 30, life = { 0.5, 0.75 }, from = 'center' },
            { t = 0.15, count = 8, shape = 'square', size = { 1, 2 }, colors = { VIOLET.l, CYAN.l }, speed = { 30, 60 }, angle = { 0, 360 }, gravity = 60, life = { 0.5, 0.7 }, from = 'center' },
        },
    },
}

return ShopArt