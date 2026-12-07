-- Test profile only (not part of the mod).
-- * Keeps the player's region on Clear weather.
-- * TEST_SPOT = 'river': start on the east bank of the Odai north of Balmora, spider facing the river.
--   TEST_SPOT = 'wall':  find a short wall in Balmora and start with the spider facing it.
--   TEST_SPOT = nil:     normal start.
local core = require('openmw.core')
local world = require('openmw.world')
local types = require('openmw.types')
local util = require('openmw.util')

local TEST_SPOT = 'river'

local timer = 0
local logged = false
local stage = 0
local stageTime = 0

local function clearRecord()
    for _, w in pairs(core.weather.records) do
        if tostring(w.recordId):lower() == 'clear' or tostring(w.name):lower() == 'clear' then return w end
    end
    return core.weather.records[1]
end

local function heightAt(x, y, cell)
    local ok, h = pcall(core.land.getHeightAt, util.vector3(x, y, 0), cell)
    return ok and h or nil
end

-- Stand at `standXY` facing `faceDir` (horizontal): the spider spawns 600 in front, facing back.
local function place(p, standXY, faceDir, z)
    local yaw = math.atan2(faceDir.x, faceDir.y)
    p:teleport('', util.vector3(standXY.x, standXY.y, z + 20), { rotation = util.transform.rotateZ(yaw), onGround = true })
end

