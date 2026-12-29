--[[ Hangs each book's bookmark charm on its cover: in KOReader's library (Cover browser)
and on the MoodyShelf shelves. Nothing here changes those plugins' files. ]]
local Blitbuffer = require("ffi/blitbuffer")
local Draw = require("mc_draw")
local Screen = require("device").screen
local logger = require("logger")

local Shelf = { owner = nil } -- owner: the running Mood Charms plugin

-- Paints the bookmark on a cover at x, y (w wide, h high).
function Shelf.hang(bb, file, status, x, y, w, h)
    local owner = Shelf.owner
    if not owner or not file or w < Screen:scaleBySize(34) then return end
    local id = owner:shelfCharm(file, status)
    if not id then return end
    local ok, err = pcall(function()
        Draw:trim()
        local t = bb:getType()
        local gray = t == Blitbuffer.TYPE_BB8 or t == Blitbuffer.TYPE_BB8A or t == Blitbuffer.TYPE_BB4
        -- like a real bookmark next to a real book: about a quarter of the cover's width,
        -- a little more on very small covers so that you can still tell what it is
        local size = math.min(0.38 * w, math.max(0.27 * w, Screen:scaleBySize(23)))
        local o = {
            charm = owner.by_id[id], set = gray and "bw" or owner:artSet(),
            chain = owner:chainNow(file), jewel = owner:jewelNow(file),
            -- on the left: favorites and collections are marked in the right corner
            size = 100 * size / math.min(w, h), pos = 17, length = 21, W = w, H = h,
        }
        Draw:paint(bb, x, y, o, Draw.layout(o))
    end)
    if not ok then logger.warn("MoodCharms: shelf:", err) end
end

local function upvalue(fn, wanted)
    for i = 1, 60 do
        local name, value = debug.getupvalue(fn, i)
        if not name then return end
        if name == wanted then return value end
    end
end

-- MoodyShelf keeps finished pages and shows them again until something changes.
function Shelf.changed()
    local store = package.loaded["ms_store"]
    if type(store) == "table" and type(store.changes) == "number" then store.changes = store.changes + 1 end
end

-- The style of the MoodyShelf theme in use ("coquette", "owl"...), or nil without MoodyShelf.
function Shelf.themeStyle()
    local store = package.loaded["ms_store"]
    if type(store) ~= "table" or type(store.theme) ~= "function" then return end
    local ok, theme = pcall(store.theme)
    return ok and type(theme) == "table" and (theme.style or "none") or nil
end

local function bookInfo(file)
    local BookList = require("ui/widget/booklist")
    local info = BookList.getBookInfo(file)
    if info and info.been_opened then return info.status or "reading" end
end

-- KOReader's library, history and collections
local function patchItem(module, method, class, findCover)
    local ok, menu = pcall(require, module)
    if not ok or type(menu) ~= "table" or type(menu[method]) ~= "function" then return end
    local item = upvalue(menu[method], class)
    if type(item) ~= "table" or item.moodcharms_patched then return end
    item.moodcharms_patched = true
    local paint = item.paintTo
    function item.paintTo(this, bb, x, y)
        paint(this, bb, x, y)
        if not Shelf.owner or not Shelf.owner:get("library") then return end
        local done, err = pcall(function()
            if this.is_directory or not this.filepath then return end
            local cover = findCover(this)
            local d = cover and cover.dimen
            if d and d.x and d.w then
                Shelf.hang(bb, this.filepath, bookInfo(this.filepath), d.x, d.y, d.w, d.h)
            end
        end)
        if not done then logger.warn("MoodCharms: library:", err) end
    end
end

local function patchMoodyShelf()
    local ok, shelf = pcall(require, "ms_shelf")
    if not ok or type(shelf) ~= "table" or type(shelf.cover) ~= "function" or shelf.moodcharms_patched then return end
    shelf.moodcharms_patched = true
    local cover = shelf.cover
    function shelf.cover(c, b, x, y, w, h, o)
        cover(c, b, x, y, w, h, o)
        if b.status == "reading" or b.status == "finished" then
            if Shelf.owner and Shelf.owner:get("moodyshelf") then
                Shelf.hang(c.bb, b.file, b.status == "finished" and "complete" or "reading",
                    math.floor(x), math.floor(y), math.floor(w), math.floor(h))
            end
        end
    end
end

function Shelf.install()
    patchItem("mosaicmenu", "_updateItemsBuildUI", "MosaicMenuItem", function(item)
        return item[1] and item[1][1] and item[1][1][1]
    end)
    patchItem("listmenu", "_updateItemsBuildUI", "ListMenuItem", function(item)
        if not item.do_cover_image then return end
        local row = item[1] and item[1][1] and item[1][1][2]
        local frame = row and row[1] and row[1][1]
        return frame and frame[1] and frame
    end)
    patchMoodyShelf()
end

return Shelf
