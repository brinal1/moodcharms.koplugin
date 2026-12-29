-- Full-screen pages of pictures: charms to choose from, and chains to hang them on.
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Draw = require("mc_draw")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local Screen = Device.screen
local _ = require("gettext")

local floor = math.floor

local Picker = InputContainer:extend{
    name = "moodcharms_picker",
    covers_fullscreen = true,
    plugin = nil,
    view = "charms", -- or "themes", "chains"
}

function Picker:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
    end
    if Device:isTouchDevice() then
        self.ges_events.Tap = { GestureRange:new{ ges = "tap", range = self.dimen } }
        self.ges_events.Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } }
    end
    self.dithered = self.plugin:artSet() == "color" or nil
end

function Picker:text(bb, str, size, x, y, w, h, bold)
    local t = TextWidget:new{ text = str, face = Font:getFace("cfont", size), bold = bold, max_width = w - 4 }
    local s = t:getSize()
    t:paintTo(bb, floor(x + (w - s.w) / 2), floor(y + (h - s.h) / 2))
    t:free()
end

local function S(n) return Screen:scaleBySize(n) end

function Picker:hit(x, y, w, h, act, value)
    table.insert(self.hits, { x = x, y = y, w = w, h = h, act = act, value = value })
end

function Picker:paintTo(bb, x, y)
    local W, H = self.dimen.w, self.dimen.h
    local pad, head, foot = S(8), S(46), S(44)
    local chains = self.view == "chains"
    self.hits = {}
    bb:paintRect(x, y, W, H, Blitbuffer.COLOR_WHITE)
    self:text(bb, chains and _("Choose a chain") or self.view == "themes" and _("Theme charms") or _("Choose a charm"), 22, x + head, y, W - 2 * head, head, true)
    self:text(bb, "✕", 22, x + W - head, y, head, head)
    self:hit(W - head * 1.4, 0, head * 1.4, head, "close")

    local set = self.plugin:artSet()
    local area = { x = pad, y = head, w = W - 2 * pad, h = H - head - foot - 2 * pad }
    if chains then self:paintChains(bb, x, y, area, set) else self:paintCharms(bb, x, y, area, set) end

    local buttons = {
        { act = "art", text = set == "color" and _("Art: color") or _("Art: B & W") },
    }
    if chains then
        table.insert(buttons, { act = "charms", text = _("Back to charms") })
        table.insert(buttons, { act = "close", text = _("Done") })
    else
        table.insert(buttons, { act = "chains", text = _("Chain") })
        table.insert(buttons, self.view == "themes" and { act = "charms", text = _("All charms") }
            or { act = "themes", text = _("Theme charms") })
        table.insert(buttons, { act = "hide", text = self.plugin:isOn() and _("Take charm off") or _("Put charm on") })
    end
    local bw, by = floor((W - 2 * pad) / #buttons), H - foot - floor(pad / 2)
    for i, b in ipairs(buttons) do
        local bx = pad + (i - 1) * bw
        bb:paintBorder(x + bx + S(3), y + by, bw - S(6), foot - S(4), S(1), Blitbuffer.COLOR_BLACK, S(7))
        self:text(bb, b.text, 15, x + bx + S(6), y + by, bw - S(12), foot - S(4))
        self:hit(bx, by, bw, foot, b.act)
    end
end

function Picker:frame(bb, x, y, w, h)
    bb:paintBorder(x + S(2), y + S(1), w - S(4), h - S(2), S(2), Blitbuffer.COLOR_BLACK, S(8))
end

-- Each chain with your charm on it, and a row of stone colors.
function Picker:paintChains(bb, x, y, area, set)
    local plugin = self.plugin
    local charm = plugin.by_id[plugin:currentId()]
    if charm.id == "coverframe" then charm = plugin.by_id.hardcover end
    local lab, stones = S(26), set == "color" and S(100) or 0
    local cw, ch = floor(area.w / #plugin.CHAINS), area.h - stones
    for i, c in ipairs(plugin.CHAINS) do
        local cx = area.x + (i - 1) * cw
        local on = c[1] == plugin:chainNow()
        local iw, ih = cw - S(12), ch - lab - S(8)
        local size = math.min(100 * 0.85 * iw / math.min(iw, ih), 52 * ih / math.min(iw, ih))
        local dim = charm[set]
        local scale = math.min(iw, ih) * size / 100 / 240
        local o = {
            charm = charm, set = set, chain = c[1], jewel = plugin:jewelNow(), size = size, pos = 50,
            length = 100 * (ih - dim.h * scale - S(4)) / ih, W = iw, H = ih,
        }
        Draw:paint(bb, x + cx + S(6), y + area.y + S(4), o, Draw.layout(o))
        self:text(bb, c[2], 13, x + cx, y + area.y + ch - lab - S(2), cw, lab, on)
        if on then self:frame(bb, x + cx, y + area.y, cw, ch) end
        self:hit(cx, area.y, cw, ch, "chain", c[1])
    end
    if stones == 0 then return end
    local jw, jy = floor(area.w / #plugin.JEWELS), area.y + ch
    local plain = plugin:chainNow() == "plain" or plugin:chainNow() == "leather"
    for i, j in ipairs(plugin.JEWELS) do
        local jx = area.x + (i - 1) * jw
        local on = j[1] == plugin:jewelNow() and not plain
        local names = j[1] == "mixed" and { "rose", "sapphire", "emerald" } or { j[1] }
        local bw = jw * (#names > 1 and 0.5 or 1)
        local bh = bw * 42 / 68
        for n, name in ipairs(names) do
            local pic = Draw:picture(set, "chain_bead_" .. name, bw, bh)
            local dy = (n - (#names + 1) / 2) * bh * 0.72
            if pic then Draw.blit(bb, pic, x + jx + (jw - bw) / 2, y + jy + (stones - lab - bh) / 2 + dy, true) end
        end
        self:text(bb, j[2], 11, x + jx, y + jy + stones - lab, jw, S(20), on)
        if on then self:frame(bb, x + jx, y + jy + S(4), jw, stones - S(6)) end
        self:hit(jx, jy, jw, stones, "jewel", j[1])
    end
end

function Picker:paintCharms(bb, x, y, area, set)
    local W, H = self.dimen.w, self.dimen.h
    local themes, current, charms = self.view == "themes", self.plugin:currentId(), {}
    for _i, c in ipairs(self.plugin.charms) do
        if (c.theme ~= nil) == themes then table.insert(charms, c) end
    end
    if themes and self.plugin:hasMoodyShelf() then -- the switch at the top
        local on, bh = self.plugin:get("scope") == "theme", S(40)
        local name = self.plugin:themeName()
        local label = (on and "✓ " or "") .. _("Match my MoodyShelf theme") .. (name and ": " .. name or "")
        bb:paintBorder(x + area.x + S(3), y + area.y + S(2), area.w - S(6), bh - S(4), on and S(2) or S(1), Blitbuffer.COLOR_BLACK, S(7))
        self:text(bb, label, 16, x + area.x + S(8), y + area.y, area.w - S(16), bh, on)
        self:hit(area.x, area.y, area.w, bh, "match")
        area = { x = area.x, y = area.y + bh + S(4), w = area.w, h = area.h - bh - S(4) }
    end
    local cols = themes and (W > H and 6 or 4) or (W > H and 11 or 6)
    local rows = math.ceil(#charms / cols)
    local cw = floor(area.w / cols)
    local ch = floor(area.h / rows)
    local lab = themes and S(36) or S(20)
    for i, c in ipairs(charms) do
        local cx = area.x + ((i - 1) % cols) * cw
        local cy = area.y + floor((i - 1) / cols) * ch
        local dim = c[set]
        local k = math.min((cw - S(14)) / dim.w, (ch - lab - S(12)) / dim.h)
        local pic = Draw:picture(set, "thumbs/" .. c.id, dim.w * k, dim.h * k)
        if pic then
            Draw.blit(bb, pic, x + cx + (cw - dim.w * k) / 2, y + cy + S(4) + (ch - lab - S(8) - dim.h * k) / 2, set == "color")
        end
        if pic and c.id == "coverframe" then
            local tx = cx + (cw - dim.w * k) / 2
            local ty = cy + S(4) + (ch - lab - S(8) - dim.h * k) / 2
            self.plugin:paintCover(bb, x, y, { charm = c, set = set }, { scale = k, x = tx, y = ty })
        end
        self:text(bb, c.label, themes and 14 or 12, x + cx, y + cy + ch - lab - S(3), cw, S(20), c.id == current)
        if themes then self:text(bb, c.theme, 11, x + cx, y + cy + ch - S(20), cw, S(16)) end
        if c.id == current then
            self:frame(bb, x + cx, y + cy, cw, ch)
        end
        self:hit(cx, cy, cw, ch, "charm", c.id)
    end
end

function Picker:refresh()
    self.dithered = self.plugin:artSet() == "color" or nil
    UIManager:setDirty(self, function() return "ui", self.dimen, self.dithered end)
end

function Picker:onTap(_arg, ges)
    for _i, r in ipairs(self.hits or {}) do
        if ges.pos.x >= r.x and ges.pos.x < r.x + r.w and ges.pos.y >= r.y and ges.pos.y < r.y + r.h then
            if r.act == "close" then
                self:onClose()
            elseif r.act == "charm" then
                self.plugin:chooseCharm(r.value)
                self:onClose()
            elseif r.act == "art" then
                self.plugin:set("art", self.plugin:artSet() == "color" and "bw" or "color")
                self:refresh()
            elseif r.act == "chain" or r.act == "jewel" then
                if r.act == "jewel" and (self.plugin:chainNow() == "plain" or self.plugin:chainNow() == "leather") then self.plugin:chooseChain("chain", "beads") end
                self.plugin:chooseChain(r.act, r.value)
                self:refresh()
            elseif r.act == "match" then
                self.plugin:matchTheme(self.plugin:get("scope") ~= "theme")
                self:refresh()
            elseif r.act == "chains" or r.act == "charms" or r.act == "themes" then
                self.view = r.act
                Draw:clear()
                self:refresh()
            elseif r.act == "hide" then
                self:onClose()
                self.plugin:switchAndTell()
            end
            return true
        end
    end
    return true
end

function Picker:onSwipe(_arg, ges)
    if ges.direction == "south" then
        self:onClose()
    elseif self.view ~= "chains" and (ges.direction == "west" or ges.direction == "east") then
        self.view = self.view == "themes" and "charms" or "themes"
        Draw:clear()
        self:refresh()
    end
    return true
end

function Picker:onClose()
    UIManager:close(self)
    return true
end

function Picker:onShow()
    UIManager:setDirty(self, function() return "full", self.dimen, self.dithered end)
    return true
end

function Picker:onCloseWidget()
    Draw:clear()
    UIManager:setDirty(nil, "full")
end

return Picker
