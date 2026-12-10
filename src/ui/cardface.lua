-- Builds full card faces from the Photoshop template (assets/CardTemplate.psd).
--
--   local cardface = require("src.ui.cardface")
--   local canvas = cardface.compose(card, art, "official")   -- art: the card's artwork picture
--   local canvas = cardface.compose(card, art, "overframe")  -- art: a full-card overframe picture
--
-- The template is loaded once and edited for each card: the frame, attribute, level / rank stars,
-- Spell / Trap icons, Link arrows and Pendulum box are picked by showing / hiding layers, the texts are
-- replaced, and the art is placed:
--   official    the picture is only the artwork; it fills Artwork/ArtworkAreaNormal (or
--               ArtworkAreaPendulum for Pendulum monsters).
--   overframe   the picture is a whole-card painting that spills over the frame. It becomes a new layer in
--               the Artwork/Overframe group, directly above OverframeClipMask and clipped to it, so the mask
--               decides where it covers the frame.
-- Each compose returns a new Canvas the size of the template; the template itself is put back the way
-- it was loaded afterwards, so cards never inherit each other's layers.
local bit = require("bit")
local psd = require("src.engine.psd")
local Constants = require("src.engine.constants")
local text = require("src.engine.text")
local Config = require("src.config")

local TYPE = Constants.TYPE
local band = bit.band

---Card faces composed from the PSD template.
---@class CardFaceModule
local cardface = {}

local FACE = Config.CARD.FACE

psd.fontDirs = FACE.FONT_DIRS

local doc ---@type table|false|nil the loaded template (false when it failed to load)
local initialVisible = {} -- layer -> visibility it had when the template was loaded
local layerCache = {}
local touched = {} -- layers whose text / image was changed for the current card
local scratch -- canvas used to crop Pendulum art

-- The template document, loaded on first use. Returns nil when it is missing or cannot be read.
local function template()
    if doc == nil then
        local ok, result = pcall(psd.load, FACE.TEMPLATE)
        if not ok then
            print("cardface: cannot load " .. FACE.TEMPLATE .. ": " .. tostring(result))
            doc = false
            return nil
        end
        doc = result
        for _, layer in ipairs(doc:getLayers()) do initialVisible[layer] = layer.visible end
    end
    return doc or nil
end

--- True when the card template can be used.
---@return boolean
function cardface.available()
    return template() ~= nil
end

-- Layer by "Group/Layer" path (cached); nil when the template has no such layer.
local function layer(path)
    local found = layerCache[path]
    if found == nil then
        found = doc:find(path) or false
        if not found then print("cardface: template has no layer '" .. path .. "'") end
        layerCache[path] = found
    end
    return found or nil
end

-- Shows a layer and every group above it.
local function show(path)
    local found = layer(path)
    local node = found
    while node and not node.isRoot do
        node:setVisible(true)
        node = node.parent
    end
    return found
end

local function hide(path)
    local found = layer(path)
    if found then found:setVisible(false) end
end

-- Hides every child of a group.
local function hideChildren(path)
    local group = layer(path)
    if group and group.children then
        for _, child in ipairs(group.children) do child:setVisible(false) end
    end
end

