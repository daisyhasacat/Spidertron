-- Spidertron global script: owns the placeholder objects and applies poses
-- computed by the player script (raycasts are only available in local scripts).

local world = require('openmw.world')
local core = require('openmw.core')
local types = require('openmw.types')
local util = require('openmw.util')
local I = require('openmw.interfaces')
local C = require('scripts.spidertron.config')
local miningOre = require('scripts.spidertron.mining_nodes')
local fuelValue = require('scripts.spidertron.fuel')
local CabinContents = require('scripts.spidertron.cabin_contents')
local PodContents = CabinContents.new()
local podDoorMarker
local reportPodParts = false

local recordIds = nil -- { body=, segment=, foot=, cabin = { [i] = id } }
local cargoDetached = false
local cargoIndex = 1 + #C.LEG_ANGLES * 3 + C.CARGO_SLOT
local ladderIndex = 1 + #C.LEG_ANGLES * 3 + C.CARGO_LADDER_SLOT
local lastLadderPose
local replaceLegPipes
local parts = nil -- [1]=body, upper/lower per leg, feet, then one per C.CABIN entry
local pendingPose = nil
local lastScale = {}
local remoteId = nil -- record id of the equippable Spidertron Remote
local remoteGranted = false -- one has been placed in the player's inventory

-- Creates the Spidertron Remote clothing record (once), cloning a ring's model/icon so it uses
-- assets that are guaranteed to be loaded, and returns its id.
local function ensureRemoteRecord()
    local ok = remoteId and pcall(function() return types.Clothing.record(remoteId) end)
    if ok then return remoteId end
    local template
    for _, r in ipairs(types.Clothing.records) do
        if r.type == types.Clothing.TYPE.Ring then template = r break end
    end
    local draft = types.Clothing.createRecordDraft({
        name = C.REMOTE_ITEM_NAME,
        model = template and template.model or 'meshes/i/misc_dwrv_gear00.nif',
        icon = template and template.icon,
        type = types.Clothing.TYPE.Ring,
        weight = 0, value = 0,
    })
    remoteId = world.createRecord(draft).id
    return remoteId
end

-- Places one remote in the player's inventory the first time (persisted so we never re-grant a
-- dropped/sold one).
local function grantRemote()
    local player = world.players[1]
    if not player then return end
    ensureRemoteRecord()
    if remoteGranted then return end
    remoteGranted = true
    world.createObject(remoteId, 1):moveInto(types.Actor.inventory(player))
end
local walking, thrusting = false, false
local thrusterFxTime = 0
local flames = {}
local bolts = {} -- bolt id -> object
local boltTrails = {}
local removeBolt
local fading = {} -- exploded bolts kept briefly so their impact sound can finish: { obj, t }
local pendingSounds, pendingFx = {}, {}
local boltFx = nil -- resolved visuals/sounds of C.WEAPON.EFFECT
local loopCheck = 0
local playerCollision = true -- collision is on after any load (physics actor is rebuilt)

