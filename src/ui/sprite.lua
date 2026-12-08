-- A card on screen as an animatable object. Anything that moves, turns, fades or scales is a
-- Sprite; the Board owns one per visible card and flux (lib/flux.lua, updated from main.lua) drives it.
--
--   local sprite = Sprite.new({ code = 123, x = 400, y = 300, w = 96, h = 138 })
--   sprite:moveTo(800, 500, 0.35)             -- slide (x, y is the card centre)
--   sprite:rotateTo(-math.pi / 2, 0.2)         -- defense position
--   sprite:flipTo(true, 0.25)                 -- turn face-down (false = face-up)
--   sprite:fadeTo(0, 0.3, { onDone = fn })    -- fade out
--   sprite:animate({ x = 0, scale = 1.2, lift = 20 }, 0.4, { ease = "backout", delay = 0.1 })  -- flux easing names
--   sprite:sequence({ { x = 100, y = 100, time = 0.2 }, { alpha = 0, time = 0.3 } })
--   sprite:snap({ x = 10, y = 10 })           -- set instantly, cancelling running tweens
--
-- Fields: x, y (centre), width, height, rot (radians), scale, alpha, lift (shadow height in pixels),
-- flip (0..1, managed by flipTo), faceDown, code, dim, sleeve.
local flux = require("lib.flux")
local gfx = require("src.ui.gfx")
local Config = require("src.config")

---A card on screen that can move, turn, fade and scale.
---@class Sprite
---@field code integer Card shown (0 = a card back)
---@field x number Centre x, stage pixels
---@field y number Centre y, stage pixels
---@field w number Width in pixels
---@field h number Height in pixels
---@field rot number Rotation in radians
---@field scale number
---@field alpha number 0..1
---@field lift number Shadow height in pixels
---@field flip number 0..1, managed by flipTo
---@field faceDown boolean
---@field dim boolean|number Darkened (true or 0..1)
---@field sleeve? string Card back name
---@field goal? table Where the board last placed it ({ x, y, w, h, rot, lift })
---@field slot? Place The board place it was last matched to
---@field cardCode? integer The code the board last showed on it
---@field animations boolean Set Sprite.animations = false to make every animation finish at once
local Sprite = {}
Sprite.__index = Sprite

local DEFAULT_TIME = Config.ANIM.DEFAULT_TIME

-- Set to false to make every animation finish instantly (tests and tools that never advance time).
Sprite.animations = true

