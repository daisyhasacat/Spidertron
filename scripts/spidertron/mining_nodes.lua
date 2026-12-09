local core = require('openmw.core')
local C = require('scripts.spidertron.config')

local simplyMining = {}   -- [nodeRecordId:lower()] = oreItemId:lower()
local difficulty = {}     -- [oreItemId:lower()] = Simply Mining difficulty number

if core.contentFiles.has('SimplyMining.omwaddon') then
    require('scripts.SimplyMining.database')
    for oreId, nodes in pairs(db_nodes_all) do
        for _, nodeId in ipairs(nodes) do
            simplyMining[nodeId:lower()] = oreId:lower()
        end
    end
    -- db_difficulties keys are the ore item ids; mirror them lower-cased so the Spidertron's
    -- drilling uses Simply Mining's own skill/yield difficulty for each ore.
    for item, diff in pairs(db_difficulties or {}) do
        difficulty[item:lower()] = diff
    end
end

-- Returns oreItemId, isSimplyMiningNode, difficulty (nil if unknown).
return function(recordId)
    recordId = recordId:lower()
    local oreId = simplyMining[recordId]
    if oreId then return oreId, true, difficulty[oreId] end

    local material = recordId:match('^rock_([a-z]+)_0[1-7]$')
    local id = material and C.MINING.ore[material]
    return id, false, id and difficulty[id:lower()]
end