-- Records are recreated when the models in config.lua change.
local function modelSignature()
    local parts = { C.MODELS.body, C.MODELS.segment, C.MODELS.foot, C.MODELS.joint or '', C.MODELS.thruster }
    for _, item in ipairs(C.CABIN) do parts[#parts + 1] = (item.kind or '') .. ':' .. (item.model or '') end
    return table.concat(parts, '|')
end

local function ensureRecords()
    if recordIds and recordIds.signature ~= modelSignature() then recordIds = nil end
    recordIds = recordIds or { signature = modelSignature() }
    local function make(name, model)
        local draft = types.Activator.createRecordDraft({ name = name, model = model })
        return world.createRecord(draft).id
    end
    recordIds.body = recordIds.body or make('', C.MODELS.body)
    recordIds.segment = recordIds.segment or make('', C.MODELS.segment)
    recordIds.foot = recordIds.foot or make('', C.MODELS.foot)
    recordIds.joint = recordIds.joint or make('', C.MODELS.joint)
    recordIds.thruster = recordIds.thruster or make('', C.MODELS.thruster)
    recordIds.cabin = recordIds.cabin or {}
    for i, item in ipairs(C.CABIN) do
        if not recordIds.cabin[i] then
            if item.kind == 'post' and not item.model then
                recordIds.cabin[i] = recordIds.segment
            elseif item.kind == 'post' then
                recordIds.cabin[i] = make('', item.model)
            elseif item.kind == 'storage' or item.kind == 'cargo' then
                local draft = types.Container.createRecordDraft({
                    name = item.name, model = item.model, weight = item.capacity or 400,
                })
                recordIds.cabin[i] = world.createRecord(draft).id
            else
                recordIds.cabin[i] = make(item.name or '', item.model)
            end
        end
    end
    return recordIds
end

-- Sounds are played here: local scripts may only play sounds on their own object.
local function playSound(obj, file, opts)
    if obj and obj:isValid() and obj.count > 0 then
        local ok, err = pcall(core.sound.playSoundFile3d, file, obj, opts)
        if not ok then print('[Spidertron] sound ' .. file .. ': ' .. tostring(err)) end
    end
end
local function stopSound(obj, file)
    if obj and obj:isValid() and obj.count > 0 then pcall(core.sound.stopSoundFile3d, file, obj) end
end
local function loopPlaying(obj, file)
    local ok, playing = pcall(core.sound.isSoundFilePlaying, file, obj)
    return ok and playing
end

local function removeThrusterFx()
    for _, obj in pairs(flames) do
        if obj:isValid() and obj.count > 0 then obj:remove() end
    end
    flames, thrusterFxTime = {}, 0
end

local lights, lightRecords = {}, {}

local function removeLights()
    for _, light in pairs(lights) do
        if light:isValid() and light.count > 0 then light:remove() end
    end
    lights = {}
end

local function updateLights(cabin, cell)
    local off = cabin.lightsOff == true
    local state = off and 'off' or 'on'
    local records = lightRecords[state]
    if not records then
        records = {}
        lightRecords[state] = records
    end
    local v3 = util.vector3
    local roof = cabin.origin + v3(0, 0, cabin.height)
    for i, lamp in ipairs(C.LIGHTS) do
        local target = roof + cabin.rotation * v3(unpack(lamp.pos))
        if not records[i] then
            records[i] = world.createRecord(types.Light.createRecordDraft {
                model = lamp.model, radius = lamp.radius, color = util.color.rgb(unpack(lamp.color)),
                duration = -1, isDynamic = true, isCarriable = false, isOffByDefault = off,
            }).id
        end
        local light = lights[i]
        if not light or not light:isValid() or light.count == 0 or light.recordId ~= records[i] then
            if light and light:isValid() and light.count > 0 then light:remove() end
            light = world.createObject(records[i], 1)
            light:teleport(cell, target, cabin.rotation)
            lights[i] = light
        elseif not light.enabled or not light.cell or not cell:isInSameSpace(light)
            or (light.position - target):length() > 0.5
            or (light.rotation * v3(0, 1, 0) - cabin.rotation * v3(0, 1, 0)):length() > 0.002 then
            light:teleport(cell, target, cabin.rotation)
        end
    end
end

local drill, drillRecord
local drillExtend = 0 -- 0 = stowed, 1 = fully extended toward the ground
local drillSpin = 0   -- accumulated spin angle of the bit (advances only while drilling)

local mining -- active drilling job: { node, oreId, simplyMining, elapsed, nextHit, label } or nil

local function removeDrill()
    if drill and drill:isValid() and drill.count > 0 then drill:remove() end
    drill, drillExtend, drillSpin, mining = nil, 0, 0, nil
end

-- Positions the mining drill centred under the body, pointing down, telescoping out to full
-- extension so it visibly reaches toward the ore below. Called every frame while the cargo pod
-- is detached; `dt` drives the extension animation.
local function updateDrill(cabin, cell, dt)
    if not drill or not drill:isValid() or drill.count == 0 then
        drillRecord = drillRecord or world.createRecord(types.Activator.createRecordDraft {
            name = 'Dwemer Mining Drill', model = C.MINING.model,
        }).id
        drill = world.createObject(drillRecord, 1)
        drill:setScale(C.MINING.scale or 1)
        drillExtend = 0
    end
    -- Target drop: plant the drill origin a little above the ground beneath the walker (sent by
    -- the player script each frame as cabin.drillGround), clamped to the drill's reach. Falls back
    -- to a fixed drop when no ground was measured.
    local stow = C.MINING.stowHeight or -70
    local target = C.MINING.extendHeight or -320
    if cabin.drillGround then
        target = -(cabin.drillGround - (C.MINING.groundGap or 40))
        target = math.min(stow, math.max(-(C.MINING.reach or 560), target))
    end
    local span = math.max(1, math.abs(stow - target))
    -- Stay stowed against the cabin floor until a drilling job starts, then telescope down to the
    -- ground; retract back up once drilling ends.
    local step = (C.MINING.extendSpeed * (dt or 0)) / span
    local want = mining and 1 or 0
    if drillExtend < want then drillExtend = math.min(want, drillExtend + step)
    elseif drillExtend > want then drillExtend = math.max(want, drillExtend - step) end
    local h = stow + (target - stow) * drillExtend
    local mount = cabin.origin + cabin.rotation * util.vector3(0, C.MINING.forward or 0, h)
    local rot = cabin.rotation * util.transform.rotateX(math.rad(C.MINING.pitchDeg or 0))
    -- Spin the bit about its own (now-vertical) axis while a drilling job is running.
    if mining then drillSpin = drillSpin + (C.MINING.spinSpeed or 12) * (dt or 0) end
    rot = rot * util.transform.rotateZ(drillSpin)
    drill:teleport(cell, mount, rot)
end

-- The first storage container in the cabin ("Spidertron Storage"), where mined ore is dropped
-- so it fills the walker's hold rather than the pilot's pockets. nil if none is built yet.
local function storageContainer()
    if not parts then return nil end
    local cabinStart = 1 + #C.LEG_ANGLES * 3
    for i, item in ipairs(C.CABIN) do
        if item.kind == 'storage' then
            local obj = parts[cabinStart + i]
            if obj and obj:isValid() and obj.count > 0 and obj.type == types.Container then return obj end
        end
    end
    return nil
end

-- Simply Mining's yield formula (SM_helpers.calcChance), reproduced so the walker's drill gives
-- the same skill-scaled amount of ore -- including the chance of bonus pieces on rich ores like
-- diamond. Defaults match SM's out-of-the-box sliders (equalizer 0%, yield 100%).
local YIELD_EQUALIZER, YIELD_MULT = 0, 100
local function calcChance(item, difficulty, skill, usesMiningSkill)
    if not difficulty then return 1 end
    local armorer = skill + (usesMiningSkill and 5 or 0)
    if item == 'ingred_diamond_01' then
        local addExp = math.min(1, armorer / difficulty) ^ 1.5 - 0.2
        local addLinear = armorer / difficulty / 5
        local res = 0.5 + addLinear + addExp
        if res > 1 then res = res ^ 0.7 end
        res = res / 1.2
        return (res * (1 - YIELD_EQUALIZER / 100) + 1.5 * (YIELD_EQUALIZER / 100)) * YIELD_MULT / 100
    end
    local addExp = math.min(1, armorer / difficulty) ^ 2.5
    local addLinear = armorer / difficulty / 3.33
    local res = 0.03 + addLinear + addExp
    if res > 1 then res = res ^ 0.55 end
    return (res * (1 - YIELD_EQUALIZER / 100) + 1.5 * (YIELD_EQUALIZER / 100)) * YIELD_MULT / 100
end

-- Awards the drilled-out deposit. Simply Mining-spawned veins generate a skill-scaled, chance-
-- rounded amount of their ore (SM_g.getItem); a real placed container just gives up its stocked
-- contents. Everything lands in the walker's hold (falling back to the pilot if there's none).
-- Returns a display line for the HUD, or nil to use a "nothing this time" message.
local function grantOre(job)
    local player = world.players[1]
    local node = job.node
    local dest = storageContainer() or player
    local destName = (dest == player) and 'your pack' or 'the hold'

    if job.simplyMining and node:isValid() and not node.contentFile then
        -- Spawned SM vein: skill-based chance yield with bonus rounding.
        local base = calcChance(job.oreId, job.difficulty, job.skill, job.usesMiningSkill)
        local count = (job.oreId == 'ingred_diamond_01') and base or base * 2
        if math.random() < count % 1 then count = count + 1 end
        count = math.floor(count)
        if count < 1 then return nil end
        local ore = world.createObject(job.oreId, count)
        local name = ore.type.record(ore).name
        ore:moveInto(dest)
        return ('Drilled %d %s%s into %s.'):format(count, name, count ~= 1 and 's' or '', destName)
    end

    -- Real placed container: hand over whatever ore it holds.
    local deposit = types.Container.content(node)
    deposit:resolve()
    local stack = deposit:find(job.oreId)
    if not stack or stack.count == 0 then return nil end
    local name = stack.type.record(stack).name
    local count = stack.count
    stack:moveInto(dest)
    return ('Drilled %d %s%s into %s.'):format(count, name, count ~= 1 and 's' or '', destName)
