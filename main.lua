local Duel = require("src.engine.duel")

local duel

function love.load()
    print("Initializing ygopro-core...")

    duel = Duel.new()

    print("Successfully created duel!")

    duel:start()
end

function love.quit()
    if duel then
        duel:destroy()
        print("Duel destroyed!")
    end
end