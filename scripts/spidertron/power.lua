-- Spidertron power core. A battery that trickle-charges on its own and is drained by moving,
-- jumping, thrusting and firing. Simulated in the player script (which owns the drive loop);
-- the player script calls tick() once a frame, then draw()s for each thing it spends power on,
-- and gates those actions on canAfford()/empty(). Recharge comes from passive regen plus the
-- pilot's magicka or a burned soul gem (see refuelMagicka / requestItem).
--
-- The per-frame draws are also tallied so the HUD can show the net rate and the biggest drain.

local types = require('openmw.types')
local self = require('openmw.self')
local core = require('openmw.core')
local C = require('scripts.spidertron.config')

local function clamp(x, lo, hi) return math.max(lo, math.min(hi, x)) end

local M = {
    charge = nil, -- current power; nil until init()
    capacity = C.POWER.CAPACITY,
    rate = 0, -- net units/sec over the last frame (for the HUD)
    source = nil, -- label of the biggest drain this frame (for the HUD)
    _prev = nil, -- charge at the start of the frame
    _topDraw = 0, -- biggest single draw this frame
    _topLabel = nil,
    upgrades = { thrusters = 0, capacity = 0, regen = 0, recharge = 0 }, -- bought with gold
}

local function cfg() return C.POWER end

---------------------------------------------------------------------------
-- Upgrades: each level adds a flat bonus on top of the base (config/settings) value.
---------------------------------------------------------------------------

local function upg(name) return cfg().UPGRADES and cfg().UPGRADES[name] end

function M.capacityBonus()
    local u = upg('capacity'); return u and (M.upgrades.capacity or 0) * u.step or 0
end
function M.regenBonus()
    local u = upg('regen'); return u and (M.upgrades.regen or 0) * u.step or 0
end
function M.rechargeBonus()
    local u = upg('recharge'); return u and (M.upgrades.recharge or 0) * u.step or 0
end
function M.thrustersUnlocked() return (M.upgrades.thrusters or 0) > 0 end

-- Effective (base + upgrades) values the rest of the mod should read.
function M.maxCapacity() return cfg().CAPACITY + M.capacityBonus() end
function M.passiveRate() return cfg().PASSIVE_REGEN + M.regenBonus() end
function M.magickaRate() return cfg().MAGICKA_RATE + M.rechargeBonus() end

-- Cost to buy the next level of an upgrade (nil if maxed / unknown).
function M.upgradeCost(name)
    local u = upg(name)
    if not u then return nil end
    if name == 'thrusters' then
        if M.thrustersUnlocked() then return nil end
        return u.cost
    end
    local lvl = M.upgrades[name] or 0
    if lvl >= (u.maxLevel or 0) then return nil end
    return math.floor(u.baseCost * (u.costMul or 1) ^ lvl + 0.5)
end

-- Apply a purchased upgrade (the caller has already taken the gold).
function M.buyUpgrade(name)
    if name == 'thrusters' then M.upgrades.thrusters = 1
    else M.upgrades[name] = (M.upgrades[name] or 0) + 1 end
    M.init()
end

-- Start a new battery (or leave an existing/loaded one alone).
function M.init()
    M.capacity = M.maxCapacity()
    if M.charge == nil then
        M.charge = cfg().START_FULL and M.capacity or 0
    end
    M.charge = clamp(M.charge, 0, M.capacity)
end

function M.enabled() return cfg().ENABLED ~= false and M.charge ~= nil end
function M.fraction() return M.capacity > 0 and (M.charge or 0) / M.capacity or 0 end
function M.empty() return (M.charge or 0) <= 0 end
function M.full() return (M.charge or 0) >= M.capacity end
function M.canAfford(amount) return not M.enabled() or (M.charge or 0) >= amount end

function M.add(amount)
    if not M.enabled() then return end
    M.charge = clamp((M.charge or 0) + amount, 0, M.capacity)
end

-- Spend power on something, tagged with a label for the HUD. Takes whatever is left if the draw
-- is more than the charge; returns true only if it was covered in full. With power disabled,
-- everything is free.
function M.draw(amount, label)
    if not M.enabled() or amount <= 0 then return true end
    if amount > M._topDraw then M._topDraw, M._topLabel = amount, label end
    local had = M.charge
    M.charge = clamp(M.charge - amount, 0, M.capacity)
    return had >= amount
end

-- Called once at the top of the frame: snapshot, reset the drain tally, apply passive regen.
function M.tick(dt)
    if not M.enabled() then return end
    M.capacity = M.maxCapacity() -- follow live settings + upgrades
    M.charge = clamp(M.charge, 0, M.capacity)
    M._prev = M.charge
    M._topDraw, M._topLabel = 0, nil
    if dt > 0 then M.add(M.passiveRate() * dt) end