-- Shows a text layer with new text. opts: psd setText options (fit, maxWidth ...).
local function setText(path, value, opts)
    local found = show(path)
    if not found then return end
    found:setText(value, opts)
    touched[#touched + 1] = found
end

-- Puts the template back the way it was loaded.
local function reset()
    for i = #touched, 1, -1 do
        local found = touched[i]
        if found.added then
            found:remove()
        elseif found.kind == "text" then
            found:resetText()
        else
            found:resetImage()
        end
        touched[i] = nil
    end
    for found, visible in pairs(initialVisible) do found:setVisible(visible) end
end

----------------------------------------------------------------------------------------------
-- Card text
----------------------------------------------------------------------------------------------

local function trim(value) return (value:gsub("^%s+", ""):gsub("%s+$", "")) end

-- The card's description with plain newlines.
local function description(card)
    return trim(((card.desc or ""):gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("~", "\n")))
end

-- Splits a Pendulum card's description ("[ Pendulum Effect ] ... ---- [ Monster Effect ] ...") into the
-- Pendulum Effect and the monster text.
local function splitPendulum(desc)
    local pendulum, monster = "", desc
    local start = desc:find("%[%s*Pendulum Effect%s*%]")
    if start then
        local body = desc:sub(start):gsub("^%[[^%]]*%]%s*", "")
        local dashStart, dashEnd = body:find("\n%-%-%-+[^\n]*\n?")
        if dashStart then
            pendulum, monster = body:sub(1, dashStart - 1), body:sub(dashEnd + 1)
        else
            pendulum, monster = body, ""
        end
    end
    monster = monster:gsub("^%s*%[%s*[%a ]+%s*%]%s*\n?", "") -- "[ Monster Effect ]" / "[ Flavor Text ]"
    return trim(pendulum), trim(monster)
end

-- Words in a monster's type line, in printed order.
local ABILITY_TYPES = {
    { TYPE.FUSION, "Fusion" }, { TYPE.RITUAL, "Ritual" }, { TYPE.SYNCHRO, "Synchro" }, { TYPE.XYZ, "Xyz" },
    { TYPE.LINK, "Link" }, { TYPE.PENDULUM, "Pendulum" }, { TYPE.FLIP, "Flip" }, { TYPE.GEMINI, "Gemini" },
    { TYPE.SPIRIT, "Spirit" }, { TYPE.TOON, "Toon" }, { TYPE.UNION, "Union" }, { TYPE.TUNER, "Tuner" },
    { TYPE.SPSUMMON, "Special Summon" },
}

-- "[ Dragon / Synchro / Tuner / Effect ]"
local function typeLine(card)
    local cardType = card.type or 0
    local parts = { text.races(card.race or 0) }
    if parts[1] == "" then parts[1] = "???" end
    for _, entry in ipairs(ABILITY_TYPES) do
        if band(cardType, entry[1]) ~= 0 then parts[#parts + 1] = entry[2] end
    end
    if band(cardType, TYPE.TOKEN) ~= 0 then
        parts[#parts + 1] = "Token"
    elseif band(cardType, TYPE.EFFECT) ~= 0 then
        parts[#parts + 1] = "Effect"
    elseif band(cardType, TYPE.PENDULUM) ~= 0 then
        parts[#parts + 1] = "Normal"
    end
    return "[ " .. table.concat(parts, " / ") .. " ]"
end

local function statText(value)
    if value == nil or value < 0 then return "?" end
    return tostring(value)
end

----------------------------------------------------------------------------------------------
-- Layers
----------------------------------------------------------------------------------------------

local ATTRIBUTE_LAYERS = {
    { Constants.ATTRIBUTE.LIGHT, "LIGHT" }, { Constants.ATTRIBUTE.DARK, "DARK" }, { Constants.ATTRIBUTE.EARTH, "EARTH" },
    { Constants.ATTRIBUTE.WATER, "WATER" }, { Constants.ATTRIBUTE.FIRE, "FIRE" }, { Constants.ATTRIBUTE.WIND, "WIND" },
    { Constants.ATTRIBUTE.DIVINE, "DIVINE" },
}

local SPELL_TRAP_ICONS = {
    { TYPE.QUICKPLAY, "Quick-Play Spell" }, { TYPE.CONTINUOUS, "Continuous Spell/Trap" },
    { TYPE.EQUIP, "Equip Spell" }, { TYPE.FIELD, "Field Spell" }, { TYPE.RITUAL, "Ritual Spell" },
    { TYPE.COUNTER, "Counter Trap" },
}

-- Link marker bit -> layer in Frames/LinkMarkers
local LINK_MARKERS = {
    { 0x001, "BottomLeft" }, { 0x002, "Bottom" }, { 0x004, "BottomRight" }, { 0x008, "Left" },
    { 0x020, "Right" }, { 0x040, "TopLeft" }, { 0x080, "Top" }, { 0x100, "TopRight" },
}

-- Pendulum box sizes: { frame group, text group, layer suffix }, smallest first.
local PENDULUM_SIZES = {
    { "PendulumSmall", "Small", "S" }, { "PendulumMedium", "Medium", "M" }, { "PendulumLarge", "Big", "B" },
}

local PENDULUM_LABELS = {
    NORMAL = "Normal", EFFECT = "Effect", RITUAL = "Ritual", FUSION = "Fusion", SYNCHRO = "Synchro",
}

-- Frame colour family for the template: a Card.frameKindOf value, or "TOKEN".
local function frameKind(card)
    if band(card.type or 0, TYPE.TOKEN) ~= 0 then return "TOKEN" end
    return card:frameKind()
end

local function setFrame(card, kind)
    for _, child in ipairs(layer("Frames").children) do
        if not child.children then child:setVisible(false) end
    end
    show("Frames/Frame" .. kind)
end

local function setIcons(card, kind)
    local cardType = card.type or 0
    hideChildren("Icons/Attributes")
    if kind == "SPELL" or kind == "TRAP" then
        show("Icons/Attributes/" .. kind)
        local icon
        for _, entry in ipairs(SPELL_TRAP_ICONS) do
            if band(cardType, entry[1]) ~= 0 then icon = entry[2]; break end
        end
        local word = kind == "SPELL" and "SpellCard" or "TrapCard"
        if icon then
            show("Icons/S/T/Text/" .. word .. "Icon")
            show("Icons/S/T/Icons/" .. icon)
        else
            show("Icons/S/T/Text/" .. word)
        end
        return
    end
    for _, entry in ipairs(ATTRIBUTE_LAYERS) do
        if band(card.attribute or 0, entry[1]) ~= 0 then show("Icons/Attributes/" .. entry[2]); break end
    end
    local level = card:levelValue()
    if level >= 1 and level <= 12 then
        if kind == "XYZ" then show("Icons/Rank/Rank" .. level)
        elseif kind ~= "LINK" then show("Icons/Level/Level" .. level) end
    end
    if kind == "LINK" then
        show("Frames/LinkMarkers/ArrowRender")
        local markers = card.link_marker or 0
        for _, entry in ipairs(LINK_MARKERS) do
            if band(markers, entry[1]) ~= 0 then show("Frames/LinkMarkers/" .. entry[2]) end
        end
    end
end

-- Picks the smallest Pendulum box whose text fits a rough character budget.
local function pendulumSize(effect)
    local length = #effect
    for i, limit in ipairs(FACE.PENDULUM_TEXT_LIMITS) do
        if length <= limit then return PENDULUM_SIZES[i] end
    end
    return PENDULUM_SIZES[#PENDULUM_SIZES]
end

local pendulumBox -- Frames/Pendulum group shown for the current card (nil when it is no Pendulum)

local function setTexts(card, kind)
    local white = kind == "SPELL" or kind == "TRAP" or kind == "XYZ" or kind == "LINK"
    setText(white and "Text/Name/CardNameW" or "Text/Name/CardNameB", card:displayName(),
        { fit = "squeeze", maxWidth = FACE.NAME_WIDTH })

    local limitation = kind == "XYZ" and "Text/LimitationWhite/" or "Text/LimitationBlack/"
    setText(limitation .. (kind == "XYZ" and "SerialNumberWhite" or "SerialNumberBlack"), ("%08d"):format(card.code or 0))
    show(limitation .. (kind == "XYZ" and "CreatorWhite" or "CreatorBlack"))

    local desc = description(card)
    if kind == "SPELL" or kind == "TRAP" then
        setText("Text/Effects/EffectS/T", desc, { fit = "shrink" })
        return
    end

    -- Normal monsters print flavour text (italic lore layers); everything else is effect / material text
    local isNormal = band(card.type or 0, TYPE.NORMAL) ~= 0 and band(card.type or 0, TYPE.EFFECT) == 0
    if card:isPendulum() then
        local pendulumEffect, monsterText = splitPendulum(desc)
        local size = pendulumSize(pendulumEffect)
        pendulumBox = layer("Frames/Pendulum/" .. size[1])
        for _, child in ipairs(pendulumBox.children) do child:setVisible(true) end
        if PENDULUM_LABELS[kind] then show("Frames/Pendulum/" .. PENDULUM_LABELS[kind] .. " Pendulum Label") end
        local textGroup = "Text/Pendulum/" .. size[2] .. "/"
        setText(textGroup .. "EffectPendulum" .. size[3], pendulumEffect, { fit = "shrink" })
        setText(textGroup .. "PendulumScaleL" .. size[3], tostring(card.lscale or 0))
        setText(textGroup .. "PendulumScaleR" .. size[3], tostring(card.rscale or 0))
        setText("Text/EffectPendulum/Type/AbilityPendulum", typeLine(card), { fit = "squeeze", maxWidth = FACE.TYPE_WIDTH })
        setText(isNormal and "Text/EffectPendulum/LorePendulum" or "Text/EffectPendulum/EffectPendulum", monsterText, { fit = "shrink" })
    else
        setText("Text/Type/Ability/Type/AbilityNormal", typeLine(card), { fit = "squeeze", maxWidth = FACE.TYPE_WIDTH })
        setText(isNormal and "Text/Effects/LoreNormal" or "Text/Effects/EffectNormal", desc, { fit = "shrink" })
    end

    setText("Text/ATKDEFLINK/ValueATK", statText(card.attack))
    if kind == "LINK" then
        setText("Text/ATKDEFLINK/LinkRating", tostring(card:levelValue()))
    else
        setText("Text/ATKDEFLINK/ValueDEF", statText(card.defense))
    end
end

-- Draws `art` scaled to the width of w x h and cropped from the top (Pendulum art is taller than its window).
local function cropTop(art, w, h)
    if not scratch or scratch:getWidth() ~= w or scratch:getHeight() ~= h then
        if scratch then scratch:release() end
        scratch = love.graphics.newCanvas(w, h)
    end
    local artW, artH = art:getDimensions()
    local scale = math.max(w / artW, h / artH)
    love.graphics.push("all")
    love.graphics.setCanvas(scratch)
    love.graphics.clear(0, 0, 0, 0)
    love.graphics.origin()
    love.graphics.setShader()
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(art, (w - artW * scale) / 2, 0, 0, scale, scale)
    love.graphics.pop()
    return scratch
end

local function setArt(card, art, kind)
    if kind == "overframe" then
        local group = show("Artwork/Overframe")
        local clipMask = layer("Artwork/Overframe/OverframeClipMask")
        if not (group and clipMask) then return end
        hide("Artwork/Overframe/Art") -- the template's own sample art
        local added = group:newLayer({
            name = "OverframeArt", image = art, fit = "stretch", above = clipMask, clipping = true,
        })
        touched[#touched + 1] = added
        return
    end
    hide("Artwork/Overframe")
    local area = show(card:isPendulum() and "Artwork/ArtworkAreaPendulum" or "Artwork/ArtworkAreaNormal")
    if not area then return end
    local rect = { area.x, area.y, area.width, area.height }
    if card:isPendulum() then
        -- the art window ends where the Pendulum Effect bar starts; the art is cropped from the top
        -- like on printed Pendulum cards
        local bottom = area.y + area.height
        for _, child in ipairs(pendulumBox and pendulumBox.children or {}) do
            if child.name:find("Effect Bar", 1, true) then bottom = math.min(bottom, child.y) end
        end
        rect[4] = bottom - area.y
        area:setImage(cropTop(art, rect[3], rect[4]), "stretch", rect)
    else
        area:setImage(art, "cover", rect)
    end
    touched[#touched + 1] = area
end

----------------------------------------------------------------------------------------------
-- Composing
----------------------------------------------------------------------------------------------

--- Renders a card face. card: a database Card; art: its picture; kind: "official" (artwork only) or
--- "overframe" (whole-card art clipped by the template's overframe mask). Returns a new Canvas the size of
--- the template, or nil when the template cannot be loaded.
---@param card Card
---@param art love.Drawable
---@param kind "official"|"overframe"
---@return love.Canvas|nil
function cardface.compose(card, art, kind)
    if not template() then return nil end
    local frame = frameKind(card)
    pendulumBox = nil
    local ok, err = pcall(function()
        setFrame(card, frame)
        setIcons(card, frame)
        setTexts(card, frame)
        setArt(card, art, kind)
    end)
    if not ok then print(("cardface: %s: %s"):format(tostring(card.code), tostring(err))) end

    local composite = doc:getCanvas()
    local width, height = doc:getDimensions()
    local out = love.graphics.newCanvas(width, height, { mipmaps = FACE.MIPMAPS and "auto" or "none" })
    love.graphics.push("all")
    love.graphics.setCanvas(out)
    love.graphics.clear(0, 0, 0, 0)
    love.graphics.origin()
    love.graphics.setShader()
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.setBlendMode("replace", "alphamultiply") -- the composite is straight alpha: copy it as is
    love.graphics.draw(composite, 0, 0)
    love.graphics.pop()
    out:setFilter(Config.CARD.FILTER, Config.CARD.FILTER)
    if FACE.MIPMAPS then out:setMipmapFilter(Config.CARD.FILTER) end

    reset()
    return out
end

return cardface
