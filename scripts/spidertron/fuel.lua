local types = require('openmw.types')
local core = require('openmw.core')
local C = require('scripts.spidertron.config')
local function cfg() return C.POWER end

local function fuelValue(item, raw)
    -- Filled soul gem?
    local soulId
    pcall(function()
        local d = types.Item.itemData and types.Item.itemData(item)
        soulId = d and d.soul
    end)
    if soulId and soulId ~= '' then
        local soul = cfg().SOULGEM_DEFAULT
        pcall(function()
            local rec = types.Creature.records[soulId]
            if rec and rec.soulValue and rec.soulValue > 0 then soul = rec.soulValue end
        end)
        return soul * (raw and 1 or cfg().SOULGEM_FACTOR), 'soul'
    end
    -- Magicka-restore potion? Sum the restore-magicka effects' magnitude × duration.
    local restore = 0
    pcall(function()
        if not types.Potion.objectIsInstance(item) then return end
        local rec = types.Potion.record(item)
        for _, e in ipairs(rec and rec.effects or {}) do
            if e.id == core.magic.EFFECT_TYPE.RestoreMagicka then
                local mag = ((e.magnitudeMin or 0) + (e.magnitudeMax or 0)) / 2
                restore = restore + mag * math.max(e.duration or 1, 1)
            end
        end
    end)
    if restore > 0 then return restore * (raw and 1 or cfg().POTION_FACTOR), 'potion' end
    return nil
end

return fuelValue
