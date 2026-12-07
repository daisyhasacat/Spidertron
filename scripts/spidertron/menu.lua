-- Spidertron manage/configure menu: a keyboard-driven panel opened with C.MENU_KEY while riding.
-- Three tabs:
--   Fuel     -- burn soul gems / magicka-restore potions, or channel your own magicka, for power
--   Drive    -- speed limiter, auto-turret, systems readout
--   Upgrades -- spend gold on thrusters, capacity, generation and recharge
--
-- Pure front end: it reads/acts through the power module and a small context table the player
-- script supplies (gold, speed limit, turret). player.lua routes key presses here while it's
-- open and suspends driving so the nav keys don't also move the walker.

local ui = require('openmw.ui')
local util = require('openmw.util')
local I = require('openmw.interfaces')
local input = require('openmw.input')
local types = require('openmw.types')
local self = require('openmw.self')
local C = require('scripts.spidertron.config')
local power = require('scripts.spidertron.power')

local v2 = util.vector2

local COLOR_DIM = util.color.rgb(0.60, 0.54, 0.42)
local COLOR_TEXT = util.color.rgb(0.88, 0.83, 0.70)
local COLOR_GOLD = util.color.rgb(0.96, 0.81, 0.46)
local COLOR_GOOD = util.color.rgb(0.58, 0.82, 0.55)
local COLOR_BAD = util.color.rgb(0.92, 0.40, 0.30)

local TABS = { 'Fuel', 'Drive', 'Upgrades' }

local M = {
    open = false,
    tab = 1,
    sel = 1,
    rows = {}, -- rows of the current tab, rebuilt each render: { text, value, color, action, adjust }
    ctx = nil, -- set by init: { gold(), getSpeedLimit(), setSpeedLimit(f), turretOn(), toggleTurret() }
    notice = nil, -- transient status line in the footer
    element = nil,
    lastKey = nil,
}

function M.init(ctx) M.ctx = ctx end
function M.isOpen() return M.open end