end

local function miningAbort(message)
    if mining and message then
        local p = world.players[1]
        if p then p:sendEvent('Spidertron_MiningResult', message) end
    end
    mining = nil
end

-- Plays Simply Mining's pickaxe strike on the drill (the metal "action mining" sample layered
-- with the vanilla "Heavy Armor Hit" clang), falling back to a clank if SM's sounds are absent.
local function playMiningStrike()
    if not (drill and drill:isValid() and C.SOUND and C.SOUND.enabled) then return end
    local vol = (C.MINING.hitVolume or 0.9) * (C.SOUND.volume or 1)
    local n = math.random(1, C.MINING.hitSoundVariants or 1)
    local file = (C.MINING.hitSoundPattern or ''):format(n)
    local ok = file ~= '' and pcall(core.sound.playSoundFile3d, file, drill, { volume = vol })
    if not ok and C.MINING.hitSoundFallback then
        playSound(drill, C.MINING.hitSoundFallback, { volume = vol })
    end
    if C.MINING.hitSoundId then pcall(core.sound.playSound3d, C.MINING.hitSoundId, drill, { volume = vol }) end
end

-- Advances the active drilling job once per update: keeps the drill over the deposit, strikes
-- with Simply Mining's pick sound on an interval, shrinks the vein as it's worked (like SM),
-- streams progress to the pilot's HUD, and on completion awards the ore and spends the deposit.
local function advanceMining(dt)
    local job = mining
    if not job then return end
    local node, player = job.node, world.players[1]
    if not player or not node or not node:isValid() or node.count == 0 or not node.enabled then
        miningAbort(); return
    end
    if drill and drill:isValid() then
        local d = node.position - drill.position
        local r = (C.MINING.radius or 230) + 90
        if d.x^2 + d.y^2 > r^2 or d.z > 220 or d.z < -(C.MINING.reach or 560) - 120 then
            miningAbort('Spidertron: the drill lost the deposit.'); return
        end
    end
    job.elapsed = job.elapsed + (dt or 0)
    job.nextHit = (job.nextHit or 0) - (dt or 0)
    if job.nextHit <= 0 then
        job.nextHit = job.nextHit + (C.MINING.hitInterval or 0.55)
        playMiningStrike()
    end
    local frac = math.min(1, job.elapsed / math.max(0.1, job.duration or 2.4))
    -- Shrink SM-spawned veins toward C.MINING.shrinkTo as they're drilled out.
    if job.simplyMining and not node.contentFile and job.startScale then
        local shrink = C.MINING.shrinkTo or 0.3
        node:setScale(job.startScale * (1 - (1 - shrink) * frac))
    end
    player:sendEvent('Spidertron_MiningProgress', { progress = frac, label = job.label })
    if frac >= 1 then
        mining = nil
        local diffMod = 0.7 + (job.difficulty or 1) / 70
        player:sendEvent('Spidertron_MineExp', { amount = diffMod * 2.1, miningSkill = job.usesMiningSkill })
        local line = grantOre(job)
        if job.simplyMining and node:isValid() and not node.contentFile then node:remove() end
        player:sendEvent('Spidertron_MiningResult', line or 'The vein yielded nothing this time.')
    end
end

local function cabinExclusions()
    local excluded = {}
    for _, obj in ipairs(parts or {}) do excluded[obj.id] = true end
    for _, obj in pairs(bolts) do excluded[obj.id] = true end
    for _, obj in pairs(boltTrails) do excluded[obj.id] = true end
    for _, entry in ipairs(fading) do excluded[entry.obj.id] = true end
    for _, obj in pairs(flames) do excluded[obj.id] = true end
    for _, obj in pairs(lights) do excluded[obj.id] = true end
    if drill then excluded[drill.id] = true end
    return excluded
end

