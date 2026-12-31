--[[ Mood Charms: a bookmark charm that hangs from the top of the page. License: AGPL-3.0, like KOReader. ]]
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local ConfirmBox = require("ui/widget/confirmbox")
local Dispatcher = require("dispatcher")
local InfoMessage = require("ui/widget/infomessage")
local RenderImage = require("ui/renderimage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local Screen = Device.screen
local T = require("ffi/util").template
local _ = require("gettext")

local Draw = require("mc_draw")
local Shelf = require("mc_shelf")

local SETTINGS_KEY = "moodcharms"
local BOOK_KEY = "moodcharms_charm"
local OFF_KEY = "moodcharms_off"
local CHAIN_KEYS = { chain = "moodcharms_chain", jewel = "moodcharms_jewel" }
local DEFAULTS = {
    enabled = true,
    charm = "moon",
    art = "auto",        -- auto, color, bw
    chain = "beads",     -- plain, leather, rope, beads, pearls, jewels
    jewel = "mixed",
    size = 14,           -- % of the screen's short side
    pos = 80,            -- % from the left
    length = 28,         -- % of the screen's height
    show = "real",       -- real (where you stopped + pages you bookmarked), bookmark (only those), always
    scope = "book",      -- book, all, surprise, theme (goes with the MoodyShelf theme)
    dogear = true,       -- the charm replaces KOReader's folded corner
    covers = true,       -- on book covers at all
    library = true,
    moodyshelf = true,
    finished = false,    -- keep it on the cover of finished books
    tap = true,
    hold = true,
    vivid = true,
}
local CHAINS = {
    { "plain", _("Plain thread") }, { "leather", _("Leather cord") }, { "rope", _("Rope") }, { "beads", _("Beads") }, { "pearls", _("Pearls") }, { "jewels", _("Ornate jewels") },
}
-- Charms for each MoodyShelf theme (one or several), with the chain that suits it. Anyone can use them.
local THEMES = {
    { "gothic", { "candle" }, _("Dark Romance"), "jewels", "ruby" },
    { "rose", { "teacup" }, _("Antique Rose"), "pearls", "rose" },
    { "coquette", { "bow" }, _("Coquette"), "pearls", "rose" },
    { "dragon", { "castle" }, _("Medieval Dragon"), "jewels", "amber" },
    { "owl", { "owl" }, _("Night Owl"), "jewels", "amethyst" },
    { "academic", { "pencil" }, _("Academic"), "beads", "amber" },
    { "cottage", { "snail" }, _("Cottagecore"), "beads", "emerald" },
    { "plain", { "newspaper" }, _("Plain Paper"), "plain", "mixed" },
    { "receipt", { "receipt" }, _("The Receipt"), "plain", "mixed" },
    { "casefile", { "magnifier" }, _("Case File"), "beads", "ruby" },
    { "brigand", { "map" }, _("The Brigand's Map"), "leather", "amber" },
    { "wizard", { "letter", "snowyowl", "broomrider" }, _("The Wizard's Tower"), "jewels", "amethyst" },
    { "yarn", { "yarnball", "needles", "crochethook", "skein" }, _("Knit & Crochet"), "beads", "rose" },
    { "lace", { "powder", "lacefan" }, _("Black Lace"), "pearls", "rose" },
    { "jams", { "bamboo", "grease", "cassette" }, _("Slow Jams"), "beads", "ruby" },
}

local MoodCharms = WidgetContainer:extend{
    name = "moodcharms",
    CHAINS = CHAINS,
    JEWELS = {
        { "mixed", _("Mixed") }, { "rose", _("Rose pink") }, { "ruby", _("Ruby red") }, { "amber", _("Amber") },
        { "emerald", _("Emerald") }, { "sapphire", _("Sapphire") }, { "amethyst", _("Amethyst") },
    },
    is_doc_only = false,
}

-- settings -----------------------------------------------------------------

function MoodCharms:get(key)
    local v = self.conf[key]
    if v == nil then return DEFAULTS[key] end
    return v
end

function MoodCharms:set(key, value)
    self.conf[key] = value
    G_reader_settings:saveSetting(SETTINGS_KEY, self.conf)
    if key == "scope" and value == "theme" then self.conf.own_chain, self.conf.picks = nil, nil end
    if key == "chain" or key == "jewel" then self.conf.own_chain = true end
    if key == "show" or key == "enabled" then self.tucked, self.lifted = false, false end
    self:redraw()
end

function MoodCharms:artSet()
    local art = self:get("art")
    if art == "auto" then return Screen:isColorEnabled() and "color" or "bw" end
    return art
end

function MoodCharms:chainLabel()
    for _i, c in ipairs(CHAINS) do
        if c[1] == self:chainNow() then return T(_("Chain: %1"), c[2]) end
    end
end

-- MoodyShelf themes --------------------------------------------------------

-- A theme can have a black-and-white twin ("wizard_bw"): same charms.
local function themeEntry(style)
    style = style and style:gsub("_bw$", "")
    for _i, t in ipairs(THEMES) do
        if t[1] == style then return t end
    end
end

function MoodCharms:hasMoodyShelf()
    return Shelf.themeStyle() ~= nil
end

-- The charm that goes with the MoodyShelf theme in use, when asked to match it.
function MoodCharms:themeLook()
    if self:get("scope") ~= "theme" then return end
    return themeEntry(Shelf.themeStyle())
end

-- With several charms in a theme, each book gets one of them and keeps it,
-- unless the reader has picked a favorite for that theme.
function MoodCharms:themeCharm(look, file)
    local pick = self.conf.picks and self.conf.picks[look[1]]
    if pick and self.by_id[pick] then return pick end
    local sum = 0
    for i = 1, #(file and file:match("([^/]+)$") or "") do
        sum = (sum * 31 + file:match("([^/]+)$"):byte(i)) % 65521
    end
    return look[2][sum % #look[2] + 1]
end

function MoodCharms:themeName()
    local t = themeEntry(Shelf.themeStyle())
    return t and t[3]
end

-- The chain ("chain") or stone color ("jewel") of a book; without one, of the open book.
function MoodCharms:chainPart(key, file)
    local look = not self.conf.own_chain and self:themeLook()
    if look then return look[key == "chain" and 4 or 5] end
    if self:perBook() and (file or self:file()) then
        return self:recall(key .. "s", file or self:file()) or file and self.conf.base[key] or self:get(key)
    end
    return self:get(key)
end

function MoodCharms:chainNow(file) return self:chainPart("chain", file) end
function MoodCharms:jewelNow(file) return self:chainPart("jewel", file) end

-- Changing the chain changes it for the open book, and for books opened for the first time after this.
function MoodCharms:chooseChain(key, value)
    if self:perBook() then
        if self:file() then
            self:note(key .. "s", value)
            self.ui.doc_settings:saveSetting(CHAIN_KEYS[key], value)
        else
            self.conf.base[key] = value
        end
    end
    self:set(key, value)
end

function MoodCharms:matchTheme(on)
    self:set("scope", on and "theme" or "book")
    if not on then self:prepareBook() end
end

-- which charm --------------------------------------------------------------

-- A bookmark belongs to its book: remembered with the book, and in a list for the shelves.
-- What books that were never opened with Mood Charms show is kept apart (conf.base), so that a
-- choice made in one book never changes the look of another.
function MoodCharms:perBook()
    local scope = self:get("scope")
    return scope == "book" or scope == "surprise"
end

function MoodCharms:file()
    return self.ui.document and self.ui.document.file
end

-- Kept under the full path and the bare file name: the same book can be listed under a
-- slightly different path on a shelf, or be moved to another folder.
local function bareName(file) return "name:" .. (file:match("([^/]+)$") or file) end

function MoodCharms:note(list, value)
    self.conf[list][self:file()] = value
    self.conf[list][bareName(self:file())] = value
end

function MoodCharms:recall(list, file)
    local v = self.conf[list][file]
    if v == nil then v = self.conf[list][bareName(file)] end
    return v
end

function MoodCharms:currentId()
    local look = self:themeLook()
    if look then return self:themeCharm(look, self:file()) end
    local id
    if self:get("scope") ~= "all" and self:file() then
        id = self.ui.doc_settings:readSetting(BOOK_KEY)
    end
    id = id or self:get("charm")
    return self.by_id[id] and id or "moon"
end

function MoodCharms:chooseCharm(id)
    local look = self:themeLook()
    if look and self.by_id[id].theme == look[3] then -- a favorite from the theme in use: keep matching
        self.conf.picks = self.conf.picks or {}
        self.conf.picks[look[1]] = id
        self:takeOff(false)
        return self:set("enabled", true)
    end
    if self:get("scope") == "theme" then self.conf.scope = "book" end
    if self:get("scope") ~= "surprise" or not self:file() then self.conf.charm = id end
    if not self:file() then self.conf.base.charm = id end
    if self:file() then
        self:putInBook(id)
        self:takeOff(false)
    end
    self:set("enabled", true)
end

function MoodCharms:putInBook(id)
    if self:get("scope") == "all" or self:themeLook() then return end
    self.ui.doc_settings:saveSetting(BOOK_KEY, id)
    self:note("books", id)
end

-- The first time a book is opened, a charm goes in it.
function MoodCharms:prepareBook()
    if not self:file() then return end
    local id = self.ui.doc_settings:readSetting(BOOK_KEY)
    if not self.by_id[id or ""] then
        id = self:recall("books", self:file())
            or self:get("scope") == "surprise" and self.charms[math.random(#self.charms)].id or self:get("charm")
    end
    self:putInBook(id)
    if self:perBook() then
        for key, doc_key in pairs(CHAIN_KEYS) do
            local value = self.ui.doc_settings:readSetting(doc_key) or self:recall(key .. "s", self:file()) or self:get(key)
            self:note(key .. "s", value)
            self.ui.doc_settings:saveSetting(doc_key, value)
        end
    end
    self:note("off", self.ui.doc_settings:readSetting(OFF_KEY) and true or nil)
end

function MoodCharms:isOff()
    return self:file() ~= nil and self:recall("off", self:file()) == true
end

function MoodCharms:takeOff(off)
    if not self:file() then return end
    self:note("off", off and true or nil)
    self.ui.doc_settings:saveSetting(OFF_KEY, off and true or false)
end

-- Is there a charm in this book right now? Used by the picker's button.
function MoodCharms:isOn()
    return self:get("enabled") and not self:isOff()
end

function MoodCharms:switch()
    local on = not self:isOn()
    if self:file() then
        self:takeOff(not on)
        self:set("enabled", self:get("enabled") or on)
    else
        self:set("enabled", on)
    end
end

-- "Take charm off" in the picker: say how to get it back, since there is no charm left to long-press.
function MoodCharms:switchAndTell()
    self:switch()
    if self:isOn() then return end
    local text = self:file()
        and _("The charm is off this book.\n\nTo put it back later, open the book's menu and go to:\nTools > More tools > Mood Charms > Charm in this book")
        or _("Charms are off in all your books.\n\nTo bring them back later, go to:\nTools > More tools > Mood Charms > Use charms")
    UIManager:show(ConfirmBox:new{
        text = text,
        ok_text = _("Put it back"),
        cancel_text = _("OK"),
        ok_callback = function()
            if not self:isOn() then self:switch() end
        end,
    })
end

-- For the shelves: the charm in a book, or nil. Books you are reading have one.
function MoodCharms:shelfCharm(file, status)
    if not self:get("enabled") or not self:get("covers") or self:recall("off", file) then return end
    if status ~= "reading" and not (status == "complete" and self:get("finished")) then return end
    local look = self:themeLook()
    if look then return self:themeCharm(look, file) end
    local id = self:get("scope") ~= "all" and self:recall("books", file) or self:perBook() and self.conf.base.charm or self:get("charm")
    if not self.by_id[id] then id = "moon" end
    return id == "coverframe" and "hardcover" or id
end

-- start --------------------------------------------------------------------

function MoodCharms:init()
    Draw.dir = self.path
    self.conf = G_reader_settings:readSetting(SETTINGS_KEY, {})
    self.conf.books = self.conf.books or {}
    self.conf.off = self.conf.off or {}
    self.conf.chains = self.conf.chains or {}
    self.conf.jewels = self.conf.jewels or {}
    if (self.conf.rev or 1) < 2 then -- 3.0: slimmer charms on longer chains
        self.conf.rev = 2
        self.conf.size = ({ [11] = 9, [14] = 11, [17] = 14, [22] = 19 })[self.conf.size] or self.conf.size
        self.conf.length = ({ [6] = 8, [13] = 18, [22] = 28, [32] = 40 })[self.conf.length] or self.conf.length
    end
    self.conf.base = self.conf.base or { charm = self:get("charm"), chain = self:get("chain"), jewel = self:get("jewel") }
    self.charms, self.by_id = {}, {}
    for _i, c in ipairs(dofile(self.path .. "/charmlist.lua")) do
        self.by_id[c.id] = c
        table.insert(self.charms, c)
    end
    for _i, t in ipairs(THEMES) do
        for _j, id in ipairs(t[2]) do self.by_id[id].theme = t[3] end
    end
    self.tucked = false
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
    Shelf.owner = self
    local ok, err = pcall(Shelf.install)
    if not ok then logger.warn("MoodCharms: shelves:", err) end
end

function MoodCharms:onDispatcherRegisterActions()
    Dispatcher:registerAction("moodcharms_choose",
        { category = "none", event = "MoodCharmsChoose", title = _("Mood Charms: choose a charm"), reader = true })
    Dispatcher:registerAction("moodcharms_tuck",
        { category = "none", event = "MoodCharmsTuck", title = _("Mood Charms: put away or bring back"), reader = true })
    Dispatcher:registerAction("moodcharms_toggle",
        { category = "none", event = "MoodCharmsToggle", title = _("Mood Charms: on or off"), reader = true })
end

function MoodCharms:onReaderReady()
    math.randomseed(os.time())
    self:prepareBook()
    self:hangHere()
    local view = self.ui.view
    view:registerViewModule("moodcharms", self)
    -- Color screens only show rich color when a page is marked as having some.
    local paint = view.paintTo
    view.paintTo = function(v, bb, x, y)
        paint(v, bb, x, y)
        if self:wantsColor() then v.dialog.dithered = true end
    end
    -- The charm is the bookmark, so there is no folded corner. With a charm on every page,
    -- the corner is the only thing that tells bookmarked pages apart, so it stays.
    local dogear = view.dogear
    if dogear then
        local paint_dogear = dogear.paintTo
        dogear.paintTo = function(d, bb, x, y)
            if self:get("dogear") and self:isOn() and self:get("show") ~= "always" then return end
            return paint_dogear(d, bb, x, y)
        end
    end
    self:setupTouch()
end

function MoodCharms:richColor()
    return self:get("vivid") and self:artSet() == "color" and Screen:isColorEnabled() and Device:hasKaleidoWfm()
end

function MoodCharms:wantsColor()
    return self:isVisible() and self:richColor()
end

function MoodCharms:setupTouch()
    if not Device:isTouchDevice() then return end
    local full = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 }
    self.ui:registerTouchZones({
        {
            id = "moodcharms_tap", ges = "tap", screen_zone = full,
            overrides = {
                "tap_link", "readerhighlight_tap", "tap_top_left_corner", "tap_top_right_corner",
                "readermenu_ext_tap", "readermenu_tap", "tap_forward", "tap_backward",
                "readerconfigmenu_ext_tap", "readerconfigmenu_tap", "readerfooter_tap",
            },
            handler = function(ges)
                if self:get("tap") and self:isHit(ges) then return self:onMoodCharmsTuck() end
            end,
        },
        {
            id = "moodcharms_hold", ges = "hold", screen_zone = full,
            overrides = { "readerhighlight_hold", "readerfooter_hold" },
            handler = function(ges)
                if self:get("hold") and self:isHit(ges) then return self:onMoodCharmsChoose() end
            end,
        },
    })
end

-- drawing ------------------------------------------------------------------

function MoodCharms:isVisible()
    if not self.ui.view or not self:isOn() then return false end
    local show = self:get("show")
    if show == "always" then return true end
    if self.ui.view.dogear_visible and not self.lifted then return true end
    return show == "real" and self:atSpot()
end

function MoodCharms:atSpot()
    return self.spot ~= nil and self.spot.page == self.page
end

-- Marks where you stopped reading. This one moves along with you; pages you bookmarked
-- yourself keep their charm until you remove the bookmark.
function MoodCharms:hangHere()
    self.page = self.ui:getCurrentPage()
    self.spot = { page = self.page }
    self.lifted = false
    if self.ui.rolling then -- keeps its place when the font or margins change
        local ok, xp = pcall(function() return self.ui.document:getXPointer() end)
        if ok then self.spot.xp = xp end
    end
end

-- Bookmarking a page the KOReader way (top right corner) hangs a charm there, and
-- removing the bookmark takes it off, also when it is the page where you stopped.
function MoodCharms:watchCorner()
    local on = self.ui.view.dogear_visible and true or false
    if self.page == self.corner_page and on ~= self.corner_on then
        self.lifted = false
        if not on and self:atSpot() then self.spot = nil end
    end
    self.corner_page, self.corner_on = self.page, on
    if not on then self.lifted = false end
end

function MoodCharms:options()
    local charm = self.by_id[self:currentId()]
    if charm.id == "coverframe" and not self:getCover() then
        charm = self.by_id.hardcover
    end
    return {
        charm = charm, set = self:artSet(), chain = self:chainNow(), jewel = self:jewelNow(),
        size = self:get("size"), pos = self:get("pos"), length = self:get("length"),
        tucked = self.tucked, W = Screen:getWidth(), H = Screen:getHeight(),
    }
end

-- The current book's cover; false when it has none.
function MoodCharms:getCover()
    if self.cover == nil then
        local ok, bb = pcall(function()
            return self.ui.bookinfo:getCoverImage(self.ui.document)
        end)
        if not ok then logger.warn("MoodCharms: cover:", bb) end
        self.cover = ok and bb or false
    end
    return self.cover
end

function MoodCharms:scaledCover(o, l)
    if o.charm.id ~= "coverframe" then return end
    local r = Draw.coverRect(o, l)
    local key = o.set .. r.w .. "x" .. r.h
    if self.small_cover_key ~= key then
        if self.small_cover then self.small_cover:free() end
        self.small_cover = RenderImage:scaleBlitBuffer(self:getCover(), r.w, r.h, false)
        if self.small_cover == self:getCover() then self.small_cover = self.small_cover:copy() end
        if o.set == "bw" then
            local gray = Blitbuffer.new(r.w, r.h, Blitbuffer.TYPE_BB8)
            gray:blitFrom(self.small_cover, 0, 0, 0, 0, r.w, r.h)
            self.small_cover:free()
            self.small_cover = gray
        end
        self.small_cover_key = key
    end
    return self.small_cover
end

-- For the picker: the real cover on the "My current book" charm.
function MoodCharms:paintCover(bb, x, y, o, l)
    local ok, err = pcall(function()
        if not self:file() or not self:getCover() then return end
        local r = Draw.coverRect(o, l)
        Draw.blit(bb, self:scaledCover(o, l), x + r.x, y + r.y, true)
    end)
    if not ok then logger.warn("MoodCharms:", err) end
end

function MoodCharms:paintTo(bb, x, y)
    local before = self.last
    self:watchCorner()
    self:paintCharm(bb, x, y)
    -- When the charm comes or goes, refresh its whole spot, not just the corner of the page.
    if (before == nil) ~= (self.last == nil) then
        local rect = (before or self.last).rect:copy()
        UIManager:setDirty(nil, function() return "ui", rect, self:richColor() end)
    end
end

function MoodCharms:paintCharm(bb, x, y)
    if not self:isVisible() then
        self.last = nil
        return
    end
    -- Never let a drawing problem get in the way of reading.
    local ok, err = pcall(function()
        local o = self:options()
        local l = Draw.layout(o)
        Draw:paint(bb, x, y, o, l, self:scaledCover(o, l))
        self.last = l
    end)
    if not ok then logger.warn("MoodCharms:", err) end
end

function MoodCharms:redraw()
    Draw:clear()
    Shelf.changed()
    if not self.ui.view then -- in the library
        UIManager:setDirty("all", "ui")
        return
    end
    local region = self.last and self.last.rect:copy()
    UIManager:setDirty(self.ui.view.dialog, function()
        local now = self.last and self.last.rect
        if region and now then region = region:combine(now) end
        return "ui", region or now or self.ui.view.dimen, self:wantsColor()
    end)
end

function MoodCharms:isHit(ges)
    if not self.last or not self:isVisible() then return false end
    local r = self.last.touch or self.last.rect
    return ges.pos.x >= r.x and ges.pos.x < r.x + r.w and ges.pos.y >= r.y and ges.pos.y < r.y + r.h
end

-- events -------------------------------------------------------------------

-- As a bookmark, a tap takes it off the page completely. A page you bookmarked stays
-- bookmarked, so its charm is back on your next visit.
-- When it hangs on every page, a tap tucks it up with the tip showing.
function MoodCharms:onMoodCharmsTuck()
    if not self.ui.view or not self:isOn() then return true end
    local show = self:get("show")
    if show == "always" then
        self.tucked = not self.tucked
    elseif self:isVisible() then
        if self:atSpot() then self.spot = nil end
        self.lifted = self.ui.view.dogear_visible and true or false
    elseif self.lifted then
        self.lifted = false
    elseif show == "real" then
        self:hangHere()
    end
    self:redraw()
    return true
end

function MoodCharms:onMoodCharmsToggle()
    self:switch()
    return true
end

function MoodCharms:onMoodCharmsChoose(view)
    UIManager:show(require("mc_picker"):new{ plugin = self, view = type(view) == "string" and view or "charms" })
    return true
end

function MoodCharms:pageMoved(page)
    if not page or page == self.page then return end
    self.page = page
    self.lifted = false
    if self:get("show") ~= "always" then self.tucked = false end
end

-- The screen locks: this is where you stopped, so the bookmark goes here.
function MoodCharms:onSuspend()
    if self:file() and self.page then self:hangHere() end
end

function MoodCharms:onResume()
    if self:file() and self.page then self:redraw() end
end

function MoodCharms:onDocumentRerendered()
    if not self.page then return end
    self.page = self.ui:getCurrentPage()
    if self.spot and self.spot.xp then
        self.spot.page = self.ui.document:getPageFromXPointer(self.spot.xp)
    end
    self.corner_page = nil
end

function MoodCharms:onPageUpdate(page)
    self:pageMoved(page)
end

function MoodCharms:onPosUpdate(_pos, page)
    self:pageMoved(page)
end

function MoodCharms:onSetDimensions()
    Draw:clear()
end

function MoodCharms:onCloseDocument()
    self.last = nil
    Draw:clear()
    if self.small_cover then self.small_cover:free() end
    if self.cover then self.cover:free() end
    self.small_cover, self.small_cover_key, self.cover = nil, nil, nil
end

-- menu ---------------------------------------------------------------------

function MoodCharms:radio(key, choices)
    local items = {}
    for _i, c in ipairs(choices) do
        table.insert(items, {
            text = c[2],
            help_text = c[3],
            radio = true,
            checked_func = function()
                if key == "chain" then return self:chainNow() == c[1] end
                if key == "jewel" then return self:jewelNow() == c[1] end
                return self:get(key) == c[1]
            end,
            callback = function()
                if key == "chain" or key == "jewel" then return self:chooseChain(key, c[1]) end
                self:set(key, c[1])
                if key == "scope" then self:prepareBook(); self:redraw() end
            end,
        })
    end
    return items
end

function MoodCharms:check(key, text)
    return {
        text = text,
        checked_func = function() return self:get(key) end,
        callback = function() self:set(key, not self:get(key)) end,
    }
end

function MoodCharms:spinItem(key, title, lo, hi, info)
    return {
        text_func = function() return T(_("Exact: %1 %"), self:get(key)) end,
        keep_menu_open = true,
        callback = function(menu)
            local SpinWidget = require("ui/widget/spinwidget")
            UIManager:show(SpinWidget:new{
                title_text = title, info_text = info, unit = "%",
                value = self:get(key), value_min = lo, value_max = hi, value_step = 1, value_hold_step = 5,
                default_value = DEFAULTS[key],
                callback = function(spin)
                    self:set(key, spin.value)
                    if menu then menu:updateItems() end
                end,
            })
        end,
    }
end

function MoodCharms:withSpin(items, spin)
    items[#items].separator = true
    table.insert(items, spin)
    return items
end

function MoodCharms:addToMainMenu(menu_items)
    local list = {}
    for _i, c in ipairs(self.charms) do
        table.insert(list, {
            text = c.label, radio = true,
            checked_func = function() return self:currentId() == c.id end,
            callback = function() self:chooseCharm(c.id) end,
        })
    end
    local scopes = {
        { "book", _("Each book keeps its own charm and chain") },
        { "all", _("Same charm and chain for all my books") },
        { "surprise", _("Surprise me with each new book") },
    }
    if self:hasMoodyShelf() then
        table.insert(scopes, { "theme", _("Match my MoodyShelf theme") })
    end
    local colors = self:radio("jewel", self.JEWELS)
    local chain = self:radio("chain", CHAINS)
    table.insert(chain, 1, {
        text = _("Choose a chain (pictures)"), separator = true,
        callback = function() self:onMoodCharmsChoose("chains") end,
    })
    chain[#chain].separator = true
    table.insert(chain, { text = _("Bead and jewel color"), sub_item_table = colors })

    menu_items.moodcharms = {
        text = _("Mood Charms"),
        sorting_hint = "more_tools",
        sub_item_table = {
            {
                text = self:file() and _("Charm in this book") or _("Use charms"),
                checked_func = function() return self:isOn() end,
                callback = function() self:onMoodCharmsToggle() end,
            },
            {
                text = _("Choose a charm (pictures)"),
                callback = function() self:onMoodCharmsChoose() end,
            },
            {
                text = _("Choose a charm (list)"),
                sub_item_table = list,
                separator = true,
            },
            {
                text = _("Art"),
                sub_item_table = self:radio("art", {
                    { "auto", _("Match my screen") }, { "color", _("Color") }, { "bw", _("Black & white") },
                }),
            },
            { text = _("Chain"), sub_item_table = chain },
            {
                text = _("Size"),
                sub_item_table = self:withSpin(self:radio("size", {
                    { 9, _("Tiny") }, { 11, _("Small") }, { 14, _("Medium") }, { 19, _("Large") },
                }), self:spinItem("size", _("Charm size"), 8, 40, _("Share of the screen's width."))),
            },
            {
                text = _("Chain length"),
                sub_item_table = self:withSpin(self:radio("length", {
                    { 8, _("Very short") }, { 18, _("Short") }, { 28, _("Medium") }, { 40, _("Long") },
                }), self:spinItem("length", _("Chain length"), 2, 75, _("Share of the screen's height."))),
            },
            {
                text = _("Position"),
                sub_item_table = self:withSpin(self:radio("pos", {
                    { 0, _("Far left") }, { 20, _("Left") }, { 50, _("Middle") }, { 80, _("Right") }, { 100, _("Far right") },
                }), self:spinItem("pos", _("Position"), 0, 100, _("0 is the left edge, 100 is the right edge."))),
                separator = true,
            },
            {
                text = _("In the book"),
                sub_item_table = self:radio("show", {
                    { "real", _("Where I stopped, and on pages I bookmark") },
                    { "bookmark", _("Only on pages I bookmark") },
                    { "always", _("On every page") },
                }),
            },
            self:check("covers", _("Show charms on book covers")),
            {
                text = _("Which covers"),
                enabled_func = function() return self:get("covers") end,
                sub_item_table = {
                    self:check("library", _("In KOReader's library")),
                    self:check("moodyshelf", _("In MoodyShelf")),
                    self:check("finished", _("On finished books too")),
                },
            },
            {
                text = _("Which books"),
                sub_item_table = self:radio("scope", scopes),
            },
            self:check("dogear", _("Charm replaces the folded corner")),
            {
                text = _("Tap the charm to put it away"),
                checked_func = function() return self:get("tap") end,
                callback = function() self:set("tap", not self:get("tap")) end,
            },
            {
                text = _("Long-press the charm to change it"),
                checked_func = function() return self:get("hold") end,
                callback = function() self:set("hold", not self:get("hold")) end,
            },
            {
                text = _("Richer color on color screens"),
                help_text = _("Gives the charm fuller color. Page turns can be a little slower or flash more; turn this off if that bothers you."),
                enabled_func = function() return Screen:isColorEnabled() and Device:hasKaleidoWfm() end,
                checked_func = function() return self:get("vivid") end,
                callback = function() self:set("vivid", not self:get("vivid")) end,
                separator = true,
            },
            {
                text = _("Put everything back to how it started"),
                keep_menu_open = true,
                callback = function(menu)
                    for k in pairs(DEFAULTS) do self.conf[k] = nil end
                    self.conf.own_chain, self.conf.picks = nil, nil
                    self:set("enabled", true)
                    UIManager:show(InfoMessage:new{ text = _("Mood Charms is back to its first settings."), timeout = 2 })
                    if menu then menu:updateItems() end
                end,
            },
        },
    }
end

return MoodCharms
