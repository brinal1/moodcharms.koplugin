-- Loads the pictures and paints a charm on its chain.
local Blitbuffer = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local RenderImage = require("ui/renderimage")
local Screen = require("device").screen
local logger = require("logger")

local floor, max, min = math.floor, math.max, math.min

local Draw = {
    dir = nil,    -- plugin folder, set by main.lua
    cache = {},   -- scaled pictures currently in use
}

Draw.JEWELS = { "rose", "sapphire", "emerald", "amethyst", "amber", "ruby" }

-- Sizes in drawing units (a charm canvas is 240 units wide)
local PIECE = {
    bead  = { w = 68, h = 42 },
    gem   = { w = 68, h = 78 },
    drop  = { w = 68, h = 58 },
    pearl = { w = 68, h = 32 },
    knot  = { w = 68, h = 50 },
    ropeknot = { w = 68, h = 52 },
}
local RING_TOP = 13   -- where the thread meets the ring, from the top of a charm picture
local ORDER = {
    beads = { "bead" },
    pearls = { "pearl" },
    leather = { "knot" },
    rope = { "ropeknot" },
    jewels = { "drop", "pearl", "gem", "pearl" },
}
local GAP = { beads = 25, pearls = 7, jewels = 10, leather = 0, rope = 0 }
local START = { beads = 9, pearls = 4, jewels = 4, leather = -2, rope = -2 }
-- Cords are one long strand with a single knot, so they have no stones to color.
Draw.CORDS = { leather = true, rope = true }
local ROPE_TILE = 102 -- length of one stretch of rope in drawing units

function Draw:clear()
    for _, bb in pairs(self.cache) do
        if bb then bb:free() end
    end
    self.cache = {}
end

-- Shelves use many sizes: start over before that takes too much memory.
function Draw:trim()
    local n = 0
    for _ in pairs(self.cache) do n = n + 1 end
    if n > 90 then self:clear() end
end

-- Returns a picture scaled to w x h (kept in memory until clear()).
function Draw:picture(set, name, w, h)
    w, h = max(1, floor(w + 0.5)), max(1, floor(h + 0.5))
    local key = set .. "/" .. name .. "/" .. w .. "x" .. h
    local bb = self.cache[key]
    if bb == nil then
        local file = self.dir .. "/charms/" .. set .. "/" .. name .. ".png"
        local ok, res = pcall(function()
            local img = RenderImage:renderImageFile(file, false)
            return img and RenderImage:scaleBlitBuffer(img, w, h)
        end)
        bb = ok and res or false
        if not bb then logger.warn("MoodCharms: cannot load", file, res) end
        self.cache[key] = bb
    end
    return bb or nil
end

-- Paints a picture with see-through edges. keep_colors: look the same in night mode.
-- skip: leave out this many rows at the top of the picture.
function Draw.blit(bb, src, x, y, keep_colors, skip)
    x, y = floor(x + 0.5), floor(y + 0.5)
    local w, h = src:getWidth(), src:getHeight()
    local ox, oy = 0, skip or 0
    h = h - oy
    if x < 0 then ox = -x; w = w - ox; x = 0 end
    if y < 0 then oy = oy - y; h = h + y; y = 0 end
    w, h = min(w, bb:getWidth() - x), min(h, bb:getHeight() - y)
    if w <= 0 or h <= 0 then return end
    -- Night mode inverts the whole screen later on. Inverting this area before and
    -- after leaves the page as it was, and flips only the picture itself.
    local flip = keep_colors and Screen.night_mode
    if flip then bb:invertRect(x, y, w, h) end
    local t = src:getType()
    if t == Blitbuffer.TYPE_BB8A or t == Blitbuffer.TYPE_BBRGB32 then
        bb:pmulalphablitFrom(src, x, y, ox, oy, w, h)
    else
        bb:blitFrom(src, x, y, ox, oy, w, h)
    end
    if flip then bb:invertRect(x, y, w, h) end
end

--[[ Works out where everything goes.
o: charm (entry of charmlist), set ("color"/"bw"), chain ("plain"/"beads"/"jewels"), jewel,
   size, pos, length (all in %), tucked, W, H ]]