end

-- Called once at the end of the frame: work out the net rate and dominant drain for the HUD.
function M.settle(dt)
    if not M.enabled() or not M._prev or dt <= 0 then return end
    M.rate = (M.charge - M._prev) / dt
    M.source = M._topLabel
end

---------------------------------------------------------------------------
-- Recharging
---------------------------------------------------------------------------

-- Channel the pilot's magicka into the core (call each frame the recharge key is held). Returns
-- the battery units added this frame, or 0.
function M.refuelMagicka(dt)
    if not M.enabled() or M.full() or dt <= 0 then return 0 end
    local ok, mag = pcall(function() return types.Actor.stats.magicka(self) end)
    if not ok or not mag then return 0 end
    local have = mag.current or 0
    if have <= 0 then return 0 end
    local room = (M.capacity - M.charge)
    local units = math.min(M.magickaRate() * dt, room, have / math.max(cfg().MAGICKA_COST, 1e-6))
    if units <= 0 then return 0 end
    mag.current = have - units * cfg().MAGICKA_COST
    M.add(units)
    return units
end

-- One-shot magicka draw (the manage-menu "channel magicka" pick): convert up to MAGICKA_BURST
-- of the pilot's magicka into power at once. Returns units added.
function M.burstMagicka()
    if not M.enabled() or M.full() then return 0 end
    local ok, mag = pcall(function() return types.Actor.stats.magicka(self) end)
    if not ok or not mag or (mag.current or 0) <= 0 then return 0 end
    local room = (M.capacity - M.charge)
    local units = math.min(cfg().MAGICKA_BURST / cfg().MAGICKA_COST, room, mag.current / cfg().MAGICKA_COST)
    if units <= 0 then return 0 end
    mag.current = mag.current - units * cfg().MAGICKA_COST
    M.add(units)
    return units
end

-- How much power a given inventory item is worth as fuel, and what kind it is. Returns
-- units (>0) and a kind string ('soul' or 'potion'), or nil if it isn't fuel.
local fuelValue = require('scripts.spidertron.fuel')

-- List everything in the pilot's inventory that can be burned for power, with its name, kind,
-- per-item power value and stack count. Used to populate the manage-menu Fuel tab.
function M.fuelItems()
    local out = {}
    local ok, inv = pcall(function() return types.Actor.inventory(self) end)
    if not ok or not inv then return out end
    for _, item in ipairs(inv:getAll()) do
        local units, kind = fuelValue(item)
        if units and units > 0 then
            local name = item.recordId
            pcall(function() name = item.type.records[item.recordId].name or name end)
            out[#out + 1] = { item = item, name = name, kind = kind,
                units = math.floor(units + 0.5), count = item.count or 1 }
        end
    end
    table.sort(out, function(a, b) return a.units < b.units end)
    return out
end

function M.requestItem(item)
    if M.pending or not M.enabled() or M.full() or not item or not item:isValid() or item.count < 1 then return false end
    local units = fuelValue(item)
    if not units or units <= 0 then return false end
    M.pending = 'fuel'
    core.sendGlobalEvent('Spidertron_PowerTransaction', { item = item })
    return true
end

function M.requestUpgrade(name)
    local cost = M.upgradeCost(name)
    if M.pending or not cost then return false end
    M.pending = name
    core.sendGlobalEvent('Spidertron_PowerTransaction', { upgrade = name, cost = cost })
    return true
end

function M.finishTransaction(result)
    local pending = M.pending
    M.pending = nil
    if not pending or result.kind ~= pending then return nil end
    if not result.ok then return pending == 'fuel' and 'Fuel item unavailable' or 'Not enough gold' end
    if pending == 'fuel' then
        local factor = result.fuelKind == 'soul' and cfg().SOULGEM_FACTOR or cfg().POTION_FACTOR
        local added = math.min(result.units * factor, M.capacity - M.charge)
        M.add(added)
        return ('Added %.0f power'):format(added)
    end
    M.buyUpgrade(pending)
    return 'Upgrade installed'
end

---------------------------------------------------------------------------
-- Persistence (called from the player script's onSave / onLoad)
---------------------------------------------------------------------------

function M.serialize() return { charge = M.charge, upgrades = M.upgrades } end

function M.restore(saved)
    if saved then M.charge = saved.charge end
    if saved and saved.upgrades then
        for k, v in pairs(saved.upgrades) do M.upgrades[k] = v end
    else
        M.upgrades.thrusters = 1 -- existing Spidertrons already shipped with thrusters
    end
    M.init()
end

return M
