-- SpriteForge: turns Templates + Palettes into RGBA pixel buffers (ARCHITECTURE section 5).
-- Pure Luau: only uses buffer, Color3 and string/table helpers, so it runs on server and client.
-- Buffers: buffer.create(w * h * 4), RGBA bytes 0..255, row-major, top row first.
local Palettes = require(script.Parent.Palettes)
local Templates = require(script.Parent.Templates)
-- SkinArt (cosmetic designs) is optional: a missing or broken module only turns the designed skins off.
local SkinArt = nil
do
	local module = script.Parent:FindFirstChild("SkinArt")
	if module then
		local ok, mod = pcall(require, module)
		if ok and type(mod) == "table" then
			SkinArt = mod
		else
			warn("[SpriteForge] SkinArt failed to load: " .. tostring(mod))
		end
	end
end

local SpriteForge = {}

local EMPTY = "."
local NO_SHADE = { E = true, W = true }
local CHAR_W = 24
local CHAR_H = 32
local UPPER_ROWS = 24
local LEG_ROWS = 8

local cache = {}
local validated = {}

local function fail(message)
	error("[SpriteForge] " .. message, 3)
end

-- Asserts every row has exactly w characters and there are exactly h rows.
local function checkRows(name, rows, w, h)
	if type(rows) ~= "table" then
		fail(string.format("template '%s' is not a list of rows", name))
	end
	if #rows ~= h then
		fail(string.format("template '%s' has %d rows, expected %d", name, #rows, h))
	end
	for i = 1, h do
		local row = rows[i]
		local len = if type(row) == "string" then #row else -1
		if len ~= w then
			fail(string.format("template '%s' row %d has length %d, expected %d", name, i, len, w))
		end
	end
end

local function validateCharacter(tpl)
	if validated.Character then
		return
	end
	if tpl.width ~= CHAR_W or tpl.height ~= CHAR_H then
		fail(string.format("Character template is %dx%d, expected %dx%d", tpl.width, tpl.height, CHAR_W, CHAR_H))
	end
	checkRows("Character.upper", tpl.upper, CHAR_W, UPPER_ROWS)
	if #tpl.legs ~= 4 then
		fail(string.format("template 'Character.legs' has %d variants, expected 4", #tpl.legs))
	end
	for i, legs in tpl.legs do
		checkRows("Character.legs[" .. i .. "]", legs, CHAR_W, LEG_ROWS)
	end
	for name, frames in tpl.motion or {} do
		for i, f in frames do
			checkRows("Character.motion." .. name .. "[" .. i .. "].legs", f.legs, CHAR_W, LEG_ROWS)
			for _, arm in f.arms or {} do
				if tpl.arms == nil or tpl.arms[arm] == nil then
					fail(string.format("Character.motion.%s[%d] uses unknown arm pose '%s'", name, i, tostring(arm)))
				end
			end
		end
	end
	validated.Character = true
end

local function validateProp(spriteId, tpl)
	if type(tpl) ~= "table" then
		fail("unknown prop template '" .. tostring(spriteId) .. "'")
	end
	if type(tpl.frames) ~= "table" or #tpl.frames == 0 then
		fail(string.format("template '%s' has no frames", spriteId))
	end
	for i, frame in tpl.frames do
		checkRows(spriteId .. ".frames[" .. i .. "]", frame, tpl.width, tpl.height)
	end
end

-- Rows of strings -> 2D array of single-character strings.
local function toCells(rows, w, h)
	local cells = table.create(h)
	for y = 1, h do
		local row = rows[y]
		local line = table.create(w)
		for x = 1, w do
			line[x] = string.sub(row, x, x)
		end
		cells[y] = line
	end
	return cells
end

local function cellAt(cells, w, h, x, y)
	if x < 1 or y < 1 or x > w or y > h then
		return EMPTY
	end
	return cells[y][x]
end

local function writePixel(buf, idx, color, alpha)
	buffer.writeu8(buf, idx, math.round(color.R * 255))
	buffer.writeu8(buf, idx + 1, math.round(color.G * 255))
	buffer.writeu8(buf, idx + 2, math.round(color.B * 255))
	buffer.writeu8(buf, idx + 3, alpha)
end

-- Shading + outline rules from ARCHITECTURE section 5.
-- Soft slots (slot.alpha set, used by SkinArt auras, glows and sparkles) are see-through: they are drawn flat with
-- that alpha, never shade or outline their neighbours, and a soft cell touching a solid cell becomes outline.
local function render(cells, w, h, palette, templateName, paletteName)
	local buf = buffer.create(w * h * 4)
	local outline = Palettes.Outline
	local function solid(x, y)
		if x < 1 or y < 1 or x > w or y > h then
			return false
		end
		local c = cells[y][x]
		if c == EMPTY then
			return false
		end
		local slot = palette[c]
		return slot == nil or slot.alpha == nil
	end
	for y = 1, h do
		for x = 1, w do
			local idx = ((y - 1) * w + (x - 1)) * 4
			local c = cells[y][x]
			local slot = c ~= EMPTY and palette[c] or nil
			if c ~= EMPTY and slot == nil then
				fail(string.format("palette '%s' has no slot '%s' used by template '%s'", paletteName, c, templateName))
			end
			if slot and slot.alpha == nil then
				local color
				if NO_SHADE[c] then
					color = slot.base
				elseif not solid(x, y + 1) or not solid(x + 1, y) then
					color = slot.shade
				elseif not solid(x, y - 1) and not solid(x - 1, y) then
					color = slot.light
				else
					color = slot.base
				end
				writePixel(buf, idx, color, 255)
			elseif solid(x - 1, y) or solid(x + 1, y) or solid(x, y - 1) or solid(x, y + 1) then
				writePixel(buf, idx, outline, 255)
			elseif slot then
				writePixel(buf, idx, slot.base, math.round(math.clamp(slot.alpha, 0, 1) * 255))
			end
		end
	end
	return buf
end

---------------------------------------------------------------------------------------------------
-- Canvas: a grid of palette letters that SkinArt designs paint on. "." = empty. A view shares the cells of its
-- canvas but adds an offset, so a design can paint in template coordinates (canvas:view(ox, oy)).
---------------------------------------------------------------------------------------------------
local Canvas = {}
Canvas.__index = Canvas

local function newCanvas(w, h)
	local cells = table.create(h)
	for y = 1, h do
		cells[y] = table.create(w, EMPTY)
	end
	return setmetatable({ w = w, h = h, cells = cells, ox = 0, oy = 0 }, Canvas)
end

function Canvas:view(ox, oy)
	return setmetatable({ w = self.w, h = self.h, cells = self.cells, ox = self.ox + ox, oy = self.oy + oy }, Canvas)
end

function Canvas:get(x, y)
	x, y = x + self.ox, y + self.oy
	if x < 1 or y < 1 or x > self.w or y > self.h then
		return EMPTY
	end
	return self.cells[y][x]
end

function Canvas:set(x, y, c)
	x, y = math.round(x + self.ox), math.round(y + self.oy)
	if x < 1 or y < 1 or x > self.w or y > self.h then
		return
	end
	self.cells[y][x] = c
end

-- Sets only empty cells (paints behind what is there).
function Canvas:under(x, y, c)
	if self:get(x, y) == EMPTY then
		self:set(x, y, c)
	end
end

function Canvas:rect(x1, y1, x2, y2, c)
	for y = y1, y2 do
		for x = x1, x2 do
			self:set(x, y, c)
		end
	end
end

-- Rows of letters with the top-left at (x, y): " " keeps the cell, "." clears it. map (optional) renames letters.
function Canvas:stamp(x, y, rows, map)
	for j, row in rows do
		for i = 1, #row do
			local c = string.sub(row, i, i)
			if c ~= " " then
				self:set(x + i - 1, y + j - 1, map and map[c] or c)
			end
		end
	end
end

function Canvas:line(x1, y1, x2, y2, c)
	local n = math.max(math.abs(x2 - x1), math.abs(y2 - y1))
	for k = 0, n do
		local t = if n == 0 then 0 else k / n
		self:set(math.round(x1 + (x2 - x1) * t), math.round(y1 + (y2 - y1) * t), c)
	end
end

-- fn(x, y, c) -> new letter or nil (keep), for every cell of the region (view coordinates; whole canvas by default).
function Canvas:each(fn, x1, y1, x2, y2)
	x1 = x1 or 1 - self.ox
	y1 = y1 or 1 - self.oy
	x2 = x2 or self.w - self.ox
	y2 = y2 or self.h - self.oy
	for y = y1, y2 do
		for x = x1, x2 do
			local c = self:get(x, y)
			local n = fn(x, y, c)
			if n ~= nil and n ~= c then
				self:set(x, y, n)
			end
		end
	end
end

-- Renames letters (map[from] = to) in the region.
function Canvas:recolor(map, x1, y1, x2, y2)
	self:each(function(_, _, c)
		return map[c]
	end, x1, y1, x2, y2)
end

-- Paints letter c on empty cells within Manhattan distance r of the seed cells (seed(letter) -> bool; default: any
-- filled cell). Used for soft glows and auras.
function Canvas:halo(c, r, seed)
	local w, h, cells = self.w, self.h, self.cells
	local near = {}
	for y = 1, h do
		for x = 1, w do
			local v = cells[y][x]
			if v ~= EMPTY and (seed == nil or seed(v)) then
				for dy = -r, r do
					local rem = r - math.abs(dy)
					for dx = -rem, rem do
						local nx, ny = x + dx, y + dy
						if nx >= 1 and ny >= 1 and nx <= w and ny <= h and cells[ny][nx] == EMPTY then
							near[ny * 4096 + nx] = true
						end
					end
				end
			end
		end
	end
	for k in near do
		cells[k // 4096][k % 4096] = c
	end
end

SpriteForge.Canvas = newCanvas

-- Upper body moves down `dy` and right `dx` pixels; legs stay anchored at rows 25..32. `lift` moves the whole
-- frame up (row 1 and the last leg row are empty, so nothing is cut).
local function composeCharacter(upper, legs, dy, dx, lift)
	dx = dx or 0
	lift = lift or 0
	local rows = table.create(CHAR_H)
	for y = 1, CHAR_H do
		local sy = y + lift
		local upperRow = sy - dy
		local hasUpper = upperRow >= 1 and upperRow <= UPPER_ROWS
		local legRow = sy - UPPER_ROWS
		local legLine = if legRow >= 1 and legRow <= LEG_ROWS then legs[legRow] else nil
		local chars = table.create(CHAR_W)
		for x = 1, CHAR_W do
			local c = EMPTY
			local ux = x - dx
			if hasUpper and ux >= 1 and ux <= CHAR_W then
				c = string.sub(upper[upperRow], ux, ux)
			end
			if legLine then
				local lc = string.sub(legLine, x, x)
				if lc ~= EMPTY then
					c = lc
				end
			end
			chars[x] = c
		end
		rows[y] = table.concat(chars)
	end
	return rows
end

-- UPPER with arm poses applied (Templates ARMS edits: { x1, x2, row, letter }).
local function applyArms(upper, arms, names)
	if names == nil or #names == 0 then
		return upper
	end
	local rows = table.clone(upper)
	for _, name in names do
		for _, e in arms[name] do
			local x1, x2, row, ch = e[1], e[2], e[3], e[4]
			local line = rows[row]
			rows[row] = string.sub(line, 1, x1 - 1) .. string.rep(ch, x2 - x1 + 1) .. string.sub(line, x2 + 1)
		end
	end
	return rows
end

-- Horizontal mirror of a full buffer (used for the _flip anims).
local function mirrorBuffer(src, w, h)
	local dst = buffer.create(w * h * 4)
	for y = 0, h - 1 do
		for x = 0, w - 1 do
			buffer.writeu32(dst, (y * w + x) * 4, buffer.readu32(src, (y * w + (w - 1 - x)) * 4))
		end
	end
	return dst
end

local function mirrorAll(frames, w, h)
	local out = {}
	for i, buf in frames do
		out[i] = mirrorBuffer(buf, w, h)
	end
	return out
end

function SpriteForge.GetKey(set)
	return set.key
end

-- Character: idle (2 frames), walk (4 frames) and the motion anims (run, slidein, slide, slideout), plus mirrored
-- _flip variants. set.grip[anim][frame] = { dx, dy }: how far the hands moved in that motion frame (facing side +x).
function SpriteForge.BuildCharacter(paletteId)
	local key = "char:" .. tostring(paletteId)
	local existing = cache[key]
	if existing then
		return existing
	end
	local palette = Palettes.Characters[paletteId]
	if palette == nil then
		fail("unknown character palette '" .. tostring(paletteId) .. "'")
	end
	local tpl = Templates.Character.Default
	validateCharacter(tpl)
	local design = SkinArt and SkinArt.Characters and SkinArt.Characters[paletteId]
	if design then
		local set = SpriteForge._buildDesignedCharacter(key, paletteId, palette, tpl, design)
		cache[key] = set
		return set
	end

	local function frame(legIndex, dy)
		local rows = composeCharacter(tpl.upper, tpl.legs[legIndex], dy)
		local cells = toCells(rows, CHAR_W, CHAR_H)
		return render(cells, CHAR_W, CHAR_H, palette, "Character.Default", paletteId)
	end

	local idle = { frame(1, 0), frame(1, 1) }
	local walk = { frame(1, 0), frame(2, 1), frame(3, 0), frame(4, 1) }
	local anims = {
		idle = idle,
		walk = walk,
		idle_flip = mirrorAll(idle, CHAR_W, CHAR_H),
		walk_flip = mirrorAll(walk, CHAR_W, CHAR_H),
	}
	local grip = {}
	for name, frames in tpl.motion or {} do
		local bufs, offsets = {}, {}
		for i, f in frames do
			local upper = applyArms(tpl.upper, tpl.arms, f.arms)
			local rows = composeCharacter(upper, f.legs, f.dy or 0, f.dx or 0, f.lift or 0)
			bufs[i] = render(toCells(rows, CHAR_W, CHAR_H), CHAR_W, CHAR_H, palette, "Character." .. name, paletteId)
			offsets[i] = { f.dx or 0, (f.dy or 0) - (f.lift or 0) }
		end
		anims[name] = bufs
		anims[name .. "_flip"] = mirrorAll(bufs, CHAR_W, CHAR_H)
		grip[name] = offsets
	end
	local set = {
		key = key,
		width = CHAR_W,
		height = CHAR_H,
		anims = anims,
		grip = grip,
	}
	cache[key] = set
	return set
end

-- Designed character (SkinArt.Characters[id]): the body is composed as usual, then placed on a canvas padded by
-- design.pad = { x = side pixels, top = pixels above } (nothing below, so the feet stay on the ground). Per frame:
-- design.back paints behind the body (capes, auras), design.front paints over it (helmets, hoods, crowns).
-- ctx.up paints in upper-body template coordinates (moves with the body), ctx.legs in leg-row coordinates.
-- set.bodyOffset = { pad.x, pad.top } maps body pixels to set pixels; set.fps overrides anim speeds. design.idleFrames
-- may be any count; design.idleDy = { body drop per idle frame }.
function SpriteForge._buildDesignedCharacter(key, paletteId, basePalette, tpl, design)
	local pad = design.pad or {}
	local px, top = pad.x or 0, pad.top or 0
	local W, H = CHAR_W + 2 * px, CHAR_H + top
	local palette = table.clone(basePalette)
	for k, slot in design.palette or {} do
		palette[k] = slot
	end
	local name = "Character." .. tostring(paletteId)

	local function frame(anim, i, n, upper, legs, dy, dx, lift, legIndex)
		local rows = composeCharacter(upper, legs, dy, dx, lift)
		local g = newCanvas(W, H)
		local ctx = {
			anim = anim, i = i, n = n, dy = dy, dx = dx, lift = lift, leg = legIndex,
			up = g:view(px + dx, top + dy - lift),
			legs = g:view(px, top + UPPER_ROWS - lift),
			body = g:view(px, top),
			W = W, H = H, px = px, top = top,
		}
		if design.back then
			design.back(g, ctx)
		end
		for y = 1, CHAR_H do
			local row = rows[y]
			local line = g.cells[y + top]
			for x = 1, CHAR_W do
				local c = string.sub(row, x, x)
				if c ~= EMPTY then
					line[x + px] = c
				end
			end
		end
		if design.front then
			design.front(g, ctx)
		end
		if design.post then
			design.post(g, ctx)
		end
		return render(g.cells, W, H, palette, name .. "." .. anim, paletteId)
	end

	local idleN = design.idleFrames or 2
	local idleDy = design.idleDy or (if idleN == 4 then { 0, 0, 1, 1 } else { 0, 1 })
	local idle, walk = {}, {}
	for i = 1, idleN do
		idle[i] = frame("idle", i, idleN, tpl.upper, tpl.legs[1], idleDy[i] or 0, 0, 0, 1)
	end
	local walkLegs, walkDy = { 1, 2, 3, 4 }, { 0, 1, 0, 1 }
	for i = 1, 4 do
		walk[i] = frame("walk", i, 4, tpl.upper, tpl.legs[walkLegs[i]], walkDy[i], 0, 0, walkLegs[i])
	end
	local anims = {
		idle = idle,
		walk = walk,
		idle_flip = mirrorAll(idle, W, H),
		walk_flip = mirrorAll(walk, W, H),
	}
	local grip = {}
	for animName, frames in tpl.motion or {} do
		local bufs, offsets = {}, {}
		for i, f in frames do
			local upper = applyArms(tpl.upper, tpl.arms, f.arms)
			bufs[i] = frame(animName, i, #frames, upper, f.legs, f.dy or 0, f.dx or 0, f.lift or 0, 0)
			offsets[i] = { f.dx or 0, (f.dy or 0) - (f.lift or 0) }
		end
		anims[animName] = bufs
		anims[animName .. "_flip"] = mirrorAll(bufs, W, H)
		grip[animName] = offsets
	end
	local fps = {}
	if idleN == 4 then
		fps.idle = 6
	end
	for k, v in design.fps or {} do
		fps[k] = v
	end
	return {
		key = key,
		width = W,
		height = H,
		anims = anims,
		grip = grip,
		fps = fps,
		bodyOffset = { px, top },
		skin = paletteId,
	}
end

-- Prop: default (frame 1); Chest also gets open (frame 2).
function SpriteForge.BuildProp(spriteId, paletteId)
	local key = "prop:" .. tostring(spriteId) .. ":" .. tostring(paletteId)
	local existing = cache[key]
	if existing then
		return existing
	end
	local tpl = Templates.Props[spriteId]
	validateProp(spriteId, tpl)
	local palette = Palettes.Props[paletteId]
	if palette == nil then
		fail("unknown prop palette '" .. tostring(paletteId) .. "'")
	end

	local anims = {}
	for i, frameRows in tpl.frames do
		local cells = toCells(frameRows, tpl.width, tpl.height)
		local buf = render(cells, tpl.width, tpl.height, palette, spriteId, paletteId)
		if i == 1 then
			anims.default = { buf }
		elseif i == 2 then
			anims.open = { buf }
		end
	end

	local set = { key = key, width = tpl.width, height = tpl.height, anims = anims }
	cache[key] = set
	return set
end

-- Item icon (ARCHITECTURE section 17). Weapons and the pickaxe also get a mirrored "default_flip".
-- Slot R takes the rarity colour. ItemConfig is required lazily so module load has no side effects.
local BLASTER_IDS = { PixelPistol = true, RapidRepeater = true, BurstBlaster = true, ScatterCannon = true, LongLaser = true }

-- Resolves an item skin (Phase 6): returns skinName, overrides, or nil when the skin does not apply to this item.
local function itemSkin(itemId, skinKey)
	if type(skinKey) ~= "string" then
		return nil
	end
	local family = nil
	if BLASTER_IDS[itemId] then
		family = Palettes.ItemSkins.Blaster
	elseif itemId == "Pickaxe" then
		family = Palettes.ItemSkins.Pickaxe
	end
	local overrides = family and family[skinKey]
	if overrides == nil then
		return nil
	end
	return skinKey, overrides
end

-- BuildItem(itemId, rarity, skinKey?): skinKey recolours the item's ItemSkins slots (never slot R). Unknown or nil skin = base look.
function SpriteForge.BuildItem(itemId: string, rarity: string?, skinKey: string?)
	local rarityName = rarity or "Common"
	local skinName, overrides = itemSkin(itemId, skinKey)
	local key = "item:" .. tostring(itemId) .. ":" .. rarityName .. (skinName and (":" .. skinName) or "")
	local existing = cache[key]
	if existing then
		return existing
	end
	local tpl = Templates.Items[itemId]
	if tpl == nil then
		fail("unknown item template '" .. tostring(itemId) .. "'")
	end
	local basePalette = Palettes.Items[itemId]
	if basePalette == nil then
		fail("no item palette for '" .. tostring(itemId) .. "'")
	end
	local ItemConfig = require(script.Parent.Parent.Config.ItemConfig)
	local trim = ItemConfig.RarityColors[rarityName]
	if trim == nil then
		fail("unknown rarity '" .. rarityName .. "'")
	end
	local palette = table.clone(basePalette)
	palette.R = Palettes.Ramp(trim)
	if overrides then
		for slot, ramp in overrides do
			if slot ~= "R" then
				palette[slot] = ramp
			end
		end
	end

	local w, h = tpl.width, tpl.height
	checkRows("item '" .. itemId .. "'", tpl.frames[1], w, h)
	local cells = toCells(tpl.frames[1], w, h)

	-- Designed skin (SkinArt.Items[family][skin]): painted on a padded canvas, may have several frames.
	local family = if BLASTER_IDS[itemId] then "Blaster" elseif itemId == "Pickaxe" then "Pickaxe" else nil
	local design = skinName and family and SkinArt and SkinArt.Items and SkinArt.Items[family]
		and SkinArt.Items[family][skinName]
	if design then
		local set = SpriteForge._buildDesignedItem(key, itemId, rarityName, tpl, cells, palette, design)
		cache[key] = set
		return set
	end

	local buf = render(cells, w, h, palette, itemId, itemId)
	local anims = { default = { buf } }
	if tpl.flip then
		anims.default_flip = { mirrorBuffer(buf, w, h) }
	end
	local set = { key = key, width = w, height = h, anims = anims }
	cache[key] = set
	return set
end

-- design = { pad = { l, r, t, b }, frames = n, fps = n, palette = { slots }, paint = function(v, ctx) }.
-- v paints in template coordinates; ctx = { i, n, itemId, rarity, a = SkinArt.Anchors[itemId], canvas }.
-- set.anchor = the grip point as fractions of the set (the unpadded icon's 0.15, 0.5).
function SpriteForge._buildDesignedItem(key, itemId, rarityName, tpl, baseCells, basePalette, design)
	local w, h = tpl.width, tpl.height
	local pad = design.pad or {}
	local l, r, t, b = pad[1] or 0, pad[2] or 0, pad[3] or 0, pad[4] or 0
	local W, H = w + l + r, h + t + b
	local palette = table.clone(basePalette)
	for k, slot in design.palette or {} do
		palette[k] = slot
	end
	local anchors = SkinArt.Anchors and SkinArt.Anchors[itemId] or {}
	local n = design.frames or 1
	local frames = table.create(n)
	for i = 1, n do
		local g = newCanvas(W, H)
		for y = 1, h do
			for x = 1, w do
				g.cells[y + t][x + l] = baseCells[y][x]
			end
		end
		local v = g:view(l, t)
		design.paint(v, { i = i, n = n, itemId = itemId, rarity = rarityName, a = anchors, canvas = g, w = w, h = h })
		frames[i] = render(g.cells, W, H, palette, itemId .. ":" .. key, key)
	end
	local anims = { default = frames }
	if tpl.flip then
		anims.default_flip = mirrorAll(frames, W, H)
	end
	return {
		key = key,
		width = W,
		height = H,
		anims = anims,
		fps = { default = design.fps or 8 },
		anchor = { (l + 0.15 * w) / W, (t + 0.5 * h) / H },
	}
end
-- Walls (ARCHITECTURE section 25). Faces 40x32, caps 40x6; state = "intact" | "dmg1" | "dmg2".
-- Unknown skin ids fall back to Palettes.WallSkins[material].Default.
local WALL_STATES = { intact = true, dmg1 = true, dmg2 = true }

local function wallPalette(material, skinId)
	local skins = Palettes.WallSkins[material]
	if skins == nil then
		fail("unknown wall material '" .. tostring(material) .. "'")
	end
	local skin = skinId or "Default"
	local palette = skins[skin]
	if palette == nil then
		skin = "Default"
		palette = skins.Default
	end
	return palette, skin
end

-- SkinArt.Walls[material][skin] design, or nil (plain palette skin).
local function wallDesign(material, skin)
	local list = SkinArt and SkinArt.Walls and SkinArt.Walls[material]
	return list and list[skin] or nil
end

-- Cuts a damage state into a designed wall: wherever the state's template differs from the intact one, its holes
-- ("."), cracks ("X") and hole rims ("O") replace the design, so every skin breaks exactly like the base wall.
local function applyWallDamage(cells, intactRows, stateRows, w, h)
	for y = 1, h do
		local a, b = intactRows[y], stateRows[y]
		for x = 1, w do
			local d = string.sub(b, x, x)
			if d ~= string.sub(a, x, x) and (d == EMPTY or d == "X" or d == "O") then
				cells[y][x] = d
			end
		 end
	end
end

-- Designed wall (kind "Face" 40x32 or "Cap" 40x6): design.face / design.cap paint every frame on the material's intact
-- template, then the damage state is cut in. design = { frames, fps, palette, face = fn(g, ctx), cap = fn(g, ctx) }.
local function buildDesignedWall(kind, material, skin, state, palette, design, key, w, h)
	local tplFn = Templates.Walls[kind][material]
	local intact = tplFn("intact")
	local damaged = if state ~= "intact" then tplFn(state) else nil
	local pal = table.clone(palette)
	for k, slot in design.palette or {} do
		pal[k] = slot
	end
	local paint = if kind == "Face" then design.face else design.cap
	local n = if paint then design.frames or 1 else 1
	local frames = table.create(n)
	for i = 1, n do
		local g = newCanvas(w, h)
		g.cells = toCells(intact, w, h)
		if paint then
			paint(g, { i = i, n = n, kind = kind, material = material, skin = skin, state = state })
		end
		if damaged then
			applyWallDamage(g.cells, intact, damaged, w, h)
		end
		frames[i] = render(g.cells, w, h, pal, "Wall." .. kind .. "." .. material .. "." .. skin, skin)
	end
	return { key = key, width = w, height = h, anims = { default = frames }, fps = { default = design.fps or 8 }, skin = skin }
end

function SpriteForge.BuildWallFace(material: string, skinId: string?, state: string)
	if not WALL_STATES[state] then
		fail("unknown wall state '" .. tostring(state) .. "'")
	end
	local palette, skin = wallPalette(material, skinId)
	local key = "wallface:" .. material .. ":" .. skin .. ":" .. state
	local existing = cache[key]
	if existing then
		return existing
	end
	local design = wallDesign(material, skin)
	if design then
		local set = buildDesignedWall("Face", material, skin, state, palette, design, key, 40, 32)
		cache[key] = set
		return set
	end
	local rows = Templates.Walls.Face[material](state)
	local cells = toCells(rows, 40, 32)
	local buf = render(cells, 40, 32, palette, "Wall.Face." .. material .. "." .. state, skin)
	local set = { key = key, width = 40, height = 32, anims = { default = { buf } } }
	cache[key] = set
	return set
end

function SpriteForge.BuildWallCap(material: string, skinId: string?, state: string)
	if not WALL_STATES[state] then
		fail("unknown wall state '" .. tostring(state) .. "'")
	end
	local palette, skin = wallPalette(material, skinId)
	local key = "wallcap:" .. material .. ":" .. skin .. ":" .. state
	local existing = cache[key]
	if existing then
		return existing
	end
	local design = wallDesign(material, skin)
	if design then
		local set = buildDesignedWall("Cap", material, skin, state, palette, design, key, 40, 6)
		cache[key] = set
		return set
	end
	local rows = Templates.Walls.Cap[material](state)
	local cells = toCells(rows, 40, 6)
	local buf = render(cells, 40, 6, palette, "Wall.Cap." .. material .. "." .. state, skin)
	local set = { key = key, width = 40, height = 6, anims = { default = { buf } } }
	cache[key] = set
	return set
end

return SpriteForge