function Draw.layout(o)
    local dim = o.charm[o.set]
    local scale = min(o.W, o.H) * o.size / 100 / 240
    local w, h = dim.w * scale, dim.h * scale
    local ax = dim.ax * scale
    local anchor = o.W * o.pos / 100
    anchor = max(ax + 3, min(o.W - (w - ax) - 3, anchor))
    anchor = floor(anchor + 0.5)
    local l = { scale = scale, w = w, h = h, x = anchor - ax, anchor = anchor, pieces = {} }
    if o.tucked then
        l.thread = 0
        l.y = -h * 0.74
        l.rect = Geom:new{ x = floor(l.x), y = 0, w = math.ceil(w) + 1, h = math.ceil(l.y + h) + 1 }
        return l
    end
    l.thread = floor(o.H * o.length / 100)
    l.y = l.thread - RING_TOP * scale
    if o.chain ~= "plain" then
        local order = ORDER[o.chain] or ORDER.beads
        local ps = scale
        local gap = (GAP[o.chain] or 25) * scale
        local y = l.thread - (START[o.chain] or 9) * scale
        local i, stones = 1, 0
        while i < (Draw.CORDS[o.chain] and 2 or 120) do -- a cord has just the one knot
            local kind = order[(i - 1) % #order + 1]
            local ph = PIECE[kind].h * ps
            y = y - ph
            if y < 3 * scale then break end
            local name = "chain_" .. kind
            if o.set == "color" and kind ~= "pearl" and kind ~= "knot" and kind ~= "ropeknot" then
                stones = stones + 1
                local j = o.jewel
                if j == "mixed" then j = Draw.JEWELS[(stones - 1) % #Draw.JEWELS + 1] end
                name = name .. "_" .. j
            end
            table.insert(l.pieces, { name = name, y = y, w = PIECE[kind].w * ps, h = ph })
            y = y - gap
            i = i + 1
        end
    end
    local left = floor(min(l.x, anchor - 20 * scale))
    local right = math.ceil(max(l.x + w, anchor + 20 * scale))
    left, right = max(0, left), min(o.W, right)
    l.rect = Geom:new{ x = left, y = 0, w = right - left, h = min(o.H, math.ceil(l.y + h) + 1) }
    -- the part that answers to taps: the charm, not the whole chain
    l.touch = Geom:new{ x = max(0, floor(l.x)), y = max(0, floor(l.y)), w = math.ceil(w), h = math.ceil(h) }
    return l
end

-- The rope repeats instead of stretching, so its twist looks the same at any length.
function Draw:paintRope(bb, x, y, set, l)
    local w = max(8, floor(20 * l.scale + 0.5))
    local h = max(12, floor(ROPE_TILE * w / 22 + 0.5))
    local tile = self:picture(set, "chain_rope", w, h)
    if not tile then return end
    local left = x + l.anchor - w / 2
    local n = math.ceil(l.thread / h)
    for i = 1, n do
        local top = l.thread - i * h
        if top >= 0 then self.blit(bb, tile, left, y + top, set == "color")
        else self.blit(bb, tile, left, y, set == "color", -top) end -- only the lower part fits
    end
end

function Draw:paint(bb, x, y, o, l, cover)
    local color = o.set == "color"
    if l.thread > 0 then
        local leather = o.chain == "leather"
        local tw = leather and max(6, floor(9.5 * l.scale + 0.5)) or max(4, 2 * floor(2.6 * l.scale + 0.5))
        if o.chain == "rope" then self:paintRope(bb, x, y, o.set, l)
        else
            local thread = self:picture(o.set, leather and "chain_leather" or "chain_thread", tw, l.thread)
            if thread then self.blit(bb, thread, x + l.anchor - tw / 2, y, color) end
        end
        for _, p in ipairs(l.pieces) do
            local pic = self:picture(o.set, p.name, p.w, p.h)
            if pic then self.blit(bb, pic, x + l.anchor - p.w / 2, y + p.y, color) end
        end
    end
    local pic = self:picture(o.set, o.charm.id, l.w, l.h)
    if pic then self.blit(bb, pic, x + l.x, y + l.y, color) end
    if cover then
        local r = self.coverRect(o, l)
        self.blit(bb, cover, x + r.x, y + r.y, true)
    end
end

-- The front of the little book that carries the current book's cover.
function Draw.coverRect(o, l)
    local s, ax = l.scale, o.charm[o.set].ax
    return { x = floor(l.x + (ax - 65) * s + 0.5), y = floor(l.y + 47 * s + 0.5),
             w = floor(130 * s + 0.5), h = floor(178 * s + 0.5) }
end

return Draw
