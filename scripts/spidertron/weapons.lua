-- Spidertron weapons: guided magic bolts launched from the top of the cabin.
--
-- Simulated here in the player script (raycasts are only available in local scripts); the
-- global script moves the bolt objects and plays the launch/impact effects (see global.lua).
--
-- Each bolt is fired upward out of the roof, then guided to its target:
--   * line of sight clear      -> straight in
--   * blocked                  -> arc over the obstacle (several heights tried)
--   * still blocked            -> follow a navmesh path to the target at flying height
--   * something in the way     -> steer along its surface (feeler ray ahead of the bolt)
-- Turn rate is limited, so bolts curve rather than snap. A bolt explodes when it reaches
-- the target or hits anything; nearby hostiles take splash damage.

local nearby = require('openmw.nearby')
local self = require('openmw.self')
local types = require('openmw.types')
local util = require('openmw.util')
local core = require('openmw.core')
local camera = require('openmw.camera')
local ui = require('openmw.ui')
local C = require('scripts.spidertron.config')
local power = require('scripts.spidertron.power')

local W = C.WEAPON
local v3 = util.vector3
local UP = v3(0, 0, 1)
local CT = nearby.COLLISION_TYPE
local SOLID = CT.World + CT.HeightMap + CT.Door
local SOLID_AND_ACTORS = SOLID + CT.Actor

local M = {
    projectiles = {}, -- id -> bolt state
    nextId = 1,
    cooldown = 0,
    queue = {}, -- shots of the current volley still to fire: { t, target, point }
    auto = W.AUTO_FIRE,
    aggro = {}, -- actor id -> { obj, t }: actors that hit the player recently
    fx = {}, -- launch/explode events for the global script, sent with the pose
}

local ctx -- set by M.init: { isPart(obj), muzzle(), bodyPos() }

local function now() return core.getSimulationTime() end

-- Ray that passes through the spider's own parts and the player.
local function cast(from, to, types_)
    local a = from
    for _ = 1, 5 do
        local hit = nearby.castRay(a, to, { collisionType = types_ or SOLID, ignore = self.object })
        if not hit.hit then return nil end
        local o = hit.hitObject
        if not (o and (ctx.isPart(o) or o == self.object)) then return hit end
        local dir = (to - a)
        local len = dir:length()
        if len < 1 then return nil end
        a = hit.hitPos + dir / len * 20
    end
    return nil
end

local function clear(a, b) return cast(a, b) == nil end

local function aimPoint(target)
    local ok, box = pcall(function() return target:getBoundingBox() end)
    if ok and box then return box.center + UP * (box.halfSize.z * 0.2) end
    return target.position + UP * 80
end

local function alive(target)
    if not (target and target:isValid() and target.count > 0) then return false end
    if types.Actor.objectIsInstance(target) then return not types.Actor.isDead(target) end
    return true
end

---------------------------------------------------------------------------
-- Targets
---------------------------------------------------------------------------

function M.isHostile(a)
    if a == self.object or not alive(a) or not types.Actor.objectIsInstance(a) then return false end
    local mem = M.aggro[a.id]
    if mem and now() - mem.t < W.AGGRO_MEMORY then return true end
    if types.Actor.getStance(a) ~= types.Actor.STANCE.Nothing then
        local ok, fight = pcall(function() return types.Actor.stats.ai.fight(a).modified end)
        if ok and fight >= W.HOSTILE_FIGHT then return true end
    end
    return false
end

-- Friendly-fire block: may we fire on / damage this actor? A peaceful NPC is off limits
-- (they have to be fighting you -- a recent attacker, or weapon drawn with high Fight -- to
-- count as hostile). Creatures are always fair game. W.FRIENDLY_FIRE = true disables the block.
function M.canTarget(a)
    if a == self.object or not alive(a) or not types.Actor.objectIsInstance(a) then return false end
    if W.FRIENDLY_FIRE then return true end
    if types.NPC.objectIsInstance(a) then return M.isHostile(a) end
    return true
end

-- Called from the player's onHit handler: remember who attacked us.
function M.onPlayerHit(attack)
    local a = attack and attack.attacker
    if a and a ~= self.object and a:isValid() then M.aggro[a.id] = { obj = a, t = now() } end
