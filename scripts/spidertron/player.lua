-- Spidertron player script: simulates the walker (gait, ground probing, leg IK)
-- and sends the resulting poses to the global script each frame.
--
-- Mounting: K near the spider, or activate its seat/body. You sit on the hanging deck.
-- Dismount with X to stand in front of the seat.
-- Riding: J raises the cabin, Y lowers it, P toggles the brake, and V selects the drive profile.
--   W/S (move forward/back) = walk, A/D (move left/right) = turn, Run (Shift) = faster,
--   C toggles camera-relative steering: the camera's forward is the walker's front, so it
--     crab-walks in whatever direction the camera faces (no body rotation); off = tank controls.
--   Jump (Space) = jump, hold E for sustained thruster lift.
-- U = rebuild in front of you.
-- On foot you command it with the equippable Spidertron Remote (a ring added to your inventory):
--   while it is worn, L = follow you / park, H = order it to the spot you're looking at (it
--   paths there and parks on arrival), I = fire a volley at what you're looking at, any range.
--   Without the Remote worn, those on-foot orders do nothing.
-- P = anchor: stands fully upright, then bores its legs into the ground (P again to stand up).
-- Weapons: Use (left mouse) while riding, or I (riding fires at the actor/spot you look at);
--   G toggles the auto-turret (fires at whatever attacks you, or armed hostiles nearby).
-- Following: it walks after you along the navmesh, keeping C.FOLLOW_DISTANCE away, backs
--   off if you walk under it, works its way round or jumps over things it gets stuck on,
--   and catches up (rebuilt behind you) if you get far away, e.g. after fast travel.
-- The rider is carried with an MWScript SetPos bridge (Spidertron.esp), the same
-- method Aetherian Airships uses, since Lua teleporting the player reloads the cell.

local self = require('openmw.self')
local nearby = require('openmw.nearby')
local util = require('openmw.util')
local core = require('openmw.core')
local input = require('openmw.input')
local ui = require('openmw.ui')
local I = require('openmw.interfaces')
local storage = require('openmw.storage')
local async = require('openmw.async')
local C = require('scripts.spidertron.config')
local miningOre = require('scripts.spidertron.mining_nodes')
local hud = require('scripts.spidertron.hud')

