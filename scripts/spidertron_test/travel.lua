-- Automated travel test driver. Waits for the world (and the auto-spawned Spidertron) to
-- settle, then issues a single autopilot order to drive toward Balmora. The Spidertron player
-- script logs progress under [SpidertronTravel]. Loaded only by the travel-test config.

local self = require('openmw.self')

local BALMORA = { x = -18000, y = -11000, z = 500 }

local elapsed, sent = 0, false

return {
    engineHandlers = {
        onUpdate = function(dt)
            if sent or dt <= 0 then return end
            elapsed = elapsed + dt
            if elapsed < 5 then return end -- let the cell load and the Spidertron spawn
            self.object:sendEvent('Spidertron_TestTravel', BALMORA)
            sent = true
        end,
    },
}