end

local function nearestHostile(from)
    local best, bestD = nil, W.RANGE
    for _, a in ipairs(nearby.actors) do
        if M.isHostile(a) then
            local d = (a.position - from):length()
            if d < bestD then best, bestD = a, d end
        end
    end
    return best
end

-- What the crosshair points at (riding camera): an actor near the line of sight, or a spot.
-- Third return value is a protected actor the crosshair sits directly on but friendly fire
-- won't let us shoot, so the caller can hold fire and say why instead of lobbing a bolt past
-- them at the scenery behind.
local function crosshairTarget()
    local from = camera.getPosition()
    local dir = camera.viewportToWorldVector(util.vector2(0.5, 0.5)):normalize()
    local hit = cast(from, from + dir * W.RANGE, SOLID_AND_ACTORS)
    if hit and hit.hitObject and types.Actor.objectIsInstance(hit.hitObject) then
        if M.canTarget(hit.hitObject) then return hit.hitObject, nil end
        return nil, nil, hit.hitObject -- aimed straight at someone we won't fire on
    end
    local best, bestA = nil, math.rad(W.AIM_CONE)
    for _, a in ipairs(nearby.actors) do
        if M.canTarget(a) then
            local to = aimPoint(a) - from
            local d = to:length()
            if d < W.RANGE and d > 1 then
                local ang = math.acos(math.max(-1, math.min(1, to:dot(dir) / d)))
                if ang < bestA then best, bestA = a, ang end
            end
        end
    end
    if best then return best, nil end
    return nil, hit and hit.hitPos or (from + dir * W.RANGE * 0.5)
end

---------------------------------------------------------------------------
-- Guidance
---------------------------------------------------------------------------

-- Turn unit vector `a` toward unit vector `b` by at most `maxAngle` radians.
local function rotateToward(a, b, maxAngle)
    local c = math.max(-1, math.min(1, a:dot(b)))
    local ang = math.acos(c)
    if ang <= maxAngle or ang < 1e-4 then return b end
    if ang > math.pi - 1e-3 then -- opposite: turn about any perpendicular
        local perp = math.abs(a.z) < 0.9 and a:cross(UP):normalize() or a:cross(v3(1, 0, 0)):normalize()
        b = (a * math.cos(maxAngle * 2) + perp * math.sin(maxAngle * 2)):normalize()
        ang = math.acos(math.max(-1, math.min(1, a:dot(b))))
        if ang <= maxAngle then return b end
    end
    local t = maxAngle / ang
    local s = math.sin(ang)
    return (a * (math.sin((1 - t) * ang) / s) + b * (math.sin(t * ang) / s)):normalize()
end

local function groundBelow(p)
    local hit = nearby.castRay(p, p - UP * 5000, { collisionType = CT.World + CT.HeightMap })
    return hit.hit and hit.hitPos or p
end