-- Collect the cabin's containers before rebuilding so each keeps its contents.
local function removeParts(keepStorage)
    removeLights()
    removeDrill()
    if not parts then return end
    local body = parts[1]
    if C.SOUND and body and body:isValid() and body.count > 0 then
        stopSound(body, C.SOUND.hum)
        stopSound(body, C.SOUND.walk)
        stopSound(body, C.SOUND.thrust)
    end
    walking, thrusting = false, false
    removeThrusterFx()
    for id in pairs(bolts) do removeBolt(id) end
    local retained = {}
    local cabinStart = 1 + #C.LEG_ANGLES * 3
    for i, obj in ipairs(parts) do
        if obj:isValid() and obj.count > 0 then
            local cabinIndex = i - cabinStart
            local item = C.CABIN[cabinIndex]
            if keepStorage and item and (item.kind == 'storage' or item.kind == 'cargo') and (item.kind == 'cargo' or obj.type == types.Container) then
                retained[cabinIndex] = obj
            else
                obj:remove()
            end
        end
    end
    parts = nil
    lastScale = {}
    lastLadderPose = nil
    pendingPose = nil
    return retained
end

local function spawn(data)
    local player = data.player
    CabinContents.beforeRebuild(cabinExclusions())
    if not cargoDetached then PodContents.beforeRebuild(cabinExclusions()) end
    local oldStorage = removeParts(true) or {}
    cargoDetached = data.cargoDetached == true and oldStorage[C.CARGO_SLOT] ~= nil
    local ids = ensureRecords()
    local base = data.pos or player.position
    local cell = player.cell
    local legCount = #C.LEG_ANGLES
    parts = {}
    local function place(recordId, offset, reuse)
        local obj = reuse or world.createObject(recordId, 1)
        -- Identity rotation and scale 1 so the player script can measure the mesh.
        if reuse and reuse.scale ~= 1 then obj:setScale(1) end
        obj:teleport(cell, base + offset, util.transform.identity)
        parts[#parts + 1] = obj
    end
    place(ids.body, util.vector3(0, 0, C.CROUCH_HEIGHT + 60))
    for i = 1, legCount do
        local a = math.rad(C.LEG_ANGLES[i])
        local dir = util.vector3(math.sin(a), math.cos(a), 0)
        place(ids.segment, dir * 120 + util.vector3(0, 0, 60))
        place(ids.segment, dir * 200 + util.vector3(0, 0, 60))
    end
    for i = 1, legCount do
        local a = math.rad(C.LEG_ANGLES[i])
        place(ids.foot, util.vector3(math.sin(a), math.cos(a), 0) * C.FOOT_RADIUS)
    end
    for i, item in ipairs(C.CABIN) do
        local pos = item.pos or { 0, 0, 0 }
        local reuse = oldStorage[i]
        if i == C.CARGO_SLOT and cargoDetached then
            parts[#parts + 1] = reuse
        else
            local offset = util.vector3(pos[1], pos[2], C.BODY_HEIGHT + 60 + pos[3])
            if item.kind == 'storage' and reuse and reuse.cell and not reuse.cell:isInSameSpace(player) then
                -- Register fresh locker geometry in the destination scene. Moving the
                -- old lockers from an inactive interior can leave them without bounds.
                place(ids.cabin[i], offset)
                local dest = types.Container.inventory(parts[#parts])
                local source = types.Container.inventory(reuse)
                source:resolve()
                for _, stack in ipairs(source:getAll()) do stack:moveInto(dest) end
                reuse:remove()
            else
                place(ids.cabin[i], offset, reuse)
            end
        end
    end
    -- joints: a hip gear and a knee gear per leg
    for i = 1, legCount * 2 do
        place(ids.joint, util.vector3(0, 0, C.BODY_HEIGHT + 120 + i * 5))
    end
    for i = 1, legCount do
        place(ids.thruster, util.vector3(0, 0, C.BODY_HEIGHT + 80 + i * 5))
    end
    print(('[Spidertron] spawned %d parts at %s'):format(#parts, tostring(base)))
    player:sendEvent('Spidertron_Spawned', { parts = parts, legCount = legCount, cargoDetached = cargoDetached })
end

-- Carry the rider with MWScript SetPos (script `spdr_setppos` in Spidertron.esp),
-- the Aetherian Airships method: Lua teleport of the player reloads the cell each call.
-- yawDelta (radians) is added to the player's live angle, so mouse look is preserved.
local warnedNoBridge = false
local function setPlayerPosition(pos, yawDelta)
    local scr = world.mwscript.getGlobalScript('spdr_setppos', world.players[1])
    if not scr then
        if not warnedNoBridge then
            print('[Spidertron] spdr_setppos not found: enable Spidertron.esp')
            warnedNoBridge = true
        end
        return
    end
    local v = scr.variables
    v.px = pos.x
    v.py = pos.y
    v.pz = pos.z
    local pending = v.domove == 1 and (v.pr or 0) or 0
    v.pr = pending + math.deg(yawDelta or 0)
    v.domove = 1
end

local cabinActions = {
    seat = 'Spidertron_RequestMount',
    console = 'Spidertron_Console',
    upgrade = 'Spidertron_Upgrade',
    ladder = 'Spidertron_ClimbCargoLadder',
}

I.Activation.addHandlerForType(types.Activator, function(obj, actor)
    if actor.type ~= types.Player or not parts then return end
    if obj == parts[1] then
        actor:sendEvent(cabinActions.seat)
        return false
    end
    local cabinStart = 1 + #C.LEG_ANGLES * 3
    for i, item in ipairs(C.CABIN) do
        local event = cabinActions[item.kind]
        if event and obj == parts[cabinStart + i] then
            actor:sendEvent(event)
            return false
        end
    end
end)

-- Player collision is toggled by the bridge script (`tcl`); track the state here.
local function setPlayerCollision(enabled)
    if enabled == playerCollision then return end
    local scr = world.mwscript.getGlobalScript('spdr_setppos', world.players[1])
    if not scr then return end
    local v = scr.variables
    -- A toggle already queued this frame cancels out instead of toggling twice.
    v.tclreq = (v.tclreq == 1) and 0 or 1
    playerCollision = enabled
end

-- Engine, walking machinery and exhaust loops on the chassis.
local function updateLoops(dt, force)
    local S = C.SOUND
    local body = parts and parts[1]
    if not (S and S.enabled and body and body:isValid() and body.count > 0) then return end
    loopCheck = loopCheck - dt
    if loopCheck > 0 and not force then return end
    loopCheck = 1 -- loops stop on cell changes; re-check every second
    local vol = S.volume or 1
    if S.hum and not loopPlaying(body, S.hum) then
        playSound(body, S.hum, { volume = (S.humVolume or 1) * vol, loop = true })
    end
    if S.walk then
        local playing = loopPlaying(body, S.walk)
        if walking and not playing then
            playSound(body, S.walk, { volume = (S.walkVolume or 1) * vol, loop = true })
        elseif not walking and playing then
            stopSound(body, S.walk)
        end
    end
    if S.thrust then
        local playing = loopPlaying(body, S.thrust)
        if thrusting and not playing then
            playSound(body, S.thrust, {
                volume = (S.thrustVolume or 1) * vol, pitch = S.thrustPitch or 1, loop = true,
            })
        elseif not thrusting and playing then
            stopSound(body, S.thrust)
        end
    end
end

---------------------------------------------------------------------------
-- Weapon bolts (simulated by the player script, shown here)
---------------------------------------------------------------------------

local function recordModel(id)
    if not id or id == '' then return nil end
    for _, t in ipairs({ types.Weapon, types.Static, types.Activator, types.Light }) do
        local ok, r = pcall(function() return t.records[id] end)
        if ok and r and r.model and r.model ~= '' then return r.model end
    end
    return nil
end

local function resolveBoltFx()
    if boltFx then return boltFx end
    local W = C.WEAPON
    local eff = nil
    pcall(function() eff = core.magic.effects.records[W.EFFECT] end)
    local function field(name)
        local ok, v = pcall(function() return eff and eff[name] end)
        if ok and v and tostring(v) ~= '' then return tostring(v) end
        return nil
    end
    boltFx = {
        -- The flying projectile is the custom missile mesh; the effect only supplies the
        -- explosion fireball, colours and sounds.
        model = W.BOLT_MODEL or recordModel(field('bolt')) or 'meshes/w/magic_target.nif',
        hit = recordModel(field('areaStatic')) or recordModel(field('hitStatic')),
        particle = field('particle'),
        boltSound = field('boltSound') or 'destruction bolt',
        castSound = field('castSound') or 'destruction cast',
        hitSound = field('areaSound') or field('hitSound') or 'destruction hit',
    }
    local draft = types.Activator.createRecordDraft({ name = '', model = boltFx.model })
    boltFx.record = world.createRecord(draft).id
    boltFx.trail = world.createRecord(types.Activator.createRecordDraft({
        name = '', model = C.THRUSTER_FX,
    })).id
    print(('[Spidertron] bolt fx for %s: model=%s hit=%s particle=%s sounds=%s/%s/%s'):format(W.EFFECT, boltFx.model,
        tostring(boltFx.hit), tostring(boltFx.particle), boltFx.castSound, boltFx.boltSound, boltFx.hitSound))
    return boltFx
end

local function playSoundId(id, obj, opts)
    if id and obj and obj:isValid() and obj.count > 0 then pcall(core.sound.playSound3d, id, obj, opts) end
end

local function removeBoltTrail(id)
    local trail = boltTrails[id]
    boltTrails[id] = nil
    if trail and trail:isValid() and trail.count > 0 then trail:remove() end
end

removeBolt = function(id)
    removeBoltTrail(id)
    local obj = bolts[id]
    bolts[id] = nil
    if obj and obj:isValid() and obj.count > 0 then
        stopSound(obj, C.WEAPON.TRAIL_SOUND)
        obj:remove()
    end
end

-- Orient the missile so its nose points along its flight direction, rotating with the path.
-- Offsets (config, degrees) correct a mesh whose nose isn't modelled pointing +Y.
local function boltRotation(dir)
    local W = C.WEAPON
    local yaw = math.atan2(dir.x, dir.y) + math.rad(W.BOLT_YAW_OFFSET or 0)
    local pitch = math.asin(math.max(-1, math.min(1, dir.z))) - math.rad(W.BOLT_PITCH_OFFSET or 0)
    return util.transform.rotateZ(yaw) * util.transform.rotateX(-pitch)
        * util.transform.rotateY(math.rad(W.BOLT_ROLL_OFFSET or 0))
end

local function updateBolts(dt, list, fx, haveList)
    local body = parts and parts[1]
    if not (body and body:isValid()) then return end
    local W = C.WEAPON
    local bfx = (list or #fx > 0) and resolveBoltFx()
    for _, e in ipairs(fx) do
        if e.kind == 'launch' then
            playSoundId(bfx.castSound, body, { volume = 0.8, pitch = 0.9 + math.random() * 0.2 })
        elseif e.kind == 'explode' then
            if bfx.hit then
                pcall(world.vfx.spawn, bfx.hit, e.pos, { particleTextureOverride = bfx.particle, scale = W.FX_SCALE })
            end
            local obj = bolts[e.id]
            bolts[e.id] = nil
            removeBoltTrail(e.id)
            stopSound(obj, W.TRAIL_SOUND)
            local target = e.target
            if target and target:isValid() and target.count > 0 then
                playSoundId(bfx.hitSound, target)
                if obj and obj:isValid() and obj.count > 0 then obj:remove() end
            elseif obj and obj:isValid() and obj.count > 0 then
                -- no one to attach the sound to: keep the bolt a moment (shrunk) while it plays
                playSoundId(bfx.hitSound, obj)
                obj:teleport(obj.cell, e.pos)
                obj:setScale((C.WEAPON.BOLT_SCALE or 1) * 0.3)
                fading[#fading + 1] = { obj = obj, t = 1.2 }
            end
        end
    end
    if list then
        for id, b in pairs(list) do
            local obj = bolts[id]
            local rot = boltRotation(b.dir)
            if not obj then
                obj = world.createObject(bfx.record, 1)
                obj:teleport(body.cell, b.pos, rot)
                bolts[id] = obj
                if C.SOUND.enabled then
                    playSound(obj, W.TRAIL_SOUND, {
                        loop = true, volume = W.TRAIL_VOLUME * C.SOUND.volume, pitch = 1.15,
                    })
                end
            elseif obj:isValid() and obj.count > 0 then
                obj:teleport(obj.cell, b.pos, rot)
            end
            obj:setScale(b.scale)
            local trail = boltTrails[id]
            if not trail then
                trail = world.createObject(bfx.trail, 1)
                trail:setSaveState(false)
                boltTrails[id] = trail
            end
            trail:setScale(W.TRAIL_SCALE * b.scale)
            local tail = b.pos + rot * util.vector3(0, -W.BOLT_TAIL_LENGTH * b.scale, 0)
            trail:teleport(body.cell, tail, rot * util.transform.rotateX(math.pi / 2))
        end
    end
    if haveList then
        for id in pairs(bolts) do
            if not (list and list[id]) then removeBolt(id) end
        end
    end
    for i = #fading, 1, -1 do
        local f = fading[i]
        f.t = f.t - dt
        if f.t <= 0 then
            if f.obj:isValid() and f.obj.count > 0 then f.obj:remove() end
            table.remove(fading, i)
        end
    end
end

local function updateThrusterFx(dt, exhaust)
    if not exhaust then
        if next(flames) then removeThrusterFx() end
        return
    end

    if not recordIds.exhaust then
        local draft = types.Activator.createRecordDraft({ name = '', model = C.THRUSTER_FX })
        recordIds.exhaust = world.createRecord(draft).id
    end

    thrusterFxTime = (thrusterFxTime + dt) % (2 * math.pi)
    local cell = parts[1].cell
    for i, pos in ipairs(exhaust) do
        local obj = flames[i]
        if not obj or not obj:isValid() or obj.count == 0 then
            obj = world.createObject(recordIds.exhaust, 1)
            obj:setSaveState(false)
            flames[i] = obj
        end
        local flicker = math.sin(thrusterFxTime * 24 + i * 2.4)
        obj:setScale(0.84 + flicker * 0.07)
        obj:teleport(cell, pos, util.transform.identity)
    end
end

local function ladderPoseChanged(obj, pose)
    if not lastLadderPose or not obj.enabled then return true end
    if (pose.pos - lastLadderPose.pos):length() > 0.05
        or math.abs(pose.scale - lastLadderPose.scale) > 0.0005 then return true end
    local up, right = util.vector3(0, 0, 1), util.vector3(1, 0, 0)
    return (pose.rot * up - lastLadderPose.rot * up):length() > 0.0005
        or (pose.rot * right - lastLadderPose.rot * right):length() > 0.0005
end

local function findCargoPod(body, oldPod, aim)
    local cell, pos = body.cell, body.position
    local best, bestScore
    local range = C.CARGO_SEARCH_RADIUS
    local function consider(obj)
        local offset = obj.position - pos
        local distance = math.sqrt(offset.x^2 + offset.y^2)
        if distance > range then return end
        local score = aim and (obj.position - aim):length() < 300 and distance - range - 1 or distance
        if not bestScore or score < bestScore then best, bestScore = obj, score end
    end
    local function scan(source)
        for _, obj in ipairs(source:getAll(types.Static)) do
            if obj.recordId == 'aa_spidertron_pod_open' and obj.enabled then consider(obj) end
        end
        for _, obj in ipairs(source:getAll(types.Container)) do
            local record = types.Container.record(obj)
            local model = record and record.model
            if obj.enabled and model and model:lower():gsub(string.char(92), '/'):match('/spidertron/cargo_pod%.nif$') then
                consider(obj)
            end
        end
    end
    if oldPod and oldPod:isValid() and oldPod.cell and cell:isInSameSpace(oldPod) then consider(oldPod) end
    if cell.isExterior then
        for x = math.floor((pos.x - range) / 8192), math.floor((pos.x + range) / 8192) do
            for y = math.floor((pos.y - range) / 8192), math.floor((pos.y + range) / 8192) do
                scan(world.getExteriorCell(x, y, cell))
            end
        end
    else
        scan(cell)
    end
    return best
end

local function cargoDoor(pod)
    local groups, doors = I.AA_Build_Group, I.AA_CellGen_2_CellCopy_DoorTP
    if not groups or not doors then return nil end
    for _, door in ipairs(groups.getObjectGroupforObject(pod) or {}) do
        if door:isValid() and door ~= pod then
            local pos, yaw = doors.getArrivalMarkerForDoor(door)
            if pos then
                local inverse = pod.rotation:inverse()
                return {
                    door = door, offset = inverse * (door.position - pod.position),
                    rotation = inverse * door.rotation, arrival = inverse * (pos - pod.position),
                    arrivalFacing = inverse * (util.transform.rotateZ(yaw) * util.vector3(0, 1, 0)),
                }
            end
        end
    end
end

local function moveCargoDoor(cell, pos, rot)
    local marker = podDoorMarker
    if not marker or not marker.door:isValid() then return end
    local door, target = marker.door, pos + rot * marker.offset
    local rotation = rot * marker.rotation
    local fwd = util.vector3(0, 1, 0)
    if (door.position - target):length() < 0.01 and (door.rotation * fwd - rotation * fwd):length() < 0.0001
        and door.cell and door.cell.id == cell.id then return end
    door:teleport(cell, target, rotation)
    local facing = rot * marker.arrivalFacing
    if cell.isExterior then
        cell = world.getExteriorCell(math.floor(target.x / 8192), math.floor(target.y / 8192), cell)
    end
    I.AA_CellGen_2_CellCopy_DoorTP.updateDoorPos(door.id, pos + rot * marker.arrival,
        math.atan2(facing.x, facing.y), cell.name)
end

local function movePodContents(pod, pos, rot, dt)
    local excluded = cabinExclusions()
    if podDoorMarker then excluded[podDoorMarker.door.id] = true end
    PodContents.update({ origin = pos, rotation = rot, height = C.CARGO_HEIGHT - 8, deck = 2 },
        pod.cell, dt, excluded)
end

local function applyPose(dt)
    local data = pendingPose
    pendingPose = nil
    updateLoops(dt or 0, false)
    local fx = pendingFx
    pendingFx = {}
    if not parts then return end
    updateBolts(dt or 0, data and data.bolts, fx, data ~= nil)
    local sounds = pendingSounds
    pendingSounds = {}
    for _, snd in ipairs(sounds) do
        playSound(parts[snd.part], snd.file, { volume = snd.volume, pitch = snd.pitch })
    end
    if not data then return end
    updateThrusterFx(dt or 0, data.exhaust)
    local nextWalking, nextThrusting = data.walking == true, data.exhaust ~= nil
    if nextWalking ~= walking or nextThrusting ~= thrusting then
        walking, thrusting = nextWalking, nextThrusting
        updateLoops(0, true)
    end
    if data.rider then setPlayerPosition(data.rider.pos, data.rider.yawDelta) end
    local body = parts[1]
    if data.cabin and body and body:isValid() and body.cell then
        updateLights(data.cabin, body.cell)
        if cargoDetached then updateDrill(data.cabin, body.cell, dt or 0); advanceMining(dt or 0) end
        CabinContents.update(data.cabin, body.cell, dt or 0, cabinExclusions())
        local ids = CabinContents.changedIds()
        if ids then world.players[1]:sendEvent('Spidertron_CabinContents', ids) end
    end
    local pod, podPose = parts[cargoIndex], data.parts[cargoIndex]
    if not cargoDetached and podPose and pod and pod:isValid() and pod.cell then
        movePodContents(pod, podPose.pos, podPose.rot, dt or 0)
        moveCargoDoor(pod.cell, podPose.pos, podPose.rot)
        local ids = PodContents.changedIds()
        if ids or reportPodParts then
            local carried = {}
            for id in pairs(ids or {}) do carried[id] = true end
            if podDoorMarker then carried[podDoorMarker.door.id] = true end
            world.players[1]:sendEvent('Spidertron_PodContents', carried)
            reportPodParts = false
        end
    end
    local replaced
    if replaceLegPipes then
        local segment = ensureRecords().segment
        replaced = {}
        for i = 2, 1 + #C.LEG_ANGLES * 2 do
            local obj, pose = parts[i], data.parts[i]
            if obj and obj:isValid() and obj.cell and pose and obj.recordId ~= segment then
                local newPipe = world.createObject(segment, 1)
                newPipe:teleport(obj.cell, pose.pos, pose.rot)
                if pose.scale then newPipe:setScale(pose.scale) end
                obj:remove()
                parts[i], replaced[i], lastScale[i] = newPipe, newPipe, pose.scale
            end
        end
        replaceLegPipes = false
        if next(replaced) then world.players[1]:sendEvent('Spidertron_LegPipesReplaced', replaced) end
    end
    for i, p in pairs(data.parts) do
        local obj = parts[i]
        if (not replaced or not replaced[i]) and obj and obj:isValid() and obj.count > 0 and (i ~= cargoIndex or not cargoDetached) then
            if p.hidden then
                if obj.enabled then obj.enabled = false end
            elseif i ~= ladderIndex or ladderPoseChanged(obj, p) then
                local scaleTolerance = i == ladderIndex and 0.0005 or 0.01
                if p.scale and math.abs((lastScale[i] or 1) - p.scale) > scaleTolerance * p.scale then
                    obj:setScale(p.scale)
                    lastScale[i] = p.scale
                end
                obj:teleport(obj.cell, p.pos, p.rot)
                if i == ladderIndex then lastLadderPose = p end
            end
        end
    end
end

return {
    engineHandlers = {
        onUpdate = applyPose,
        onSave = function()
            local stray = {}
            for _, o in pairs(bolts) do stray[#stray + 1] = o end
            for _, f in ipairs(fading) do stray[#stray + 1] = f.obj end
            -- lastScale/lastLadderPose are render-dedup caches only; they are intentionally not
            -- saved, so every part's scale is re-applied on the first pose after load (see onLoad).
            return { recordIds = recordIds, parts = parts, bolts = stray,
                cargoDetached = cargoDetached, cabinContents = CabinContents.save(),
                podContents = PodContents.save(), podDoorMarker = podDoorMarker,
                remoteId = remoteId, remoteGranted = remoteGranted, lights = lights, lightRecords = lightRecords, drill = drill, drillRecord = drillRecord }
        end,
        onLoad = function(saved)
            CabinContents.load(saved and saved.cabinContents)
            PodContents.load(saved and saved.podContents)
            podDoorMarker = saved and saved.podDoorMarker
            reportPodParts = podDoorMarker ~= nil
            if not saved then return end
            recordIds = saved.recordIds
            replaceLegPipes = recordIds and recordIds.signature ~= modelSignature()
            parts = saved.parts
            drill, drillRecord = saved.drill, saved.drillRecord
            lights = saved.lights or {}
            lightRecords = saved.lightRecords or {}
            if lightRecords[1] then lightRecords = {} end -- replace older invisible light records
            cargoDetached = saved.cargoDetached == true
            if not cargoDetached then removeDrill() end
            remoteId = saved.remoteId
            remoteGranted = saved.remoteGranted == true
            -- Forget the scale cache so the next pose re-applies every part's scale, whatever
            -- scale the engine restored the objects at (otherwise reused objects can keep a
            -- stale/reset scale and the rig geometry fights the rider carry -> violent shaking).
            lastScale = {}
            lastLadderPose = nil
            -- bolts in flight when saved: the flight state isn't saved, so remove them
            for _, o in ipairs(saved.bolts or {}) do
                if o:isValid() and o.count > 0 then o:remove() end
            end
        end,
    },
    eventHandlers = {
        Spidertron_Mine = function(data)
            if not cargoDetached then return end
            local node = data.node
            local player = world.players[1]
            local body = parts and parts[1]
            if not player or not body or not body:isValid() or not node or not node:isValid()
                or node.type ~= types.Container or not node.enabled
                or not body.cell or not body.cell:isInSameSpace(node) then return end
            local oreId, simplyMining, difficulty = miningOre(node.recordId)
            if not oreId or types.Lockable.isLocked(node) or types.Lockable.getTrapSpell(node) then return end
            if not drill or not drill:isValid() then return end
            local delta = node.position - drill.position
            local r = (C.MINING.radius or 230) + 60
            if delta.x^2 + delta.y^2 > r^2 or delta.z > 200 or delta.z < -C.MINING.reach - 100 then return end
            -- Already drilling this deposit? Let the sequence run rather than restarting it.
            if mining and mining.node and mining.node:isValid() and mining.node.id == node.id then return end
            local label = 'ore'
            local okRec, rec = pcall(function() return types.Ingredient.records[oreId] end)
            if okRec and rec and rec.name then label = rec.name end
            -- Simply Mining's skill-scaled drilling time (SM_mineOre): harder ores than your skill
            -- take longer, easier ones are quicker; real placed veins are faster like SM's vanilla.
            local skill = data.skill or 5
            local diff = difficulty or 1
            local duration = 3.75
            if diff > skill then duration = duration + (diff - skill) / 10
            else duration = math.max(1, duration - (skill - diff) / 100) end
            if node.contentFile then duration = duration * 0.66 end
            duration = duration * (C.MINING.durationMult or 1)
            mining = { node = node, oreId = oreId, simplyMining = simplyMining, difficulty = diff,
                skill = skill, usesMiningSkill = data.usesMiningSkill == true,
                elapsed = 0, nextHit = 0, duration = duration, label = label,
                startScale = node.scale }
            player:sendEvent('Spidertron_MiningProgress', { progress = 0, label = label })
        end,
        Spidertron_Spawn = spawn,
        Spidertron_CabinPlacement = function(obj)
            CabinContents.onPlacement(obj)
            if not cargoDetached then PodContents.onPlacement(obj) end
        end,
        Spidertron_FindCargo = function(data)
            local body = parts and parts[1]
            local pod = cargoDetached and body and body:isValid() and body.cell
                and findCargoPod(body, parts[cargoIndex], data.aim)
            data.player:sendEvent('Spidertron_CargoFound', pod or false)
        end,
        Spidertron_CargoCoupler = function(data)
            local pod = data.pod or (parts and parts[cargoIndex])
            if not parts or not pod or not pod:isValid() or not pod.cell then return end
            if parts[cargoIndex] ~= pod then
                parts[cargoIndex] = pod
                podDoorMarker = cargoDoor(pod)
                lastScale[cargoIndex] = nil
            end
            cargoDetached = data.detached == true
            if not cargoDetached then removeDrill() end
            pendingPose = nil
            PodContents.reset()
            reportPodParts = not cargoDetached
            if cargoDetached then
                movePodContents(pod, pod.position, pod.rotation, 0)
                movePodContents(pod, data.position, pod.rotation, 0)
                moveCargoDoor(pod.cell, data.position, pod.rotation)
                pod:teleport(pod.cell, data.position, pod.rotation)
                PodContents.reset()
                world.players[1]:sendEvent('Spidertron_PodContents', {})
            else
                movePodContents(pod, pod.position, pod.rotation, 0)
            end
        end,
        Spidertron_Pose = function(pose)
            -- poses replace each other, but one-off sounds/effects must not be lost
            for _, snd in ipairs(pose.sounds or {}) do pendingSounds[#pendingSounds + 1] = snd end
            for _, e in ipairs(pose.fx or {}) do pendingFx[#pendingFx + 1] = e end
            pendingPose = pose
        end,
        Spidertron_TeleportPlayer = function(data)
            data.player:teleport(data.player.cell, data.pos, { onGround = data.onGround == true })
        end,
        Spidertron_Remove = function()
            CabinContents.reset()
            PodContents.reset()
            podDoorMarker = nil
            removeParts(false)
        end,
        Spidertron_Collision = function(data) setPlayerCollision(data.enabled) end,
        Spidertron_GrantRemote = grantRemote,
        Spidertron_PowerTransaction = function(data)
            local player = world.players[1]
            if not player or not data then return end
            local inventory = types.Actor.inventory(player)
            local result = { kind = data.upgrade or 'fuel', ok = false }
            if data.upgrade then
                local upgrade = C.POWER.UPGRADES[data.upgrade]
                local cost = data.cost
                if upgrade and type(cost) == 'number' and cost > 0 and cost % 1 == 0
                    and inventory:countOf('gold_001') >= cost then
                    for _, stack in ipairs(inventory:getAll()) do
                        if stack.recordId == 'gold_001' then
                            local count = math.min(cost, stack.count)
                            stack:remove(count)
                            cost = cost - count
                            if cost == 0 then break end
                        end
                    end
                    result.ok = cost == 0
                end
            else
                local item = data.item
                if item and item:isValid() and item.count > 0 and item.parentContainer == player then
                    local units, fuelKind = fuelValue(item, true)
                    if units and units > 0 then
                        item:remove(1)
                        result.ok, result.units, result.fuelKind = true, units, fuelKind
                    end
                end
            end
            player:sendEvent('Spidertron_PowerResult', result)
        end,
    },
}
