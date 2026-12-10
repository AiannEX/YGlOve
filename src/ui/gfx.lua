-- Rendering helpers for custom-drawn parts of the UI: fonts, card images, sleeves and card drawing.
-- Layout, buttons, text and fields are FlexLove widgets (src/ui/widgets); this file only paints cards.
local bit = require("bit")
local Constants = require("src.engine.constants")
local db = require("src.engine.db")
local Card = require("src.engine.card")
local files = require("src.engine.files")
local Config = require("src.config")
local cardface = require("src.ui.cardface")

---Drawing helpers: fonts, colours, card faces and backs.
---@class GfxModule
local gfx = {}

----------------------------------------------------------------------------------------------
-- Fonts
----------------------------------------------------------------------------------------------

local fonts = {}
--- Returns the (cached) font of a size. size: font height in pixels; uses Config.FONT.PATH when that file exists.
---@param size number
---@return love.Font
function gfx.font(size)
    local font = fonts[size]
    if not font then
        -- Use Config.FONT.PATH when that file exists, otherwise LÖVE's built-in font.
        local path = Config.FONT.PATH
        if path and love.filesystem.getInfo(path, "file") then
            font = love.graphics.newFont(path, size)
        else
            font = love.graphics.newFont(size)
        end
        fonts[size] = font
    end
    return font
end

----------------------------------------------------------------------------------------------
-- Geometry and colour helpers
----------------------------------------------------------------------------------------------

--- True when a point is inside a rectangle. rect: { x, y, width, h }; x, y: the point (same coordinate space as rect).
---@param rect Rect
---@param x number
---@param y number
---@return boolean
function gfx.inside(rect, x, y)
    return x >= rect.x and x <= rect.x + rect.w and y >= rect.y and y <= rect.y + rect.h
end

--- Sets the draw colour from a palette entry ({ red, green, b [, a] }); `alpha` overrides the entry's own.
---@param color PaletteColor
---@param alpha? number
function gfx.color(color, alpha)
    love.graphics.setColor(color[1], color[2], color[3], alpha or color[4] or 1)
end

-- Clips drawing to a rectangle in stage pixels (inside any clip that is already active).
-- Pair every gfx.pushClip with a gfx.popClip. (UI.beginStage makes setScissor work in stage pixels.)
local clipStack = {}

