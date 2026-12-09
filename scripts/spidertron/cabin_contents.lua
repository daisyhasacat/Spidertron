-- Move world references with the level rider cabin, including furniture with no Lua script.
local world = require('openmw.world')
local types = require('openmw.types')
local util = require('openmw.util')

local RADIUS = 205
local CELL_SIZE = 8192 -- Morrowind exterior cells
local AA_PREVIEW = 'scripts/MoveObjects/Movement/PreviewGlow.lua'
local MOVED = 2 -- units a plugin object must be from where its plugin put it to count as moved

-- A game or mod plugin's own object (the crates on a silt strider stand, say) still in its
-- original spot only clips the cabin when the walker parks beside it. Once something has moved
-- it (the player, Ashlander Architect, another mod) it can ride like anything else.
local function movedByPlayer(obj)
    if not obj.contentFile then return true end
    local ok, start = pcall(function() return obj.startingPosition end)
    return ok and start ~= nil and (obj.position - start):length() > MOVED
end

local function new()
    local M = {}
    local frame, rebuild
    local occupants, placements = {}, {}
    local scanTime, travelling = 0, false
    local reported = {}

    local function canCarry(obj, cell, excluded)
        if not obj:isValid() or excluded[obj.id] or not obj.enabled or obj.count <= 0
            or not obj.cell or not cell:isInSameSpace(obj) then return false end
        if obj.type == types.Player then return false end
        -- Placed creatures and NPCs can ride, but don't collect existing world actors.
        if (obj.type == types.NPC or obj.type == types.Creature) and obj.contentFile then return false end
        return obj.type ~= types.Activator or not obj:hasScript(AA_PREVIEW)
    end

    local function insideCabin(point, height, deck)
        return point.z >= (deck or -12) and point.z <= height + 12 and point.x^2 + point.y^2 <= RADIUS^2
    end

    local function relativePlacement(obj, old, inverse)
        local relative = inverse * (obj.position - old.origin)
        local pivotInside = insideCabin(relative, old.height, old.deck)
        local worldStatic = obj.type == types.Static and obj.contentFile
        if pivotInside and not worldStatic then return relative end

        -- Some furniture pivots are off-centre. Use its bounds near the cabin, without
        -- adopting large world structures that happen to have their pivot inside.
        local margin = RADIUS + 75
        if relative.z < -75 or relative.z > old.height + 75
            or relative.x^2 + relative.y^2 > margin^2 then return nil end
        local ok, box = pcall(function() return obj:getBoundingBox() end)
        if ok and box and math.max(box.halfSize.x, box.halfSize.y) <= RADIUS
            and (pivotInside or insideCabin(inverse * (box.center - old.origin), old.height, old.deck)) then
            return relative
        end
    end

    local function discover(cell, old, inverse, excluded)
        local function scan(source)
            for _, obj in ipairs(source:getAll()) do
                if canCarry(obj, cell, excluded) and movedByPlayer(obj)
                    and relativePlacement(obj, old, inverse) then
                    occupants[obj.id] = obj
                end
            end
        end

        if not cell.isExterior then
            scan(cell)
            return
        end
        local p, margin = old.origin, RADIUS + 75
        for x = math.floor((p.x - margin) / CELL_SIZE), math.floor((p.x + margin) / CELL_SIZE) do
            for y = math.floor((p.y - margin) / CELL_SIZE), math.floor((p.y + margin) / CELL_SIZE) do
                local source = (x == cell.gridX and y == cell.gridY) and cell or world.getExteriorCell(x, y, cell)
                scan(source)
            end
        end
    end

    local function oldCell(cell)
        if cell and cell.id == frame.cellId then return cell end
        return world.getCellById(frame.cellId)
    end

    function M.onPlacement(obj)
        -- A confirmed Ashlander Architect placement can join even while the cabin moves.
        placements[#placements + 1] = obj
    end

    function M.beforeRebuild(excluded)
        if not frame or rebuild then return end
        local cell, inverse = oldCell(), frame.rotation:inverse()
        discover(cell, frame, inverse, excluded)
        rebuild, reported = {}, {}
        for _, obj in pairs(occupants) do
            if canCarry(obj, cell, excluded) then
                local position = relativePlacement(obj, frame, inverse)
                if position then
                    rebuild[#rebuild + 1] = { object = obj, position = position, rotation = inverse * obj.rotation }
                end
            end
        end
    end

    function M.update(nextFrame, cell, dt, excluded)
        nextFrame.cellId = cell.id
        if rebuild then
            local previousCell = oldCell(cell)
            occupants = {}
            for _, entry in ipairs(rebuild) do
                local obj = entry.object
                if canCarry(obj, previousCell, excluded) then
                    obj:teleport(cell, nextFrame.origin + nextFrame.rotation * entry.position,
                        nextFrame.rotation * entry.rotation)
                    occupants[obj.id] = obj
                end
            end
            rebuild, frame, travelling, scanTime = nil, nextFrame, false, 0
            return
        end

        local previous = frame or nextFrame
        local source = frame and oldCell(cell) or cell
        local inverse = previous.rotation:inverse()
        local translation = (nextFrame.origin - previous.origin):length()
        local forward = util.vector3(0, 1, 0)
        local turn = nextFrame.rotation * forward - previous.rotation * forward
        local moving = translation > math.max(0.05, 12 * dt) or turn:length() > math.max(0.001, 0.02 * dt)
        scanTime = scanTime - dt
        -- Scan at rest and just before movement. Don't sweep unrelated scenery into a passing cabin.
        if not frame or (moving and not travelling) or (not moving and scanTime <= 0) then
            discover(source, previous, inverse, excluded)
            scanTime = 0.25
        end
        travelling = moving

        for _, obj in ipairs(placements) do
            if canCarry(obj, source, excluded) and relativePlacement(obj, previous, inverse) then
                occupants[obj.id] = obj
            end
        end
        placements = {}

        local changed = translation > 0.001 or turn:length() > 0.00001 or source.id ~= cell.id
        for id, obj in pairs(occupants) do
            local position = canCarry(obj, source, excluded) and relativePlacement(obj, previous, inverse)
            if not position then
                occupants[id] = nil
            elseif changed then
                obj:teleport(cell, nextFrame.origin + nextFrame.rotation * position,
                    nextFrame.rotation * inverse * obj.rotation)
            end
        end
        if changed or not frame then frame = nextFrame end
    end

    function M.changedIds()
        local changed = false
        local ids = {}
        for id in pairs(occupants) do
            ids[id] = true
            if not reported[id] then changed = true end
        end
        for id in pairs(reported) do
            if not ids[id] then changed = true end
        end
        if changed then
            reported = ids
            return ids
        end
    end

    function M.reset()
        frame, rebuild = nil, nil
        occupants, placements, reported = {}, {}, {}
        scanTime, travelling = 0, false
    end

    function M.save()
        return { frame = frame, occupants = occupants, rebuild = rebuild }
    end

    function M.load(saved)
        M.reset()
        if saved then
            frame, occupants, rebuild = saved.frame, saved.occupants or {}, saved.rebuild
        end
    end

    return M
end

local cabin = new()
cabin.new = new
return cabin
