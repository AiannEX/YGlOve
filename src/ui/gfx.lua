-- Rendering helpers for custom-drawn parts of the UI: fonts, card images, sleeves and card drawing.
-- Layout, buttons, text and fields are FlexLove widgets (src/ui/widgets); this file only paints cards.
local bit = require("bit")
local C = require("src.engine.constants")
local db = require("src.engine.db")
local Card = require("src.engine.card")
local files = require("src.engine.files")
local K = require("src.engine.luaconstants")

local gfx = {}

----------------------------------------------------------------------------------------------
-- Fonts
----------------------------------------------------------------------------------------------

local fonts = {}
-- Returns the (cached) font of a size. size: font height in pixels; uses K.FONT.PATH when that file exists.
function gfx.font(size)
    local f = fonts[size]
    if not f then
        -- Use K.FONT.PATH when that file exists, otherwise LÖVE's built-in font.
        local path = K.FONT.PATH
        if path and love.filesystem.getInfo(path, "file") then
            f = love.graphics.newFont(path, size)
        else
            f = love.graphics.newFont(size)
        end
        fonts[size] = f
    end
    return f
end

----------------------------------------------------------------------------------------------
-- Geometry and colour helpers
----------------------------------------------------------------------------------------------

-- True when a point is inside a rectangle. rect: { x, y, w, h }; x, y: the point (same coordinate space as rect).
function gfx.inside(rect, x, y)
    return x >= rect.x and x <= rect.x + rect.w and y >= rect.y and y <= rect.y + rect.h
end

-- Sets the draw colour from a palette entry ({ r, g, b [, a] }); `alpha` overrides the entry's own.
function gfx.color(c, alpha)
    love.graphics.setColor(c[1], c[2], c[3], alpha or c[4] or 1)
end

-- Clips drawing to a rectangle in stage pixels (inside any clip that is already active).
-- Pair every gfx.pushClip with a gfx.popClip. (UI.beginStage makes setScissor work in stage pixels.)
local clipStack = {}