--- x, y, width, height: the clip rectangle in stage pixels.
---@param x number
---@param y number
---@param width number
---@param height number
function gfx.pushClip(x, y, width, height)
    local clipX, clipY, clipWidth, clipHeight = love.graphics.getScissor()
    clipStack[#clipStack + 1] = { clipX, clipY, clipWidth, clipHeight }
    if clipX then
        local right, bottom = math.min(x + width, clipX + clipWidth), math.min(y + height, clipY + clipHeight)
        x, y = math.max(x, clipX), math.max(y, clipY)
        width, height = math.max(0, right - x), math.max(0, bottom - y)
    end
    love.graphics.setScissor(x, y, width, height)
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

-- Card pictures come in three kinds, by folder under assets/pics:
--   official/    only the artwork: drawn into the card template (src/ui/cardface.lua)
--   overframe/   whole-card art that spills over the frame: clipped into the template's overframe group
--   prerelease/  (and any other folder) a finished card picture, drawn as it is
-- A code with pictures in several folders uses the first of overframe, prerelease, official, other.
-- Faces are composed lazily, within a time budget per frame (Config.CARD.FACE.FRAME_BUDGET), and the least recently
-- drawn are dropped once more than Config.CARD.FACE.CACHE are held.
local images = {} ---@type table<integer, {image: love.Image|love.Canvas|false, used: integer}>
local imageCount = 0
local picIndex, cover
local frame, frameStart = 0, nil

-- Folders under assets/pics that hold something other than card art (field backgrounds).
gfx.ignoredPicDirs = Config.PATH.IGNORED_PIC_DIRS

-- Index key function: strips jpg/jpeg/png extensions so images are looked up by base name. name: file name.
local function picKey(name)
    local base, ext = name:match("^(.+)%.(%w+)$")
    if base and (ext:lower() == "jpg" or ext:lower() == "jpeg" or ext:lower() == "png") then return base end
end

-- Builds picIndex = { [kind] = { [code string] = path } } with kind "overframe", "prerelease", "official"
-- or "other". Within a folder the file closest to its root wins, and .jpg wins over .png.
local function indexPics()
    local root, dirs = Config.PATH.PICS, Config.PATH.PIC_DIRS
    local skip = {}
    for name in pairs(gfx.ignoredPicDirs) do skip[name] = true end
    picIndex = {}
    for kind, dir in pairs(dirs) do
        skip[dir:lower()] = true
        picIndex[kind] = files.index(root .. "/" .. dir, picKey, gfx.ignoredPicDirs)
    end
    picIndex.other = files.index(root, picKey, skip)
end

local PIC_ORDER = { "overframe", "prerelease", "official", "other" }

-- Path and kind of the picture for a code, or nil.
local function findPic(code)
    if not picIndex then indexPics() end
    local key = tostring(code)
    for _, kind in ipairs(PIC_ORDER) do
        local path = picIndex[kind] and picIndex[kind][key]
        if path then return path, kind end
    end
end

-- Forget the cached picture list and loaded images (call after adding pictures at runtime).
function gfx.refreshPics()
    for _, entry in pairs(images) do
        if entry.image then entry.image:release() end
    end
    picIndex, images, imageCount, cover = nil, {}, 0, nil
end

--- Call once at the start of every frame: card faces are composed a few per frame.
function gfx.newFrame()
    frame, frameStart = frame + 1, nil
end

-- Drops the least recently drawn images until at most Config.CARD.FACE.CACHE are held. Images drawn in
-- the current frame are kept even past the limit.
local function trimImages()
    local limit = Config.CARD.FACE.CACHE
    while imageCount > limit do
        local oldestCode, oldest
        for code, entry in pairs(images) do
            if entry.used < frame and (not oldest or entry.used < oldest.used) then oldestCode, oldest = code, entry end
        end
        if not oldestCode then return end
        if oldest.image then oldest.image:release() end
        images[oldestCode] = nil
        imageCount = imageCount - 1
    end
end

-- Loads an image file, or returns nil when it cannot be read. path: path inside the game or save folder.
local function loadImage(path)
    local ok, image = pcall(love.graphics.newImage, path)
    if not ok then return nil end
    image:setFilter(Config.CARD.FILTER, Config.CARD.FILTER)
    return image
end

--- True when a picture file exists for the code (does not load it).
---@param code integer
---@return boolean
function gfx.hasImage(code)
    return findPic(code) ~= nil
end

-- Loads the picture of a code and, for official / overframe art, composes it into the card template.
-- Returns the image, or false when there is none.
local function buildImage(code)
    local path, kind = findPic(code)
    local image = path and loadImage(path)
    if not image then return false end
    if kind ~= "official" and kind ~= "overframe" then return image end
    local card = db.getCard(code)
    if not card or card.missing or not cardface.available() then return image end
    local face = cardface.compose(card, image, kind)
    if not face then return image end
    image:release()
    return face
end

--- Returns the card image for a code (a full card face), or nil when there is none, or while it waits
--- for its turn to be composed (see gfx.newFrame).
---@param code integer
---@return love.Image|love.Canvas|nil
function gfx.cardImage(code)
    local cached = images[code]
    if cached then
        cached.used = frame
        return cached.image or nil
    end
    -- at least one picture per frame, more while the frame's budget lasts
    local now = love.timer.getTime()
    if frameStart and now - frameStart >= Config.CARD.FACE.FRAME_BUDGET then return nil end
    frameStart = frameStart or now
    images[code] = { image = buildImage(code), used = frame }
    imageCount = imageCount + 1
    trimImages()
    return images[code].image or nil
end

----------------------------------------------------------------------------------------------
-- Card sleeves (card backs)
----------------------------------------------------------------------------------------------

-- Sleeve images are .png/.jpg files in assets/sleeve (assets/pics/sleeve is also read). A sleeve is
-- referred to by its file name without extension. gfx.setSleeve(name) changes the default back;
-- gfx.setSleeve(name, player) gives one duelist their own.
local sleeveImages = {}
local sleeveIndex ---@type table<string, string> name -> file (nil until indexSleeves runs)
local sleeveNames ---@type string[]
local defaultSleeve, playerSleeve = nil, {}

-- Scans the sleeve folder and remembers which card back pictures exist (sleeveIndex / sleeveNames). No parameters.
local function indexSleeves()
    sleeveIndex, sleeveNames = {}, {}
    -- Returns the sleeve name for a file name if it is a picture (png/jpg/jpeg), else nil. name: file name.
    local function keyOf(name)
        local base, ext = name:match("^(.+)%.(%w+)$")
        if base and (ext:lower() == "png" or ext:lower() == "jpg" or ext:lower() == "jpeg") then return base end
    end
    for _, dir in ipairs(Config.PATH.SLEEVES) do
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

--- Names of the available sleeves, sorted.
---@return string[]
function gfx.sleeves()
    if not sleeveIndex then indexSleeves() end
    return sleeveNames
end

--- Chooses the card back used for drawing. name: sleeve name; player: 0 or 1 for that player only, nil for everyone.
---@param name string
---@param player? PlayerIndex nil = everyone
function gfx.setSleeve(name, player)
    if player == nil then defaultSleeve = name else playerSleeve[player] = name end
end

-- Forget the sleeve list and loaded sleeve images (call after adding sleeves at runtime).
function gfx.refreshSleeves()
    ---@diagnostic disable-next-line: cast-local-type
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
        local path = picIndex.other[Config.PATH.COVER_NAME]
        cover = path and loadImage(path) or false
    end
    return cover or nil
end

--- Sleeve name for a duelist (0/1), or nil for the default.
---@param player? PlayerIndex
---@return string|nil
function gfx.sleeveFor(player)
    return player ~= nil and playerSleeve[player] or nil
end

----------------------------------------------------------------------------------------------
-- Card drawing
----------------------------------------------------------------------------------------------


-- Returns the red, green, b colour of a card type. cardType: card type bit flags (as stored in the card database).
function gfx.typeColor(cardType)
    local color = Config.COLOR.CARD_TYPE[Card.frameKindOf(cardType)]
    return color[1], color[2], color[3]
end

-- Alpha applied by every card draw below (set by gfx.drawCardAt for fades).
local alpha = 1

--- Card back using a sleeve (see gfx.setSleeve); `sleeve` is an optional sleeve name.
---@param x number
---@param y number
---@param width number
---@param height number
---@param sleeve? string
function gfx.drawBack(x, y, width, height, sleeve)
    local image = sleeveImage(sleeve)
    if image then
        love.graphics.setColor(1, 1, 1, alpha)
        love.graphics.draw(image, x, y, 0, width / image:getWidth(), height / image:getHeight())
        return
    end
    local backStyle = Config.CARD.BACK
    love.graphics.setColor(backStyle.FILL[1], backStyle.FILL[2], backStyle.FILL[3], alpha)
    love.graphics.rectangle("fill", x, y, width, height, Config.CARD.CORNER, Config.CARD.CORNER)
    love.graphics.setColor(backStyle.BORDER[1], backStyle.BORDER[2], backStyle.BORDER[3], alpha)
    love.graphics.rectangle("line", x + backStyle.INSET, y + backStyle.INSET, width - backStyle.INSET * 2, height - backStyle.INSET * 2, Config.CARD.CORNER, Config.CARD.CORNER)
    love.graphics.setColor(backStyle.OVAL_FILL[1], backStyle.OVAL_FILL[2], backStyle.OVAL_FILL[3], alpha)
    love.graphics.ellipse("fill", x + width / 2, y + height / 2, width * backStyle.OVAL_W, height * backStyle.OVAL_H)
    love.graphics.setColor(backStyle.OVAL_LINE[1], backStyle.OVAL_LINE[2], backStyle.OVAL_LINE[3], alpha)
    love.graphics.ellipse("line", x + width / 2, y + height / 2, width * backStyle.OVAL_W, height * backStyle.OVAL_H)
end

--- Face-up card art; falls back to a coloured text frame when the image is missing.
---@param code integer
---@param x number
---@param y number
---@param width number
---@param height number
function gfx.drawFace(code, x, y, width, height)
    local image = gfx.cardImage(code)
    if image then
        love.graphics.setColor(1, 1, 1, alpha)
        love.graphics.draw(image, x, y, 0, width / image:getWidth(), height / image:getHeight())
        return
    end
    local info = db.getCard(code)
    local frameStyle, corner = Config.CARD.FRAME, Config.CARD.CORNER
    local red, green, blue = gfx.typeColor(info and info.type)
    love.graphics.setColor(red, green, blue, alpha)
    love.graphics.rectangle("fill", x, y, width, height, corner, corner)
    love.graphics.setColor(0, 0, 0, frameStyle.HEADER_ALPHA * alpha)
    love.graphics.rectangle("fill", x + frameStyle.INSET, y + frameStyle.INSET, width - frameStyle.INSET * 2, height * frameStyle.HEADER_HEIGHT, frameStyle.HEADER_RADIUS, frameStyle.HEADER_RADIUS)
    love.graphics.setColor(1, 1, 1, alpha)
    local font = gfx.font(math.min(frameStyle.MAX_FONT, math.max(frameStyle.MIN_FONT, math.floor(width / frameStyle.FONT_DIVISOR))))
    love.graphics.setFont(font)
    love.graphics.printf(info and info.name or ("#" .. code), x + frameStyle.NAME_PAD_X, y + frameStyle.NAME_PAD_Y, width - frameStyle.NAME_PAD_X * 2, "center")
    love.graphics.setColor(0, 0, 0, frameStyle.BORDER_ALPHA * alpha)
    love.graphics.rectangle("line", x, y, width, height, corner, corner)
end

--- Draws a card of size w x h centred at cx, cy. This is the single place a card is rendered, so
--- everything animated (see src/ui/sprite.lua) ends up here.
--- code refers to the card's code (id), used so we know what to draw
--- opts:
---   faceDown   boolean, show the sleeve
---   flip       0..1 animated turn-over (0 = as given by faceDown, 1 = fully flipped over; the
---              card is edge-on at 0.5 and shows the other side past it)
---   rotated    quarter turn (defense position); rotation = angle in radians instead
---   scale, alpha, shadow (offset in pixels), dim (true or 0..1 darkness), sleeve (name)
---@param code integer 0 draws a card back
---@param cx number Centre x
---@param cy number Centre y
---@param width number
---@param height number
---@param opts? {faceDown?: boolean, flip?: number, rotated?: boolean, rotation?: number, scale?: number, alpha?: number, shadow?: number, dim?: boolean|number, sleeve?: string, opponent?: boolean}
function gfx.drawCardAt(code, cx, cy, width, height, opts)
    opts = opts or {}
    local down = opts.faceDown or not code or code == 0
    local scaleX = 1
    if opts.flip and opts.flip ~= 0 then
        scaleX = math.abs(math.cos(opts.flip * math.pi))
        if opts.flip > Config.CARD.FLIP_HALF then down = not down end
    end
    local scale = opts.scale or 1
    local previous = alpha
    alpha = opts.alpha or 1

    love.graphics.push()
    love.graphics.translate(cx, cy)
    local rotation = opts.rotation or (opts.rotated and Config.BOARD.DEFENSE_ROTATION or 0)
    if opts.opponent then
        rotation = rotation + Config.BOARD.OPPONENT_ROTATION
    end
    love.graphics.rotate(rotation)
    love.graphics.scale(scaleX * scale, scale)
    if opts.shadow and opts.shadow > 0 then
        love.graphics.setColor(0, 0, 0, Config.CARD.SHADOW_ALPHA * alpha)
        love.graphics.rectangle("fill", -width / 2 + opts.shadow, -height / 2 + opts.shadow, width, height, Config.CARD.SHADOW_RADIUS, Config.CARD.SHADOW_RADIUS)
    end
    if down then
        gfx.drawBack(-width / 2, -height / 2, width, height, opts.sleeve)
    else
        gfx.drawFace(code, -width / 2, -height / 2, width, height)
    end
    local dim = opts.dim == true and Config.CARD.DIM_AMOUNT or (type(opts.dim) == "number" and opts.dim or 0)
    if dim > 0 then
        love.graphics.setColor(0, 0, 0, dim * alpha)
        love.graphics.rectangle("fill", -width / 2, -height / 2, width, height)
    end
    love.graphics.pop()
    alpha = previous
end

-- Rectangle outline helper for highlights.
function gfx.outline(x, y, width, height, red, green, blue, lineWidth)
    local outlineStyle = Config.UI.OUTLINE
    love.graphics.setLineWidth(lineWidth or outlineStyle.WIDTH)
    love.graphics.setColor(red, green, blue)
    love.graphics.rectangle("line", x - outlineStyle.MARGIN, y - outlineStyle.MARGIN, width + outlineStyle.MARGIN * 2, height + outlineStyle.MARGIN * 2, outlineStyle.RADIUS, outlineStyle.RADIUS)
    love.graphics.setLineWidth(1)
end

--- Same, with a colour from Config.COLOR.HIGHLIGHT (SELECTABLE, SELECTED, TARGET).
---@param kind "SELECTABLE"|"SELECTED"|"TARGET"
---@param x number
---@param y number
---@param width number
---@param height number
---@param lineWidth? number
function gfx.highlight(kind, x, y, width, height, lineWidth)
    local color = Config.COLOR.HIGHLIGHT[kind]
    gfx.outline(x, y, width, height, color[1], color[2], color[3], lineWidth)
end

--- Small rounded badge with text.
---@param label string
---@param x number
---@param y number
---@param red number
---@param green number
---@param blue number
function gfx.badge(label, x, y, red, green, blue)
    local badgeStyle = Config.UI.BADGE
    local font = gfx.font(badgeStyle.FONT)
    love.graphics.setFont(font)
    local width = font:getWidth(label) + badgeStyle.PAD_X * 2
    love.graphics.setColor(red or 0, green or 0, blue or 0, badgeStyle.ALPHA)
    love.graphics.rectangle("fill", x, y, width, badgeStyle.HEIGHT, badgeStyle.RADIUS, badgeStyle.RADIUS)
    love.graphics.setColor(1, 1, 1)
    love.graphics.print(label, x + badgeStyle.PAD_X, y + badgeStyle.TEXT_Y)
    return width
end

return gfx
