-- LÖVE configuration, run before the game starts. t: the configuration table LÖVE passes in (window size, title, modules, ...).
function love.conf(t)
    t.identity = "yglove"
    t.window.title = "YGlOve"
    -- starting window size
    t.window.width = 1280   
    t.window.height = 720
    
    t.window.resizable = true
    t.window.minwidth = 960
    t.window.minheight = 540
    t.console = false
end