---------------------------------------------------------------------------
-- Sizing / building blocks (mirrors hud.lua's Dwemer style)
---------------------------------------------------------------------------

local function screen() return ui.layers[ui.layers.indexOf('HUD')].size end
local function unit() return screen().y / 720 * (tonumber(C.HUD_SCALE) or 1) end
local function px(n) return math.floor(n * unit() + 0.5) end

local function text(s, size, color, extra)
    local props = { text = tostring(s), textSize = px(size), textColor = color or COLOR_TEXT,
        textShadow = true, textShadowColor = util.color.rgba(0, 0, 0, 0.8) }
    for k, v in pairs(extra or {}) do props[k] = v end
    return { type = ui.TYPE.Text, template = I.MWUI.templates.textNormal, props = props }
end

local function textBox(s, size, color, w, h, alignH)
    return text(s, size, color, { autoSize = false, size = v2(w, h),
        textAlignH = alignH or ui.ALIGNMENT.Start, textAlignV = ui.ALIGNMENT.Center })
end

local function gap(w, h) return { props = { size = v2(w or 0, h or 0) } } end

local function flex(horizontal, content, extra)
    local props = { horizontal = horizontal, arrange = ui.ALIGNMENT.Center, align = ui.ALIGNMENT.Center }
    for k, v in pairs(extra or {}) do props[k] = v end
    return { type = ui.TYPE.Flex, props = props, content = ui.content(content) }
end

local function padded(inner) return { template = I.MWUI.templates.padding, content = ui.content { inner } } end

---------------------------------------------------------------------------
-- Row builders per tab
---------------------------------------------------------------------------

local function fuelRows()
    local rows = {}
    local ok, mag = pcall(function() return types.Actor.stats.magicka(self) end)
    local cur = ok and mag and math.floor(mag.current or 0) or 0
    local mx = ok and mag and math.floor(mag.base or 0) or 0
    rows[#rows + 1] = {
        text = ('Channel magicka  (%d/%d)'):format(cur, mx),
        value = ('+%.0f'):format(math.max(0, math.min(power.capacity - power.charge,
            math.min(C.POWER.MAGICKA_BURST, cur) / C.POWER.MAGICKA_COST))),
        action = function()
            local u = power.burstMagicka()
            M.notice = u > 0 and ('Added %.0f power from magicka'):format(u)
                or 'No magicka to channel (or core full)'
        end,
    }
    for _, f in ipairs(power.fuelItems()) do
        local tag = f.kind == 'soul' and 'soul gem' or 'potion'
        rows[#rows + 1] = {
            text = ('%s  (%s%s)'):format(f.name, tag, f.count > 1 and (' ×' .. f.count) or ''),
            value = ('+%d'):format(f.units),
            action = function()
                M.notice = power.requestItem(f.item) and 'Converting fuel…' or 'Core full or fuel unavailable'
            end,
        }
    end
    if #rows == 1 then rows[#rows + 1] = { text = 'No soul gems or magicka potions to burn', value = '', color = COLOR_DIM } end
    return rows
end

local function driveRows()
    local rows = {}
    local lim = M.ctx.getSpeedLimit()
    rows[#rows + 1] = {
        text = 'Speed limit', value = ('%d%%'):format(math.floor(lim * 100 + 0.5)),
        adjust = function(d) M.ctx.setSpeedLimit(lim + d * 0.05) end,
    }
    rows[#rows + 1] = {
        text = 'Auto-turret', value = M.ctx.turretOn() and 'On' or 'Off',
        color = M.ctx.turretOn() and COLOR_GOOD or COLOR_DIM,
        action = function() M.ctx.toggleTurret() end,
    }
    rows[#rows + 1] = {
        text = 'Thrusters', value = power.thrustersUnlocked() and 'Online' or 'Locked (Upgrades)',
        color = power.thrustersUnlocked() and COLOR_GOOD or COLOR_BAD,
    }
    local rate = power.rate or 0
    rows[#rows + 1] = {
        text = 'Core', color = COLOR_DIM,
        value = ('%d/%d  %s%d/s'):format(math.floor(power.charge or 0), math.floor(power.capacity or 0),
            rate >= 0 and '+' or '', math.floor(rate + (rate >= 0 and 0.5 or -0.5))),
    }
    return rows
end

local UPGRADE_LIST = {
    { key = 'thrusters', name = 'Thrusters (sustained lift)' },
    { key = 'capacity', name = 'Battery capacity' },
    { key = 'regen', name = 'Power generation' },
    { key = 'recharge', name = 'Recharge rate' },
}

local function upgradeRows()
    local rows = {}
    rows[#rows + 1] = { text = 'Gold', value = ('%d'):format(M.ctx.gold()), color = COLOR_GOLD }
    for _, u in ipairs(UPGRADE_LIST) do
        local cost = power.upgradeCost(u.key)
        local owned
        if u.key == 'thrusters' then
            owned = power.thrustersUnlocked() and 'Owned' or nil
        else
            owned = ('Lv %d'):format(power.upgrades[u.key] or 0)
        end
        local value
        if not cost then value = (u.key == 'thrusters' and 'Owned') or 'MAX'
        else value = ('%s  →  %dg'):format(owned or '', cost) end
        rows[#rows + 1] = {
            text = u.name, value = value,
            color = cost and (M.ctx.gold() >= cost and COLOR_TEXT or COLOR_DIM) or COLOR_GOOD,
            action = cost and function()
                if M.ctx.gold() < cost then M.notice = 'Not enough gold'; return end
                if power.requestUpgrade(u.key) then M.notice = 'Installing upgrade…' end
            end or nil,
        }
    end
    return rows
end

local function buildRows()
    if M.tab == 1 then return fuelRows()
    elseif M.tab == 2 then return driveRows()
    else return upgradeRows() end
end

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------

local function tabBar(width)
    local cells = {}
    for i, name in ipairs(TABS) do
        local on = i == M.tab
        cells[#cells + 1] = textBox((on and '[ ' .. name .. ' ]' or name), 13,
            on and COLOR_GOLD or COLOR_DIM, math.floor(width / #TABS), px(22), ui.ALIGNMENT.Center)
    end
    return flex(true, cells)
end

local function rowWidget(row, selected, width)
    local marker = selected and '‣ ' or '  '
    local keyW = math.floor(width * 0.62)
    local line = flex(true, {
        textBox(marker .. row.text, 12, selected and COLOR_GOLD or (row.color or COLOR_TEXT), keyW, px(18)),
        textBox(row.value or '', 12, selected and COLOR_GOLD or (row.color or COLOR_TEXT),
            width - keyW, px(18), ui.ALIGNMENT.End),
    })
    if selected then
        return { template = I.MWUI.templates.boxTransparentThick, content = ui.content { padded(line) } }
    end
    return padded(line)
end

local function layout()
    local width = px(360)
    local rows = M.rows
    if M.sel > #rows then M.sel = #rows end
    if M.sel < 1 then M.sel = 1 end

    local body = { tabBar(width), gap(0, px(6)) }
    local start = math.max(1, M.sel - 8)
    for i = start, math.min(#rows, start + 8) do
        local row = rows[i]
        body[#body + 1] = rowWidget(row, i == M.sel, width)
        body[#body + 1] = gap(0, px(2))
    end

    local footer = text('Up/Down move   Left/Right adjust   Enter use   Q/E tab   ' .. C.MENU_KEY .. ' close',
        10, COLOR_DIM)

    local content = {
        flex(true, {
            textBox('SPIDERTRON  ·  MANAGE', 16, COLOR_GOLD, math.floor(width * 0.68), px(24)),
            textBox(('%d%%'):format(math.floor(power.fraction() * 100 + 0.5)), 14,
                power.fraction() > 0.2 and COLOR_GOOD or COLOR_BAD,
                width - math.floor(width * 0.68), px(24), ui.ALIGNMENT.End),
        }),
        gap(0, px(6)),
        flex(false, body, { arrange = ui.ALIGNMENT.Start }),
        gap(0, px(8)),
        text(M.notice or (#rows > 9 and ('%d / %d'):format(M.sel, #rows) or ''), 11, COLOR_TEXT),
        gap(0, px(2)),
        footer,
    }

    return {
        layer = 'Windows',
        template = I.MWUI.templates.boxTransparentThick,
        props = { relativePosition = v2(0.5, 0.5), anchor = v2(0.5, 0.5) },
        content = ui.content { padded(flex(false, content, { arrange = ui.ALIGNMENT.Start })) },
    }
end

local function fingerprint()
    local p = { M.tab, M.sel, M.notice or '', math.floor(power.fraction() * 100), screen().y }
    for _, r in ipairs(M.rows) do p[#p + 1] = (r.text or '') .. '=' .. (r.value or '') end
    return table.concat(p, '|')
end

---------------------------------------------------------------------------
-- API
---------------------------------------------------------------------------

function M.render()
    if not M.open then return end
    M.rows = buildRows()
    local key = fingerprint()
    if M.element and key == M.lastKey then return end
    M.lastKey = key
    local l = layout()
    if M.element then M.element.layout = l; M.element:update() else M.element = ui.create(l) end
end

function M.destroy()
    if M.element then M.element:destroy() end
    M.element, M.lastKey = nil, nil
end

function M.setOpen(on)
    if on == M.open then return end
    M.open = on
    if on then M.sel, M.notice = 1, nil; M.render()
    else M.destroy() end
end

function M.toggle() M.setOpen(not M.open) end

-- Handle a key while the menu is open. Returns true if it was consumed.
function M.handleKey(code)
    if not M.open then return false end
    local K = input.KEY
    if code == K.UpArrow then M.sel = M.sel - 1
    elseif code == K.DownArrow then M.sel = M.sel + 1
    elseif code == K.Q then M.tab = (M.tab - 2) % #TABS + 1; M.sel = 1
    elseif code == K.E then M.tab = M.tab % #TABS + 1; M.sel = 1
    elseif code == K.LeftArrow then local r = M.rows[M.sel]; if r and r.adjust then r.adjust(-1) end
    elseif code == K.RightArrow then local r = M.rows[M.sel]; if r and r.adjust then r.adjust(1) end
    elseif code == K.Enter then local r = M.rows[M.sel]; if r and r.action then r.action() end
    else return false end
    M.render()
    return true
end

return M
