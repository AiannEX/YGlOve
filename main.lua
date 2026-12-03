print("Lua version:", _VERSION)
print("LuaJIT version:", jit and jit.version or "Not running LuaJIT")
print("FFI:", pcall(require, "ffi"))
local success, ffi = pcall(require, "ffi")

print("FFI available:", success)
print("FFI module:", ffi)
-- Main entry point for YGlOve
--   love .                      start the game
--   love . --smoke [steps]      play an autopilot duel headlessly and print a summary
--   love . --shot <kind> [n]    save a screenshot of the duel screen at the n-th <kind> request
--   love . --uisim [steps]      play through the real UI with simulated clicks (error check)
--   love . --nettest [steps]    host + client duel over loopback TCP (autopilots), checks hidden info
--   love . --netshot [steps]    screenshot of the client's screen during a loopback network duel

-- A fused .exe only sees its own contents; expose the folder holding the .exe (decks/, assets/, ...).
-- It is appended after the game's own files, so the packaged code always wins.
if love.filesystem.isFused() then
    love.filesystem.mount(love.filesystem.getSourceBaseDirectory(), "", true)
end

local engine = require("src.engine.core")
local text = require("src.engine.text")
local anim = require("src.ui.anim")
local K = require("src.engine.luaconstants")

local scene
local screenshot

local function switch(name, ...)
    if scene and scene.destroy then scene:destroy() end
    scene = require("src.scenes." .. name).new(switch, ...)
    return scene
end

function love.load(args)
    love.keyboard.setKeyRepeat(true)
    local cdbCount = engine.init()
    text.load()
    print(("ocgcore %s, %d card database(s) loaded"):format(engine.version(), cdbCount))

    for i, a in ipairs(args or {}) do
        if a == "--smoke" then
            require("src.game.smoke")(tonumber(args[i + 1]) or K.DEV.SMOKE_STEPS)
            love.event.quit()
            return
        elseif a == "--nettest" then
            require("src.game.nettest")(tonumber(args[i + 1]) or K.DEV.NETTEST_STEPS)
            love.event.quit()
            return
        elseif a == "--netshot" then
            local _, clientSession = require("src.game.nettest")(tonumber(args[i + 1]) or K.DEV.NETSHOT_STEPS, { keepOpen = true })
            scene = require("src.scenes.duel").new(switch, clientSession)
            screenshot = { frames = 0 }
            return
        elseif a == "--uisim" then
            require("src.game.uisim")(switch, tonumber(args[i + 1]) or K.DEV.UISIM_STEPS)
            love.event.quit()
            return
        elseif a == "--shot" then
            scene = require("src.game.shot")(switch, args[i + 1] or "idle", tonumber(args[i + 2]))
            screenshot = { frames = 0 }
            return
        end
    end

    switch("menu")
end

function love.update(dt)
    anim.update(dt)
    if scene and scene.update then scene:update(dt) end
    if not screenshot then return end
    screenshot.frames = screenshot.frames + 1
    if screenshot.frames == K.DEV.SCREENSHOT_CAPTURE_FRAME then love.graphics.captureScreenshot(K.DEV.SCREENSHOT_FILE) end
    if screenshot.frames == K.DEV.SCREENSHOT_QUIT_FRAME then
        print("screenshot saved to " .. love.filesystem.getSaveDirectory() .. "/" .. K.DEV.SCREENSHOT_FILE)
        love.event.quit()
    end
end

function love.draw() if scene then scene:draw() end end

function love.mousemoved(x, y) if scene and scene.mousemoved then scene:mousemoved(x, y) end end
function love.mousepressed(x, y, b) if scene and scene.mousepressed then scene:mousepressed(x, y, b) end end
function love.mousereleased(x, y, b) if scene and scene.mousereleased then scene:mousereleased(x, y, b) end end
function love.wheelmoved(dx, dy) if scene and scene.wheelmoved then scene:wheelmoved(dx, dy) end end
function love.keypressed(key) if scene and scene.keypressed then scene:keypressed(key) end end
function love.textinput(t) if scene and scene.textinput then scene:textinput(t) end end

function love.quit()
    if scene and scene.destroy then scene:destroy() end
end