local function findWall(p)
    local best, bestD = nil, math.huge
    local count = 0
    for _, cell in ipairs({ p.cell }) do
        for _, o in ipairs(cell:getAll(types.Static)) do
            local id = o.recordId:lower()
            if id:find('wall') then
                local ok, box = pcall(function() return o:getBoundingBox() end)
                if ok and box then
                    local c, h = box.center, box.halfSize
                    local ground = heightAt(c.x, c.y, p.cell) or (c.z - h.z)
                    local above = c.z + h.z - ground
                    local long = math.max(h.x, h.y)
                    if above >= 80 and above <= 280 and long >= 120 then
                        -- approach from the side whose ground is level with the wall's foot
                        local n = o.rotation * util.vector3(0, 1, 0)
                        n = util.vector3(n.x, n.y, 0):normalize()
                        if h.x < h.y * 0.5 then n = util.vector3(1, 0, 0) elseif h.y < h.x * 0.5 then n = util.vector3(0, 1, 0) end
                        local pick, pickDiff = nil, math.huge
                        for _, s in ipairs({ 1, -1 }) do
                            local far = c + n * s * 900
                            local gz = heightAt(far.x, far.y, p.cell)
                            if gz and math.abs(gz - ground) < pickDiff then pick, pickDiff = n * s, math.abs(gz - ground) end
                        end
                        if pick then
                            count = count + 1
                            local d = (c - p.position):length()
                            if d < bestD then
                                best, bestD = { obj = o, c = c, dir = pick, ground = ground, above = above }, d
                            end
                        end
                    end
                end
            end
        end
    end
    print(('[SpidertronTest] %d wall candidates in %s (%d statics)'):format(count, tostring(p.cell), #p.cell:getAll(types.Static)))
    return best
end


-- Catalog: candidate meshes laid out in rows in front of the player, sizes logged.
local CATALOG = {
    { 'pillars', { 'tr/x/tr_ex_dwrv_plat_02_plr', 'tr/x/tr_ex_dwrv_build_btr01', 'tr/x/tr_ex_dwrv_build_btr02',
        'tr/x/tr_ex_dwrv_exhaust_01', 'tr/i/tr_in_dwe_pipe_s01', 'tr/i/tr_in_dwe_pipe_l01', 'tr/i/tr_in_dwrv_rail01_ti',
        'tr/x/tr_ex_dwrv_build_crn01', 'tr/f/tr_act_dwe_gearbox' } },
    { 'decks', { 'tr/i/tr_in_dwrv_rnd_plat_01', 'tr/x/tr_ex_dwrv_plat_01', 'tr/x/tr_ex_dwrv_plat_02', 'tr/i/tr_in_dwe_platform',
        'tr/i/tr_in_dwrv_plat_01', 'tr/x/tr_ex_dwrv_build_dme01', 'tr/x/tr_ex_dwrv_build_rf01', 'tr/x/tr_ex_dwe_lh_beac_01',
        'tr/m/tr_misc_dwrv_disk00' } },
}
CATALOG_SIZE = 220 -- every sample scaled so its largest dimension is this
CATALOG_GAP = 270
CATALOG_AHEAD = 950
local catalogObjs = {}
local testObjs = {}
local testCount = 0
local function spawnCatalog(p)
    local f = p.rotation * util.vector3(0, 1, 0)
    f = util.vector3(f.x, f.y, 0):normalize()
    local r = util.vector3(f.y, -f.x, 0)
    for row, group in ipairs(CATALOG) do
        for k, m in ipairs(group[2]) do
            local rec = world.createRecord(types.Activator.createRecordDraft({ name = m, model = 'meshes/' .. m .. '.nif' }))
            local pos = p.position + f * CATALOG_AHEAD + r * ((k - 2.5) * CATALOG_GAP)
            -- floating at eye level against the sky: the terrain doesn't matter
            local gz = p.position.z + 60 - (row - 1) * 260
            local o = world.createObject(rec.id, 1)
            o:teleport('', util.vector3(pos.x, pos.y, gz))
            catalogObjs[#catalogObjs + 1] = { o = o, name = m, row = group[1], k = k }
        end
    end
end
local function logCatalog()
    for _, c in ipairs(catalogObjs) do
        local ok, box = pcall(function() return c.o:getBoundingBox() end)
        if ok and box then
            local h = box.halfSize
            local sc = CATALOG_SIZE / (2 * math.max(h.x, h.y, h.z))
            c.o:setScale(sc)
            -- stand it on the ground with its bounding box centred over the spot
            local off = (box.center - c.o.position) * sc
            local base = c.o.position
            c.o:teleport('', util.vector3(base.x - off.x, base.y - off.y, base.z - (off.z - h.z * sc)))
            print(('[SpidertronTest] catalog %s #%d %s half=%s centerOff=%s'):format(c.row, c.k, c.name,
                tostring(box.halfSize), tostring(box.center - c.o.position)))
        end
    end
end

local function testSetup(dt)
    local p = world.players[1]
    if not p then return end
    stageTime = stageTime + dt
    if TEST_SPOT == 'catalog' then
        -- park the spider far away, then view the samples floating over the river
        if stage == 0 then
            place(p, util.vector3(-13800, -6000, 0), util.vector3(0, 1, 0), heightAt(-13800, -6000, p.cell) or 0)
            stage, stageTime = 1, 0
        elseif stage == 1 and stageTime > 1.5 then
            p:sendEvent('Spidertron_Rebuild')
            stage, stageTime = 2, 0
        elseif stage == 2 and stageTime > 2.5 then
            local x, y = -17250, -10000
            place(p, util.vector3(x, y, 0), util.vector3(-1, 0, 0), heightAt(x, y, p.cell) or 0)
            stage, stageTime = 3, 0
        elseif stage == 3 and stageTime > 1 then
            spawnCatalog(p)
            stage, stageTime = 4, 0
        elseif stage == 4 and stageTime > 1 then
            logCatalog()
            stage = 99
        end
        return
    end
    if TEST_SPOT == 'jump' then
        -- river start, then mount and jump twice on a timer (no keyboard needed)
        if stage == 0 then
            local x, y = -13800, -8000
            place(p, util.vector3(x, y, 0), util.vector3(1, 0, 0), heightAt(x, y, p.cell) or 0)
            stage, stageTime = 1, 0
        elseif stage == 1 and stageTime > 5 then
            p:sendEvent('Spidertron_RequestMount')
            print('[SpidertronTest] mount')
            stage, stageTime = 2, 0
        elseif stage == 2 and stageTime > 9 then
            p:sendEvent('Spidertron_Jump')
            print('[SpidertronTest] jump 1')
            stage, stageTime = 3, 0
        elseif stage == 3 and stageTime > 5 then
            p:sendEvent('Spidertron_Jump')
            print('[SpidertronTest] jump 2')
            stage = 99
        end
        return
    end
    if TEST_SPOT == 'firekey' then
        if stage == 0 then
            local x, y = -13800, -8000
            place(p, util.vector3(x, y, 0), util.vector3(1, 0, 0), heightAt(x, y, p.cell) or 0)
            stage, stageTime = 1, 0
        elseif stage == 1 and stageTime > 7 then
            p:sendEvent('Spidertron_FireFacing')
            print('[SpidertronTest] fire key (facing)')
            stage, stageTime = 2, 0
        elseif stage == 2 and stageTime > 0.2 then
            -- rapid presses: no rate limit
            p:sendEvent('Spidertron_FireFacing')
            testCount = testCount + 1
            print('[SpidertronTest] fire key again ' .. testCount)
            stageTime = 0
            if testCount >= 4 then stage, stageTime = 3, 0 end
        elseif stage == 3 and stageTime > 5 then
            print('[SpidertronTest] firekey done')
            stage = 99
        end
        return
    end
    if TEST_SPOT == 'park' then
        -- anchor, hold, stand up again; the player watches from further back
        if stage == 0 then
            local x, y = -13800, -8000
            place(p, util.vector3(x, y, 0), util.vector3(1, 0, 0), heightAt(x, y, p.cell) or 0)
            stage, stageTime = 1, 0
        elseif stage == 1 and stageTime > 6 then
            local x, y = -14700, -8250
            place(p, util.vector3(x, y, 0), util.vector3(1, 0.15, 0), heightAt(x, y, p.cell) or 0)
            stage, stageTime = 2, 0
        elseif stage == 2 and stageTime > 2 then
            p:sendEvent('Spidertron_Park')
            print('[SpidertronTest] park: anchor')
            stage, stageTime = 3, 0
        elseif stage == 3 and stageTime > 10 then
            p:sendEvent('Spidertron_Park')
            print('[SpidertronTest] park: stand up')
            stage, stageTime = 4, 0
        elseif stage == 4 and stageTime > 6 then
            print('[SpidertronTest] park: done')
            stage = 99
        end
        return
    end
    if TEST_SPOT == 'weapons' then
        -- rat in the open, kagouti hidden behind a tower, cliff racer for the turret
        -- the spider is spawned 800 in front of the player (facing +x here)
        local function spiderBody() return { position = util.vector3(-13000, -8000, p.position.z) } end
        local function hp(a) return a and a:isValid() and types.Actor.stats.dynamic.health(a).current or -1 end
        if stage == 0 then
            local x, y = -13800, -8000
            place(p, util.vector3(x, y, 0), util.vector3(1, 0, 0), heightAt(x, y, p.cell) or 0)
            stage, stageTime = 1, 0
        elseif stage == 1 and stageTime > 6 then
            local body = spiderBody()
            if not body then print('[SpidertronTest] no spider body found'); stage = 99; return end
            local b = body.position
            local function spawnAt(id, dx, dy, dz)
                local x, y = b.x + dx, b.y + dy
                local o = world.createObject(id, 1)
                o:teleport(p.cell, util.vector3(x, y, (heightAt(x, y, p.cell) or b.z) + (dz or 20)))
                return o
            end
            testObjs.rat = spawnAt('rat', 0, 1800)
            local rec = world.createRecord(types.Activator.createRecordDraft({ name = 'test tower', model = 'meshes/tr/x/tr_ex_dwrv_build_btr01.nif' }))
            testObjs.tower = spawnAt(rec.id, 0, -900, -30)
            testObjs.tower:setScale(2)
            testObjs.kag = spawnAt('kagouti', 0, -1700)
            print('[SpidertronTest] spawned targets around ' .. tostring(b))
            stage, stageTime = 2, 0
        elseif stage == 2 and stageTime > 2 then
            local ok, box = pcall(function() return testObjs.tower:getBoundingBox() end)
            print('[SpidertronTest] tower box ' .. (ok and tostring(box.halfSize) or '?'))
            p:sendEvent('Spidertron_Fire', { target = testObjs.rat })
            print('[SpidertronTest] fire at rat hp=' .. hp(testObjs.rat))
            stage, stageTime = 3, 0
        elseif stage == 3 and stageTime > 4 then
            print(('[SpidertronTest] rat hp=%.0f kagouti hp=%.0f'):format(hp(testObjs.rat), hp(testObjs.kag)))
            -- a fixed spot right behind the tower (the kagouti would have run off by now)
            local b = spiderBody().position
            local x, y = b.x, b.y - 1500
            local spot = util.vector3(x, y, (heightAt(x, y, p.cell) or b.z) + 40)
            p:sendEvent('Spidertron_Fire', { point = spot })
            print('[SpidertronTest] fire at spot behind tower ' .. tostring(spot) .. ' tower at ' .. tostring(testObjs.tower.position))
            stage, stageTime = 4, 0
        elseif stage == 4 and stageTime > 5 then
            print(('[SpidertronTest] rat hp=%.0f kagouti hp=%.0f'):format(hp(testObjs.rat), hp(testObjs.kag)))
            local body = spiderBody()
            local b = body.position
            local o = world.createObject('cliff racer', 1)
            o:teleport(p.cell, util.vector3(b.x - 1500, b.y, (heightAt(b.x - 1500, b.y, p.cell) or b.z) + 300))
            testObjs.racer = o
            print('[SpidertronTest] cliff racer spawned (turret test)')
            stage, stageTime = 5, 0
        elseif stage == 5 and stageTime > 2 then
            print(('[SpidertronTest] rat hp=%.0f kagouti hp=%.0f racer hp=%.0f player hp=%.0f'):format(hp(testObjs.rat),
                hp(testObjs.kag), hp(testObjs.racer), hp(p)))
            stageTime = 0
            testCount = (testCount or 0) + 1
            if testCount > 10 then stage = 99 end
        end
        return
    end
    if TEST_SPOT == 'follow' then
        -- follow on, then the player walks into it, turns round, walks, runs, stops,
        -- and finally teleports far away (catch-up)
        local plan = {
            { 5, 'follow' }, { 3, { movement = 1 } }, { 6, { movement = 1, yaw = 1.6 } },
            { 2, { movement = 1 } }, { 10, { movement = 1, run = true } }, { 8, { movement = 1, yaw = 0.8 } },
            { 2, { movement = 1 } }, { 8, 'stop' }, { 8, 'far' }, { 12, 'stop' },
        }
        if stage == 0 then
            local x, y = -13800, -8000
            place(p, util.vector3(x, y, 0), util.vector3(1, 0, 0), heightAt(x, y, p.cell) or 0)
            stage, stageTime = 1, 0
        else
            local step = plan[stage]
            if step and stageTime > step[1] then
                local a = step[2]
                if a == 'follow' then p:sendEvent('Spidertron_Follow', { on = true })
                elseif a == 'stop' then p:sendEvent('Spidertron_TestWalk', {})
                elseif a == 'far' then
                    p:sendEvent('Spidertron_TestWalk', {})
                    local q = p.position + util.vector3(-2000, -7000, 0)
                    place(p, q, util.vector3(0, 1, 0), heightAt(q.x, q.y, p.cell) or p.position.z)
                else p:sendEvent('Spidertron_TestWalk', a) end
                print('[SpidertronTest] follow step ' .. stage .. ' ' .. (type(a) == 'string' and a or 'walk'))
                stage, stageTime = stage + 1, 0
                if stage > #plan then stage = 99 end
            end
        end
        return
    end
    if TEST_SPOT == 'gait' then
        -- scripted drive: walk, run, turn while walking, turn in place, jump, walk
        local plan = {
            { 5, 'mount' }, { 9, { throttle = 1 } }, { 13, { throttle = 1, run = true } },
            { 17, { throttle = 1, turn = 1 } }, { 21, { throttle = 0, turn = -1 } }, { 25, { throttle = 1 } },
            { 26, 'jump' }, { 31, { throttle = -1 } }, { 34, 'stop' },
        }
        if stage == 0 then
            local x, y = -13800, -8000
            place(p, util.vector3(x, y, 0), util.vector3(1, 0, 0), heightAt(x, y, p.cell) or 0)
            stage, stageTime = 1, 0
        else
            local step = plan[stage]
            if step and stageTime > step[1] then
                local a = step[2]
                if a == 'mount' then p:sendEvent('Spidertron_RequestMount')
                elseif a == 'jump' then p:sendEvent('Spidertron_Jump')
                elseif a == 'stop' then p:sendEvent('Spidertron_TestInput', {})
                else p:sendEvent('Spidertron_TestInput', a) end
                print('[SpidertronTest] gait step ' .. stage)
                stage = stage + 1
                if stage > #plan then stage = 99 end
            end
        end
        return
    end
    if TEST_SPOT == 'river' and stage == 0 then
        local x, y = -13800, -8000
        place(p, util.vector3(x, y, 0), util.vector3(1, 0, 0), heightAt(x, y, p.cell) or 0)
        stage = 99
    elseif TEST_SPOT == 'wall' then
        if stage == 0 then
            -- into town first so its cells are loaded
            local x, y = -20500, -12500
            place(p, util.vector3(x, y, 0), util.vector3(0, 1, 0), heightAt(x, y, p.cell) or 0)
            stage, stageTime = 1, 0
        elseif stage == 1 and stageTime > 1.5 then
            local w = findWall(p)
            if w then
                print(('[SpidertronTest] wall %s at %s, %.0f high, approach dir %s'):format(
                    w.obj.recordId, tostring(w.c), w.above, tostring(w.dir)))
                -- stand 300 out facing away: spider appears 900 out, facing the wall
                local stand = w.c + w.dir * 300
                place(p, stand, w.dir, heightAt(stand.x, stand.y, p.cell) or w.ground)
                stage, stageTime = 2, 0
                return
            else
                print('[SpidertronTest] no suitable wall found')
            end
            stage = 99
        elseif stage == 2 and stageTime > 1.0 then
            p:sendEvent('Spidertron_Rebuild') -- spider appears in front of the player, facing the wall
            print('[SpidertronTest] spider rebuilt at the wall')
            stage = 99
        end
    end
end

return {
    engineHandlers = {
        onUpdate = function(dt)
            if stage < 99 then testSetup(dt) end
            timer = timer - dt
            if timer > 0 then return end
            timer = 5
            local player = world.players[1]
            local region = player and player.cell and player.cell.region
            if not region or region == '' then return end
            local ok, err = pcall(core.weather.changeWeather, region, clearRecord())
            if not logged or not ok then
                logged = true
                print(('[SpidertronTest] clear weather for %s: %s'):format(tostring(region), ok and 'ok' or tostring(err)))
            end
        end,
    },
}
