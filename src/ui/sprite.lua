-- A card on screen as an animatable object. Anything that moves, turns, fades or scales is a
-- Sprite; the Board owns one per visible card and the tween engine (src/ui/anim.lua) drives it.
--
--   local s = Sprite.new({ code = 123, x = 400, y = 300, w = 96, h = 138 })
--   s:moveTo(800, 500, 0.35)             -- slide (x, y is the card centre)
--   s:rotateTo(-math.pi / 2, 0.2)         -- defense position
--   s:flipTo(true, 0.25)                 -- turn face-down (false = face-up)
--   s:fadeTo(0, 0.3, { onDone = fn })    -- fade out
--   s:animate({ x = 0, scale = 1.2, lift = 20 }, 0.4, { ease = "backOut", delay = 0.1 })
--   s:sequence({ { x = 100, y = 100, time = 0.2 }, { alpha = 0, time = 0.3 } })
--   s:snap({ x = 10, y = 10 })           -- set instantly, cancelling running tweens
--
-- Fields: x, y (centre), w, h, rot (radians), scale, alpha, lift (shadow height in pixels),
-- flip (0..1, managed by flipTo), faceDown, code, dim, sleeve.
local anim = require("src.ui.anim")
local gfx = require("src.ui.gfx")
local K = require("src.engine.luaconstants")

local Sprite = {}
Sprite.__index = Sprite

local DEFAULT_TIME = K.ANIM.DEFAULT_TIME

function Sprite.new(fields)
    local s = setmetatable({
        code = 0, x = 0, y = 0, w = K.BOARD.CARD_W, h = K.BOARD.CARD_H, rot = 0, scale = 1, alpha = 1, lift = 0, flip = 0,
        faceDown = false, dim = false,
    }, Sprite)
    for k, v in pairs(fields or {}) do s[k] = v end
    return s
end

-- Tweens any numeric fields. opts: ease, delay, onDone.
function Sprite:animate(props, duration, opts)
    return anim.to(self, props, duration or DEFAULT_TIME, opts)
end

-- Runs steps one after another. Each step is a table of fields plus `time` and optional `ease`,
-- `delay`, `call` (function run when the step finishes). opts.onDone runs after the last step.
function Sprite:sequence(steps, opts)
    local function run(i)
        local step = steps[i]
        if not step then
            if opts and opts.onDone then opts.onDone(self) end
            return
        end
        local props = {}
        for k, v in pairs(step) do
            if k ~= "time" and k ~= "ease" and k ~= "delay" and k ~= "call" then props[k] = v end
        end
        self:animate(props, step.time, {
            ease = step.ease, delay = step.delay,
            onDone = function()
                if step.call then step.call(self) end
                run(i + 1)
            end,
        })
    end
    run(1)
end

function Sprite:moveTo(x, y, duration, opts)
    return self:animate({ x = x, y = y }, duration, opts)
end

function Sprite:rotateTo(angle, duration, opts)
    return self:animate({ rot = angle }, duration, opts)
end

function Sprite:fadeTo(value, duration, opts)
    return self:animate({ alpha = value }, duration, opts)
end

function Sprite:scaleTo(value, duration, opts)
    return self:animate({ scale = value }, duration, opts)
end

function Sprite:resizeTo(w, h, duration, opts)
    return self:animate({ w = w, h = h }, duration, opts)
end

-- Turns the card to face-down (true) or face-up (false), showing the turn-over animation.
function Sprite:flipTo(faceDown, duration, opts)
    faceDown = faceDown and true or false
    if faceDown == self.faceDown then
        if opts and opts.onDone then opts.onDone(self) end
        return
    end
    self.faceDown = faceDown
    self.flip = 1
    opts = opts or {}
    opts.ease = opts.ease or K.ANIM.FLIP_EASE
    return self:animate({ flip = 0 }, duration or K.BOARD.FLIP_TIME, opts)
end

-- Sets fields immediately and cancels any tween on them.
function Sprite:snap(props)
    for k, v in pairs(props) do
        anim.cancel(self, k)
        self[k] = v
    end
end

function Sprite:stop() anim.cancel(self) end

-- Jumps to the end of every running animation.
function Sprite:finish() anim.finish(self) end

function Sprite:isAnimating() return anim.busy(self) end

-- Axis-aligned bounds of the card as currently drawn (before scaling).
function Sprite:bounds()
    local quarter = math.abs(math.sin(self.rot)) > K.BOARD.QUARTER_TURN_SIN
    local w, h = quarter and self.h or self.w, quarter and self.w or self.h
    return { x = self.x - w / 2, y = self.y - h / 2, w = w, h = h }
end

function Sprite:draw()
    if self.alpha <= 0 then return end
    gfx.drawCardAt(self.code, self.x, self.y, self.w, self.h, {
        faceDown = self.faceDown, flip = self.flip, rotation = self.rot, scale = self.scale,
        alpha = self.alpha, shadow = self.lift, dim = self.dim, sleeve = self.sleeve,
    })
end

return Sprite
