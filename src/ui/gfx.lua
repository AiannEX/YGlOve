-- Rendering helpers: virtual 1920x1080 canvas scaling, fonts, card images, sleeves and card drawing.
local bit = require("bit")
local C = require("src.engine.constants")
local db = require("src.engine.db")
local files = require("src.engine.files")

local gfx = {}

gfx.W, gfx.H = 1920, 1080

local scale, offsetX, offsetY = 1, 0, 0

-- Call at the start of love.draw; pair with gfx.endFrame().
function gfx.beginFrame()
    local w, h = love.graphics.getDimensions()
    scale = math.min(w / gfx.W, h / gfx.H)
    offsetX, offsetY = (w - gfx.W * scale) / 2, (h - gfx.H * scale) / 2
    love.graphics.push()
    love.graphics.translate(offsetX, offsetY)
    love.graphics.scale(scale)
    love.graphics.setScissor(math.floor(offsetX), math.floor(offsetY), math.ceil(gfx.W * scale), math.ceil(gfx.H * scale))
end

function gfx.endFrame()
    love.graphics.setScissor()
    love.graphics.pop()
end

-- Converts window coordinates (mouse events) to virtual canvas coordinates.
function gfx.toVirtual(x, y)
    return (x - offsetX) / scale, (y - offsetY) / scale
end

-- Inverse of toVirtual (used by tools that simulate mouse input).
function gfx.toWindow(x, y)
    return x * scale + offsetX, y * scale + offsetY
end

----------------------------------------------------------------------------------------------
-- Fonts
----------------------------------------------------------------------------------------------

local fonts = {}
function gfx.font(size)
    local f = fonts[size]
    if not f then
        f = love.graphics.newFont(size)
        fonts[size] = f
    end
    return f
end

function gfx.setFont(size) love.graphics.setFont(gfx.font(size)) end

----------------------------------------------------------------------------------------------
-- Geometry / widgets
----------------------------------------------------------------------------------------------

function gfx.inside(rect, x, y)
    return x >= rect.x and x <= rect.x + rect.w and y >= rect.y and y <= rect.y + rect.h
end

function gfx.panel(x, y, w, h, alpha)
    love.graphics.setColor(0.07, 0.08, 0.11, alpha or 0.92)
    love.graphics.rectangle("fill", x, y, w, h, 6, 6)
    love.graphics.setColor(0.35, 0.38, 0.48, 1)
    love.graphics.rectangle("line", x, y, w, h, 6, 6)
end

-- Draws a clickable button and returns its rect for hit testing.
function gfx.button(label, x, y, w, h, enabled, mouseX, mouseY, size)
    local hovered = enabled and mouseX and gfx.inside({ x = x, y = y, w = w, h = h }, mouseX, mouseY)
    if not enabled then
        love.graphics.setColor(0.18, 0.19, 0.22)
    elseif hovered then
        love.graphics.setColor(0.30, 0.42, 0.70)
    else
        love.graphics.setColor(0.20, 0.27, 0.46)
    end
    love.graphics.rectangle("fill", x, y, w, h, 5, 5)
    love.graphics.setColor(enabled and 0.7 or 0.3, enabled and 0.8 or 0.3, enabled and 1 or 0.35)
    love.graphics.rectangle("line", x, y, w, h, 5, 5)
    love.graphics.setColor(enabled and 1 or 0.5, enabled and 1 or 0.5, enabled and 1 or 0.5)
    local f = gfx.font(size or 15)
    love.graphics.setFont(f)
    love.graphics.printf(label or "error", x + 4, y + (h - f:getHeight()) / 2, w - 8, "center")
    return { x = x, y = y, w = w, h = h }
end

----------------------------------------------------------------------------------------------
-- Card images
----------------------------------------------------------------------------------------------

local images = {}
local picIndex, cover

-- Folders under assets/pics that hold something other than card art (field backgrounds).
gfx.ignoredPicDirs = { field = true, sleeve = true }