-- x, y, w, h: the clip rectangle in stage pixels.
function gfx.pushClip(x, y, w, h)
    local ox, oy, ow, oh = love.graphics.getScissor()
    clipStack[#clipStack + 1] = { ox, oy, ow, oh }
    if ox then
        local x2, y2 = math.min(x + w, ox + ow), math.min(y + h, oy + oh)
        x, y = math.max(x, ox), math.max(y, oy)
        w, h = math.max(0, x2 - x), math.max(0, y2 - y)
    end
    love.graphics.setScissor(x, y, w, h)
end

-- Restores the clip that was active before the matching gfx.pushClip.
function gfx.popClip()
    local previous = table.remove(clipStack)
    if previous and previous[1] then
        love.graphics.setScissor(previous[1], previous[2], previous[3], previous[4])
    else
        love.graphics.setScissor()
    end
end

----------------------------------------------------------------------------------------------
-- Card images
----------------------------------------------------------------------------------------------

local images = {}
local picIndex, cover

-- Folders under assets/pics that hold something other than card art (field backgrounds).
gfx.ignoredPicDirs = K.PATH.IGNORED_PIC_DIRS

-- Card art is found by file name (<code>.jpg/.jpeg/.png) anywhere under assets/pics, subfolders
-- included. Duplicates: the file closest to the root wins, and .jpg wins over .png.
local function indexPics()
    picIndex = files.index(
        K.PATH.PICS,
        -- Index key function: strips jpg/jpeg/png extensions so images are looked up by base name. name: file name.
        function(name)
            local base, ext = name:match("^(.+)%.(%w+)$")
            if base and (ext:lower() == "jpg" or ext:lower() == "jpeg" or ext:lower() == "png") then return base end
        end,
        gfx.ignoredPicDirs
    )
end

-- Forget the cached picture list and loaded images (call after adding pictures at runtime).
function gfx.refreshPics()
    picIndex, images, cover = nil, {}, nil
end

-- Loads an image file, or returns nil when it cannot be read. path: path inside the game or save folder.
local function loadImage(path)
    local ok, image = pcall(love.graphics.newImage, path)
    if not ok then return nil end
    image:setFilter(K.CARD.FILTER, K.CARD.FILTER)
    return image
end

-- True when a picture file exists for the code (does not load it).
function gfx.hasImage(code)
    if not picIndex then indexPics() end
    return picIndex[tostring(code)] ~= nil
end

-- Returns the card image for a code, or nil when there is none.
function gfx.cardImage(code)
    local cached = images[code]
    if cached ~= nil then return cached or nil end
    if not picIndex then indexPics() end
    local path = picIndex[tostring(code)]
    local image = path and loadImage(path) or false
    images[code] = image
    return image or nil
end

----------------------------------------------------------------------------------------------
-- Card sleeves (card backs)
----------------------------------------------------------------------------------------------

-- Sleeve images are .png/.jpg files in assets/sleeve (assets/pics/sleeve is also read). A sleeve is
-- referred to by its file name without extension. gfx.setSleeve(name) changes the default back;
-- gfx.setSleeve(name, player) gives one duelist their own.
local sleeveImages, sleeveIndex, sleeveNames = {}, nil, nil
local defaultSleeve, playerSleeve = nil, {}

-- Scans the sleeve folder and remembers which card back pictures exist (sleeveIndex / sleeveNames). No parameters.
local function indexSleeves()
    sleeveIndex, sleeveNames = {}, {}
    -- Returns the sleeve name for a file name if it is a picture (png/jpg/jpeg), else nil. name: file name.
    local function keyOf(name)
        local base, ext = name:match("^(.+)%.(%w+)$")
        if base and (ext:lower() == "png" or ext:lower() == "jpg" or ext:lower() == "jpeg") then return base end
    end
    for _, dir in ipairs(K.PATH.SLEEVES) do
        if love.filesystem.getInfo(dir, "directory") then
            for key, path in pairs(files.index(dir, keyOf)) do
                if not sleeveIndex[key] then
                    sleeveIndex[key] = path
                    sleeveNames[#sleeveNames + 1] = key
                end
            end
        end
    end
    table.sort(sleeveNames)
end

-- Names of the available sleeves, sorted.
function gfx.sleeves()
    if not sleeveIndex then indexSleeves() end
    return sleeveNames
end

-- Chooses the card back used for drawing. name: sleeve name; player: 0 or 1 for that player only, nil for everyone.
function gfx.setSleeve(name, player)
    if player == nil then defaultSleeve = name else playerSleeve[player] = name end
end

-- Forget the sleeve list and loaded sleeve images (call after adding sleeves at runtime).
function gfx.refreshSleeves()
    sleeveImages, sleeveIndex, sleeveNames = {}, nil, nil
end

-- Image for a sleeve name (default sleeve when nil); falls back to the first sleeve found, then to
-- assets/pics/cover.*, then nil (a drawn card back is used).
local function sleeveImage(name)
    if not sleeveIndex then indexSleeves() end
    name = name or defaultSleeve
    if not (name and sleeveIndex[name]) then name = sleeveNames[1] end
    if name then
        local image = sleeveImages[name]
        if image == nil then
            image = loadImage(sleeveIndex[name]) or false
            sleeveImages[name] = image
        end
        if image then return image end
    end
    if cover == nil then
        if not picIndex then indexPics() end
        local path = picIndex[K.PATH.COVER_NAME]
        cover = path and loadImage(path) or false
    end
    return cover or nil
end

-- Sleeve name for a duelist (0/1), or nil for the default.
function gfx.sleeveFor(player)
    return player ~= nil and playerSleeve[player] or nil
end

----------------------------------------------------------------------------------------------
-- Card drawing
----------------------------------------------------------------------------------------------


-- Returns the r, g, b colour of a card type. t: card type bit flags (as stored in the card database).
function gfx.typeColor(t)
    local c = K.COLOR.CARD_TYPE[Card.frameKindOf(t)]
    return c[1], c[2], c[3]
end

-- Alpha applied by every card draw below (set by gfx.drawCardAt for fades).
local alpha = 1

-- Card back using a sleeve (see gfx.setSleeve); `sleeve` is an optional sleeve name.
function gfx.drawBack(x, y, w, h, sleeve)
    local image = sleeveImage(sleeve)
    if image then
        love.graphics.setColor(1, 1, 1, alpha)
        love.graphics.draw(image, x, y, 0, w / image:getWidth(), h / image:getHeight())
        return
    end
    local B = K.CARD.BACK
    love.graphics.setColor(B.FILL[1], B.FILL[2], B.FILL[3], alpha)
    love.graphics.rectangle("fill", x, y, w, h, K.CARD.CORNER, K.CARD.CORNER)
    love.graphics.setColor(B.BORDER[1], B.BORDER[2], B.BORDER[3], alpha)
    love.graphics.rectangle("line", x + B.INSET, y + B.INSET, w - B.INSET * 2, h - B.INSET * 2, K.CARD.CORNER, K.CARD.CORNER)
    love.graphics.setColor(B.OVAL_FILL[1], B.OVAL_FILL[2], B.OVAL_FILL[3], alpha)
    love.graphics.ellipse("fill", x + w / 2, y + h / 2, w * B.OVAL_W, h * B.OVAL_H)
    love.graphics.setColor(B.OVAL_LINE[1], B.OVAL_LINE[2], B.OVAL_LINE[3], alpha)
    love.graphics.ellipse("line", x + w / 2, y + h / 2, w * B.OVAL_W, h * B.OVAL_H)
end

-- Face-up card art; falls back to a coloured text frame when the image is missing.
function gfx.drawFace(code, x, y, w, h)
    local image = gfx.cardImage(code)
    if image then
        love.graphics.setColor(1, 1, 1, alpha)
        love.graphics.draw(image, x, y, 0, w / image:getWidth(), h / image:getHeight())
        return
    end
    local info = db.getCard(code)
    local F, corner = K.CARD.FRAME, K.CARD.CORNER
    local r, g, b = gfx.typeColor(info and info.type)
    love.graphics.setColor(r, g, b, alpha)
    love.graphics.rectangle("fill", x, y, w, h, corner, corner)
    love.graphics.setColor(0, 0, 0, F.HEADER_ALPHA * alpha)
    love.graphics.rectangle("fill", x + F.INSET, y + F.INSET, w - F.INSET * 2, h * F.HEADER_HEIGHT, F.HEADER_RADIUS, F.HEADER_RADIUS)
    love.graphics.setColor(1, 1, 1, alpha)
    local f = gfx.font(math.min(F.MAX_FONT, math.max(F.MIN_FONT, math.floor(w / F.FONT_DIVISOR))))
    love.graphics.setFont(f)
    love.graphics.printf(info and info.name or ("#" .. code), x + F.NAME_PAD_X, y + F.NAME_PAD_Y, w - F.NAME_PAD_X * 2, "center")
    love.graphics.setColor(0, 0, 0, F.BORDER_ALPHA * alpha)
    love.graphics.rectangle("line", x, y, w, h, corner, corner)
end

-- Draws a card of size w x h centred at cx, cy. This is the single place a card is rendered, so
-- everything animated (see src/ui/sprite.lua) ends up here.
-- code refers to the card's code (id), used so we know what to draw
-- opts:
--   faceDown   boolean, show the sleeve
--   flip       0..1 animated turn-over (0 = as given by faceDown, 1 = fully flipped over; the
--              card is edge-on at 0.5 and shows the other side past it)
--   rotated    quarter turn (defense position); rotation = angle in radians instead
--   scale, alpha, shadow (offset in pixels), dim (true or 0..1 darkness), sleeve (name)
function gfx.drawCardAt(code, cx, cy, w, h, opts)
    opts = opts or {}
    local down = opts.faceDown or not code or code == 0
    local sx = 1
    if opts.flip and opts.flip ~= 0 then
        sx = math.abs(math.cos(opts.flip * math.pi))
        if opts.flip > K.CARD.FLIP_HALF then down = not down end
    end
    local scale = opts.scale or 1
    local previous = alpha
    alpha = opts.alpha or 1

    love.graphics.push()
    love.graphics.translate(cx, cy)
    local rotation = opts.rotation or (opts.rotated and K.BOARD.DEFENSE_ROTATION or 0)
    if opts.opponent then
        rotation = rotation + K.BOARD.OPPONENT_ROTATION
    end
    love.graphics.rotate(rotation)
    love.graphics.scale(sx * scale, scale)
    if opts.shadow and opts.shadow > 0 then
        love.graphics.setColor(0, 0, 0, K.CARD.SHADOW_ALPHA * alpha)
        love.graphics.rectangle("fill", -w / 2 + opts.shadow, -h / 2 + opts.shadow, w, h, K.CARD.SHADOW_RADIUS, K.CARD.SHADOW_RADIUS)
    end
    if down then
        gfx.drawBack(-w / 2, -h / 2, w, h, opts.sleeve)
    else
        gfx.drawFace(code, -w / 2, -h / 2, w, h)
    end
    local dim = opts.dim == true and K.CARD.DIM_AMOUNT or (type(opts.dim) == "number" and opts.dim or 0)
    if dim > 0 then
        love.graphics.setColor(0, 0, 0, dim * alpha)
        love.graphics.rectangle("fill", -w / 2, -h / 2, w, h)
    end
    love.graphics.pop()
    alpha = previous
end

-- Rectangle outline helper for highlights.
function gfx.outline(x, y, w, h, r, g, b, width)
    local O = K.UI.OUTLINE
    love.graphics.setLineWidth(width or O.WIDTH)
    love.graphics.setColor(r, g, b)
    love.graphics.rectangle("line", x - O.MARGIN, y - O.MARGIN, w + O.MARGIN * 2, h + O.MARGIN * 2, O.RADIUS, O.RADIUS)
    love.graphics.setLineWidth(1)
end

-- Same, with a colour from K.COLOR.HIGHLIGHT (SELECTABLE, SELECTED, TARGET).
function gfx.highlight(kind, x, y, w, h, width)
    local c = K.COLOR.HIGHLIGHT[kind]
    gfx.outline(x, y, w, h, c[1], c[2], c[3], width)
end

-- Small rounded badge with text.
function gfx.badge(label, x, y, r, g, b)
    local B = K.UI.BADGE
    local f = gfx.font(B.FONT)
    love.graphics.setFont(f)
    local w = f:getWidth(label) + B.PAD_X * 2
    love.graphics.setColor(r or 0, g or 0, b or 0, B.ALPHA)
    love.graphics.rectangle("fill", x, y, w, B.HEIGHT, B.RADIUS, B.RADIUS)
    love.graphics.setColor(1, 1, 1)
    love.graphics.print(label, x + B.PAD_X, y + B.TEXT_Y)
    return w
end

return gfx