-- Plan a flight path (list of points ending at the goal) from the bolt to its goal.
local function plan(b, goal)
    if clear(b.pos, goal) then
        b.path, b.route = { goal }, 'direct'
        return
    end
    -- over the top: arcs of increasing height through a point above the middle
    local mid = (b.pos + goal) * 0.5
    local base = math.max(b.pos.z, goal.z)
    for _, h in ipairs(W.ARC_HEIGHTS) do
        local via = v3(mid.x, mid.y, base + h)
        if clear(b.pos, via) and clear(via, goal) then
            b.path, b.route = { via, goal }, 'arc'
            return
        end
    end
    -- round: navmesh path to the target, at flying height
    local from = groundBelow(b.pos)
    local ok, status, path = pcall(nearby.findPath, from, groundBelow(goal))
    if ok and path and #path > 1 and (status == nearby.FIND_PATH_STATUS.Success
        or status == nearby.FIND_PATH_STATUS.PartialPath) then
        b.path = {}
        for i = 2, #path do b.path[#b.path + 1] = path[i] + UP * W.FLY_HEIGHT end
        b.path[#b.path + 1] = goal
        b.route = 'navmesh'
        return
    end
    -- nothing found yet: climb and look again
    b.path, b.route = { b.pos + UP * 600, goal }, 'climb'
end

local function goalOf(b)
    if b.target and alive(b.target) then
        b.point = aimPoint(b.target)
    elseif b.target then
        b.target = nil -- died on the way: finish at its last position
    end
    return b.point
end

---------------------------------------------------------------------------
-- Firing and explosions
---------------------------------------------------------------------------

local function launch(target, point)
    local muzzle = ctx.muzzle()
    if not muzzle then return end
    local id = M.nextId
    M.nextId = M.nextId + 1
    local goal = target and aimPoint(target) or point
    M.projectiles[id] = {
        id = id, pos = muzzle, dir = UP, speed = W.LAUNCH_SPEED, t = 0,
        target = target, point = goal, replan = 0,
    }
    M.fx[#M.fx + 1] = { kind = 'launch', id = id, pos = muzzle }
end

local function explode(b, pos, hitObj)
    M.projectiles[b.id] = nil
    -- the target (if reached) plus any hostiles in the blast take damage
    local hurt = {}
    if hitObj and M.canTarget(hitObj) then
        hurt[hitObj.id] = { obj = hitObj, f = 1 }
    end
    if b.target and alive(b.target) and (aimPoint(b.target) - pos):length() < W.SPLASH_RADIUS then
        hurt[b.target.id] = { obj = b.target, f = 1 }
    end
    for _, a in ipairs(nearby.actors) do
        if not hurt[a.id] and M.isHostile(a) then
            local d = (aimPoint(a) - pos):length()
            if d < W.SPLASH_RADIUS then hurt[a.id] = { obj = a, f = W.SPLASH_FACTOR * (1 - d / W.SPLASH_RADIUS) } end
        end
    end
    for _, h in pairs(hurt) do
        h.obj:sendEvent('Hit', {
            attacker = self.object, successful = true, sourceType = 'magic', strength = 1,
            damage = { health = W.DAMAGE * h.f }, hitPos = pos,
        })
    end
    M.fx[#M.fx + 1] = { kind = 'explode', id = b.id, pos = pos, target = hitObj or b.target }
    if C.DEBUG_WEAPONS then
        print(('[Spidertron] bolt %d exploded after %.2fs routes=%s peak=%.0f at=%s hit=%s'):format(b.id, b.t,
            tostring(b.routes), b.maxZ or 0, tostring(pos), hitObj and hitObj.recordId or 'nothing'))
    end
end

-- Start a volley at a target actor (or a point, if target is nil). Manual fire has no
-- rate limit (volleys can overlap); the auto-turret waits W.TURRET_COOLDOWN between volleys.
function M.fire(target, point, turret)
    -- Power gate: a volley costs DRAIN_ROCKET per bolt. The turret just holds fire when low;
    -- manual fire says why (but not for the turret, which fires constantly).
    local cost = (C.POWER.DRAIN_ROCKET or 0) * W.VOLLEY
    if not power.canAfford(cost) then
        if not turret then ui.showMessage('Spidertron: not enough power to fire') end
        return false
    end
    if turret then
        if M.cooldown > 0 then return false end
        M.cooldown = W.TURRET_COOLDOWN
    end
    power.draw(cost, 'Rockets')
    for k = 1, W.VOLLEY do
        M.queue[#M.queue + 1] = { t = (k - 1) * W.VOLLEY_INTERVAL, target = target, point = point }
    end
    return true
end

-- Manual fire (riding or remote): at whatever the crosshair points at. Friendly fire holds
-- the shot if you're aiming straight at an NPC who isn't fighting you.
function M.fireManual()
    local target, point, blocked = crosshairTarget()
    if blocked then
        local ok, name = pcall(function() return types.NPC.record(blocked).name end)
        ui.showMessage(('Spidertron: holding fire -- %s isn\'t hostile'):format(
            (ok and name and name ~= '') and name or 'that target'))
        return false
    end
    if target and types.Actor.objectIsInstance(target) then M.aggro[target.id] = { obj = target, t = now() } end
    return M.fire(target, point)
end

function M.toggleAuto()
    M.auto = not M.auto
    return M.auto
end

---------------------------------------------------------------------------
-- Update (call every frame from the player script)
---------------------------------------------------------------------------

local function updateBolt(b, dt)
    b.t = b.t + dt
    if b.t > W.LIFETIME then
        explode(b, b.pos, nil)
        return
    end
    local goal = goalOf(b)
    local desired
    if b.t < W.LAUNCH_TIME then
        desired = b.dir -- leaving the roof: fly straight up first
    else
        b.replan = b.replan - dt
        if b.replan <= 0 or not b.path then
            b.replan = W.REPLAN
            plan(b, goal)
            if b.route ~= b.lastRoute then
                b.routes = (b.routes and (b.routes .. '>') or '') .. b.route
                b.lastRoute = b.route
            end
        end
        b.path[#b.path] = goal
        -- waypoints reached (or skippable) are dropped
        while #b.path > 1 and ((b.path[1] - b.pos):length() < W.WAYPOINT_RADIUS) do table.remove(b.path, 1) end
        local to = b.path[1] - b.pos
        desired = to:length() > 1 and to:normalize() or b.dir
        -- feeler: steer along whatever is ahead
        local look = b.speed * W.LOOKAHEAD + 60
        local hit = cast(b.pos, b.pos + b.dir * look)
        if hit and hit.hitNormal and (hit.hitPos - goal):length() > W.HIT_RADIUS then
            local n = hit.hitNormal
            local slide = desired - n * desired:dot(n)
            desired = (slide + n * W.AVOID_PUSH):normalize()
        end
    end
    local turn = math.rad(b.t < W.LAUNCH_TIME + 0.3 and W.TURN_RATE_LAUNCH or W.TURN_RATE) * dt
    b.dir = rotateToward(b.dir, desired, turn)
    local maxSpeed = b.t < W.LAUNCH_TIME and W.LAUNCH_SPEED or W.SPEED
    b.speed = math.min(maxSpeed, b.speed + W.ACCEL * dt)
    local nextPos = b.pos + b.dir * (b.speed * dt)
    -- anything along this frame's flight?
    local hit = cast(b.pos, nextPos, SOLID_AND_ACTORS)
    if hit then
        explode(b, hit.hitPos, hit.hitObject)
        return
    end
    b.pos = nextPos
    b.maxZ = math.max(b.maxZ or b.pos.z, b.pos.z)
    if (goal - b.pos):length() < W.HIT_RADIUS then explode(b, b.pos, b.target) end
end

function M.update(dt, active)
    M.cooldown = math.max(0, M.cooldown - dt)
    -- forget old attackers
    local t = now()
    for id, mem in pairs(M.aggro) do
        if t - mem.t > W.AGGRO_MEMORY or not alive(mem.obj) then M.aggro[id] = nil end
    end
    -- volley shots due
    for i = #M.queue, 1, -1 do
        local q = M.queue[i]
        q.t = q.t - dt
        if q.t <= 0 then
            table.remove(M.queue, i)
            if active and (not q.target or alive(q.target)) then launch(q.target, q.point) end
        end
    end
    -- turret
    if active and M.auto and M.cooldown <= 0 then
        local body = ctx.bodyPos()
        local target = body and nearestHostile(body)
        if target then M.fire(target, nil, true) end
    end
    for _, b in pairs(M.projectiles) do updateBolt(b, dt) end
end

-- Bolt positions/orientations for the pose event, and the pending effects.
function M.poseData()
    local out = nil
    for id, b in pairs(M.projectiles) do
        out = out or {}
        -- Clear the narrow shaft at launch, then expand to the full flight size.
        local growth = math.max(0, math.min(1, (b.t - 0.04) / 0.12))
        local scale = W.BOLT_SCALE * (W.LAUNCH_MODEL_SCALE + (1 - W.LAUNCH_MODEL_SCALE) * growth)
        out[id] = { pos = b.pos, dir = b.dir, scale = scale }
    end
    return out
end

function M.takeFx()
    if #M.fx == 0 then return nil end
    local fx = M.fx
    M.fx = {}
    return fx
end

function M.clear()
    M.projectiles, M.queue = {}, {}
end

function M.init(context) ctx = context end

return M
