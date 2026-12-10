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
--   love . --script <file>      run a Lua script (e.g. scripts/example.lua) with the scripting API (src/yglove.lua)
--   love . --run <file>         run a Lua script, then start the game as usual (the script can hook into duels
--                               with ygo.onDuelStart, e.g. scripts/highlight.lua)

-- A fused .exe only sees its own contents; expose the folder holding the .exe (decks/, assets/, ...).
-- It is appended after the game's own files, so the packaged code always wins.
if love.filesystem.isFused() then
    love.filesystem.mount(love.filesystem.getSourceBaseDirectory(), "", true)
end

local ygo = require("src.yglove")
local flux = require("lib.flux")
local Config = require("src.config")
local UI = require("src.ui.ui")
local gfx = require("src.ui.gfx")

local scene
local screenshot

-- Replaces the current scene. name: file name in src/scenes (without .lua); ...: arguments for that scene's `new`
-- after the switch function. Returns the new scene.
local function switch(name, ...)
    if scene and scene.destroy then scene:destroy() end
    scene = require("src.scenes." .. name).new(switch, ...)
    return scene
end

-- LÖVE start-up: sets up FlexLove, the card engine and card texts, runs a developer tool when a command-line flag asks
-- for one, otherwise shows the menu. args: command-line arguments.
function love.load(args)
    love.keyboard.setKeyRepeat(true)
    UI.init()
    local cdbCount = ygo.loadCardData()
    print(("ocgcore %s, %d card database(s) loaded"):format(ygo.coreVersion(), cdbCount))

    for i, argument in ipairs(args or {}) do
        if argument == "--smoke" then
            require("src.game.smoke")(tonumber(args[i + 1]) or Config.DEV.SMOKE_STEPS)
            love.event.quit()
            return
        elseif argument == "--nettest" then
            require("src.game.nettest")(tonumber(args[i + 1]) or Config.DEV.NETTEST_STEPS)
            love.event.quit()
            return
        elseif argument == "--netshot" then
            local _, clientSession = require("src.game.nettest")(tonumber(args[i + 1]) or Config.DEV.NETSHOT_STEPS, { keepOpen = true })
            scene = require("src.scenes.duel").new(switch, clientSession)
            screenshot = { frames = 0 }
            return
        elseif argument == "--uisim" then
            require("src.game.uisim")(switch, tonumber(args[i + 1]) or Config.DEV.UISIM_STEPS)
            love.event.quit()
            return
        elseif argument == "--script" then
            -- the script is a chunk that receives the scripting API: local ygo = ...
            local chunk = assert(love.filesystem.load(assert(args[i + 1], "--script needs a file name")))
            chunk(ygo)
            love.event.quit()
            return
        elseif argument == "--run" then
            local chunk = assert(love.filesystem.load(assert(args[i + 1], "--run needs a file name")))
            chunk(ygo)
        elseif argument == "--shot" then
            scene = require("src.game.shot")(switch, args[i + 1] or "idle", tonumber(args[i + 2]))
            screenshot = { frames = 0 }
            return
        end
    end

    switch("menu")
end

-- Called every frame. dt: seconds since the last frame. Advances tweens, FlexLove (mouse, hover, clicks) and the scene.
function love.update(dt)
    flux.update(dt)
    UI.update(dt)
    if scene and scene.update then scene:update(dt) end
    if not screenshot then return end
    screenshot.frames = screenshot.frames + 1
    if screenshot.frames == Config.DEV.SCREENSHOT_CAPTURE_FRAME then love.graphics.captureScreenshot(Config.DEV.SCREENSHOT_FILE) end
    if screenshot.frames == Config.DEV.SCREENSHOT_QUIT_FRAME then
        print("screenshot saved to " .. love.filesystem.getSaveDirectory() .. "/" .. Config.DEV.SCREENSHOT_FILE)
        love.event.quit()
    end
end

-- Lets the scene paint things above all widgets (e.g. the dragged card of the deck editor).
local function drawSceneOverlay()
    if scene and scene.drawOverlay then scene:drawOverlay() end
end

-- Draws the current scene: every widget is a FlexLove element, so FlexLove does the painting.
function love.draw()
    gfx.newFrame()
    UI.draw(nil, drawSceneOverlay)
end

-- Mouse wheel. dx, dy: wheel movement. FlexLove gets it first (scrollable elements), then the scene.
function love.wheelmoved(dx, dy)
    UI.wheelmoved(dx, dy)
    if scene and scene.wheelmoved then scene:wheelmoved(dx, dy) end
end

-- Key press. key, scancode, isrepeat: as LÖVE gives them. Text fields get it first (editing keys), then the scene.
function love.keypressed(key, scancode, isrepeat)
    UI.keypressed(key, scancode, isrepeat)
    if scene and scene.keypressed then scene:keypressed(key) end
end

-- Typed text. typedText: the characters. Goes to the focused text field.
function love.textinput(typedText)
    UI.textinput(typedText)
    if scene and scene.textinput then scene:textinput(typedText) end
end

-- Called when the window closes: lets the scene close its connections.
function love.quit()
    if scene and scene.destroy then scene:destroy() end
end