-- The flux tweens currently running on a sprite.
local function runningTweens(sprite)
    local list = {}
    for tween in pairs(flux.tweens[sprite] or {}) do list[#list + 1] = tween end
    return list
end

-- Drops the given fields from the sprite's running tweens, so a new tween on a field replaces the old one
-- (and a tween that has nothing left to animate is cancelled without calling its completion callback).
local function releaseFields(sprite, keys)
    for _, tween in ipairs(runningTweens(sprite)) do
        for key in pairs(keys) do tween.vars[key] = nil end
        if next(tween.vars) == nil then tween:stop() end
    end
end

--- Creates a sprite (an animated card picture). fields: optional initial values (code, x, y, width, height, rot, alpha, ...).
---@param fields? table Initial values (code, x, y, w, h, rot, alpha ...)
---@return Sprite
function Sprite.new(fields)
    local sprite = setmetatable({
        code = 0, x = 0, y = 0, w = Config.BOARD.CARD_W, h = Config.BOARD.CARD_H, rot = 0, scale = 1, alpha = 1, lift = 0, flip = 0,
        faceDown = false, dim = false,
    }, Sprite)
    for key, value in pairs(fields or {}) do sprite[key] = value end
    return sprite
end

--- Tweens any numeric fields. opts: ease (a flux easing name, default Config.ANIM.DEFAULT_EASE), delay, onDone.
---@param props table Fields to tween: x, y, w, h, rot, scale, alpha, lift
---@param duration? number Seconds (default Config.ANIM.DEFAULT_TIME)
---@param opts? AnimateOptions
---@return table? tween
function Sprite:animate(props, duration, opts)
    opts = opts or {}
    duration = duration or DEFAULT_TIME
    local delay = opts.delay or 0

    if not Sprite.animations or (duration <= 0 and delay <= 0) then
        releaseFields(self, props)
        for key, value in pairs(props) do self[key] = value end
        if opts.onDone then opts.onDone(self) end
        return nil
    end

    releaseFields(self, props)
    local tween = flux.to(self, duration, props):ease(opts.ease or Config.ANIM.DEFAULT_EASE):delay(delay)
    -- Tween completion: calls opts.onDone with the sprite.
    if opts.onDone then tween:oncomplete(function() opts.onDone(self) end) end
    return tween
end

--- Runs steps one after another. Each step is a table of fields plus `time` and optional `ease`,
--- `delay`, `call` (function run when the step finishes). opts.onDone runs after the last step.
---@param steps AnimationStep[]
---@param opts? {onDone?: fun(sprite: Sprite)}
function Sprite:sequence(steps, opts)
    -- Runs step number i of the sequence and queues the next one. i: step index.
    local function run(i)
        local step = steps[i]
        if not step then
            if opts and opts.onDone then opts.onDone(self) end
            return
        end
        local props = {}
        for key, value in pairs(step) do
            if key ~= "time" and key ~= "ease" and key ~= "delay" and key ~= "call" then props[key] = value end
        end
        self:animate(props, step.time, {
            ease = step.ease, delay = step.delay,
            -- A step finished: calls its `call` function and starts the next step.
            onDone = function()
                if step.call then step.call(self) end
                run(i + 1)
            end,
        })
    end
    run(1)
end

--- Slides the card to a position. x, y: target centre (stage pixels); duration: seconds; opts: see Sprite:animate.
---@param x number
---@param y number
---@param duration? number
---@param opts? AnimateOptions
---@return table? tween
function Sprite:moveTo(x, y, duration, opts)
    return self:animate({ x = x, y = y }, duration, opts)
end

--- Turns the card to an angle. angle: radians; duration: seconds; opts: see Sprite:animate.
---@param angle number Radians
---@param duration? number
---@param opts? AnimateOptions
---@return table? tween
function Sprite:rotateTo(angle, duration, opts)
    return self:animate({ rot = angle }, duration, opts)
end

--- Fades the card. value: target alpha 0..1; duration: seconds; opts: see Sprite:animate.
---@param value number Alpha 0..1
---@param duration? number
---@param opts? AnimateOptions
---@return table? tween
function Sprite:fadeTo(value, duration, opts)
    return self:animate({ alpha = value }, duration, opts)
end

--- Scales the card. value: target scale factor; duration: seconds; opts: see Sprite:animate.
---@param value number
---@param duration? number
---@param opts? AnimateOptions
---@return table? tween
function Sprite:scaleTo(value, duration, opts)
    return self:animate({ scale = value }, duration, opts)
end

--- Changes the drawn size. width, height: target size in pixels; duration: seconds; opts: see Sprite:animate.
---@param width number
---@param height number
---@param duration? number
---@param opts? AnimateOptions
---@return table? tween
function Sprite:resizeTo(width, height, duration, opts)
    return self:animate({ w = width, h = height }, duration, opts)
end

--- Turns the card to face-down (true) or face-up (false), showing the turn-over animation.
---@param faceDown boolean
---@param duration? number
---@param opts? AnimateOptions
---@return table? tween
function Sprite:flipTo(faceDown, duration, opts)
    faceDown = faceDown and true or false
    if faceDown == self.faceDown then
        if opts and opts.onDone then opts.onDone(self) end
        return
    end
    self.faceDown = faceDown
    self.flip = 1
    opts = opts or {}
    opts.ease = opts.ease or Config.ANIM.FLIP_EASE
    return self:animate({ flip = 0 }, duration or Config.BOARD.FLIP_TIME, opts)
end

--- Sets fields immediately and cancels any tween on them.
---@param props table
function Sprite:snap(props)
    releaseFields(self, props)
    for key, value in pairs(props) do self[key] = value end
end

--- Stops every running animation where it is.
function Sprite:stop()
    for _, tween in ipairs(runningTweens(self)) do tween:stop() end
end

--- Jumps to the end of every running animation (calling their completion callbacks).
function Sprite:finish()
    for _, tween in ipairs(runningTweens(self)) do
        tween:stop()
        for key, var in pairs(tween.vars) do
            -- once a tween has started its entries are { start, diff }; before that they are the target values
            self[key] = type(var) == "table" and var.start + var.diff or var
        end
        if tween._oncomplete then tween._oncomplete() end
    end
end

--- True while a tween is still running on this sprite.
---@return boolean
function Sprite:isAnimating() return flux.tweens[self] ~= nil end

--- Axis-aligned bounds of the card as currently drawn (before scaling).
---@return Rect
function Sprite:bounds()
    local quarter = math.abs(math.sin(self.rot)) > Config.BOARD.QUARTER_TURN_SIN
    local width, height = quarter and self.h or self.w, quarter and self.w or self.h
    return { x = self.x - width / 2, y = self.y - height / 2, w = width, h = height }
end

--- Paints the card at its current position, size, rotation and alpha.
function Sprite:draw()
    if self.alpha <= 0 then return end
    gfx.drawCardAt(self.code, self.x, self.y, self.w, self.h, {
        faceDown = self.faceDown, flip = self.flip, rotation = self.rot, scale = self.scale,
        alpha = self.alpha, shadow = self.lift, dim = self.dim, sleeve = self.sleeve,
    })
end

return Sprite