-- Card art is found by file name (<code>.jpg/.jpeg/.png) anywhere under assets/pics, subfolders
-- included. Duplicates: the file closest to the root wins, and .jpg wins over .png.
local function indexPics()
    picIndex = files.index(
        "assets/pics",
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

local function loadImage(path)
    local ok, image = pcall(love.graphics.newImage, path)
    if not ok then return nil end
    image:setFilter("linear", "linear")
    return image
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

local function indexSleeves()
    sleeveIndex, sleeveNames = {}, {}
    local function keyOf(name)
        local base, ext = name:match("^(.+)%.(%w+)$")
        if base and (ext:lower() == "png" or ext:lower() == "jpg" or ext:lower() == "jpeg") then return base end
    end
    for _, dir in ipairs({ "assets/sleeve", "assets/pics/sleeve" }) do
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
        local path = picIndex["cover"]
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

local T = C.TYPE

function gfx.typeColor(t)
    t = t or 0
    local function has(flag) return bit.band(t, flag) ~= 0 end
    if has(T.SPELL) then return 0.10, 0.55, 0.50 end
    if has(T.TRAP) then return 0.62, 0.20, 0.52 end
    if has(T.LINK) then return 0.10, 0.30, 0.55 end
    if has(T.XYZ) then return 0.15, 0.15, 0.18 end
    if has(T.SYNCHRO) then return 0.85, 0.85, 0.85 end
    if has(T.FUSION) then return 0.50, 0.28, 0.62 end
    if has(T.RITUAL) then return 0.25, 0.40, 0.75 end
    if has(T.EFFECT) then return 0.75, 0.42, 0.15 end
    return 0.80, 0.70, 0.30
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
    love.graphics.setColor(0.35, 0.20, 0.10, alpha)
    love.graphics.rectangle("fill", x, y, w, h, 3, 3)
    love.graphics.setColor(0.60, 0.40, 0.18, alpha)
    love.graphics.rectangle("line", x + 3, y + 3, w - 6, h - 6, 3, 3)
    love.graphics.setColor(0.20, 0.10, 0.35, alpha)
    love.graphics.ellipse("fill", x + w / 2, y + h / 2, w * 0.28, h * 0.22)
    love.graphics.setColor(0.75, 0.55, 0.25, alpha)
    love.graphics.ellipse("line", x + w / 2, y + h / 2, w * 0.28, h * 0.22)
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
    local r, g, b = gfx.typeColor(info and info.type)
    love.graphics.setColor(r, g, b, alpha)
    love.graphics.rectangle("fill", x, y, w, h, 3, 3)
    love.graphics.setColor(0, 0, 0, 0.35 * alpha)
    love.graphics.rectangle("fill", x + 3, y + 3, w - 6, h * 0.34, 2, 2)
    love.graphics.setColor(1, 1, 1, alpha)
    local f = gfx.font(math.max(10, math.floor(w / 6.5)))
    love.graphics.setFont(f)
    love.graphics.printf(info and info.name or ("#" .. code), x + 4, y + 5, w - 8, "center")
    love.graphics.setColor(0, 0, 0, 0.9 * alpha)
    love.graphics.rectangle("line", x, y, w, h, 3, 3)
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
        if opts.flip > 0.5 then down = not down end
    end
    local scale = opts.scale or 1
    local previous = alpha
    alpha = opts.alpha or 1

    love.graphics.push()
    love.graphics.translate(cx, cy)
    local rotation = opts.rotation or (opts.rotated and -math.pi / 2 or 0)
    if opts.opponent then
        rotation = rotation + math.pi
    end
    love.graphics.rotate(rotation)
    love.graphics.scale(sx * scale, scale)
    if opts.shadow and opts.shadow > 0 then
        love.graphics.setColor(0, 0, 0, 0.35 * alpha)
        love.graphics.rectangle("fill", -w / 2 + opts.shadow, -h / 2 + opts.shadow, w, h, 4, 4)
    end
    if down then
        gfx.drawBack(-w / 2, -h / 2, w, h, opts.sleeve)
    else
        gfx.drawFace(code, -w / 2, -h / 2, w, h)
    end
    local dim = opts.dim == true and 0.45 or (type(opts.dim) == "number" and opts.dim or 0)
    if dim > 0 then
        love.graphics.setColor(0, 0, 0, dim * alpha)
        love.graphics.rectangle("fill", -w / 2, -h / 2, w, h)
    end
    love.graphics.pop()
    alpha = previous
end

-- Rectangle outline helper for highlights.
function gfx.outline(x, y, w, h, r, g, b, width)
    love.graphics.setLineWidth(width or 4)
    love.graphics.setColor(r, g, b)
    love.graphics.rectangle("line", x - 3, y - 3, w + 6, h + 6, 6, 6)
    love.graphics.setLineWidth(1)
end

-- Small rounded badge with text.
function gfx.badge(label, x, y, r, g, b)
    local f = gfx.font(16)
    love.graphics.setFont(f)
    local w = f:getWidth(label) + 12
    love.graphics.setColor(r or 0, g or 0, b or 0, 0.85)
    love.graphics.rectangle("fill", x, y, w, 23, 4, 4)
    love.graphics.setColor(1, 1, 1)
    love.graphics.print(label, x + 6, y + 2)
    return w
end

return gfx