-- Settings page (Options > Scripts > Spidertron): live-tunes the config values below.
-- Each setting writes straight into C, so changes take effect immediately while driving.
do
    local GROUPS = {
        { key = 'SettingsPlayerSpidertronDriving', order = 1, name = 'Driving', settings = {
            { k = 'DRIVE_SPEED', name = 'Drive speed', min = 50, max = 1200, int = true },
            { k = 'DRIVE_BOOST', name = 'Run multiplier (Shift)', min = 1, max = 5 },
            { k = 'REVERSE_FACTOR', name = 'Reverse speed (fraction)', min = 0.1, max = 1 },
            { k = 'TURN_SPEED', name = 'Turn speed (deg/s)', min = 10, max = 200, int = true },
            { k = 'DRIVE_ACCEL', name = 'Acceleration', min = 100, max = 2000, int = true },
            { k = 'JUMP_SPEED', name = 'Jump strength', min = 200, max = 1500, int = true },
        } },
        { key = 'SettingsPlayerSpidertronClimb', order = 2, name = 'Climbing & terrain', settings = {
            { k = 'MAX_CLIMB_SLOPE', name = 'Max climbable slope (deg)', min = 15, max = 80, int = true },
            { k = 'CLIMB_SPEED', name = 'Climb pace on steep slopes', min = 40, max = 400, int = true },
            { k = 'CLIMB_HEIGHT', name = 'Max wall / step height', min = 50, max = 600, int = true },
            { k = 'MAX_TILT', name = 'Max body tilt (deg)', min = 0, max = 45, int = true },
            { k = 'FOOTING_LEVEL_FREE', name = 'Free step height (climbing reach)', min = 100, max = 800, int = true },
        } },
        { key = 'SettingsPlayerSpidertronOther', order = 3, name = 'Follow & camera', settings = {
            { k = 'FOLLOW_DISTANCE', name = 'Follow distance', min = 300, max = 3000, int = true },
            { k = 'CAMERA_DISTANCE', name = 'Camera distance', min = 250, max = 1800, int = true },
            { k = 'HUD_SCALE', name = 'Cockpit HUD size', min = 0.6, max = 2 },
        } },
        { key = 'SettingsPlayerSpidertronWeapons', order = 4, name = 'Weapons', settings = {
            -- `sub` nests the value under C.WEAPON rather than C directly.
            { k = 'SPEED', sub = 'WEAPON', name = 'Missile speed', min = 400, max = 3000, int = true },
        } },
        -- Every power knob lives here (nested under C.POWER). `bool` -> checkbox, `text` -> text
        -- field (the recharge key), otherwise a number slider.
        { key = 'SettingsPlayerSpidertronPower', order = 5, name = 'Power', settings = {
            { k = 'ENABLED', sub = 'POWER', name = 'Power system enabled', bool = true },
            { k = 'CAPACITY', sub = 'POWER', name = 'Battery capacity', min = 200, max = 5000, int = true },
            { k = 'START_FULL', sub = 'POWER', name = 'Start with a full battery', bool = true },
            { k = 'PASSIVE_REGEN', sub = 'POWER', name = 'Passive generation (/s)', min = 0, max = 60, int = true },
            { k = 'LOW_FRACTION', sub = 'POWER', name = 'Limp-mode threshold (fraction)', min = 0, max = 0.5 },
            { k = 'LOW_SPEED_FACTOR', sub = 'POWER', name = 'Limp-mode top speed (fraction)', min = 0.02, max = 1 },
            { k = 'DRAIN_MOVE', sub = 'POWER', name = 'Drive drain (per unit travelled)', min = 0, max = 0.2 },
            { k = 'DRAIN_JUMP', sub = 'POWER', name = 'Jump drain (each)', min = 0, max = 400, int = true },
            { k = 'DRAIN_THRUSTER', sub = 'POWER', name = 'Thruster drain (/s)', min = 0, max = 400, int = true },
            { k = 'DRAIN_ROCKET', sub = 'POWER', name = 'Missile drain (each)', min = 0, max = 300, int = true },
            { k = 'MAGICKA_RATE', sub = 'POWER', name = 'Magicka recharge (/s)', min = 10, max = 400, int = true },
            { k = 'MAGICKA_COST', sub = 'POWER', name = 'Magicka per power unit', min = 0.1, max = 5 },
            { k = 'SOULGEM_FACTOR', sub = 'POWER', name = 'Soul gem power factor', min = 0, max = 20 },
            { k = 'SOULGEM_DEFAULT', sub = 'POWER', name = 'Assumed soul value', min = 10, max = 600, int = true },
            { k = 'RECHARGE_KEY', sub = 'POWER', name = 'Recharge key', text = true },
        } },
    }

    -- Reads / writes a (possibly nested) config value a setting points at.
    local function cfgGet(s) return s.sub and C[s.sub][s.k] or C[s.k] end
    local function cfgSet(s, v) if s.sub then C[s.sub][s.k] = v else C[s.k] = v end end

    I.Settings.registerPage {
        key = 'Spidertron', l10n = 'Spidertron',
        name = 'Spidertron', description = 'Tune the walker: driving, climbing, camera, weapons and power.',
    }

    local sections = {}
    for _, g in ipairs(GROUPS) do
        local list = {}
        for _, s in ipairs(g.settings) do
            local item = { key = s.k, name = s.name, default = cfgGet(s) }
            if s.bool then
                item.renderer = 'checkbox'
            elseif s.text then
                item.renderer = 'textLine'
            else
                item.renderer = 'number'
                item.argument = { min = s.min, max = s.max, integer = s.int or false }
            end
            list[#list + 1] = item
        end
        I.Settings.registerGroup {
            key = g.key, page = 'Spidertron', l10n = 'Spidertron',
            name = g.name, order = g.order, permanentStorage = true, settings = list,
        }
        sections[#sections + 1] = { section = storage.playerSection(g.key), list = g.settings }
    end

    local function applySettings()
        for _, grp in ipairs(sections) do
            for _, s in ipairs(grp.list) do
                local v = grp.section:get(s.k)
                if v ~= nil then cfgSet(s, v) end
            end
        end
    end
    for _, grp in ipairs(sections) do
        grp.section:subscribe(async:callback(applySettings))
    end
    applySettings()
end

local v3 = util.vector3
local UP = v3(0, 0, 1)
local PROBE_TYPES = nearby.COLLISION_TYPE.World + nearby.COLLISION_TYPE.HeightMap + nearby.COLLISION_TYPE.Door

local LEGS = #C.LEG_ANGLES
local BODY = 1
local function upperIndex(i) return 1 + (i - 1) * 2 + 1 end
local function lowerIndex(i) return 1 + (i - 1) * 2 + 2 end
local function footIndex(i) return 1 + LEGS * 2 + i end
local function cabinIndex(i) return 1 + LEGS * 3 + i end
local CARGO = cabinIndex(C.CARGO_SLOT)
local function hipJointIndex(i) return 1 + LEGS * 3 + #C.CABIN + i end
local function kneeJointIndex(i) return 1 + LEGS * 3 + #C.CABIN + LEGS + i end
local function thrusterIndex(i) return kneeJointIndex(LEGS) + i end
local function seatIndex()
    for i, item in ipairs(C.CABIN) do
        if item.kind == 'seat' then return 1 + LEGS * 3 + i end
    end
    return 1
end

---------------------------------------------------------------------------
-- Sound: queued here and sent with the pose; the global script plays them on the
-- parts (local scripts may only play sounds on their own object).
---------------------------------------------------------------------------

local SND = C.SOUND
local soundQueue = {}
-- One-shot sound on part `part` (index). name is a key of C.SOUND (a file or a list).
local function sound(part, name, volume, pitch)
    if not (SND and SND.enabled) then return end
    local file = SND[name]
    if type(file) == 'table' then file = file[math.random(#file)] end
    if not file then return end
    soundQueue[#soundQueue + 1] = {
        part = part, file = file,
        volume = (volume or 1) * (SND[name .. 'Volume'] or 1) * (SND.volume or 1),
        pitch = pitch or 1,
    }
end
local function takeSounds()
    if #soundQueue == 0 then return nil end
    local q = soundQueue
    soundQueue = {}
    return q
end
local animation = require('openmw.animation')
local camera = require('openmw.camera')
local async = require('openmw.async')
local types = require('openmw.types')

local S = {
    parts = nil,
    partIds = {},
    metrics = nil, -- measured mesh data
    mode = 'parked', -- parked | mounting | ride | dismounting | follow
    crouch = true, -- body lowered to C.CROUCH_HEIGHT
    seq = nil, -- { phase, t, from, to } during mounting / dismounting
    driveSpeed = 0,
    waitFrames = 0,
    spawnRequested = false,
}

local function rigPartIndex(obj)
    if not obj then return nil end
    if S.contentsIds and S.contentsIds[obj.id] then return cabinIndex(C.CABIN_DECK_SLOT) end
    if S.podContentsIds and S.podContentsIds[obj.id] then return CARGO end
    return S.partIds[obj.id]
end

---------------------------------------------------------------------------
-- Math helpers
---------------------------------------------------------------------------

local function flat(v) return v3(v.x, v.y, 0) end
local function lerp(a, b, t) return a + (b - a) * t end
local function clamp(x, lo, hi) return math.max(lo, math.min(hi, x)) end

local function smooth01(x)
    x = clamp(x, 0, 1)
    return x * x * (3 - 2 * x)
end


-- Rotation taking unit vector `from` onto unit vector `to`. The sign convention
-- of util.transform.rotate is checked numerically rather than assumed.
local function alignTransform(from, to)
    local axis = from:cross(to)
    local s = axis:length()
    local c = from:dot(to)
    if s < 1e-6 then
        if c > 0 then return util.transform.identity end
        local perp = math.abs(from.x) < 0.9 and v3(1, 0, 0) or v3(0, 1, 0)
        return util.transform.rotate(math.pi, from:cross(perp):normalize())
    end
    axis = axis / s
    local ang = math.atan2(s, c)
    local r = util.transform.rotate(ang, axis)
    if ((r * from) - to):length() > 1e-3 then r = util.transform.rotate(-ang, axis) end
    return r
end

-- Yaw transform such that local +Y faces horizontal unit direction `fwd`.
local function yawTransform(fwd)
    return alignTransform(v3(0, 1, 0), v3(fwd.x, fwd.y, 0):normalize())
end

local function headingVectors(h)
    local f = v3(math.sin(h), math.cos(h), 0)
    local r = v3(math.cos(h), -math.sin(h), 0)
    return f, r
end

local function angleDiff(a, b)
    local d = (a - b) % (2 * math.pi)
    if d > math.pi then d = d - 2 * math.pi end
    return d
end

---------------------------------------------------------------------------
-- Ground probing: first World/HeightMap/Door surface below a point, skipping
-- the spider's own parts so legs land on terrain or the top of whatever is there.
---------------------------------------------------------------------------

-- Our own parts are skipped. Collision meshes are hit from both sides, so a ray running
-- lengthwise inside a pole keeps hitting it; a repeat hit on the same part jumps below
-- its bounding box. If the ray finds nothing after passing through parts, the last part
-- was resting on the ground (a planted foot pad sits right on it, so restarting below
-- its underside starts under the terrain), and that hit height is the ground.
-- Long rays can miss terrain, so the range is cast in short windows; the part-skipping
-- state carries across windows. Only a foot pad counts as "resting on the ground" when
-- nothing else is found (a ray through the roof or a post must never report those).
local WINDOW = 400
local function isFoot(idx) return idx and idx > 1 + LEGS * 2 and idx <= 1 + LEGS * 3 end
local function groundAt(xy, topZ, bottomZ, requireSurface)
    local fromZ = topZ
    local lastPart, lastFootZ = nil, nil
    for _ = 1, 40 do
        if fromZ <= bottomZ then break end
        local toZ = math.max(bottomZ, fromZ - WINDOW)
        local res = nearby.castRay(v3(xy.x, xy.y, fromZ), v3(xy.x, xy.y, toZ), { collisionType = PROBE_TYPES })
        if not res.hit then
            fromZ = toZ + 0.5 -- slight overlap between windows
            if toZ <= bottomZ then break end
        else
            local obj = res.hitObject
            local idx = rigPartIndex(obj)
            if not idx then return res.hitPos.z end
            local nextZ = res.hitPos.z - 0.5
            if not requireSurface and isFoot(idx) then
                -- the foot stands on the ground: its underside is the ground height
                local ok, box = pcall(function() return obj:getBoundingBox() end)
                lastFootZ = (ok and box) and (box.center.z - box.halfSize.z) or res.hitPos.z
            end
            if lastPart == obj.id then
                local ok, box = pcall(function() return obj:getBoundingBox() end)
                if ok and box then nextZ = math.min(nextZ, box.center.z - box.halfSize.z - 0.5) end
            end
            lastPart = obj.id
            fromZ = nextZ
        end
    end
    return lastFootZ
end

-- Exterior terrain height, the last resort when no ray finds anything.
local function terrainAt(xy)
    if not (core.land and core.land.getHeightAt) or not self.cell or not self.cell.isExterior then return nil end
    local ok, z = pcall(core.land.getHeightAt, v3(xy.x, xy.y, 0), self.cell)
    if ok and type(z) == 'number' then return z end
    return nil
end

---------------------------------------------------------------------------
-- Mesh measurement (objects spawn at identity rotation, scale 1)
---------------------------------------------------------------------------

local function measure(obj)
    local ok, box = pcall(function() return obj:getBoundingBox() end)
    if not ok or not box then return nil end
    local h = box.halfSize
    if h.x <= 0.01 and h.y <= 0.01 and h.z <= 0.01 then return nil end
    return { center = box.center - obj.position, half = h }
end

-- For a segment mesh: its long axis, and the local points at each end of it.
local function segmentMetrics(m)
    local h, c = m.half, m.center
    local axis, len
    if h.z >= h.x and h.z >= h.y then
        axis, len = v3(0, 0, 1), h.z
    elseif h.x >= h.y then
        axis, len = v3(1, 0, 0), h.x
    else
        axis, len = v3(0, 1, 0), h.y
    end
    -- The pole runs along the mesh's own origin axis (a flange or bracket on one side
    -- would otherwise shift the bounding-box centre off the joint line).
    -- If the geometry sits well away from the origin (a pillar modelled off-centre), use
    -- the bounding-box centre instead.
    local perp = c - axis * c:dot(axis)
    local perpHalf = math.max(h.x * (1 - axis.x), h.y * (1 - axis.y), h.z * (1 - axis.z))
    if perp:length() > perpHalf then
        return { axis = axis, length = len * 2, startLocal = c - axis * len }
    end
    return { axis = axis, length = len * 2, startLocal = axis * (c:dot(axis) - len) }
end

local function tryMeasure()
    local body = measure(S.parts[BODY])
    local seg = measure(S.parts[upperIndex(1)])
    local foot = measure(S.parts[footIndex(1)])
    if not (body and seg and foot) then return false end
    local joint = measure(S.parts[hipJointIndex(1)])
    if not joint then return false end
    local cabin = {}
    local cabinThickness, cabinRoofHeight, launcherBottom
    for i, item in ipairs(C.CABIN) do
        if item.kind == 'post' and item.model then
            local mm = measure(S.parts[cabinIndex(i)])
            if not mm then return false end
            cabin[i] = { seg = segmentMetrics(mm) }
        elseif item.kind ~= 'post' and item.kind ~= 'ladder' and item.kind ~= 'cargo' then
            local mm = measure(S.parts[cabinIndex(i)])
            if not mm then return false end
            local scale = item.scale or 1
            if item.fitWidth then scale = item.fitWidth / (2 * math.max(mm.half.x, mm.half.y)) end
            cabin[i] = { center = mm.center * scale, bottom = (mm.center.z - mm.half.z) * scale, scale = scale }
            if item.kind == 'launcher' then launcherBottom = (mm.center.z - mm.half.z) * scale end
            if item.deck then cabinThickness = 2 * mm.half.z * scale end
            if item.roof then cabinRoofHeight = item.pos[3] + 2 * mm.half.z * scale end
            print(('[Spidertron] cabin %d (%s) half=%s scale=%.3f'):format(i, item.kind, tostring(mm.half), scale))
        end
    end
    local bodyScale = C.BODY_DIAMETER / (2 * math.max(body.half.x, body.half.y))
    local footScale = C.FOOT_SIZE / (2 * math.max(foot.half.x, foot.half.y, foot.half.z))
    S.metrics = {
        bodyScale = bodyScale,
        bodyCenter = body.center * bodyScale, -- mesh centre relative to its origin, scaled
        bodyTop = body.half.z * bodyScale, -- rig.pos is the centre of the body's bounding box
        bodyBottom = -body.half.z * bodyScale,
        segment = segmentMetrics(seg),
        footScale = footScale,
        footCenter = foot.center * footScale,
        footBottom = (foot.center.z - foot.half.z) * footScale,
        footHeight = 2 * foot.half.z * footScale,
        jointScale = C.JOINT_SIZE / (2 * math.max(joint.half.x, joint.half.y, joint.half.z)),
        jointCenter = joint.center,
        jointFlatAxis = (joint.half.z <= joint.half.x and joint.half.z <= joint.half.y) and v3(0, 0, 1)
            or (joint.half.x <= joint.half.y and v3(1, 0, 0) or v3(0, 1, 0)),
        cabin = cabin,
        cabinThickness = cabinThickness,
        cabinRoofHeight = cabinRoofHeight,
        launcherBottom = launcherBottom,
    }
    print(('[Spidertron] measured body half=%s scale=%.3f | segment half=%s len=%.1f | foot half=%s scale=%.3f')
        :format(tostring(body.half), bodyScale, tostring(seg.half), S.metrics.segment.length, tostring(foot.half),
            footScale))
    return true
end

---------------------------------------------------------------------------
-- Rig state
---------------------------------------------------------------------------

local rig = nil

local function cabinFloorOffset()
    return lerp(S.metrics.bodyBottom - C.CABIN_DROP, S.metrics.bodyTop + C.CABIN_RISE,
        smooth01(S.cabinLift or 0))
end

local function cabinBottomOffset()
    return cabinFloorOffset() - S.metrics.cabinThickness
end

local function loadBottomOffset()
    local bottom = cabinBottomOffset()
    if not S.cargoDetached then bottom = bottom - C.CARGO_GAP - C.CARGO_HEIGHT end
    return bottom
end

local function cargoGroundAt(center, fwd, right, top, bottom)
    local ground = groundAt(center, top, bottom, true)
    if S.cargoDetached then return ground end
    -- The pod is wider than the gap between the legs. Check the terrain under its corners.
    for _, x in ipairs({ -147, 147 }) do
        for _, y in ipairs({ -147, 147 }) do
            local z = groundAt(center + right * x + fwd * y, top, bottom, true)
            if z then ground = ground and math.max(ground, z) or z end
        end
    end
    return ground
end


-- Power core (battery, drains, recharge). init() starts it full for a new game; onLoad restores
-- a saved charge over the top.
local power = require('scripts.spidertron.power')
local menu = require('scripts.spidertron.menu')
local weapons = require('scripts.spidertron.weapons')
power.init()
menu.init {
    gold = function() return types.Actor.inventory(self):countOf('gold_001') end,
    getSpeedLimit = function() return S.speedLimit or 1 end,
    setSpeedLimit = function(value) S.speedLimit = clamp(value, C.SPEED_LIMIT_MIN, 1) end,
    turretOn = function() return weapons.auto end,
    toggleTurret = function() weapons.toggleAuto() end,
}

-- Weapons (guided magic bolts above the chassis)
weapons.init({
    isPart = function(o) return rigPartIndex(o) ~= nil end,
    muzzle = function()
        if not rig or not S.metrics then return nil end
        local m = S.metrics
        local launcher = C.CABIN[C.LAUNCHER_SLOT]
        local lip = m.cabinRoofHeight - m.launcherBottom + C.WEAPON.SHAFT_LIP_Z * launcher.scale
        local tail = C.WEAPON.BOLT_TAIL_LENGTH * C.WEAPON.BOLT_SCALE * C.WEAPON.LAUNCH_MODEL_SCALE
        return rig.pos + UP * (cabinFloorOffset() + lip + tail - 0.5)
    end,
    bodyPos = function() return rig and rig.pos end,
})
-- remember who attacks the player: the turret fires at them
local okCombat, errCombat = pcall(function() I.Combat.addOnHitHandler(function(attack) weapons.onPlayerHit(attack) end) end)
if not okCombat then print('[Spidertron] no combat interface, turret only targets armed hostiles: ' .. tostring(errCombat)) end

local function legRest(i, pos, fwd, right)
    local a = math.rad(C.LEG_ANGLES[i])
    local dir = right * math.sin(a) + fwd * math.cos(a)
    local tilt = rig and rig.tiltRot or util.transform.identity
    return pos + dir * C.FOOT_RADIUS, pos + tilt * (dir * C.HIP_RADIUS + UP * C.HIP_Z)
end

local function initRig(bodyPos, heading)
    rig = {
        pos = bodyPos,
        vz = 0,
        vel = v3(0, 0, 0),
        heading = heading,
        legs = {},
        tiltN = UP, -- platform normal (follows the feet, plus lean)
        tiltRot = util.transform.identity,
        lean = 0, -- 0..1: leaning forward to reach across water or gaps
    }
    local fwd, right = headingVectors(heading)
    for i = 1, LEGS do
        local rest = legRest(i, bodyPos, fwd, right)
        local gz = groundAt(rest, bodyPos.z + C.PROBE_UP, bodyPos.z - C.PROBE_DOWN) or (bodyPos.z - C.BODY_HEIGHT)
        local foot = v3(rest.x, rest.y, gz)
        rig.legs[i] = { foot = foot, vis = foot, yaw = heading, stepping = false, t = 0, rest = 0, adjust = v3(0, 0, 0) }
    end
end

local function startStep(leg, target, speed, duration, minLift)
    leg.stepping = true
    leg.t = 0
    leg.from = leg.foot
    leg.to = target
    leg.duration = duration or C.STEP_TIME_SLOW
    -- Raise the arc until it clears whatever lies between the two footholds.
    local lift = minLift or C.STEP_LIFT
    local top = math.max(leg.from.z, target.z) + 400
    for k = 1, C.STEP_SAMPLES - 1 do
        local t = k / C.STEP_SAMPLES
        local p = lerp(leg.from, target, t)
        local gz = groundAt(p, top, p.z - 300)
        if gz then lift = math.max(lift, gz - p.z + C.STEP_CLEARANCE) end
    end
    leg.lift = lift
end

---------------------------------------------------------------------------
-- Footing search (Factorio-spidertron style): a stepping leg doesn't just land at a
-- fixed spot. Candidates around (and ahead of) the ideal spot are scored and the
-- cheapest wins: dry, within reach, level with the other feet, not on an edge, with
-- the leg's path clear of walls (so it threads narrow gaps), and not crowding the
-- other feet. Water or out-of-reach footing makes the platform lean forward.
---------------------------------------------------------------------------

local function waterLevel()
    local c = self.cell
    if not c then return nil end
    local ok, has = pcall(function() return c.hasWater end)
    if not (ok and has) then return nil end
    local ok2, wl = pcall(function() return c.waterLevel end)
    if ok2 and type(wl) == 'number' then return wl end
    return nil
end

local function isWet(z) return S.water ~= nil and z < S.water - C.WATER_DEPTH_OK end

-- True if something solid (not our own parts) lies between a and b.
local function rayBlocked(a, b)
    local from = a
    for _ = 1, 8 do
        local d = b - from
        local len = d:length()
        if len < 0.1 then return false end
        local res = nearby.castRay(from, b, { collisionType = PROBE_TYPES })
        if not res.hit then return false end
        if not rigPartIndex(res.hitObject) then return true end
        from = res.hitPos + d / len * 2
    end
    return false
end

-- Penalty for footholds on a ledge, a wall top, or steep ground.
local function edgeCost(q)
    local r = 25
    local worst = 0
    for _, o in ipairs({ v3(r, 0, 0), v3(-r, 0, 0), v3(0, r, 0), v3(0, -r, 0) }) do
        local gz = groundAt(q + o, q.z + 60, q.z - 120)
        local diff = gz and math.abs(gz - q.z) or 120
        if diff > worst then worst = diff end
    end
    return math.max(0, worst - C.FOOTING_EDGE_FREE) * C.FOOTING_EDGE_COST
end

local kneeFor -- defined with pose building

local RINGS = { 0, 45, 95, 150, 215, 290 }

-- Returns the best foothold near `ideal` for leg i whose hip will be at `hip`,
-- plus info { wet, reaching, idealWet }; nil when there's no ground anywhere in reach.
local function chooseFooting(i, ideal, hip, travel, probeTop, probeBottom)
    local refZ = 0
    for j = 1, LEGS do refZ = refZ + rig.legs[j].foot.z end
    refZ = refZ / LEGS
    local baseReach = (C.UPPER_LEN + C.LOWER_LEN) * C.MAX_REACH_FACTOR
    local maxReach = baseReach + C.LEAN_REACH
    local outward = flat(hip - rig.pos)
    outward = outward:length() > 1e-3 and outward:normalize() or v3(1, 0, 0)

    local cands = {}
    for ri, r in ipairs(RINGS) do
        if r == 0 then
            cands[#cands + 1] = { p = ideal, c0 = 0, ideal = true }
        else
            for k = 0, 7 do
                local a = (k + (ri % 2) * 0.5) / 8 * 2 * math.pi
                local off = v3(math.cos(a), math.sin(a), 0) * r
                local c0 = r * C.FOOTING_DISTANCE_COST
                if travel and off:dot(travel) < 0 then c0 = c0 * 1.3 end -- behind is worse
                cands[#cands + 1] = { p = ideal + off, c0 = c0 }
            end
        end
    end
    if travel then
        -- Long reach ahead, for stepping across water and gaps.
        local perp = v3(travel.y, -travel.x, 0)
        for d = 120, C.LEAN_REACH + 260, 70 do
            for _, side in ipairs({ 0, -80, 80 }) do
                cands[#cands + 1] = {
                    p = ideal + travel * d + perp * side,
                    c0 = (d * 0.7 + math.abs(side)) * C.FOOTING_DISTANCE_COST,
                }
            end
        end
    end
    table.sort(cands, function(a, b) return a.c0 < b.c0 end)

    local best, bestCost, bestInfo, idealWet = nil, math.huge, nil, false
    for _, cd in ipairs(cands) do
        if cd.c0 >= bestCost then break end -- the remaining ones can only cost more
        local gz = groundAt(cd.p, probeTop, probeBottom)
        if gz then
            local q = v3(cd.p.x, cd.p.y, gz)
            local wet = isWet(gz)
            if cd.ideal then idealWet = wet end
            local dist = (q - hip):length()
            if dist <= maxReach then
                local cost = cd.c0
                if dist > baseReach then cost = cost + (dist - baseReach) * C.FOOTING_REACH_COST end
                cost = cost + math.max(0, math.abs(gz - refZ) - C.FOOTING_LEVEL_FREE) * C.FOOTING_LEVEL_COST
                if wet then
                    -- Submerged: prefer the shallowest footing (and rocks that reach near the
                    -- surface); only drop to the deep sea floor when there's nothing higher.
                    cost = cost + C.FOOTING_WET_COST + (S.water - gz) * C.FOOTING_DEPTH_COST
                end
                for j = 1, LEGS do
                    if j ~= i then
                        local o = rig.legs[j]
                        local d = flat((o.stepping and o.to or o.foot) - q):length()
                        if d < C.FOOT_SPACING then cost = cost + (C.FOOT_SPACING - d) * 4 end
                    end
                end
                -- Expensive checks only for real contenders.
                if cost < bestCost then cost = cost + edgeCost(q) end
                if cost < bestCost then
                    local knee = kneeFor(hip, q, outward)
                    if rayBlocked(hip, knee) or rayBlocked(knee, q + UP * 25) then
                        cost = cost + C.FOOTING_BLOCKED_COST
                    end
                end
                if cost < bestCost then
                    best, bestCost = q, cost
                    bestInfo = { wet = wet, reaching = dist > baseReach }
                end
            end
        elseif cd.ideal then
            idealWet = true -- nothing under the ideal spot: treat like water (a drop)
        end
    end
    if bestInfo then bestInfo.idealWet = idealWet end
    return best, bestInfo
end

local function groupBusy(group)
    for i = 1, LEGS do
        local leg = rig.legs[i]
        if C.LEG_GROUPS[i] == group and leg.stepping and leg.t < C.STEP_OVERLAP then return true end
    end
    return false
end

---------------------------------------------------------------------------
-- Pose building
---------------------------------------------------------------------------

-- Pole from a to b with a fixed roll: the mesh is first turned so its local +Y faces
-- `facing` (horizontal), then tilted within that vertical plane. Without this the
-- roll about the pole's own axis is arbitrary and the square poles visibly spin.
local function segmentPose(a, b, facing, seg)
    seg = seg or S.metrics.segment
    local d = b - a
    local len = d:length()
    if len < 1 then len = 1; d = UP end
    d = d / len
    local toUp = alignTransform(seg.axis, UP) -- mesh long axis -> world up
    local yaw = yawTransform(facing)
    local tilt = alignTransform(UP, d)
    local rot = tilt * yaw * toUp
    local scale = len / seg.length
    return { pos = a - rot * (seg.startLocal * scale), rot = rot, scale = scale }
end

kneeFor = function(hip, foot, outward)
    local d = foot - hip
    local dist = d:length()
    local L1, L2 = C.UPPER_LEN, C.LOWER_LEN
    if dist >= L1 + L2 - 0.5 or dist < 1 then
        -- Over-stretched: the leg is only loosely attached, so it just goes straight.
        return hip + d * (L1 / (L1 + L2))
    end
    local dir = d / dist
    local a = (L1 * L1 - L2 * L2 + dist * dist) / (2 * dist)
    local h = math.sqrt(math.max(0, L1 * L1 - a * a))
    local bend = UP + outward * 0.35
    bend = bend - dir * bend:dot(dir)
    if bend:length() < 1e-3 then bend = outward end
    return hip + dir * a + bend:normalize() * h
end

-- Chassis-local point (x right, y forward, z up from the chassis top) to world space.
local function deckPoint(local3, fwd, right)
    return rig.pos + rig.tiltRot * (right * local3[1] + fwd * local3[2] + UP * (S.metrics.bodyTop + local3[3]))
end

-- Same, but `stable` points ignore the body's tilt (used by the suspended cabin, which stays
-- level while the base pitches and rolls): the offset yaws with the heading but z is world-up.
local function cabinPoint(local3, fwd, right, stable)
    if not stable then return deckPoint(local3, fwd, right) end
    return rig.pos + right * local3[1] + fwd * local3[2] + UP * (cabinFloorOffset() + local3[3])
end

local function seatPosition(fwd, right)
    for _, item in ipairs(C.CABIN) do
        if item.kind == 'seat' then
            local o = C.SEAT_OFFSET
            return cabinPoint({ item.pos[1] + o[1], item.pos[2] + o[2] + (C.SEAT_FORWARD or 0),
                item.pos[3] + o[3] + (C.SEAT_HEIGHT or 0) }, fwd, right, item.stable)
        end
    end
    return cabinPoint({ 0, 0, 0 }, fwd, right, true)
end

local function usesCargoLadder()
    return not S.cargoDetached or S.parkedLadderZ ~= nil
        or (S.cargoOrder and S.cargoOrder.phase == 'parking')
end

local function cargoLadderTop(fwd, right)
    return cabinPoint(C.CABIN[C.CARGO_LADDER_SLOT].pos, fwd, right, true)
end

local function cargoLadderPose(dt, fwd, right, levelRot)
    local deploy = S.cabinSteps or 0
    if not usesCargoLadder() or deploy == 0 then
        S.ladderMount = nil
        return { hidden = true }
    end

    local top = cargoLadderTop(fwd, right)
    local footXY = top + fwd * C.CARGO_LADDER_REACH
    local mount = S.ladderMount
    if not mount or flat(footXY - mount.foot):length() > 6 then
        local exit = footXY + fwd * 48
        local function surface(point)
            return groundAt(point, top.z - 8, top.z - 500, true) or terrainAt(point)
        end
        local ground = surface(footXY)
        local exitZ = surface(exit)
        local footZ = ground or exitZ or S.cargoGround or (top.z - C.CARGO_LADDER_LENGTH)
        mount = {
            foot = v3(footXY.x, footXY.y, footZ),
            exit = exitZ and v3(exit.x, exit.y, exitZ + 3) or nil,
            topZ = top.z,
        }
        S.ladderMount = mount
    elseif math.abs(top.z - mount.topZ) > 1.25 then
        -- Follow meaningful changes in cabin height without chasing suspension jitter.
        mount.topZ = lerp(mount.topZ, top.z, 1 - math.exp(-12 * dt))
    end

    top = v3(top.x, top.y, mount.topZ)
    local span = mount.foot - top
    local length = span:length()
    local rot = alignTransform(-UP, span / length) * levelRot
    return { pos = top, rot = rot, scale = length / C.CARGO_LADDER_LENGTH * lerp(0.15, 1, smooth01(deploy)) }
end

local function buildPose(dt, thrusting)
    local m = S.metrics
    local pose = {}
    local exhaust = thrusting and {} or nil
    local fwd, right = headingVectors(rig.heading)
    local bodyRot = rig.tiltRot * yawTransform(fwd)
    pose[BODY] = { pos = rig.pos - bodyRot * m.bodyCenter, rot = bodyRot, scale = m.bodyScale }
    for i = 1, LEGS do
        local leg = rig.legs[i]
        local _, hip = legRest(i, rig.pos, fwd, right)
        local outward = flat(hip - rig.pos):normalize()
        local foot = leg.vis or leg.foot
        local ankle = foot + UP * (m.footHeight * C.FOOT_ANKLE)
        local knee = kneeFor(hip, ankle, outward)
        pose[upperIndex(i)] = segmentPose(hip, knee, outward)
        pose[lowerIndex(i)] = segmentPose(knee, ankle, outward)
        -- Foot points outward along its leg, using the facing it landed with (no sliding).
        local footYaw = (leg.yaw or rig.heading) + math.rad(C.LEG_ANGLES[i] + C.FOOT_YAW)
        local footRot = yawTransform((headingVectors(footYaw)))
        pose[footIndex(i)] = {
            pos = foot - footRot * v3(m.footCenter.x, m.footCenter.y, m.footBottom),
            rot = footRot,
            scale = m.footScale,
        }
        -- Gears on the hip and knee, turned to the joint's hinge axis.
        local hinge = UP:cross(outward)
        local jointRot = alignTransform(m.jointFlatAxis, hinge)
        local jc = jointRot * (m.jointCenter * m.jointScale)
        pose[hipJointIndex(i)] = { pos = hip - jc, rot = jointRot, scale = m.jointScale }
        pose[kneeJointIndex(i)] = { pos = knee - jc, rot = jointRot, scale = m.jointScale }
        local nozzle = lerp(knee, ankle, 0.28) + outward * 28 - UP * 12
        pose[thrusterIndex(i)] = { pos = nozzle, rot = yawTransform(outward), scale = 1 }
        if exhaust then exhaust[i] = nozzle - UP * 38 end
    end
    local levelRot = yawTransform(fwd)
    local cabinFloor = rig.pos + UP * cabinFloorOffset()
    for i, item in ipairs(C.CABIN) do
        if item.kind == 'post' then
            local chassisPivot = rig.pos
                + rig.tiltRot * (right * (item.side * C.CABIN_LIFT_FRAME_X) + UP * m.bodyBottom)
            local deckPivot = cabinFloor + right * (item.side * C.CABIN_LIFT_DECK_X)
            pose[cabinIndex(i)] = segmentPose(chassisPivot, deckPivot, fwd, m.cabin[i].seg)
        elseif item.kind == 'launcher' then
            pose[cabinIndex(i)] = {
                pos = cabinFloor + UP * (m.cabinRoofHeight - m.launcherBottom),
                rot = levelRot, scale = item.scale,
            }
        elseif item.kind == 'cargo' then
            if not S.cargoDetached then
                -- The model's doorway faces local +Y. Mount it toward the walker's rear.
                pose[CARGO] = { pos = rig.pos + UP * loadBottomOffset(), rot = yawTransform(-fwd), scale = 1 }
            end
        elseif item.kind == 'ladder' then
            pose[cabinIndex(i)] = cargoLadderPose(dt, fwd, right, levelRot)
        elseif item.kind == 'steps' and usesCargoLadder() then
            pose[cabinIndex(i)] = { hidden = true }
        elseif item.kind == 'steps' then
            local angle = -math.rad(C.CABIN_STEP_FOLD) * smooth01(1 - (S.cabinSteps or 0))
            pose[cabinIndex(i)] = {
                pos = cabinPoint(item.pos, fwd, right, true),
                rot = levelRot * util.transform.rotateX(angle),
                scale = 1,
            }
        else
            local base = item.deck and (rig.pos + UP * cabinBottomOffset())
                or cabinPoint(item.pos, fwd, right, item.stable)
            local cm = m.cabin[i]
            local scale = item.fitWidth and cm.scale or (item.scale or 1)
            -- Saved rig measurements may include an older configured scale.
            local offset = v3(cm.center.x, cm.center.y, cm.bottom) * (scale / cm.scale)
            local rot = (item.stable and levelRot or bodyRot) * util.transform.rotateZ(math.rad(item.yaw or 0))
            pose[cabinIndex(i)] = {
                pos = base - rot * offset,
                rot = rot,
                scale = scale,
            }
        end
    end
    -- While the cargo pod is off, the mining drill is deployed: measure the ground straight below
    -- the cabin so the global script can telescope the drill down to it instead of leaving it
    -- hanging in midair. drillGround is the drop (in units) from the cabin floor to the ground.
    local drillGround
    if S.cargoDetached then
        local gz = groundAt(cabinFloor, cabinFloor.z + 60, cabinFloor.z - 1200, true) or terrainAt(cabinFloor)
        if gz then drillGround = cabinFloor.z - gz end
    end
    return pose, exhaust, { origin = cabinFloor, rotation = levelRot, height = m.cabinRoofHeight,
        lightsOff = S.lightsOff, drillGround = drillGround }
end

---------------------------------------------------------------------------
-- Simulation
---------------------------------------------------------------------------

local function playerHeading()
    local f = self.rotation * v3(0, 1, 0)
    return math.atan2(f.x, f.y)
end


---------------------------------------------------------------------------
-- Follow autopilot: keeps C.FOLLOW_DISTANCE from the player, steering along a
-- navmesh path (nearby.findPath) so it goes round buildings instead of into them.
-- Produces the same throttle/turn/run inputs as the keys do while riding, so
-- walking, turning, wall climbing and jumping all behave exactly as when driven.
---------------------------------------------------------------------------

local function feetCentre()
    local sum = v3(0, 0, 0)
    for i = 1, LEGS do sum = sum + rig.legs[i].foot end
    return sum / LEGS
end

-- Next point to steer for: the navmesh path to the player, a little way ahead.
local function followTarget(F, bodyXY, ppos)
    local now = core.getRealTime()
    local moved = F.pathGoal and (flat(ppos) - flat(F.pathGoal)):length() or math.huge
    if not F.path or now - (F.pathTime or 0) > C.FOLLOW_REPATH or moved > 250 then
        F.pathTime, F.pathGoal = now, ppos
        local from = feetCentre()
        local ok, status, path = pcall(nearby.findPath, from, ppos)
        if ok and path and #path > 1 and (status == nearby.FIND_PATH_STATUS.Success
            or status == nearby.FIND_PATH_STATUS.PartialPath) then
            F.path = {}
            for _, p in ipairs(path) do F.path[#F.path + 1] = flat(p) end
        else
            F.path = false -- no navmesh here yet: head straight for the player
        end
    end
    if F.path then
        -- drop points already reached, then look ahead along the path
        while #F.path > 1 and (F.path[1] - bodyXY):length() < C.FOLLOW_LOOKAHEAD do table.remove(F.path, 1) end
        return F.path[1]
    end
    return flat(ppos)
end

local function followSteer(dt, bodyXY)
    local F = S.follow
    if not F then
        F = { moving = false, stuck = 0, recover = 0, tries = 0 }
        S.follow = F
    end
    local ppos = self.position
    local toPlayer = flat(ppos) - bodyXY
    local dist = toPlayer:length()
    local body = S.parts and S.parts[BODY]

    -- Player indoors, or in another worldspace: wait here.
    if not (body and body:isValid() and body.cell and body.cell:isInSameSpace(self)) then
        F.moving = false
        return 0, 0, false
    end
    -- Left far behind (fast travel, teleport, a long fall): catch up by rebuilding nearby.
    if dist > C.FOLLOW_CATCHUP_DISTANCE and self.cell.isExterior then
        S.followCatchup = true
        return 0, 0, false
    end

    if C.DEBUG_FOLLOW then
        F.logT = (F.logT or 0) + dt
        if F.logT > 1 then
            F.logT = 0
            print(('[Spidertron] follow: dist=%.0f moving=%s speed=%.0f path=%s stuck=%.1f tries=%d'):format(dist,
                tostring(F.moving), flat(rig.vel):length(), F.path and #F.path or 'direct', F.stuck, F.tries))
        end
    end
    local want = C.FOLLOW_DISTANCE
    if F.moving and dist < want then F.moving = false end
    if not F.moving and dist > want + C.FOLLOW_SLACK then F.moving = true end

    -- Recovering from being stuck: back up while turning, then try again.
    if F.recover > 0 then
        F.recover = F.recover - dt
        return -0.7, F.recoverTurn or 1, false
    end

    -- Too close (the player walked under it): back away, keeping the player in front.
    if dist < C.FOLLOW_MIN_DISTANCE then
        local face = angleDiff(math.atan2(toPlayer.x, toPlayer.y), rig.heading)
        local turn = clamp(face / math.rad(30), -1, 1)
        return (math.abs(face) < math.rad(100)) and -0.6 or 0.6, turn, false
    end

    if not F.moving then
        F.path, F.stuck = nil, 0
        -- idle: turn to keep facing the player
        local face = angleDiff(math.atan2(toPlayer.x, toPlayer.y), rig.heading)
        return 0, math.abs(face) > math.rad(25) and clamp(face / math.rad(40), -1, 1) or 0, false
    end

    local target = followTarget(F, bodyXY, ppos)
    local to = target - bodyXY
    local face = to:length() > 1 and angleDiff(math.atan2(to.x, to.y), rig.heading) or 0
    local turn = clamp(face / math.rad(25), -1, 1)
    -- Slow down near the stopping distance; turn on the spot when facing well away.
    local throttle = clamp((dist - want) / 500, 0.35, 1)
    if math.abs(face) > math.rad(70) then
        throttle = 0
    elseif math.abs(face) > math.rad(30) then
        throttle = throttle * (1 - (math.abs(face) - math.rad(30)) / math.rad(40))
    end
    local run = dist > want + C.FOLLOW_RUN_EXTRA
    if dist > want + C.FOLLOW_SPRINT_EXTRA then run = C.FOLLOW_SPRINT_BOOST end

    -- Stuck: wants to walk but isn't getting anywhere.
    if throttle > 0.3 and flat(rig.vel):length() < 25 and not S.jump and not S.climb then
        F.stuck = F.stuck + dt
    else
        F.stuck = math.max(0, F.stuck - dt * 2)
        if F.stuck == 0 and flat(rig.vel):length() > 80 then F.tries = 0 end
    end
    if F.stuck > C.FOLLOW_STUCK_TIME then
        F.stuck, F.tries, F.path = 0, F.tries + 1, nil
        if F.tries % 3 == 0 then
            S.jumpRequested = true -- third time: try jumping over it
            if C.DEBUG_STEPS then print('[Spidertron] follow: stuck, jumping') end
        else
            F.recover = C.FOLLOW_BACKUP_TIME
            F.recoverTurn = (F.tries % 2 == 1) and 1 or -1
            if C.DEBUG_STEPS then print('[Spidertron] follow: stuck, backing up') end
        end
    end
    return throttle, turn, run
end

-- Ordered move: drive to S.gotoTarget, pathing round obstacles the way follow does.
-- Parks on arrival, or gives up (parks) after too many stuck recoveries.
local function gotoSteer(dt, bodyXY)
    local F = S.gotoNav
    if not F then
        F = { stuck = 0, recover = 0, tries = 0 }
        S.gotoNav = F
    end
    local goal = S.gotoTarget
    if not goal then
        S.mode, S.crouch = 'parked', true
        return 0, 0, false
    end
    local dist = (flat(goal) - bodyXY):length()

    if dist < C.GOTO_ARRIVE then
        S.mode, S.crouch = 'parked', true
        S.gotoTarget, S.gotoNav = nil, nil
        ui.showMessage('Spidertron: arrived')
        return 0, 0, false
    end

    -- Recovering from being stuck: back up while turning, then try again.
    if F.recover > 0 then
        F.recover = F.recover - dt
        return -0.7, F.recoverTurn or 1, false
    end

    local target = followTarget(F, bodyXY, goal)
    local to = target - bodyXY
    local face = to:length() > 1 and angleDiff(math.atan2(to.x, to.y), rig.heading) or 0
    local turn = clamp(face / math.rad(25), -1, 1)
    -- Slow down near the stopping distance; turn on the spot when facing well away.
    local throttle = clamp(dist / 500, 0.35, 1)
    if math.abs(face) > math.rad(70) then
        throttle = 0
    elseif math.abs(face) > math.rad(30) then
        throttle = throttle * (1 - (math.abs(face) - math.rad(30)) / math.rad(40))
    end
    local run = dist > C.FOLLOW_RUN_EXTRA
    if dist > C.FOLLOW_SPRINT_EXTRA then run = C.FOLLOW_SPRINT_BOOST end

    -- Stuck: wants to walk but isn't getting anywhere.
    if throttle > 0.3 and flat(rig.vel):length() < 25 and not S.jump and not S.climb then
        F.stuck = F.stuck + dt
    else
        F.stuck = math.max(0, F.stuck - dt * 2)
    end
    if F.stuck > C.FOLLOW_STUCK_TIME then
        F.stuck, F.path = 0, nil
        F.tries = F.tries + 1
        if F.tries > C.GOTO_MAX_TRIES then
            S.mode, S.crouch = 'parked', true
            S.gotoTarget, S.gotoNav = nil, nil
            ui.showMessage("Spidertron: can't find a way there")
            return 0, 0, false
        elseif F.tries % 3 == 0 then
            S.jumpRequested = true -- every third time: try jumping over it
        else
            F.recover = C.FOLLOW_BACKUP_TIME
            F.recoverTurn = (F.tries % 2 == 1) and 1 or -1
        end
    end
    return throttle, turn, run
end

---------------------------------------------------------------------------
-- Park (burrow): pull the feet in, stand fully upright on straight legs, then drive the
-- legs into the ground like pistons: body and feet sink together, so the legs stay straight
-- and disappear below the surface until the rider deck sits just above the ground.
-- Phases: gather -> rise -> hold -> drill -> burrowed ... undrill -> (normal stance)
---------------------------------------------------------------------------

local function burrowSetup(B, bodyXY, fwd, right)
    local m = S.metrics
    B.spots, B.from = {}, {}
    local sum = 0
    for i = 1, LEGS do
        local a = math.rad(C.LEG_ANGLES[i])
        local p = bodyXY + (right * math.sin(a) + fwd * math.cos(a)) * C.PARK_FOOT_RADIUS
        local z = groundAt(p, rig.pos.z + C.PROBE_UP, rig.pos.z - C.PROBE_DOWN) or terrainAt(p) or rig.legs[i].foot.z
        B.spots[i] = v3(p.x, p.y, z)
        B.from[i] = rig.legs[i].foot
        sum = sum + z
    end
    B.surf = sum / LEGS
    local legLen = (C.UPPER_LEN + C.LOWER_LEN) * C.PARK_LEG_STRAIGHT
    local horiz = C.PARK_FOOT_RADIUS - C.HIP_RADIUS
    B.zUp = B.surf + math.sqrt(math.max(0, legLen * legLen - horiz * horiz)) - C.HIP_Z
    local under = cargoGroundAt(bodyXY, fwd, right, rig.pos.z + 50, rig.pos.z - C.PROBE_DOWN - 1000) or B.surf
    B.zLow = math.max(under - loadBottomOffset(), B.surf - m.bodyBottom) + C.PARK_BODY_CLEARANCE
    if S.parkedLadderZ then B.zLow = math.max(B.zLow, S.parkedLadderZ) end
    B.z0 = rig.pos.z
end

local function setBurrowPhase(B, phase)
    B.phase, B.t = phase, 0
    if phase == 'rise' then
        sound(BODY, 'servo', 1, 1.15)
    elseif phase == 'drill' then
        sound(BODY, 'launch', 0.8, 0.7)
        sound(BODY, 'servo', 1, 0.6)
    elseif phase == 'burrowed' then
        sound(BODY, 'land', 1, 0.8)
        sound(BODY, 'clank', 1, 0.8)
    elseif phase == 'undrill' then
        sound(BODY, 'launch', 0.8, 0.8)
        sound(BODY, 'servo', 1, 0.7)
    end
end

-- Moves the feet; returns the body height for this frame.
local function updateBurrow(dt, bodyXY, fwd, right)
    local B = S.burrow
    if (S.cabinSteps or 0) == 0 then B.t = B.t + dt end
    if not B.spots then burrowSetup(B, bodyXY, fwd, right) end
    local sink = 0 -- how far below the surface the feet are
    local bodyZ = B.z0
    local feet = {}
    if B.phase == 'gather' then
        -- feet step in under the body, one group after the other
        local half = C.PARK_GATHER_TIME * 0.5
        for i = 1, LEGS do
            local g = C.LEG_GROUPS[i]
            local k = clamp((B.t - (g - 1) * half) / half, 0, 1)
            feet[i] = lerp(B.from[i], B.spots[i], smooth01(k)) + UP * (C.STEP_LIFT * 1.5 * math.sin(math.pi * k))
            local leg = rig.legs[i]
            if k >= 1 and not leg.parkPlanted then
                leg.parkPlanted = true
                sound(footIndex(i), C.LEG_ANGLES[i] >= 0 and 'stepRight' or 'stepLeft', 0.9, 0.9 + 0.2 * math.random())
            end
        end
        if B.t >= C.PARK_GATHER_TIME then setBurrowPhase(B, 'rise') end
    elseif B.phase == 'rise' then
        bodyZ = lerp(B.z0, B.zUp, smooth01(B.t / C.PARK_RISE_TIME))
        if B.t >= C.PARK_RISE_TIME then setBurrowPhase(B, 'hold') end
    elseif B.phase == 'hold' then
        bodyZ = B.zUp
        if B.t >= C.PARK_HOLD_TIME then setBurrowPhase(B, 'drill') end
    elseif B.phase == 'drill' or B.phase == 'undrill' then
        local e = smooth01(B.t / C.PARK_DRILL_TIME)
        if B.phase == 'undrill' then e = 1 - e end
        bodyZ = lerp(B.zUp, B.zLow, e)
        sink = B.zUp - bodyZ
        -- the whole machine shudders while the legs bore in or out
        bodyZ = bodyZ + math.sin(B.t * 47) * C.PARK_SHAKE * math.sin(math.pi * clamp(B.t / C.PARK_DRILL_TIME, 0, 1))
        if B.t >= C.PARK_DRILL_TIME then
            if B.phase == 'drill' then setBurrowPhase(B, 'burrowed') else B.done = true end
        end
    else -- burrowed
        bodyZ = B.zLow
        sink = B.zUp - B.zLow
    end
    if B.phase ~= 'gather' then
        for i = 1, LEGS do feet[i] = B.spots[i] - UP * sink end
    end
    for i = 1, LEGS do
        local leg = rig.legs[i]
        leg.foot = feet[i]
        leg.stepping = false
    end
    return bodyZ
end

local function finishBurrow()
    local B = S.burrow
    S.burrow = nil
    for i = 1, LEGS do
        local leg = rig.legs[i]
        leg.foot = B.spots[i]
        leg.vis = leg.foot
        leg.stepping, leg.rest, leg.parkPlanted = false, 0, nil
        leg.adjust, leg.reaching = v3(0, 0, 0), false
        leg.yaw = rig.heading
    end
    rig.vz = 0
    S.mode, S.crouch = 'parked', true
    return B.after
end

local function startBurrow()
    if not rig or not (S.mode == 'parked' or S.mode == 'follow' or S.mode == 'goto') or S.jump then return false end
    S.mode, S.crouch = 'burrowed', false
    S.follow, S.driveSpeed, S.turnRate = nil, 0, 0
    for i = 1, LEGS do rig.legs[i].parkPlanted = nil end
    S.burrow = { phase = 'gather', t = 0 }
    sound(BODY, 'servo', 1, 0.9)
    ui.showMessage('Spidertron: anchoring (P to stand up)')
    return true
end

-- after: what to do once it's back on its feet ('parked', 'mount' or 'follow')
local function stopBurrow(after)
    local B = S.burrow
    if not B then return end
    B.after = after or B.after or 'parked'
    if B.phase == 'burrowed' then
        setBurrowPhase(B, 'undrill')
    elseif B.phase == 'drill' then
        B.phase, B.t = 'undrill', math.max(0, C.PARK_DRILL_TIME - B.t) -- reverse from here
    elseif B.phase ~= 'undrill' then
        B.done = true -- not in the ground yet: just stand normally again
    end
end

local updateRider -- defined with the mount/dismount sequences below
local updateCargoOrder
local standingOnSpider, carryRider -- carry a non-driving rider standing on the deck

local function cabinAccess(dt, wantsTravel)
    local lift = S.cabinLift or 0
    local steps = S.cabinSteps or 0
    local order = S.cargoOrder
    local maneuver = order and order.kind == 'attach' and order.phase == 'approach'
    local raised = maneuver or (not order and S.cabinRaised) or S.jump
    local moving = math.abs(S.driveSpeed or 0) > 0.01 or math.abs(S.turnRate or 0) > 0.001
    local stepTarget = not raised and not moving and lift == 0 and 1 or 0
    local stepDelta = dt / C.CABIN_STEP_TIME
    S.cabinSteps = steps + clamp(stepTarget - steps, -stepDelta, stepDelta)
    if S.cabinSteps == 0 and not S.jump and (raised or not moving) then
        if raised then S.parkedLadderZ = nil end
        local liftDelta = dt / C.CABIN_LIFT_TIME
        S.cabinLift = lift + clamp((raised and 1 or 0) - lift, -liftDelta, liftDelta)
    end
    return S.cabinSteps == 0 and S.cabinLift == 1 and (raised or wantsTravel)
end

-- Sample across the sole, so the toe or heel can catch an edge before the centre does.
local function landingSurface(foot, top, bottom, fwd, right)
    local z = groundAt(foot, top, bottom, true)
    local radius = C.FOOT_SIZE * 0.48
    for _, direction in ipairs({ fwd, -fwd, right, -right }) do
        local edge = groundAt(foot + direction * radius, top, bottom, true)
        if edge then z = z and math.max(z, edge) or edge end
    end
    return z
end

local function landingFoothold(ideal, hip, outward, top, bottom, fwd, right)
    local reach = C.UPPER_LEN + C.LOWER_LEN - 12
    local radius = C.FOOT_SIZE * 0.55
    for _, offset in ipairs({ outward * 0, -outward * radius, outward * radius, fwd * radius, -fwd * radius }) do
        local xy = ideal + offset
        local z = landingSurface(xy, top, bottom, fwd, right)
        if z then
            local spot = v3(xy.x, xy.y, z)
            local m = S.metrics
            local ankle = spot + UP * (m.footHeight * C.FOOT_ANKLE)
            if (hip - ankle):length() <= reach then
                local knee = kneeFor(hip, ankle, outward)
                if not rayBlocked(hip, knee) and not rayBlocked(knee, ankle) then return spot end
            end
        end
    end
end

local function airMotion(dt, bodyXY, fwd, right, thrusting)
    local acceleration = (thrusting and C.THRUSTER_ACCEL or 0) - C.JUMP_GRAVITY
    local vz = math.max(-C.JUMP_MAX_FALL, rig.vz + acceleration * dt)
    if thrusting then vz = math.min(vz, C.THRUSTER_MAX_RISE) end
    local z = rig.pos.z + (rig.vz + vz) * 0.5 * dt
    if z > rig.pos.z then
        local m = S.metrics
        local top = cabinFloorOffset() + m.cabinRoofHeight
        local roof = v3(bodyXY.x, bodyXY.y, rig.pos.z + top)
        local endDelta = UP * (z - rig.pos.z + 4)
        local shaftHeight = C.WEAPON.SHAFT_LIP_Z * C.CABIN[C.LAUNCHER_SLOT].scale - m.launcherBottom
        local shaft = roof + UP * shaftHeight
        if rayBlocked(shaft, shaft + endDelta) then return rig.pos.z, 0 end
        for _, offset in ipairs({ right * 0, right * 135, -right * 135, fwd * 95, -fwd * 115 }) do
            local from = roof + offset
            if rayBlocked(from, from + endDelta) then return rig.pos.z, 0 end
        end
    end
    return z, vz
end

local function cargoDockSteer(order, bodyXY)
    local toPod = flat(order.position) - bodyXY
    local distance = toPod:length()
    if distance <= C.CARGO_DOCK_TOLERANCE then
        local turn = angleDiff(order.heading, rig.heading) / math.rad(22)
        return 0, clamp(turn, -1, 1), false
    end
    local route = distance > 520 and (followTarget(order, bodyXY, order.position) - bodyXY) or toPod
    if route:length() < 1 then route = toPod end
    local angle = angleDiff(math.atan2(route.x, route.y), rig.heading)
    local profile = C.CABIN_DRIVE_PROFILES[S.driveProfile or 1]
    local speed = math.min(145, distance * 1.25) * math.max(0, math.cos(angle))^4
    if math.abs(angle) > math.rad(65) then speed = 0 end
    return clamp(speed / (C.DRIVE_SPEED * profile.speed), 0, 1), clamp(angle / math.rad(28), -1, 1), false
end

-- Thin tall obstacles (tree trunks, silt strider legs) are too narrow for the head-on probe
-- to catch before the wide cabin clips them, and stopping dead at them looks bad. Cast
-- cabin-height whiskers down both sides of the body's path (offset by ~the body half-width):
-- if one side is blocked and the other is clearer, return a bias to veer toward the opening
-- (+1 = steer right, -1 = steer left). A wall square-on blocks both flanks equally, so the bias
-- cancels out and the existing stop logic takes over instead.
local function avoidanceBias(dir)
    if not C.AVOID_ENABLED or not rig then return 0 end
    local m = S.metrics
    local r = v3(dir.y, -dir.x, 0) -- rightward of travel, flat
    local reach = C.AVOID_REACH
    local roofZ = cabinFloorOffset() + m.cabinRoofHeight
    local cabinBottom = math.min(m.bodyBottom, loadBottomOffset())
    local heights = { cabinBottom + 8, (cabinBottom + roofZ) * 0.5, roofZ - 10 }
    local function nearest(origin)
        local best
        for _, dz in ipairs(heights) do
            local from = v3(origin.x, origin.y, rig.pos.z + dz)
            local hit = nearby.castRay(from, from + dir * reach, { collisionType = PROBE_TYPES })
            if hit.hit and not rigPartIndex(hit.hitObject) then
                local d = (hit.hitPos - from):length()
                if not best or d < best then best = d end
            end
        end
        return best
    end
    local half = C.AVOID_WIDTH
    local dL = nearest(rig.pos - r * half)
    local dR = nearest(rig.pos + r * half)
    local dC = nearest(rig.pos)
    if not (dL or dR or dC) then return 0 end
    local function near(d) return d and (1 - math.min(d, reach) / reach) or 0 end
    local bias = near(dL) - near(dR) -- left closer => positive => steer right, away from it
    if math.abs(bias) < 0.05 and dC then
        -- obstacle dead ahead with both flanks open: slide toward the roomier side
        local roomL, roomR = dL or reach, dR or reach
        bias = (roomR >= roomL and 1 or -1) * near(dC)
    end
    return clamp(bias, -1, 1)
end

-- Spider camera state (orbit yaw/pitch/zoom), declared here so the steering code can read
-- the camera's facing for camera-relative driving.
local cam = { relYaw = 0, pitch = math.rad(C.CAMERA_PITCH), dist = C.CAMERA_DISTANCE, idle = 0 }

local function simulate(dt)
    local m = S.metrics
    local ppos = self.position
    local oldCabinFloor = cabinFloorOffset()

    -- 1. Horizontal motion of the body depending on mode
    local oldXY = flat(rig.pos)
    local newXY = oldXY
    local wantHeading = rig.heading
    local oldHeading = rig.heading
    local oldBodyPos = rig.pos
    local docking = S.cargoOrder and S.cargoOrder.phase == 'approach'
    local autonomous = S.mode == 'follow' or S.mode == 'goto' or docking
    local driving = S.mode == 'ride' or autonomous
    local throttle, turn, run, boostHeld = 0, 0, false, false
    S.camMove = nil -- camera-relative travel direction for this frame (set below when steering)
    if S.mode == 'ride' and not menu.isOpen() and not S.stopped and not S.cargoOrder and S.cabinRaised then
        if not I.UI.getMode() then
            throttle = input.getRangeActionValue('MoveForward') - input.getRangeActionValue('MoveBackward')
            turn = input.getRangeActionValue('MoveRight') - input.getRangeActionValue('MoveLeft')
            run = input.getBooleanActionValue('Run')
            boostHeld = power.thrustersUnlocked() and input.isKeyPressed(input.KEY[C.THRUSTER_KEY])
            local firing = input.isActionPressed(input.ACTION.Use)
            if firing and not S.fireHeld then weapons.fireManual() end
            S.fireHeld = firing
            local held = input.isActionPressed(input.ACTION.Jump)
            if held and not S.jumpHeld then S.jumpRequested = true end
            S.jumpHeld = held
        end
        if S.testInput then
            throttle, turn, run = S.testInput.throttle or 0, S.testInput.turn or 0, S.testInput.run or false
            boostHeld = power.thrustersUnlocked() and (S.testInput.thrust == true or boostHeld)
        end
        -- Camera-relative steering: the camera's forward is the walker's front, so it crab-walks
        -- in whatever direction the camera faces (and strafes with A/D) WITHOUT yawing the body.
        -- We translate the stick into a world travel direction here; the drive code below moves
        -- along S.camMove instead of the body's heading, and leaves the heading alone.
        if S.camSteer and (throttle ~= 0 or turn ~= 0) then
            local camYaw = rig.heading + cam.relYaw
            local cf, cr = headingVectors(camYaw)
            -- throttle = forward/back (camera forward), turn = MoveRight/Left (camera right).
            local dir = cf * throttle + cr * turn
            local mag = math.min(dir:length(), 1)
            if mag > 0.05 then
                S.camMove = dir:normalize()
                throttle, turn = mag, 0 -- speed from stick magnitude; no rotation
            else
                throttle, turn = 0, 0
            end
        end
    end
    if menu.isOpen() or S.stopped or S.cargoOrder or not S.cabinRaised then S.jumpRequested = false end
    local wantsTravel = autonomous or throttle ~= 0 or turn ~= 0 or S.jumpRequested or boostHeld
    local ready = cabinAccess(dt, wantsTravel)
    local cabinBottom = math.min(m.bodyBottom, loadBottomOffset())
    if driving then
        if not ready then
            throttle, turn = 0, 0
        elseif S.mode == 'follow' then
            throttle, turn, run = followSteer(dt, oldXY)
        elseif S.mode == 'goto' then
            throttle, turn, run = gotoSteer(dt, oldXY)
        elseif docking then
            throttle, turn, run = cargoDockSteer(S.cargoOrder, oldXY)
        end
        -- Autopilot: leap off a steep drop ahead so it can ride the thrusters down instead of
        -- tumbling off or stalling at the edge. Only a real drop (bigger than a climbable step)
        -- counts, so downhill slopes and stairs are still just walked.
        if ready and not S.jump and throttle > 0.2 and (S.mode == 'follow' or S.mode == 'goto') then
            local f0 = headingVectors(rig.heading)
            local ahead = rig.pos + f0 * C.AUTO_DROP_LOOKAHEAD
            local top, bottom = rig.pos.z + 50, rig.pos.z - C.AUTO_DROP_PROBE
            local gHere = groundAt(rig.pos, top, bottom)
            local gAhead = groundAt(ahead, top, bottom)
            local ref = gHere or (rig.pos.z + m.bodyBottom)
            if not gAhead or ref - gAhead > C.AUTO_DROP_MIN then S.jumpRequested = true end
        end
        if ready and (S.jumpRequested or boostHeld) and not S.jump and power.canAfford(C.POWER.DRAIN_JUMP) then
            S.jump = { phase = 'crouch', t = 0 } -- wind up, then launch
            power.draw(C.POWER.DRAIN_JUMP, 'Jump')
            sound(BODY, 'servo', 1, 0.8)
        end
        if ready then S.jumpRequested = false end
        -- run: true = Run speed; a number = that multiplier (follow mode sprinting to catch up)
        local boost = type(run) == 'number' and run or (run and C.DRIVE_BOOST or 1)
        local profile = C.CABIN_DRIVE_PROFILES[S.driveProfile or 1]
        -- Turn rate eases in and out instead of starting/stopping instantly.
        local wantTurn = turn * math.rad(C.TURN_SPEED) * profile.turn
        local maxStep = math.rad(C.TURN_ACCEL) * dt
        S.turnRate = (S.turnRate or 0) + clamp(wantTurn - (S.turnRate or 0), -maxStep, maxStep)
        rig.heading = rig.heading + S.turnRate * dt
        wantHeading = rig.heading
        local f = headingVectors(rig.heading)
        -- Travel direction: the body's forward normally, or the camera-chosen direction when
        -- camera-relative steering is on (the body doesn't rotate to face it). After the stick
        -- is released we keep coasting the same way (persisted in S.camDriveDir) instead of
        -- snapping back to body-forward, and only forget it once the walker has stopped.
        if not S.camSteer then
            S.camDriveDir = nil
        elseif S.camMove then
            S.camDriveDir = S.camMove
        elseif math.abs(S.driveSpeed or 0) < 1 then
            S.camDriveDir = nil
        end
        local driveDir = S.camMove or (S.camSteer and S.camDriveDir) or f
        -- Best-effort swerve around thin obstacles the cabin would clip (trees, strider legs).
        -- Only while driving forward on the ground; a wall square-on still cancels to no steer.
        if (autonomous or throttle > 0.05) and (S.driveSpeed or 0) > C.AVOID_MIN_SPEED
            and not (S.jump and S.jump.phase == 'air') then
            local bias = avoidanceBias(driveDir)
            if bias ~= 0 then
                local a = math.atan2(driveDir.x, driveDir.y) + bias * math.rad(C.AVOID_TURN) * dt
                driveDir = headingVectors(a)
                if not S.camSteer then rig.heading, wantHeading = a, a end
            end
        end
        local wantSpeed = throttle * C.DRIVE_SPEED * profile.speed * boost * (S.mode == 'ride' and not autonomous and (S.speedLimit or 1) or 1) * (throttle < 0 and C.REVERSE_FACTOR or 1)
        -- Low / dead battery: limp mode. Rather than seizing, the legs can only crawl -- cap the
        -- top speed to a small fraction of the base drive speed so you can always reach a recharge
        -- (airborne motion keeps coasting on the jump velocity until it lands).
        if power.enabled() and power.fraction() < C.POWER.LOW_FRACTION
            and not (S.jump and S.jump.phase == 'air') then
            local cap = C.DRIVE_SPEED * C.POWER.LOW_SPEED_FACTOR
            wantSpeed = clamp(wantSpeed, -cap, cap)
        end
        S.driveSpeed = S.driveSpeed + clamp(wantSpeed - S.driveSpeed, -C.DRIVE_ACCEL * dt, C.DRIVE_ACCEL * dt)
        -- In the air the body keeps its take-off velocity (ballistic), whatever the keys say.
        local flying = S.jump and S.jump.phase == 'air' and S.jump.vel
        -- Thruster steering: manual boost, or autopilot steering its descent toward the target.
        if flying and (boostHeld or autonomous) then
            flying = lerp(flying, driveDir * S.driveSpeed, 1 - math.exp(-C.THRUSTER_STEER_RATE * dt))
            S.jump.vel = flying
        end
        if S.gaitStrain and not flying then
            S.driveSpeed = S.driveSpeed * (1 - clamp(dt * C.STRAIN_BRAKE, 0, 1))
        end
        local move = flying and (S.jump.vel * dt) or driveDir * (S.driveSpeed * dt)
        -- Ground travel draws on the battery (per distance walked); airborne motion is free, as
        -- the thruster burn itself is charged separately.
        if not flying then power.draw(flat(move):length() * C.POWER.DRAIN_MOVE, 'Drive') end
        if move:length() > 0.01 then
            -- Probe ahead of the chassis and the hanging deck.
            -- A wall whose top is within C.CLIMB_HEIGHT of the feet is climbed: the body rises
            -- until it clears the top, then walks on while the legs step up onto it.
            -- Anything taller stops the spider.
            local dir = move:normalize()
            local reach = C.BODY_DIAMETER * 0.5 + 40 + move:length()
            local blockedAt = nil
            local roofZ = cabinFloorOffset() + m.cabinRoofHeight
            for _, dz in ipairs({ 0, m.bodyBottom + 8, cabinBottom + 8, roofZ - 10 }) do
                local from = rig.pos + UP * dz
                local hit = nearby.castRay(from, from + dir * reach, { collisionType = PROBE_TYPES })
                if hit.hit and not rigPartIndex(hit.hitObject) then
                    blockedAt = hit.hitPos
                    break
                end
            end
            if not blockedAt then
                newXY = oldXY + move
            elseif flying then
                S.jump.vel = v3(0, 0, 0) -- stop pushing into the wall
            else
                local feetZ = 0
                for i = 1, LEGS do feetZ = feetZ + rig.legs[i].foot.z end
                feetZ = feetZ / LEGS
                -- Is the ground ahead a slope the legs can walk up, or a wall/cliff? Sample the
                -- ground rising ahead at foot level: a gentle enough gradient is just climbed by
                -- stepping (the legs reach up and the body rises to follow them), so the spider
                -- keeps going. Only a rise too steep over too short a run is a wall.
                local gN = groundAt(newXY + dir * 160, feetZ + C.CLIMB_HEIGHT + 300, feetZ - 250)
                local gF = groundAt(newXY + dir * 360, feetZ + C.CLIMB_HEIGHT + 700, feetZ - 250)
                local walkable = false
                if gN and gF then
                    walkable = (gF - gN) / 200 <= math.tan(math.rad(C.MAX_CLIMB_SLOPE))
                end
                if walkable and S.driveSpeed > 0 then
                    newXY = oldXY + move -- walk up the slope; feet step up, body climbs with them
                    -- Steep grades: hold the pace so the rising body keeps up with its feet.
                    if (gF - gN) > 120 then S.driveSpeed = math.min(S.driveSpeed, C.CLIMB_SPEED) end
                else
                    -- The obstacle's top just beyond where the ray hit it (two depths, for thin walls).
                    local top = nil
                    for _, d in ipairs({ 8, 40 }) do
                        local z = groundAt(blockedAt + dir * d, feetZ + C.CLIMB_HEIGHT + 20, feetZ - 50)
                        if z and z >= blockedAt.z - 5 and (not top or z > top) then top = z end
                    end
                    if C.DEBUG_STEPS and not S.climb then
                        print(('[Spidertron] obstacle at %s top=%s feetZ=%.1f'):format(tostring(blockedAt), tostring(top), feetZ))
                    end
                    if top and top - feetZ <= C.CLIMB_HEIGHT and S.driveSpeed > 0 then
                        S.climb = { top = math.max(top, S.climb and S.climb.t > 0 and S.climb.top or top), t = C.CLIMB_HOLD }
                        if rig.pos.z + cabinBottom > top + 5 then
                            newXY = oldXY + move
                        else
                            -- wait for the body to rise above the top
                            S.driveSpeed = math.min(S.driveSpeed, C.CLIMB_APPROACH_SPEED)
                        end
                    else
                        S.driveSpeed = 0
                    end
                end
            end
        end
    end
    local vel = (newXY - oldXY) / dt
    rig.vel = lerp(rig.vel, vel, clamp(dt * 8, 0, 1))
    if not driving then
        rig.heading = rig.heading + angleDiff(wantHeading, rig.heading) * clamp(dt * C.YAW_FOLLOW, 0, 1)
    end

    -- 2. Legs
    local fwd, right = headingVectors(rig.heading)
    local hvel = flat(rig.vel)
    local speed = hvel:length()
    local probeTop = rig.pos.z + C.PROBE_UP
    local probeBottom = rig.pos.z - C.PROBE_DOWN

    -- Speed-adaptive gait: the faster it goes, the quicker each step, and the longer the
    -- stride and lead, both capped by how far a leg can reach. Without this, high speeds
    -- put the feet far ahead while slow steps fall behind the body.
    local stepTime = clamp(C.STRIDE_TARGET / math.max(speed, 1), C.STEP_TIME_MIN, C.STEP_TIME_SLOW)
    local stride = clamp(speed * stepTime * C.STRIDE_FACTOR, C.STEP_THRESHOLD, C.MAX_STRIDE)
    local leadVec = v3(0, 0, 0)
    if speed > 1 then leadVec = hvel / speed * math.min(speed * stepTime * C.LEAD_FACTOR, C.MAX_LEAD) end
    local reach = (C.UPPER_LEN + C.LOWER_LEN) * C.MAX_REACH_FACTOR

    local function placeAt(p)
        -- Nothing found means a drop deeper than the probe: search much further down.
        -- Never fall back to "body height - BODY_HEIGHT": that holds the body up in the air.
        local gz = groundAt(p, probeTop, probeBottom)
            or groundAt(p, probeBottom + 1, probeBottom - C.PROBE_DEEP)
            or terrainAt(p)
            or (rig.pos.z - C.BODY_HEIGHT - C.PROBE_DOWN)
        return v3(p.x, p.y, gz)
    end
    local bodyNow = v3(newXY.x, newXY.y, rig.pos.z)
    local rests, hips, targets = {}, {}, {}
    for i = 1, LEGS do
        rests[i], hips[i] = legRest(i, bodyNow, fwd, right)
        if not (S.jump and S.jump.phase == 'air') then
            targets[i] = placeAt(rests[i] + leadVec)
        end
    end
    -- Where a foot should touch down if it lands `remaining` seconds from now.
    S.water = waterLevel()
    local travel = speed > 5 and hvel / speed or nil
    local maxReach = reach + C.LEAN_REACH
    -- Pick the actual foothold for a step landing `remaining` seconds from now.
    local function footingFor(i, remaining)
        local ideal = rests[i] + leadVec + hvel * remaining
        local hip = hips[i] + hvel * remaining
        local spot, info = chooseFooting(i, ideal, hip, travel, probeTop, probeBottom)
        if not spot then spot, info = placeAt(ideal), { idealWet = true } end
        local leg = rig.legs[i]
        leg.adjust = flat(spot - ideal) -- kept while the body moves on
        leg.reaching = info.reaching or false
        leg.wetIdeal = info.idealWet or false
        if C.DEBUG_STEPS then
            print(('[Spidertron] footing leg=%d spot=%s adjust=%s wet=%s reaching=%s idealWet=%s water=%s lean=%.2f'):format(
                i, tostring(spot), tostring(leg.adjust), tostring(info.wet), tostring(info.reaching),
                tostring(info.idealWet), tostring(S.water), rig.lean or 0))
        end
        return spot
    end

    -- Jump timeline: crouch -> air -> land.
    local jump = S.jump
    if jump then
        jump.t = jump.t + dt
        if jump.phase == 'crouch' and jump.t >= C.JUMP_CROUCH_TIME then
            local push = C.JUMP_FORWARD_SPEED * clamp(S.driveSpeed / C.DRIVE_SPEED, -1, 1)
            -- Launch along the travel direction (camera-chosen when steering that way), not just body forward.
            S.jump = { phase = 'air', t = 0, vel = (S.camMove or fwd) * (S.driveSpeed + push) }
            sound(BODY, 'launch', 1, 1)
            rig.vz = C.JUMP_SPEED
            for i = 1, LEGS do
                local leg = rig.legs[i]
                leg.stepping = false
                leg.takeoff = leg.vis or leg.foot
                leg.landTarget = nil
            end
        elseif jump.phase == 'land' and jump.t >= C.JUMP_LAND_TIME then
            S.jump = nil
        end
        jump = S.jump
    end
    local airborne = jump ~= nil and jump.phase == 'air'
    -- Autopilot fires the thrusters to cap its fall speed while descending (a parachute), so it
    -- rides steep drops down under control instead of slamming into the ground.
    local autoThrust = power.thrustersUnlocked() and autonomous and airborne and (rig.vz or 0) < -C.AUTO_DESCENT_SPEED
    local thrusting = airborne and (boostHeld or autoThrust)
    -- Thrusters burn power; they cut out when the core is flat.
    if thrusting then
        if power.empty() then thrusting = false
        else power.draw(C.POWER.DRAIN_THRUSTER * dt, 'Thrusters') end
    end
    local airZ, airVZ
    local leftContact, rightContact = false, false
    if airborne then airZ, airVZ = airMotion(dt, newXY, fwd, right, thrusting) end
    local landHeight = math.max(C.BODY_HEIGHT * C.JUMP_LAND_HEIGHT, -cabinBottom + 5)

    local plantedSum, plantedCount = 0, 0
    local burrowZ = nil
    if S.burrow then
        burrowZ = updateBurrow(dt, bodyNow, fwd, right)
        for i = 1, LEGS do plantedSum = plantedSum + rig.legs[i].foot.z end
        plantedCount = LEGS
    elseif airborne then
        local vel = jump.vel
        local bodyZ = v3(newXY.x, newXY.y, airZ)
        local range = math.min(math.max(airVZ, 0) / C.JUMP_GRAVITY + C.JUMP_REACH_TIME, 1.5)
        local tLand = jump.tLand or range
        local predictedGround
        if not thrusting then
            -- Re-check the footprint at the projected landing point. A cliff or ledge can
            -- move that point forward or back as the estimate converges.
            for _ = 1, 2 do
                local xy = newXY + vel * tLand
                predictedGround = groundAt(xy, airZ + 30, airZ - C.PROBE_DOWN, true)
                    or terrainAt(xy)
                if not predictedGround then break end
                local disc = airVZ^2 + 2 * C.JUMP_GRAVITY * (airZ - predictedGround - landHeight)
                if disc >= 0 then
                    tLand = clamp((airVZ + math.sqrt(disc)) / C.JUMP_GRAVITY, 0, 1.5)
                elseif airVZ <= 0 then
                    tLand = 0
                else
                    tLand = range
                end
            end
        end
        jump.tLand = predictedGround and tLand or nil
        local reach = predictedGround and smooth01(1 - tLand / C.JUMP_REACH_TIME) or 0
        local landBody = predictedGround and v3(newXY.x, newXY.y, predictedGround + landHeight) + vel * tLand
        local updateTargets = reach > 0 and jump.t >= (jump.nextProbe or 0)
        if updateTargets then jump.nextProbe = jump.t + 0.075 end
        local forward = clamp(vel:dot(fwd) / C.DRIVE_SPEED, -1, 1)
        for i = 1, LEGS do
            local leg = rig.legs[i]
            local a = math.rad(C.LEG_ANGLES[i])
            local along = math.cos(a)
            local dir = right * math.sin(a) + fwd * along
            local delay = (1 - along) * 0.028 + (C.LEG_GROUPS[i] - 1) * 0.015
            local lift = smooth01((jump.t - C.JUMP_PUSH_TIME - delay) / C.JUMP_LIFT_TIME)
            local flex = math.sin(math.pi * lift)
            local spread = C.FOOT_RADIUS * (C.JUMP_AIR_SPREAD - 0.06 * flex)
            local trail = fwd * (-forward * (66 - 26 * along) - 28 * flex)
            local drop = C.JUMP_AIR_DROP - 72 * flex - 28 * along
            local pose = bodyZ + dir * spread + trail - UP * drop
            local p = lerp(leg.takeoff or leg.foot, pose, lift)
            if reach == 0 then
                leg.landTarget, leg.landAim = nil, nil
            elseif updateTargets then
                local predictedHip = landBody + dir * C.HIP_RADIUS + UP * C.HIP_Z
                leg.landTarget = landingFoothold(landBody + dir * C.FOOT_RADIUS, predictedHip, dir,
                    predictedGround + 175, predictedGround - 230, fwd, right)
            end
            if leg.landTarget then
                leg.landAim = lerp(leg.landAim or leg.landTarget, leg.landTarget, 1 - math.exp(-18 * dt))
                p = lerp(p, leg.landAim, reach)
            end
            -- Sweep the toe/heel height across the travelled footprint before displaying it.
            local old = leg.foot
            local probeTop = math.min(airZ - 8, math.max(old.z, p.z) + 75)
            local bottom = p.z - math.max(76, landHeight - drop + 40)
            if probeTop > bottom then
                local floor = landingSurface(p, probeTop, bottom, fwd, right)
                if floor then p = p + UP * math.max(0, floor + 2 - p.z) end
                if flat(p - old):length() > C.FOOT_SIZE * 0.25 then
                    local crossed = groundAt(lerp(old, p, 0.5), probeTop, bottom, true)
                    if crossed then p = p + UP * math.max(0, crossed + 2 - p.z) end
                    local sole = UP * (m.footHeight * 0.25)
                    if rayBlocked(old + sole, p + sole) then
                        local lifted = p + UP * (m.footHeight * 0.5)
                        if rayBlocked(old + sole, lifted + sole) then
                            p = v3(old.x, old.y, math.max(old.z, lifted.z))
                            floor = landingSurface(p, probeTop, bottom, fwd, right)
                        else
                            p = lifted
                        end
                    end
                end
                if floor and math.abs(p.z - floor) <= C.JUMP_CONTACT_TOLERANCE then
                    local hip = bodyZ + rig.tiltRot * (dir * C.HIP_RADIUS + UP * C.HIP_Z)
                    local ankle = p + UP * (m.footHeight * C.FOOT_ANKLE)
                    local knee = kneeFor(hip, ankle, dir)
                    if (hip - ankle):length() < C.UPPER_LEN + C.LOWER_LEN
                        and not rayBlocked(hip, knee) and not rayBlocked(knee, ankle) then
                        if a < 0 then leftContact = true else rightContact = true end
                    end
                end
            end
            leg.foot, leg.vis = p, p
        end
    else
    -- Start steps (strict tetrapod alternation): the two leg groups take turns. A group
    -- lifts only when all four of its feet are planted and the other group is (nearly)
    -- down, and only one group can start per frame, so the legs never all move together.
    -- Over-stretched legs wait for their group's turn while the body slows down; only an
    -- extreme stretch (a rebuild, a teleport) steps alone.
    local force = math.max(C.STEP_FORCE, stride * 1.6)
    local need = { 0, 0 } -- per group: how badly it needs to step (0 = not at all)
    local strained = false
    for i = 1, LEGS do
        local leg = rig.legs[i]
        leg.rest = (leg.rest or 0) + dt
        if not leg.stepping then
            local g = C.LEG_GROUPS[i]
            local limit = leg.reaching and maxReach * 1.02 or reach
            local stretch = (leg.foot - hips[i]):length()
            if stretch > limit * C.STEP_EMERGENCY_STRETCH then
                startStep(leg, footingFor(i, stepTime * 0.8), speed, stepTime * 0.8)
            elseif leg.rest >= C.STEP_MIN_REST then
                local off = flat(targets[i] + leg.adjust - leg.foot):length()
                if stretch > limit then
                    need[g] = math.max(need[g], force + stretch) -- urgent
                    strained = true
                elseif off > stride then
                    need[g] = math.max(need[g], off)
                end
            end
        end
    end
    local function groupMoving(g)
        for i = 1, LEGS do
            if C.LEG_GROUPS[i] == g and rig.legs[i].stepping then return true end
        end
        return false
    end
    local function canLift(g) return not groupMoving(g) and not groupBusy(3 - g) end
    local pick = nil
    for g = 1, 2 do
        if need[g] > 0 and canLift(g) and (not pick or need[g] > need[pick]) then pick = g end
    end
    if pick then
        for i = 1, LEGS do
            local leg = rig.legs[i]
            if C.LEG_GROUPS[i] == pick and not leg.stepping then
                local off = flat(targets[i] + leg.adjust - leg.foot):length()
                local stretch = (leg.foot - hips[i]):length()
                if off > stride * 0.3 or stretch > reach then
                    if C.DEBUG_STEPS then
                        print(('[Spidertron] step leg=%d group=%d mode=%s off=%.1f'):format(i, pick, S.mode, off))
                    end
                    startStep(leg, footingFor(i, stepTime), speed, stepTime)
                end
            end
        end
    end
    -- Feet falling behind (stretched and waiting for their turn): ease off the speed.
    S.gaitStrain = strained
    if C.DEBUG_STEPS then
        -- gait check: both groups mid-swing at the same time
        local mid = { false, false }
        for i = 1, LEGS do
            local leg = rig.legs[i]
            if leg.stepping and leg.t < C.STEP_OVERLAP then mid[C.LEG_GROUPS[i]] = true end
        end
        S.gaitFrames = (S.gaitFrames or 0) + 1
        if mid[1] and mid[2] then S.unisonFrames = (S.unisonFrames or 0) + 1 end
        if S.gaitFrames % 300 == 0 then
            print(('[Spidertron] gait: %d/%d frames with both groups mid-swing'):format(S.unisonFrames or 0, S.gaitFrames))
        end
    end

    -- Advance swinging legs: raise along the arc, lower until touching collision.
    for i = 1, LEGS do
        local leg = rig.legs[i]
        if leg.stepping then
            leg.t = math.min(1, leg.t + dt / leg.duration)
            -- Keep aiming at where the body will be when this foot lands.
            local remaining = (1 - leg.t) * leg.duration
            -- (same offset from the ideal spot the footing search chose; probed locally so a
            -- foothold under an overhang or in a gap isn't swapped for the top of it)
            local aim = rests[i] + leadVec + hvel * remaining + leg.adjust
            local az = groundAt(aim, leg.to.z + 150, leg.to.z - 300) or leg.to.z
            leg.to = lerp(leg.to, v3(aim.x, aim.y, az), clamp(dt * 20, 0, 1))
            local t = leg.t
            local e = t * t * t * (t * (t * 6 - 15) + 10) -- smootherstep: eases in and out
            local p = lerp(leg.from, leg.to, e)
            p = p + UP * (leg.lift * math.sin(math.pi * leg.t))
            -- Never sink into whatever is beneath the swinging foot.
            local gz = groundAt(p, p.z + leg.lift + 50, p.z - 200)
            if gz and p.z < gz then p = v3(p.x, p.y, gz) end
            if leg.t >= 1 then
                local land = groundAt(leg.to, leg.to.z + 150, leg.to.z - 300) or leg.to.z
                p = v3(leg.to.x, leg.to.y, land)
                leg.stepping = false
                leg.rest = 0
                leg.yaw = rig.heading
                sound(footIndex(i), C.LEG_ANGLES[i] >= 0 and 'stepRight' or 'stepLeft',
                    0.8 + 0.2 * math.random(), 0.9 + 0.2 * math.random())
            end
            leg.foot = p
            plantedSum = plantedSum + leg.to.z
        else
            plantedSum = plantedSum + leg.foot.z
        end
        plantedCount = plantedCount + 1
    end
    end -- not airborne

    -- Lean: while any foot is stretched across water or a gap (or its ideal spot is wet),
    -- the platform pitches toward the direction of travel and sinks a little, which lets
    -- the legs reach further. It straightens once every foot is back on normal footing.
    local leanWant = 0
    if not airborne and speed > 10 then
        for i = 1, LEGS do
            local leg = rig.legs[i]
            -- only the leading legs: they're the ones reaching across
            local ahead = flat(rests[i] - bodyNow):normalize():dot(travel) > 0.25
            if ahead and (leg.reaching or leg.wetIdeal) then leanWant = 1 end
        end
    end
    rig.lean = rig.lean + (leanWant - rig.lean) * clamp(dt * C.LEAN_RATE, 0, 1)
    if travel then rig.leanDir = travel end

    -- Platform tilt: a plane fitted through the feet (clamped), plus the lean.
    do
        local sF, sR, nF, nR, zAvg = 0, 0, 0, 0, 0
        for i = 1, LEGS do zAvg = zAvg + (rig.legs[i].vis or rig.legs[i].foot).z end
        zAvg = zAvg / LEGS
        for i = 1, LEGS do
            local p = (rig.legs[i].vis or rig.legs[i].foot) - rig.pos
            local df, dr = p:dot(fwd), p:dot(right)
            local dz = p.z + rig.pos.z - zAvg
            sF, nF = sF + dz * df, nF + df * df
            sR, nR = sR + dz * dr, nR + dr * dr
        end
        local maxS = math.tan(math.rad(C.MAX_TILT))
        local slopeF = nF > 1 and clamp(sF / nF, -maxS, maxS) or 0
        local slopeR = nR > 1 and clamp(sR / nR, -maxS, maxS) or 0
        if airborne or S.burrow then slopeF, slopeR = 0, 0 end
        local n = UP - fwd * slopeF - right * slopeR
        -- Jump attitude: dips its nose winding up, nose up rising, nose down falling.
        local pitchDeg = 0
        if jump and jump.phase == 'crouch' then
            pitchDeg = C.JUMP_CROUCH_PITCH * smooth01(jump.t / C.JUMP_CROUCH_TIME)
        elseif airborne then
            pitchDeg = clamp(-rig.vz / C.JUMP_SPEED, -1, 1) * C.JUMP_AIR_PITCH
        end
        n = n + fwd * math.tan(math.rad(pitchDeg))
        if rig.leanDir then n = n + rig.leanDir * (math.tan(math.rad(C.LEAN_PITCH)) * rig.lean) end
        n = (S.cabinLift == 1) and n:normalize() or UP
        rig.tiltN = lerp(rig.tiltN, n, clamp(dt * C.TILT_RATE, 0, 1)):normalize()
        rig.tiltRot = alignTransform(UP, rig.tiltN)
    end

    -- 3. Body height: loose spring toward the feet, never scraping what's under it.
    local under = cargoGroundAt(newXY, fwd, right, rig.pos.z + m.bodyBottom - 1, rig.pos.z - C.PROBE_DOWN)
    S.cargoGround = not S.cargoDetached and under or nil
    -- The chassis rim and cargo platform have separate terrain footprints.
    local underMax
    do
        local rimR = C.BODY_DIAMETER * 0.5
        local pts = { fwd * rimR, -fwd * rimR, right * rimR, -right * rimR }
        if travel and not airborne then pts[#pts + 1] = travel * (rimR + 40) end
        for _, o in ipairs(pts) do
            local z = groundAt(newXY + o, rig.pos.z + 20, rig.pos.z - C.PROBE_DOWN, airborne)
            if z and (not underMax or z > underMax) then underMax = z end
        end
    end
    if S.climb then
        S.climb.t = S.climb.t - dt
        if S.climb.t <= 0 then S.climb = nil end
    end
    if burrowZ then
        rig.pos = v3(newXY.x, newXY.y, burrowZ)
        rig.vz = 0
        rig.settled = S.burrow.phase == 'burrowed'
    elseif airborne then
        -- Prediction guides the feet. Only contact with the world ends the descent.
        local chassisFloor = underMax and (underMax - m.bodyBottom + 5)
        if under then
            local deckFloor = under - loadBottomOffset() + 5
            chassisFloor = math.max(chassisFloor or deckFloor, deckFloor)
        end
        local chassisContact = chassisFloor and airZ <= chassisFloor
        rig.vz = airVZ
        if airVZ <= 0 and ((leftContact and rightContact) or chassisContact) then
            if chassisContact then airZ = chassisFloor end
            local landBody = v3(newXY.x, newXY.y, airZ)
            for i = 1, LEGS do
                local leg = rig.legs[i]
                local rest, hip = legRest(i, landBody, fwd, right)
                local dir = flat(rest - landBody):normalize()
                local foot = leg.foot
                local spot = landingFoothold(foot, hip, dir, math.min(airZ - 8, foot.z + 10),
                    foot.z - 28, fwd, right)
                if spot then leg.foot, leg.vis = spot, spot end
                leg.stepping, leg.rest = false, spot and 0 or C.STEP_MIN_REST
                leg.adjust, leg.reaching = v3(0, 0, 0), false
                leg.yaw = rig.heading
                leg.takeoff, leg.landTarget, leg.landAim = nil, nil, nil
            end
            S.jump = { phase = 'land', t = 0 }
            sound(BODY, 'land', 1, 1)
            sound(BODY, 'clank', 1, 0.9)
        end
        rig.settled = false
        rig.pos = v3(newXY.x, newXY.y, airZ)
    else
        local lift = smooth01(S.cabinLift or 0)
        local height = lerp(C.CROUCH_HEIGHT, C.BODY_HEIGHT, lift) * (1 - C.LEAN_CROUCH * rig.lean)
        local clearance = lerp(C.CROUCH_MIN_CLEARANCE, C.BODY_MIN_CLEARANCE, lift)
        local maxV = C.BODY_MAX_VSPEED
        if jump then
            -- wind up: sink smoothly; landing: squash, then rise back to full height
            if jump.phase == 'crouch' then
                height = height * lerp(1, C.JUMP_CROUCH_FACTOR, smooth01(jump.t / C.JUMP_CROUCH_TIME))
            else
                height = height * lerp(C.JUMP_LAND_SQUASH, 1, smooth01(jump.t / C.JUMP_LAND_TIME))
            end
            clearance = C.CROUCH_MIN_CLEARANCE
            maxV = C.JUMP_SPEED
        end
        local targetZ = plantedSum / plantedCount + height
        if S.parkedLadderZ then targetZ = math.max(targetZ, S.parkedLadderZ) end
        local order = S.cargoOrder
        if order and order.kind == 'attach' then
            local bayZ = order.position.z + C.CARGO_HEIGHT + C.CARGO_GAP
            if order.phase == 'parking' or (newXY - flat(order.position)):length() < 560 then
                targetZ = math.max(targetZ, bayZ - cabinBottomOffset())
            end
        end
        local cabinMinZ = under and (under - loadBottomOffset())
        if cabinMinZ then targetZ = math.max(targetZ, cabinMinZ + C.CABIN_GROUND_CLEARANCE) end
        if underMax then
            targetZ = math.max(targetZ, underMax + clearance)
            local chassisMinZ = underMax - m.bodyBottom
            cabinMinZ = math.max(cabinMinZ or chassisMinZ, chassisMinZ)
        end
        if S.climb then
            targetZ = math.max(targetZ, S.climb.top - cabinBottom + C.CABIN_GROUND_CLEARANCE)
        end
        rig.settled = math.abs(targetZ - rig.pos.z) < 8 and math.abs(rig.vz) < 25
        rig.vz = rig.vz + ((targetZ - rig.pos.z) * C.BODY_SPRING - rig.vz * C.BODY_DAMPING) * dt
        rig.vz = clamp(rig.vz, -maxV, maxV)
        local z = rig.pos.z + rig.vz * dt
        if cabinMinZ and z < cabinMinZ then
            z = cabinMinZ
            rig.vz = math.max(rig.vz, 0)
        end
        rig.pos = v3(newXY.x, newXY.y, z)
    end

    local f, r = headingVectors(rig.heading)
    local headingDelta = angleDiff(rig.heading, oldHeading)
    local rider = updateRider(dt, f, r, headingDelta)
    -- Not driving: if the player is standing on the deck while the spider moves on its own
    -- (following, settling after a mount/dismount, or any ordered move), carry them along so
    -- they keep their spot on the platform. (Aetherian Airships' rigid group-carry.)
    if not rider and S.mode ~= 'ride' then rider = carryRider(dt, ppos, oldBodyPos, oldCabinFloor, headingDelta) end
    -- Displayed feet ease toward the simulated ones, so ground corrections, retargeting
    -- and landings blend instead of popping. Planted feet converge and stay put.
    local k = 1 - math.exp(-C.FOOT_SMOOTH * dt)
    for i = 1, LEGS do
        local leg = rig.legs[i]
        local vis = (leg.vis and not airborne) and lerp(leg.vis, leg.foot, k) or leg.foot
        local lag = vis - leg.foot
        local lagLen = lag:length()
        if lagLen > C.FOOT_SMOOTH_MAX_LAG then vis = leg.foot + lag * (C.FOOT_SMOOTH_MAX_LAG / lagLen) end
        leg.vis = vis
    end
    -- walking: the global script keeps the machinery loop running while this is set
    local walking = speed > 25 and not airborne
    -- weapons work whenever the spider is up (riding, following or parked)
    weapons.update(dt, S.mode == 'ride' or S.mode == 'follow' or S.mode == 'goto' or S.mode == 'parked' or S.mode == 'burrowed')
    local pose, exhaust, cabin = buildPose(dt, thrusting and S.jump and S.jump.phase == 'air')
    core.sendGlobalEvent('Spidertron_Pose', { parts = pose, exhaust = exhaust, rider = rider, cabin = cabin,
        sounds = takeSounds(), walking = walking, bolts = weapons.poseData(), fx = weapons.takeFx() })
end

---------------------------------------------------------------------------
-- Mount / dismount
---------------------------------------------------------------------------

---------------------------------------------------------------------------
-- Spider camera: Lua-driven third-person orbit around the cabin while aboard.
-- Mouse orbits the camera only (player Looking is switched off), wheel zooms.
---------------------------------------------------------------------------

-- Ray that passes through our own parts (they never block the camera).
local function castSkippingParts(from, to)
    local dir = to - from
    local len = dir:length()
    if len < 1e-3 then return nil end
    dir = dir / len
    local start = from
    for _ = 1, 12 do
        local res = nearby.castRay(start, to, { collisionType = PROBE_TYPES })
        if not res.hit then return nil end
        if not rigPartIndex(res.hitObject) then return res end
        start = res.hitPos + dir * 2
        if (start - from):length() >= len then return nil end
    end
    return nil
end

local function startCamera()
    if S.camActive then return end
    S.camActive = true
    S.prevCamMode = camera.getMode()
    I.Camera.disableModeControl('Spidertron')
    I.Camera.disableZoom('Spidertron')
    I.Camera.disableStandingPreview('Spidertron')
    -- Mouse no longer turns the player (the engine resets the player's rotation once here;
    -- the rider is re-aligned to the spider every frame).
    types.Player.setControlSwitch(self, types.Player.CONTROL_SWITCH.Looking, false)
    camera.setMode(camera.MODE.Static)
    cam.relYaw, cam.idle = 0, 0
end

local function stopCamera()
    if not S.camActive then return end
    S.camActive = false
    types.Player.setControlSwitch(self, types.Player.CONTROL_SWITCH.Looking, true)
    I.Camera.enableModeControl('Spidertron')
    I.Camera.enableZoom('Spidertron')
    I.Camera.enableStandingPreview('Spidertron')
    local prev = S.prevCamMode
    if prev == nil or prev == camera.MODE.Static then prev = camera.MODE.ThirdPerson end
    camera.setMode(prev)
end

local function cameraInputActive()
    return not menu.isOpen() and not core.isWorldPaused() and not I.UI.getMode()
end

local function updateCamera(dt)
    if not S.camActive or not rig or not S.metrics or not cameraInputActive() then return end
    local mx, my = input.getMouseMoveX(), input.getMouseMoveY()
    cam.relYaw = cam.relYaw + mx * C.CAMERA_SENSITIVITY
    cam.pitch = clamp(cam.pitch + my * C.CAMERA_SENSITIVITY, math.rad(C.CAMERA_MIN_PITCH), math.rad(C.CAMERA_MAX_PITCH))
    if mx ~= 0 or my ~= 0 then cam.idle = 0 else cam.idle = cam.idle + dt end
    -- Drift back behind the spider while driving and the mouse is left alone. Skipped under
    -- camera-relative steering, where recentring would curve the heading the player is aiming.
    if not S.camSteer and cam.idle > C.CAMERA_RECENTER_DELAY and math.abs(S.driveSpeed or 0) > 20 then
        cam.relYaw = angleDiff(cam.relYaw, 0) * math.exp(-dt * C.CAMERA_RECENTER_RATE)
    end
    -- Follow the rendered body (poses are applied a frame later than the simulation).
    local body = S.parts[BODY]
    local base = (body and body:isValid()) and body.position or rig.pos
    local focus = v3(base.x, base.y, rig.pos.z + cabinFloorOffset() + C.CAMERA_FOCUS_HEIGHT)
    local yaw = rig.heading + cam.relYaw
    local p = cam.pitch
    local view = v3(math.sin(yaw) * math.cos(p), math.cos(yaw) * math.cos(p), -math.sin(p))
    local pos = focus - view * cam.dist
    local hit = castSkippingParts(focus, pos)
    if hit then pos = hit.hitPos + view * 12 end
    camera.setStaticPosition(pos)
    camera.setYaw(yaw)
    camera.setPitch(p)
end

---------------------------------------------------------------------------
-- Mount / dismount sequences
---------------------------------------------------------------------------

-- All player controls are suspended while driving the walker and restored on dismount.
-- CONTROL_SWITCH.Controls is the broad lock (the classic "disable player controls"): it blocks
-- movement, activation, attacking, and opening the inventory/journal/quick-keys and right-click
-- menu, while leaving the Esc main menu and the console working. The rest are belt-and-braces:
-- Fighting/Magic also gate combat, and VanityMode isn't covered by Controls.
local LOCKED_SWITCHES = { 'Controls', 'Fighting', 'Magic', 'Jumping', 'VanityMode' }

local function lockPlayer(on)
    I.Controls.overrideMovementControls(on)
    if on then
        self.controls.movement = 0
        self.controls.sideMovement = 0
        self.controls.jump = false
    end
    if C.LOCK_PLAYER_ACTIONS then
        -- Also suppress the action-dispatch paths that are "handled in Lua" (inventory/journal/
        -- quick-keys via right-click or keys, and attack/spell/weapon toggles).
        if I.Controls.overrideUiControls then I.Controls.overrideUiControls(on) end
        if I.Controls.overrideCombatControls then I.Controls.overrideCombatControls(on) end
        for _, name in ipairs(LOCKED_SWITCHES) do
            types.Player.setControlSwitch(self, types.Player.CONTROL_SWITCH[name], not on)
        end
    end
    if C.HIDE_GAME_HUD then I.UI.setHudVisibility(not on) end
end

-- No player collision while on the seat, so the seat and cabin never shove the rider.
local function setCollision(enabled)
    core.sendGlobalEvent('Spidertron_Collision', { enabled = enabled })
end

local function startSitting()
    S.sitting = true
    S.sitWait = 0
end

local function stopSitting()
    S.sitting = false
    -- Cancel the group and drop the queue (a force-looped queued group can survive a plain
    -- cancel), so the character returns to its normal idle.
    if animation.hasGroup(self, C.SIT_ANIMATION) then animation.cancel(self, C.SIT_ANIMATION) end
    animation.clearAnimationQueue(self, true)
end


local function keepSitting(dt)
    if not S.sitting or animation.isPlaying(self, C.SIT_ANIMATION) then return end
    if animation.hasGroup(self, C.SIT_ANIMATION) then
        animation.playQueued(self, C.SIT_ANIMATION, { forceLoop = true })
    else
        S.sitWait = (S.sitWait or 0) + dt
        if S.sitWait > 2 and not S.sitWarned then
            S.sitWarned = true
            print('[Spidertron] sit animation ' .. C.SIT_ANIMATION .. ' not found; riding standing up')
        end
    end
end

-- A spot on the deck just in front of the seat, where the rider is left on dismount.
local function deckExitSpot()
    local sx, sy = 0, 0
    for _, item in ipairs(C.CABIN) do
        if item.kind == 'seat' then sx, sy = item.pos[1], item.pos[2] end
    end
    local fwd, right = headingVectors(rig.heading)
    return cabinPoint({ sx, sy + C.EXIT_DECK_FORWARD, 2 }, fwd, right, true)
end

-- Keeps the rider on the seat while riding, and does the one-shot drop onto the deck on
-- dismount. Returns where the rider should be this frame (or nil).
updateRider = function(dt, f, r, turned)
    if S.ladderExit then
        local exit = S.ladderExit
        exit.remaining = exit.remaining - dt
        if exit.remaining <= 0 then S.ladderExit = nil end
        return { pos = exit.pos, yawDelta = 0 }
    end
    -- Just dismounted: hold the rider on the deck in front of the seat for a few frames so
    -- the SetPos bridge lands them there as the body settles, then let go.
    if S.placeRider then
        S.placeHold = (S.placeHold or 0) + dt
        if S.placeHold > C.EXIT_HOLD then S.placeRider, S.placeHold = nil, nil end
        return { pos = deckExitSpot(), yawDelta = 0 }
    end

    if S.mode == 'ride' then
        keepSitting(dt)
        local yaw = turned + angleDiff(rig.heading, playerHeading()) * clamp(dt * 8, 0, 1)
        return { pos = seatPosition(f, r), yawDelta = yaw }
    end
    return nil
end

-- Finds the part supporting the player.
standingOnSpider = function()
    if not S.partIds then return false end
    local from = self.position + v3(0, 0, 16)
    local to = self.position - v3(0, 0, 48)
    local res = nearby.castRay(from, to, { collisionType = PROBE_TYPES, ignore = self })
    return res.hit and rigPartIndex(res.hitObject)
end

-- Carries a non-driving rider standing on the deck while the spider moves on its own
-- (following, settling, or an ordered move). Aetherian Airships style, but the rider's spot on
-- the deck is tracked in the body's own frame and advanced by the player's *movement input*,
-- not by their world position. That matters: the rider is repositioned through the MWScript
-- SetPos bridge, which lags a frame, and at high travel speed reading the lagged world position
-- back each frame turned that lag into accumulating backward drift -- the deck slid out from
-- under the rider and dropped them off the back. Driving the spot from input is immune to the
-- lag, and we clamp it to the deck so you can walk around freely but can't be slid off the edge.
-- A short grace bridges the still frames between steps so the carry doesn't flicker on and off.
carryRider = function(dt, ppos, oldBodyPos, oldCabinFloor, headingDelta)
    if not rig then return nil end
    local moving = flat(rig.pos - oldBodyPos):length() > 0.01
        or math.abs(rig.pos.z - oldBodyPos.z) > 1.0 or math.abs(headingDelta) > 1e-5
        or math.abs(cabinFloorOffset() - oldCabinFloor) > 1e-3
    if moving then
        if not S.carryLock then
            -- Movement starting: only grab the player if they're actually on the deck now.
            local index = standingOnSpider()
            if not index then return nil end
            local part = C.CABIN[index - cabinIndex(1) + 1]
            if part and (part.kind == 'steps' or part.kind == 'ladder') then return nil end
            local onCabin = part and part.stable or false
            -- Record where they stand now, as an offset in the body's own (right, forward, up)
            -- frame -- this is what we carry, and the only time we read their world position.
            local f0, r0 = headingVectors(rig.heading)
            local d = ppos - rig.pos
            S.carryLock = {
                onCabin = onCabin,
                x = d:dot(r0), y = d:dot(f0),
                z = d.z - (onCabin and cabinFloorOffset() or 0),
            }
        end
        S.carryGrace = C.CARRY_GRACE
    elseif S.carryLock and (S.carryGrace or 0) > 0 then
        S.carryGrace = S.carryGrace - dt -- bridge the still frames between steps
    else
        S.carryLock, S.carryGrace = nil, nil
        return nil
    end
    local L = S.carryLock
    -- Advance the deck spot by the player's own walk input (lag-immune). movement/sideMovement
    -- are relative to where the player faces; project that walk onto the deck's axes.
    local mv = self.controls.movement or 0
    local sv = self.controls.sideMovement or 0
    if mv ~= 0 or sv ~= 0 then
        local pf, pr = headingVectors(playerHeading())
        local walk = pf * mv + pr * sv
        if walk:length() > 1 then walk = walk:normalize() end
        local step = (self.controls.run and C.DECK_RUN_SPEED or C.DECK_WALK_SPEED) * dt
        local f, r = headingVectors(rig.heading)
        L.x = clamp(L.x + walk:dot(r) * step, -C.DECK_HALF, C.DECK_HALF)
        L.y = clamp(L.y + walk:dot(f) * step, -C.DECK_HALF, C.DECK_HALF)
    end
    local f, r = headingVectors(rig.heading)
    local z = L.z + (L.onCabin and cabinFloorOffset() or 0)
    local target = rig.pos + r * L.x + f * L.y + UP * z
    return { pos = target, yawDelta = headingDelta }
end

local function mount()
    if S.mode == 'burrowed' then
        ui.showMessage('Spidertron: stand it up before mounting')
        return
    end
    if S.cargoOrder then return end
    if not rig or S.mode == 'ride' then
        print(('[Spidertron] mount ignored: rig=%s mode=%s'):format(tostring(rig ~= nil), tostring(S.mode)))
        return
    end
    if flat(self.position - rig.pos):length() > C.MOUNT_RANGE then
        ui.showMessage('Spidertron: too far away to climb aboard')
        return
    end
    -- Instant mount: no climb-on sequence, the rider is placed on the seat right away.
    lockPlayer(true)
    setCollision(false)
    startSitting()
    startCamera()
    S.mode = 'ride'
    S.driveSpeed, S.turnRate = 0, 0
    if S.camSteer == nil then S.camSteer = C.CAMERA_RELATIVE_STEERING end
    S.placeRider, S.placeHold = nil, nil
    S.carryLock, S.carryGrace = nil, nil
    sound(BODY, 'servo', 1, 1.1)
    ui.showMessage('Spidertron: J raises, Y lowers, P toggles the brake, X dismounts')
end

local function dismount()
    if not rig or S.mode ~= 'ride' or S.cargoOrder or S.jump then return end
    stopSitting()
    setCollision(true)
    lockPlayer(false)
    stopCamera()
    S.mode = 'parked'
    S.placeRider, S.placeHold = true, nil
    sound(BODY, 'servo', 1, 0.75)
end

-- behind: spawn behind the player (follow catch-up) instead of in front, facing them.
local function requestSpawn(behind)
    S.spawnRequested = true
    S.parts = nil
    S.contentsIds = nil
    S.metrics = nil
    S.follow = nil
    S.burrow = nil
    S.cargoOrder, S.parkedLadderZ, S.ladderMount = nil, nil, nil
    rig = nil
    local f = headingVectors(playerHeading())
    local p = self.position + f * (behind and -C.FOLLOW_DISTANCE or C.SPAWN_DISTANCE)
    local gz = groundAt(p, p.z + C.PROBE_UP, p.z - C.PROBE_DOWN) or self.position.z
    S.spawnPos = v3(p.x, p.y, gz)
    core.sendGlobalEvent('Spidertron_Spawn', {
        player = self.object, pos = S.spawnPos, cargoDetached = S.cargoDetached,
    })
end

---------------------------------------------------------------------------
-- Handlers
---------------------------------------------------------------------------

-- Automated travel test (see scripts/spidertron_test/travel.lua). A deferred goto order,
-- applied once the walker has spawned and measured, plus a once-a-second progress line to the
-- log so the run can be judged without watching the game.
-- The walker can only travel where the world is loaded, and OpenMW only loads cells around the
-- PLAYER. So an unattended goto drives the walker off the active grid, where it loses the ground
-- and sinks through unloaded space. To actually travel, the player has to ride along -- then the
-- grid moves with them. This test mounts the player and auto-drives (tank steering) toward the
-- goal, exactly as if you were holding W and steering, until it arrives or the run ends.
local function applyTestTravel()
    local p = S.testTravelPending
    if not p or not rig or not S.metrics then return end
    if S.cargoOrder or S.mode == 'mounting' or S.mode == 'dismounting' then return end
    S.testTravelPending = nil
    if S.mode ~= 'ride' then mount() end
    if S.mode ~= 'ride' then
        -- Not close enough to board yet; retry next frame.
        S.testTravelPending = p
        return
    end
    S.camSteer = false -- tank steering so the auto-turn rotates the body toward the goal
    S.stopped, S.cabinRaised = false, true
    S.testTravel = { t0 = core.getRealTime(), last = 0, goal = v3(p.x, p.y, p.z or 500) }
    print(('[SpidertronTravel] START (riding) from (%.0f,%.0f,%.0f) -> (%.0f,%.0f,%.0f)'):format(
        rig.pos.x, rig.pos.y, rig.pos.z, p.x, p.y, p.z or 500))
end

-- Auto-drive toward the goal while riding: feed throttle/turn/run through the test-input hook
-- the same way the keyboard would, so steering, climbing, avoidance and the carry all behave
-- exactly as in a real drive. Runs before simulate() so the input lands this frame.
local function steerTestTravel()
    local tt = S.testTravel
    if not tt or not rig or S.mode ~= 'ride' then return end
    local to = flat(tt.goal - rig.pos)
    local dist = to:length()
    if dist < C.GOTO_ARRIVE then
        S.testInput = nil
        return -- arrival is reported and cleared by logTestTravel
    end
    local face = angleDiff(math.atan2(to.x, to.y), rig.heading)
    local turn = clamp(face / math.rad(25), -1, 1)
    local throttle = math.abs(face) > math.rad(70) and 0 or 1 -- turn in place when facing away
    S.testInput = { throttle = throttle, turn = turn, run = true }
end

local function logTestTravel()
    local tt = S.testTravel
    if not tt or not rig then return end
    local now = core.getRealTime()
    if now - (tt.last or 0) < 1.0 then return end
    local dt = now - (tt.last or tt.t0)
    tt.last = now
    local dist = flat(tt.goal - rig.pos):length()
    -- Moved-this-second, to tell real travel from spinning/stuck.
    local moved = tt.lastPos and flat(rig.pos - tt.lastPos):length() or 0
    tt.lastPos = rig.pos
    print(('[SpidertronTravel] t=%3.0fs pos=(%.0f,%.0f,%.0f) dist=%.0f moved/s=%.0f speed=%.0f jump=%s'):format(
        now - tt.t0, rig.pos.x, rig.pos.y, rig.pos.z, dist, moved / math.max(dt, 0.001),
        S.driveSpeed or 0, tostring(S.jump ~= nil)))
    if dist < C.GOTO_ARRIVE then
        print(('[SpidertronTravel] ARRIVED after %ds'):format(math.floor(now - tt.t0)))
        S.testInput, S.testTravel = nil, nil
    end
end

local function onUpdate(dt)
    if dt <= 0 then return end
    if not S.parts then
        if not S.spawnRequested then requestSpawn() end
        return
    end
    if not S.metrics then
        -- A spider built with a different part list (config changed since the save): rebuild.
        if #S.parts ~= thrusterIndex(LEGS) then
            print('[Spidertron] part list changed, rebuilding')
            requestSpawn()
            return
        end
        S.waitFrames = S.waitFrames + 1
        if S.waitFrames > 3 and tryMeasure() then
            local start = S.spawnPos or self.position
            local behind = S.followAfterSpawn
            S.followAfterSpawn = nil
            local height = math.max(C.CROUCH_HEIGHT, -loadBottomOffset() + C.CABIN_GROUND_CLEARANCE)
            initRig(start + UP * height, playerHeading() + (behind and 0 or math.pi))
            if behind then
                S.mode, S.crouch = 'follow', false
            else
                S.mode = 'parked'
                S.crouch = true
                ui.showMessage(S.cargoDetached and 'Spidertron ready: K to climb aboard'
                    or 'Spidertron ready: use the ladder or K to board')
            end
        elseif S.waitFrames > 300 then
            ui.showMessage('Spidertron: could not measure placeholder meshes, see log')
            S.waitFrames = 0
        end
        return
    end
    if not rig then
        local b = S.parts[BODY]
        local forward = b.rotation * v3(0, 1, 0)
        initRig(b.position + b.rotation * S.metrics.bodyCenter, math.atan2(forward.x, forward.y))
    end
    if S.followCatchup then
        -- left far behind while following: rebuild it behind the player, still following
        S.followCatchup = nil
        S.followAfterSpawn = true
        print('[Spidertron] follow: catching up with the player')
        requestSpawn(true)
        return
    end
    applyTestTravel()
    steerTestTravel()
    power.tick(dt) -- passive regen + start-of-frame snapshot, before simulate spends power
    simulate(dt)
    -- Recharge: hold the key while riding to channel your magicka into the core.
    if S.mode == 'ride' and not menu.isOpen() and not I.UI.getMode()
        and input.isKeyPressed(input.KEY[C.POWER.RECHARGE_KEY]) then
        power.refuelMagicka(dt)
    end
    power.settle(dt)
    logTestTravel()
    if S.cargoOrder then updateCargoOrder(dt) end
    if S.burrow and S.burrow.done then
        local after = finishBurrow()
        if after == 'mount' then mount()
        elseif after == 'follow' then
            S.mode, S.crouch = 'follow', false
            ui.showMessage(('Spidertron: following you (%d units)'):format(C.FOLLOW_DISTANCE))
        end
    end
end

-- Jump is a trigger (not an action) in the input API; only used while riding.
input.registerTriggerHandler('Jump', async:callback(function()
    if S.mode == 'ride' and not menu.isOpen() and S.cabinRaised and not S.stopped and not S.cargoOrder and not I.UI.getMode() then S.jumpRequested = true end
end))

local function setFollow(on)
    if S.cargoOrder then return end
    if S.mode == 'burrowed' then
        if on then stopBurrow('follow') end
        return
    end
    if not rig or not (S.mode == 'parked' or S.mode == 'follow' or S.mode == 'goto') then return end
    S.follow = nil
    S.driveSpeed, S.turnRate = 0, 0
    if on then
        S.mode, S.crouch = 'follow', false
        ui.showMessage(('Spidertron: following you (%d units)'):format(C.FOLLOW_DISTANCE))
    else
        S.mode, S.crouch = 'parked', true
        ui.showMessage('Spidertron: parked')
    end
end

-- Order it to travel to the spot you're looking at (the crosshair point on the ground).
local function orderGoto()
    if S.cargoOrder then return end
    local from = camera.getPosition()
    local dir = camera.viewportToWorldVector(util.vector2(0.5, 0.5)):normalize()
    local hit = nearby.castRay(from, from + dir * C.GOTO_MAX_RANGE, { collisionType = PROBE_TYPES, ignore = self })
    if not hit.hit then
        ui.showMessage('Spidertron: nothing in sight to travel to')
        return
    end
    -- Drop the target to the floor under the aim point, so marking a wall still gives a
    -- spot the walker can actually path to.
    local spot = hit.hitPos
    local down = nearby.castRay(spot + v3(0, 0, 50), spot - v3(0, 0, 2000),
        { collisionType = nearby.COLLISION_TYPE.World + nearby.COLLISION_TYPE.HeightMap })
    if down.hit then spot = down.hitPos end
    S.gotoTarget, S.gotoNav, S.follow = spot, nil, nil
    S.driveSpeed, S.turnRate = 0, 0
    S.mode, S.crouch = 'goto', false
    -- Release the brake and stand the cabin up so it can actually set off.
    S.stopped = false
    S.cabinRaised = true
    ui.showMessage('Spidertron: travelling to the marked spot')
end

-- Fire key: volley at the actor (or the spot) you're looking at, riding or on foot nearby.
-- `remote` (the equipped Spidertron Remote) lifts the on-foot distance limit.
local function fireAtFacing(remote)
    if S.mode == 'mounting' or S.mode == 'dismounting' then return end
    if S.mode ~= 'ride' and not remote and flat(self.position - rig.pos):length() > C.WEAPON.REMOTE_RANGE then
        ui.showMessage('Spidertron: too far away to give it orders')
        return
    end
    weapons.fireManual()
end

local function togglePark()
    if S.mode ~= 'ride' or S.cargoOrder then return end
    S.stopped = not S.stopped
    ui.showMessage(S.stopped and 'Spidertron: brake engaged' or 'Spidertron: brake released')
end

local function setCabinRaised(raised)
    if S.mode ~= 'ride' or S.cargoOrder then return end
    S.cabinRaised = raised
    sound(BODY, 'servo', 1, 0.9)
end

local function toggleCamSteer()
    if S.mode ~= 'ride' then return end
    S.camSteer = not S.camSteer
    ui.showMessage('Spidertron: steering ' .. (S.camSteer and 'camera-relative (drive any direction)'
        or 'tank (W/S move, A/D turn)'))
end

local function useConsole()
    if S.mode == 'ride' then
        S.hideControls = not S.hideControls
    else
        mount()
    end
end

local function cycleDriveProfile()
    if not rig or S.mode ~= 'ride' then return end
    local profiles = C.CABIN_DRIVE_PROFILES
    S.driveProfile = (S.driveProfile or 1) % #profiles + 1
    local profile = profiles[S.driveProfile]
    ui.showMessage(('Upgrade panel • %s (%d%% speed, %d%% turning)'):format(
        profile.name, profile.speed * 100, profile.turn * 100))
end

local function canUseCargoAccess()
    return rig and (S.mode == 'parked' or (S.burrow and S.burrow.phase == 'burrowed'))
        and S.cabinSteps == 1 and not I.UI.getMode()
end

local function useCargoLadder()
    local mount = S.ladderMount
    if not canUseCargoAccess() or not usesCargoLadder() or not mount or not mount.exit then return end
    local fwd, right = headingVectors(rig.heading)
    local top = cargoLadderTop(fwd, right)
    local fromAbove = self.position.z > (top.z + mount.foot.z) / 2
    local approach = fromAbove and top or mount.foot
    if flat(self.position - approach):length() > 125 then return end
    local destination = fromAbove and mount.exit or cabinPoint({ 0, 145, 3 }, fwd, right, true)
    S.carryLock = nil
    S.ladderExit = { pos = destination, remaining = C.EXIT_HOLD }
end

local function parkForCargo()
    S.follow, S.gotoTarget, S.gotoNav = nil, nil, nil
    S.stopped = true
    S.cabinRaised = false
    S.jumpRequested = false
end

local function cargoParked()
    return S.mode == 'ride' and S.stopped and rig.settled and not S.jump
        and math.abs(S.driveSpeed or 0) <= 0.01 and math.abs(S.turnRate or 0) <= 0.001
end

local function finishCargoOrder(message)
    parkForCargo()
    S.cargoOrder = nil
    ui.showMessage(message)
end

local function setCargoAttachment(pod, detached, drop)
    S.cargoDetached = detached
    S.partIds[S.parts[CARGO].id] = nil
    S.parts[CARGO] = pod
    S.partIds[pod.id] = not detached and CARGO or nil
    S.carryLock = nil
    S.parkedLadderZ = detached and rig.pos.z or nil
    core.sendGlobalEvent('Spidertron_CargoCoupler', { detached = detached, position = drop, pod = pod })
    finishCargoOrder(detached and 'Spidertron: cargo pod detached. Ladder deployed.'
        or 'Spidertron: cargo pod attached')
end

local function cargoAligned(order)
    return flat(order.position - rig.pos):length() <= C.CARGO_DOCK_TOLERANCE
        and math.abs(angleDiff(order.heading, rig.heading)) <= math.rad(C.CARGO_DOCK_ANGLE)
        and math.abs(S.driveSpeed or 0) <= 6 and math.abs(S.turnRate or 0) <= 0.1
end

updateCargoOrder = function(dt)
    local order = S.cargoOrder
    local pod = order.pod or S.parts[CARGO]
    if not pod or not pod:isValid() or not pod.cell then
        finishCargoOrder('Spidertron: cargo pod is unavailable')
        return
    end
    order.elapsed = order.elapsed + dt
    if order.elapsed > (order.timeout or C.CARGO_DOCK_TIMEOUT) then
        finishCargoOrder('Spidertron: could not safely finish the cargo maneuver')
        return
    end
    if order.kind == 'detach' then
        if not cargoParked() or S.cabinSteps ~= 1 then return end
        if not S.cargoGround or math.abs(pod.position.z - S.cargoGround) > 30 then
            finishCargoOrder('Spidertron: the cargo pod needs level ground to uncouple')
            return
        end
        setCargoAttachment(pod, true, v3(pod.position.x, pod.position.y, S.cargoGround + 1))
        return
    end

    if order.phase == 'waiting' then
        if not cargoParked() then return end
        S.crouch = false
        order.phase = 'approach'
    end
    if order.phase == 'approach' and cargoAligned(order) then
        rig.pos = v3(order.position.x, order.position.y, rig.pos.z)
        rig.heading = order.heading
        parkForCargo()
        order.phase = 'parking'
    end
    if order.phase == 'parking' and cargoParked() and S.cabinSteps == 1 then
        local podBottom = rig.pos.z + cabinBottomOffset() - C.CARGO_HEIGHT - C.CARGO_GAP
        if math.abs(podBottom - pod.position.z) > 35 then
            finishCargoOrder('Spidertron: uneven ground prevents the cargo coupler from lining up')
            return
        end
        setCargoAttachment(pod, false)
    end
end

local function toggleCargo()
    if not rig or S.mode ~= 'ride' then return end
    if S.cargoOrder then
        finishCargoOrder('Spidertron: cargo maneuver canceled')
        return
    end
    if not S.cargoDetached then
        S.cargoOrder = { kind = 'detach', elapsed = 0 }
        parkForCargo()
        ui.showMessage('Spidertron: parking to detach the cargo pod')
    else
        local from = camera.getPosition()
        local dir = camera.viewportToWorldVector(util.vector2(0.5, 0.5)):normalize()
        local hit = castSkippingParts(from, from + dir * C.CARGO_SEARCH_RADIUS)
        core.sendGlobalEvent('Spidertron_FindCargo', { player = self.object, aim = hit and hit.hitPos })
    end
end

local function cargoFound(pod)
    if not rig or S.mode ~= 'ride' or S.cargoOrder or not S.cargoDetached then return end
    if not pod then
        ui.showMessage('Spidertron: no cargo pod is close enough to dock')
        return
    end
    local distance = flat(pod.position - rig.pos):length()
    local doorway = pod.rotation * v3(0, 1, 0)
    -- Line up with the walker's rear toward the doorway, including older detached pods.
    local profile = C.CABIN_DRIVE_PROFILES[S.driveProfile or 1]
    local approachSpeed = math.min(145, C.DRIVE_SPEED * profile.speed)
    S.cargoOrder = { kind = 'attach', phase = 'waiting', elapsed = 0,
        timeout = C.CARGO_DOCK_TIMEOUT + distance * 1.5 / approachSpeed,
        pod = pod, position = pod.position, heading = math.atan2(-doorway.x, -doorway.y) }
    parkForCargo()
    ui.showMessage('Spidertron: lining up with the cargo pod')
end

-- Controls shown in the folding list, as { key, action } pairs (laid out in two columns).
local CONTROL_HINTS = {
    { 'J', 'Raise' }, { 'Y', 'Lower' },
    { 'P', 'Brake' }, { 'N', 'Cargo' },
    { 'V', 'Profile' }, { 'G', 'Turret' },
    { 'C', 'Steer mode' }, { 'WASD', 'Drive' },
    { 'Space', 'Jump' }, { 'E', 'Thrust' },
    { 'I', 'Fire' }, { 'X', 'Dismount' },
    { 'R', 'Recharge' }, { 'O', 'Controls' },
    { C.MENU_KEY, 'Manage' }, { C.MINING.key, 'Mine below' },
}

local function updateControlsHud()
    if S.mode ~= 'ride' or menu.isOpen() or I.UI.getMode() then
        hud.destroy()
        return
    end

    local height = S.cabinLift or 0
    local lift = height == 0 and 'Lowered' or height == 1 and 'Raised' or '. . .'
    local order = S.cargoOrder
    local cargo = order and (order.kind == 'attach' and 'Docking' or 'Uncoupling')
        or (S.cargoDetached and 'Detached' or 'Attached')
    local profile = C.CABIN_DRIVE_PROFILES[S.driveProfile or 1].name
    local speed = math.floor(math.abs(S.driveSpeed or 0) + 0.5)

    hud.render {
        title = 'SPIDERTRON',
        profile = profile,
        stats = {
            { label = 'SPEED', value = tostring(speed),
                color = speed > 0 and hud.COLOR_TEXT or hud.COLOR_DIM },
            { label = 'LIFT', value = lift,
                color = height == 1 and hud.COLOR_GOLD or hud.COLOR_DIM },
            { label = 'CARGO', value = cargo,
                color = order and hud.COLOR_GOLD or (S.cargoDetached and hud.COLOR_BAD or hud.COLOR_GOOD) },
        },
        toggles = {
            { label = 'Brake', key = 'P', on = S.stopped == true },
            { label = 'Turret', key = 'G', on = weapons.auto == true },
            { label = 'Steer', key = 'C', on = S.camSteer == true },
            { label = 'Follow', key = 'L', on = S.follow ~= nil },
            { label = 'Lights', key = C.LIGHTS_KEY, on = not S.lightsOff },
        },
        power = power.enabled() and {
            fraction = power.fraction(),
            charge = math.floor(power.charge or 0),
            capacity = math.floor(power.capacity or 0),
            rate = power.rate or 0,
            source = power.source,
        } or nil,
        -- O folds the key list away; the readout tiles and toggles stay.
        controls = (not S.hideControls) and CONTROL_HINTS or nil,
    }
end

-- True while the Spidertron Remote is worn: unlocks on-foot move/follow/attack orders.
local function remoteEquipped()
    local ok, eq = pcall(types.Actor.getEquipment, self)
    if not ok or not eq then return false end
    for _, item in pairs(eq) do
        if item and item:isValid() and item.type == types.Clothing then
            local okr, rec = pcall(types.Clothing.record, item)
            if okr and rec and rec.name == C.REMOTE_ITEM_NAME then return true end
        end
    end
    return false
end

-- On-foot commands issued through the Remote.
local function remoteCommand(key)
    if not rig then
        ui.showMessage('Spidertron: not deployed (press K / U to summon it)')
        return
    end
    if key.code == input.KEY[C.REMOTE_FOLLOW_KEY] then setFollow(S.mode ~= 'follow')
    elseif key.code == input.KEY[C.REMOTE_GOTO_KEY] then orderGoto()
    elseif key.code == input.KEY[C.REMOTE_FIRE_KEY] and not S.cargoOrder then fireAtFacing(true)
    end
end

---------------------------------------------------------------------------
-- Mining feedback HUD. The game HUD (and ui.showMessage with it) is hidden while piloting via
-- I.UI.setHudVisibility(false), so drilling progress and the result are drawn as our own
-- elements on the HUD layer, which stay visible. The progress bar is streamed from the global
-- drilling job; a short-lived toast reports the outcome.
---------------------------------------------------------------------------

local mineHud, mineHudHideAt
local mineToast, mineToastHideAt
local MINE_BAR_W, MINE_BAR_H = 200, 18

local function destroyMineHud() if mineHud then mineHud:destroy(); mineHud = nil end end
local function destroyMineToast() if mineToast then mineToast:destroy(); mineToast = nil end end

local function showMineProgress(progress, label)
    local v2 = util.vector2
    local frac = math.max(0, math.min(1, progress or 0))
    local fillW = math.floor(MINE_BAR_W * frac)
    local pct = math.floor(frac * 100 + 0.5) .. '%'
    local layout = {
        layer = 'HUD',
        template = I.MWUI.templates.boxTransparentThick or I.MWUI.templates.boxTransparent,
        props = { relativePosition = v2(0.5, 0.78), anchor = v2(0.5, 0.5) },
        content = ui.content {
            { template = I.MWUI.templates.padding, content = ui.content {
                { type = ui.TYPE.Flex, props = { horizontal = false, align = ui.ALIGNMENT.Center },
                    content = ui.content {
                        { type = ui.TYPE.Text, template = I.MWUI.templates.textNormal,
                            props = { text = ('Drilling %s'):format(label or 'ore'),
                                textColor = util.color.rgb(0.85, 0.78, 0.55) } },
                        { props = { size = v2(1, 3) } },
                        { type = ui.TYPE.Widget, props = { size = v2(MINE_BAR_W + 4, MINE_BAR_H + 4) },
                            content = ui.content {
                                { type = ui.TYPE.Image, props = { resource = ui.texture { path = 'black' },
                                    size = v2(MINE_BAR_W + 4, MINE_BAR_H + 4), position = v2(0, 0) } },
                                { type = ui.TYPE.Image, props = { resource = ui.texture { path = 'white' },
                                    color = util.color.rgb(0.85, 0.72, 0.4),
                                    size = v2(fillW, MINE_BAR_H), position = v2(2, 2) } },
                                { type = ui.TYPE.Text, template = I.MWUI.templates.textNormal,
                                    props = { text = pct, autoSize = false, size = v2(MINE_BAR_W, MINE_BAR_H),
                                        position = v2(2, 2), textAlignH = ui.ALIGNMENT.Center,
                                        textAlignV = ui.ALIGNMENT.Center, textColor = util.color.rgb(1, 1, 1) } },
                            } },
                    } },
            } },
        },
    }
    if mineHud then mineHud.layout = layout; mineHud:update() else mineHud = ui.create(layout) end
    mineHudHideAt = core.getRealTime() + 1.5
end

local function showMineToast(message)
    local v2 = util.vector2
    local layout = {
        layer = 'HUD',
        template = I.MWUI.templates.boxTransparentThick or I.MWUI.templates.boxTransparent,
        props = { relativePosition = v2(0.5, 0.72), anchor = v2(0.5, 0.5) },
        content = ui.content {
            { template = I.MWUI.templates.padding, content = ui.content {
                { type = ui.TYPE.Text, template = I.MWUI.templates.textNormal,
                    props = { text = tostring(message), textColor = util.color.rgb(0.92, 0.88, 0.7) } },
            } },
        },
    }
    if mineToast then mineToast.layout = layout; mineToast:update() else mineToast = ui.create(layout) end
    mineToastHideAt = core.getRealTime() + 3.0
end

local function mineHudTick()
    local now = core.getRealTime()
    if mineHud and mineHudHideAt and now > mineHudHideAt then destroyMineHud() end
    if mineToast and mineToastHideAt and now > mineToastHideAt then destroyMineToast() end
end

-- Display name of the ore an item id yields (e.g. "Iron Ore"), for the target overlay.
local function oreName(oreId)
    local ok, rec = pcall(function() return types.Ingredient.records[oreId] end)
    if ok and rec and rec.name and rec.name ~= '' then return rec.name end
    return 'ore'
end

-- The best minable deposit beneath the drill right now: the highest container in reach under the
-- body centre whose record maps to an ore. Returns object, oreItemId (or nil, nil).
local function findMinable()
    if not rig then return nil end
    local origin = rig.pos
    local radius2 = (C.MINING.radius or 230) ^ 2
    local best, bestZ, bestOre
    for _, obj in ipairs(nearby.containers) do
        if obj.enabled and obj.count > 0 then
            local oreId = miningOre(obj.recordId)
            if oreId then
                local d = obj.position - origin
                if d.x * d.x + d.y * d.y <= radius2 and d.z <= 80 and d.z >= -C.MINING.reach then
                    if not best or d.z > bestZ then best, bestZ, bestOre = obj, d.z, oreId end
                end
            end
        end
    end
    return best, bestOre
end

-- A persistent overlay naming the ore under the drill, shown while piloting with the drill down
-- (and not already mid-drill). Lets the pilot see there's something to mine and what it is.
local mineTargetHud, mineTargetOre, mineTargetScan
local function destroyMineTarget()
    if mineTargetHud then mineTargetHud:destroy(); mineTargetHud = nil end
    mineTargetOre = nil
end

local function showMineTarget(oreId)
    if mineTargetHud and mineTargetOre == oreId then return end
    mineTargetOre = oreId
    local v2 = util.vector2
    local layout = {
        layer = 'HUD',
        template = I.MWUI.templates.boxTransparentThick or I.MWUI.templates.boxTransparent,
        props = { relativePosition = v2(0.5, 0.44), anchor = v2(0.5, 0.5) },
        content = ui.content {
            { template = I.MWUI.templates.padding, content = ui.content {
                { type = ui.TYPE.Flex, props = { horizontal = false, align = ui.ALIGNMENT.Center },
                    content = ui.content {
                        { type = ui.TYPE.Text, template = I.MWUI.templates.textNormal,
                            props = { text = oreName(oreId) .. ' deposit',
                                textColor = util.color.rgb(0.85, 0.78, 0.55) } },
                        { type = ui.TYPE.Text, template = I.MWUI.templates.textNormal,
                            props = { text = ('Press %s to drill'):format(C.MINING.key or 'Z'),
                                textColor = util.color.rgb(0.78, 0.78, 0.78) } },
                    } },
            } },
        },
    }
    if mineTargetHud then mineTargetHud.layout = layout; mineTargetHud:update() else mineTargetHud = ui.create(layout) end
end

-- Refreshes the target overlay from a periodic scan; hides it while drilling or off the walker.
local function mineTargetTick(dt)
    mineTargetScan = (mineTargetScan or 0) - (dt or 0)
    if mineTargetScan > 0 then return end
    mineTargetScan = 0.2
    if S.mode == 'ride' and S.cargoDetached and not mineHud then
        local _, oreId = findMinable()
        if oreId then showMineTarget(oreId) else destroyMineTarget() end
    elseif mineTargetHud then
        destroyMineTarget()
    end
end

-- Mining skill, mirroring Simply Mining (SM_helpers): use the shared "mining_skill" when Skill
-- Framework has registered it, otherwise Armorer. Read here on the player so the global drilling
-- job can scale yield and drilling time, and exp is credited back the same way.
local MINING_SKILL_ID = 'mining_skill'

local function usesMiningSkill()
    if not I.SkillFramework then return false end
    local ok, stat = pcall(function() return I.SkillFramework.getSkillStat(MINING_SKILL_ID) end)
    return ok and stat ~= nil
end

local function miningSkillLevel()
    if usesMiningSkill() then
        local ok, stat = pcall(function() return I.SkillFramework.getSkillStat(MINING_SKILL_ID) end)
        if ok and stat and stat.modified then return stat.modified end
    end
    local ok, arm = pcall(function() return types.NPC.stats.skills.armorer(self).modified end)
    return (ok and arm) or 5
end

local function grantMiningExp(amount, miningSkill)
    if miningSkill and I.SkillFramework then
        pcall(function()
            I.SkillFramework.skillUsed(MINING_SKILL_ID, { skillGain = amount * 3, useType = 1, scale = nil })
        end)
    else
        pcall(function()
            I.SkillProgression.skillUsed('armorer',
                { skillGain = amount, useType = I.SkillProgression.SKILL_USE_TYPES.Armorer_Repair, scale = nil })
        end)
    end
end

local function mineBelow()
    if not rig or S.mode ~= 'ride' then return end
    if not S.cargoDetached then
        ui.showMessage('Spidertron: detach the cargo pod to use the drill.')
        return
    end
    if S.jump or S.cargoOrder or math.abs(S.driveSpeed or 0) > 1 or math.abs(S.turnRate or 0) > 0.02 then
        ui.showMessage('Spidertron: stop before mining.')
        return
    end
    -- Find the ore node under the body centre (scanning nearby.containers is far more reliable
    -- than a thin raycast: Simply Mining nodes are containers whose collision a ray often slips
    -- past, and this also tolerates the node being partly buried).
    local best = findMinable()
    if best then
        core.sendGlobalEvent('Spidertron_Mine',
            { node = best, skill = miningSkillLevel(), usesMiningSkill = usesMiningSkill() })
        return
    end
    showMineToast('Spidertron: no ore deposit beneath the drill.')
end

local function onKeyPress(key)
    if menu.isOpen() then
        if key.code == input.KEY[C.MENU_KEY] or key.code == input.KEY.Escape then
            menu.setOpen(false)
        else
            menu.handleKey(key.code) -- keyboard fallback; mouse is the primary interaction now
        end
        return
    end
    if I.UI.getMode() or core.isWorldPaused() then return end
    if S.mode == 'ride' and key.code == input.KEY[C.MENU_KEY] then
        menu.setOpen(true)
        return
    end
    if S.mode == 'ride' then
        -- Riding: we suspend the player's own controls ourselves, so these aren't gated on them.
        if key.code == input.KEY.X then dismount()
        elseif key.code == input.KEY[C.CABIN_LIFT_KEY] then setCabinRaised(true)
        elseif key.code == input.KEY[C.CABIN_LOWER_KEY] then setCabinRaised(false)
        elseif key.code == input.KEY[C.CABIN_UPGRADE_KEY] then cycleDriveProfile()
        elseif key.code == input.KEY[C.CARGO_KEY] then toggleCargo()
        elseif key.code == input.KEY.P then togglePark()
        elseif key.code == input.KEY[C.WEAPON.FIRE_KEY] and rig and not S.cargoOrder then fireAtFacing()
        elseif key.code == input.KEY[C.MINING.key] then mineBelow()
        elseif key.code == input.KEY[C.LIGHTS_KEY] then S.lightsOff = not S.lightsOff
        elseif key.code == input.KEY.G then weapons.toggleAuto()
        elseif key.code == input.KEY[C.CAM_STEER_KEY] then toggleCamSteer()
        elseif key.code == input.KEY.O then S.hideControls = not S.hideControls end
        return
    end
    -- On foot: only act when the player's normal controls are enabled, so these keys do nothing
    -- during dialogue, build mode, paralysis, or any other state that suspends player control.
    if not types.Player.getControlSwitch(self, types.Player.CONTROL_SWITCH.Controls) then return end
    if key.code == input.KEY.K then
        mount()
    elseif key.code == input.KEY.U and (S.mode == 'parked' or not rig) then
        requestSpawn()
    elseif remoteEquipped() then
        remoteCommand(key)
    end
end

return {
    -- Live tuning from the console (luap):  I.Spidertron.set('DRIVE_SPEED', 500)
    -- Values are any C.* field from config.lua; changes last until the game is restarted.
    interfaceName = 'Spidertron',
    interface = {
        set = function(key, value)
            if C[key] == nil then return 'Spidertron: unknown setting ' .. tostring(key) end
            local old = C[key]
            C[key] = value
            return ('Spidertron: %s %s -> %s'):format(key, tostring(old), tostring(value))
        end,
        get = function(key) return C[key] end,
        -- I.Spidertron.follow(true/false), I.Spidertron.followDistance(900)
        follow = function(on) setFollow(on ~= false) end,
        park = function() togglePark() end,
        -- I.Spidertron.goTo(util.vector3(x, y, z)) - order it to travel to a world point
        goTo = function(pos)
            if not rig or S.cargoOrder or S.mode == 'ride' or S.mode == 'burrowed' then
                return 'Spidertron: not available now'
            end
            S.gotoTarget, S.gotoNav, S.follow = pos, nil, nil
            S.driveSpeed, S.turnRate = 0, 0
            S.mode, S.crouch = 'goto', false
            return 'Spidertron: travelling to ' .. tostring(pos)
        end,
        followDistance = function(d)
            C.FOLLOW_DISTANCE = math.max(C.FOLLOW_MIN_DISTANCE + 100, d)
            return 'Spidertron: follow distance ' .. C.FOLLOW_DISTANCE
        end,
        config = C,
    },
    engineHandlers = {
        onUpdate = onUpdate,
        onFrame = function(dt)
            -- Close if we stopped riding, or if the menu's own Interface mode was dropped
            -- externally (e.g. the player pressed Escape). The menu owns the UI mode while open,
            -- so we check modeActive() rather than treating any UI mode as a reason to close.
            if menu.isOpen() and (S.mode ~= 'ride' or not menu.modeActive()) then menu.setOpen(false) end
            menu.render()
            updateControlsHud()
            mineHudTick()
            mineTargetTick(dt)
            -- Ask the global script to grant the Spidertron Remote once, then show its command
            -- hints whenever it is first worn (while on foot).
            if not S.remoteRequested then
                S.remoteRequested = true
                core.sendGlobalEvent('Spidertron_GrantRemote')
            end
            S.remoteCheck = (S.remoteCheck or 0) - dt
            if S.remoteCheck <= 0 then
                S.remoteCheck = 0.5
                local worn = S.mode ~= 'ride' and remoteEquipped()
                if worn and not S.remoteWorn then
                    ui.showMessage(('Spidertron Remote:  %s move   %s follow   %s fire'):format(
                        C.REMOTE_GOTO_KEY, C.REMOTE_FOLLOW_KEY, C.REMOTE_FIRE_KEY))
                end
                S.remoteWorn = worn
            end
            if S.resumeCamera and rig and cameraInputActive() then
                S.resumeCamera = false
                startCamera()
            end
            updateCamera(dt)
            local w = S.testWalk
            if w and S.mode ~= 'ride' then
                self.controls.movement = w.movement or 0
                self.controls.sideMovement = w.side or 0
                self.controls.yawChange = (w.yaw or 0) * dt
                self.controls.run = w.run or false
            end
        end,
        onMouseWheel = function(vertical)
            if S.camActive and cameraInputActive() then
                cam.dist = clamp(cam.dist - vertical * C.CAMERA_ZOOM_STEP, C.CAMERA_MIN_DISTANCE, C.CAMERA_MAX_DISTANCE)
            end
        end,
        onKeyPress = onKeyPress,
        onSave = function()
            -- mid-way through anchoring/standing up: saved as the end state
            local mode = S.mode
            if S.burrow then
                local ph = S.burrow.phase
                local goingDown = (ph == 'gather' or ph == 'rise' or ph == 'hold' or ph == 'drill' or ph == 'burrowed')
                mode = (goingDown and not S.burrow.done) and 'burrowed' or 'parked'
            elseif mode == 'goto' or mode == 'dock' then
                mode = 'parked' -- the ordered destination isn't persisted; resume parked
            end
            return { parts = S.parts, metrics = S.metrics, mode = mode, crouch = S.crouch,
                cabinLift = S.cabinLift, cabinRaised = S.cabinRaised, cabinSteps = S.cabinSteps,
                driveProfile = S.driveProfile, cargoDetached = S.cargoDetached, stopped = S.stopped,
                parkedLadderZ = S.parkedLadderZ, cargoOrder = S.cargoOrder, speedLimit = S.speedLimit, lightsOff = S.lightsOff, power = power.serialize() }
        end,
        onLoad = function(saved)
            if not saved then return end
            S.lightsOff = saved.lightsOff == true
            S.speedLimit = clamp(saved.speedLimit or 1, C.SPEED_LIMIT_MIN, 1)
            power.restore(saved.power) -- restore the battery even if the rig is rebuilt below
            if not saved.parts then return end
            S.parts = saved.parts
            S.metrics = saved.metrics
            S.cargoDetached = saved.cargoDetached == true
            if saved.cabinRaised == nil and (saved.cabinLift or 0) > 0 then saved.cabinRaised = true end
            S.parkedLadderZ, S.cargoOrder = saved.parkedLadderZ, saved.cargoOrder
            if S.cargoOrder and S.cargoOrder.phase == 'approach' then S.cargoOrder.phase = 'waiting' end
            local mode = saved.mode or 'parked'
            S.cabinLift, S.cabinRaised, S.cabinSteps = saved.cabinLift, saved.cabinRaised, saved.cabinSteps
            S.stopped = saved.stopped == true
            S.driveProfile = C.CABIN_DRIVE_PROFILES[saved.driveProfile] and saved.driveProfile or 1
            if #S.parts ~= thrusterIndex(LEGS) then
                S.metrics = nil -- rebuild older rigs and retain existing lockers
                if mode == 'ride' or mode == 'mounting' then
                    stopSitting()
                    setCollision(true)
                    lockPlayer(false)
                end
                mode = 'parked'
                S.cabinLift, S.cabinRaised, S.cabinSteps = nil, nil, nil
            end
            -- Half-finished sequences resolve to their end state.
            if mode == 'mounting' then mode = 'ride' end
            if mode == 'dismounting' or mode == 'idle' then mode = 'parked' end
            S.mode = mode
            S.crouch = (S.cabinLift or 0) == 0
            if mode == 'burrowed' then S.burrow = { phase = 'burrowed', t = 0 } end
            if mode == 'ride' then
                lockPlayer(true)
                setCollision(false)
                startSitting()
                S.resumeCamera = true -- camera calls are made from onFrame once running
            end
            S.spawnRequested = true
            S.partIds = {}
            for idx, obj in ipairs(S.parts) do
                if idx ~= CARGO or not S.cargoDetached then S.partIds[obj.id] = idx end
            end
        end,
    },
    eventHandlers = {
        Spidertron_RequestMount = mount,
        Spidertron_Console = useConsole,
        Spidertron_Upgrade = cycleDriveProfile,
        Spidertron_ClimbCargoLadder = useCargoLadder,
        Spidertron_MiningProgress = function(d) showMineProgress(d.progress, d.label) end,
        Spidertron_MineExp = function(d) grantMiningExp(d.amount, d.miningSkill) end,
        Spidertron_MiningResult = function(message)
            showMineToast(message)
            -- Let the bar linger a touch after the final strike, then clear it.
            if mineHud then mineHudHideAt = core.getRealTime() + 0.6 end
        end,
        Spidertron_CabinContents = function(ids) S.contentsIds = ids end,
        Spidertron_LegPipesReplaced = function(replaced)
            if not S.parts then return end
            for i, obj in pairs(replaced) do
                S.partIds[S.parts[i].id] = nil
                S.parts[i], S.partIds[obj.id] = obj, i
            end
        end,
        Spidertron_PodContents = function(ids) S.podContentsIds = ids end,
        Spidertron_CargoFound = cargoFound,
        Spidertron_PowerResult = function(result)
            local notice = power.finishTransaction(result)
            if notice then menu.notice = notice end
        end,
        -- Ashlander Architect sends this after replacing a preview with the placed object.
        permaObjectStore = function(obj)
            if rig and obj then core.sendGlobalEvent('Spidertron_CabinPlacement', obj) end
        end,
        -- Test hook: drive without the keyboard ({ throttle, turn, run }, or nil to release).
        -- Test hook: fire at an actor (or a point).
        Spidertron_Fire = function(data) weapons.fire(data.target, data.point) end,
        Spidertron_Park = function() togglePark() end,
        Spidertron_FireFacing = function() if rig then fireAtFacing() end end,
        Spidertron_Follow = function(data) setFollow(not data or data.on ~= false) end,
        -- Test hook: walk the player without the keyboard ({ movement, side, yaw (rad/s), run }).
        Spidertron_TestWalk = function(data) S.testWalk = data and data.movement and data or nil end,
        Spidertron_TestInput = function(data)
            S.testInput = data and (data.throttle ~= nil or data.thrust ~= nil) and data or nil
        end,
        -- Test hook: order an autopilot travel to a world point (data = { x, y, z }), applied
        -- once the walker is ready; nil clears it. Logs progress once a second.
        Spidertron_TestTravel = function(data)
            if not data or data.x == nil then S.testTravel, S.testTravelPending = nil, nil; return end
            S.testTravelPending = { x = data.x, y = data.y, z = data.z }
            print('[SpidertronTravel] order received, waiting for the walker to be ready')
        end,
        -- Jump while riding (same as the Jump key).
        Spidertron_Jump = function()
            if S.mode == 'ride' and S.cabinRaised and not S.stopped and not S.cargoOrder then
                S.jumpRequested = true
            end
        end,
        -- Same as U: rebuild in front of the player (ignored while aboard).
        Spidertron_Rebuild = function()
            if S.mode == 'parked' or S.mode == 'follow' or not rig then requestSpawn() end
        end,
        Spidertron_Spawned = function(data)
            S.cargoDetached = data.cargoDetached == true
            S.parts = data.parts
            S.partIds = {}
            for idx, obj in ipairs(S.parts) do
                if idx ~= CARGO or not S.cargoDetached then S.partIds[obj.id] = idx end
            end
            S.metrics = nil
            S.waitFrames = 0
            rig = nil
        end,
    },
}
