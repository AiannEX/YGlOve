-- Tiny tween engine. Any table with numeric fields can be animated:
--   anim.to(sprite, { x = 400, alpha = 0 }, 0.3, { ease = "cubicOut", delay = 0.1, onDone = fn })
-- main.lua calls anim.update(dt) every frame. A new tween on a field replaces any running tween
-- on that same field. Set anim.enabled = false to make every tween finish instantly (tests, tools).
local K = require("src.engine.luaconstants")

local anim = {}

anim.enabled = true

local easings = {
    linear = function(t) return t end,
    quadIn = function(t) return t * t end,
    quadOut = function(t) return t * (2 - t) end,
    quadInOut = function(t) return t < 0.5 and 2 * t * t or -1 + (4 - 2 * t) * t end,
    cubicIn = function(t) return t * t * t end,
    cubicOut = function(t) t = t - 1 return t * t * t + 1 end,
    cubicInOut = function(t)
        if t < 0.5 then return 4 * t * t * t end
        t = t - 1
        return 4 * t * t * t + 1
    end,
    backOut = function(t)
        local c = K.ANIM.BACK_OVERSHOOT
        t = t - 1
        return 1 + (c + 1) * t * t * t + c * t * t
    end,
    sineInOut = function(t) return -(math.cos(math.pi * t) - 1) / 2 end,
}
anim.easings = easings

local tweens = {}
local timers = {}

local function finish(tween)
    for key, range in pairs(tween.props) do tween.target[key] = range.to end
    if tween.onDone then tween.onDone(tween.target) end
end

-- Tweens the fields in `props` of `target` over `duration` seconds. opts: ease (name or function,
-- default "cubicOut"), delay (seconds), onDone(target). Returns the tween handle.
function anim.to(target, props, duration, opts)
    opts = opts or {}
    if not anim.enabled or (duration or 0) <= 0 and (opts.delay or 0) <= 0 then
        for key, value in pairs(props) do
            anim.cancel(target, key)
            target[key] = value
        end
        if opts.onDone then opts.onDone(target) end
        return nil
    end

    local tween = {
        target = target, props = {}, t = -(opts.delay or 0), duration = math.max(duration or 0, K.ANIM.MIN_DURATION),
        ease = type(opts.ease) == "function" and opts.ease or easings[opts.ease or K.ANIM.DEFAULT_EASE] or easings[K.ANIM.DEFAULT_EASE],
        onDone = opts.onDone,
    }
    for key, value in pairs(props) do
        anim.cancel(target, key)
        tween.props[key] = { from = target[key] or value, to = value }
    end
    tweens[#tweens + 1] = tween
    return tween
end

-- Runs fn after `seconds`. Returns a handle usable with anim.cancelTimer.
function anim.after(seconds, fn)
    if not anim.enabled or seconds <= 0 then fn() return nil end
    local timer = { left = seconds, fn = fn }
    timers[#timers + 1] = timer
    return timer
end

function anim.cancelTimer(timer)
    if not timer then return end
    for i, t in ipairs(timers) do
        if t == timer then table.remove(timers, i) return end
    end
end

-- Stops tweens on `target` (only the given field when `key` is set) without finishing them.
function anim.cancel(target, key)
    for i = #tweens, 1, -1 do
        local tween = tweens[i]
        if tween.target == target then
            if key then
                tween.props[key] = nil
                if next(tween.props) == nil then table.remove(tweens, i) end
            else
                table.remove(tweens, i)
            end
        end
    end
end

-- Jumps every running tween on `target` to its end value (calling onDone).
function anim.finish(target)
    for i = #tweens, 1, -1 do
        local tween = tweens[i]
        if tween.target == target then
            table.remove(tweens, i)
            finish(tween)
        end
    end
end

function anim.busy(target)
    for _, tween in ipairs(tweens) do
        if tween.target == target then return true end
    end
    return false
end

function anim.clear()
    tweens, timers = {}, {}
end

function anim.update(dt)
    for i = #tweens, 1, -1 do
        local tween = tweens[i]
        if tween then tween.t = tween.t + dt end
        if tween and tween.t >= 0 then
            local k = math.min(tween.t / tween.duration, 1)
            local eased = tween.ease(k)
            for key, range in pairs(tween.props) do
                tween.target[key] = range.from + (range.to - range.from) * eased
            end
            if k >= 1 then
                table.remove(tweens, i)
                finish(tween)
            end
        end
    end
    for i = #timers, 1, -1 do
        local timer = timers[i]
        timer.left = timer.left - dt
        if timer.left <= 0 then
            table.remove(timers, i)
            timer.fn()
        end
    end
end

return anim
