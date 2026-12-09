-- Spidertron manage/configure menu: a mouse-driven, tab-navigated panel opened with C.MENU_KEY
-- while riding. Styled to match Morrowind's own windows (native MWUI box background and font
-- colours). Opening it puts the game into the engine Interface mode, so the cursor appears and
-- the world pauses; closing drops the mode again. Keyboard navigation still works as a fallback.
--
-- Three tabs:
--   Fuel     -- burn soul gems / magicka-restore potions, or channel your magicka, for power
--   Drive    -- speed limiter, auto-turret, systems readout
--   Upgrades -- spend gold on thrusters, capacity, generation and recharge
--
-- Pure front end: it reads/acts through the power module (requestItem / requestUpgrade run as
-- global transactions, their result arriving back as M.notice) and a small context table the
-- player script supplies (gold, speed limit, turret).

local ui = require('openmw.ui')
local util = require('openmw.util')
local async = require('openmw.async')
local core = require('openmw.core')
local input = require('openmw.input')
local types = require('openmw.types')
local self = require('openmw.self')
local I = require('openmw.interfaces')
local C = require('scripts.spidertron.config')
local power = require('scripts.spidertron.power')

local v2 = util.vector2

-- Native Morrowind font palette (from the game's GMST settings), with sane fallbacks.
local function gmstColor(name, r, g, b)
    local ok, s = pcall(core.getGMST, name)
    if ok and type(s) == 'string' and s ~= '' then
        local okc, c = pcall(util.color.commaString, s)
        if okc and c then return c end
    end
    return util.color.rgb(r, g, b)
end
local COLOR_TEXT   = gmstColor('FontColor_color_normal', 0.79, 0.64, 0.38)
local COLOR_OVER   = gmstColor('FontColor_color_normal_over', 0.87, 0.78, 0.62)
local COLOR_GOLD   = gmstColor('FontColor_color_header', 0.87, 0.76, 0.49)
local COLOR_ACTIVE = gmstColor('FontColor_color_active', 0.38, 0.44, 0.79)
local COLOR_DIM    = gmstColor('FontColor_color_disabled', 0.60, 0.50, 0.35)
local COLOR_GOOD   = gmstColor('FontColor_color_fatigue', 0.42, 0.75, 0.34)
local COLOR_BAD    = gmstColor('FontColor_color_negative', 0.80, 0.22, 0.18)

local TABS = { 'Fuel', 'Drive', 'Upgrades' }

local M = {
    open = false,
    tab = 1,
    sel = 1, -- keyboard cursor
    hover = nil, -- id of the element under the mouse
    rows = {}, -- current tab rows: { text, value, color, action, adjust }
    ctx = nil, -- { gold(), getSpeedLimit(), setSpeedLimit(f), turretOn(), toggleTurret() }
    notice = nil, -- transient status line (also set by player.lua on transaction results)
    element = nil,
    lastKey = nil,
    _mode = false, -- whether we currently hold the engine Interface mode
}

function M.init(ctx) M.ctx = ctx end
function M.isOpen() return M.open end

---------------------------------------------------------------------------
-- Native-styled building blocks. Mirrors LuaMultiMark's "Morrowind" style so
-- this reads like the game's own service windows (e.g. Travel): a thick box
-- frame, vanilla framed buttons built from the menu_button_frame textures, a
-- boxed list, blue "active" selection and bright-sand hover. Sizes are raw
-- logical pixels (the engine scales the Windows layer), as in MultiMark.
---------------------------------------------------------------------------

local function screen() return ui.layers[ui.layers.indexOf('HUD')].size end

local ALIGN_MID, ALIGN_END = ui.ALIGNMENT.Center, ui.ALIGNMENT.End
local S = { width = 340, pad = 10, titleH = 24, subH = 20, rowH = 20, btnH = 24, gap = 6 }

local function tex(path) return ui.texture { path = path } end
local FRAME = {
    tl = tex('textures/menu_button_frame_top_left_corner.dds'),
    tr = tex('textures/menu_button_frame_top_right_corner.dds'),
    bl = tex('textures/menu_button_frame_bottom_left_corner.dds'),
    br = tex('textures/menu_button_frame_bottom_right_corner.dds'),
    t  = tex('textures/menu_button_frame_top.dds'),
    b  = tex('textures/menu_button_frame_bottom.dds'),
    l  = tex('textures/menu_button_frame_left.dds'),
    r  = tex('textures/menu_button_frame_right.dds'),
}

local function text(str, color, props)
    props = props or {}
    props.text = tostring(str or '')
    props.textColor = color or COLOR_TEXT
    return { type = ui.TYPE.Text, template = I.MWUI.templates.textNormal, props = props }
end

local function image(resource, position, size, extra)
    local props = { resource = resource, position = position, size = size }
    for k, v in pairs(extra or {}) do props[k] = v end
    return { type = ui.TYPE.Image, props = props }
end

local function widget(position, size, content, extra)
    local layout = { type = ui.TYPE.Widget, props = { position = position, size = size },
        content = ui.content(content or {}) }
    for k, v in pairs(extra or {}) do layout[k] = v end
    return layout
end

-- Mouse events for an interactive widget, tracked by `id` so the next render can brighten it.
local function clickEvents(id, onClick)
    return {
        mouseClick = async:callback(function() if onClick then onClick() end; M.render() end),
        focusGain = async:callback(function() M.hover = id; M.render() end),
        focusLoss = async:callback(function() if M.hover == id then M.hover = nil; M.render() end end),
    }
end

local function hovered(id) return M.hover == id end

-- Measures a UTF-8 label at the vanilla font's ~9px advance (counts code points).
local function textWidth(str) return select(2, tostring(str):gsub('[^\128-\191]', '')) * 9 end
local function buttonWidth(label, minW) return math.max(minW or 56, textWidth(label) + 16) end

-- A vanilla MW_Button: the eight frame textures around a centred label that brightens on hover.
-- onClick = nil draws it inert and greyed. opts: width, height, color (overrides the label tint,
-- e.g. blue for the active tab). Returns the layout and its width.
local function button(id, label, position, onClick, opts)
    opts = opts or {}
    local w = opts.width or buttonWidth(label, opts.minW)
    local h = opts.height or S.btnH
    local color
    if not onClick then color = COLOR_DIM
    elseif hovered(id) then color = COLOR_OVER
    else color = opts.color or COLOR_TEXT end
    local node = widget(position, v2(w, h), {
        image(FRAME.tl, v2(0, 0), v2(4, 4)),
        image(FRAME.t,  v2(4, 0), v2(w - 8, 4), { tileH = true }),
        image(FRAME.tr, v2(w - 4, 0), v2(4, 4)),
        image(FRAME.l,  v2(0, 4), v2(4, h - 8), { tileV = true }),
        image(FRAME.r,  v2(w - 4, 4), v2(4, h - 8), { tileV = true }),
        image(FRAME.bl, v2(0, h - 4), v2(4, 4)),
        image(FRAME.b,  v2(4, h - 4), v2(w - 8, 4), { tileH = true }),
        image(FRAME.br, v2(w - 4, h - 4), v2(4, 4)),
        text(label, color, { relativePosition = v2(0.5, 0.5), anchor = v2(0.5, 0.5) }),
    })
    if onClick then node.events = clickEvents(id, onClick) end
    return node, w
end

---------------------------------------------------------------------------
-- Row builders per tab (data only; presentation happens in layout)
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
            text = ('%s  (%s%s)'):format(f.name, tag, f.count > 1 and (' x' .. f.count) or ''),
            value = ('+%d'):format(f.units),
            action = function()
                M.notice = power.requestItem(f.item) and 'Converting fuel...' or 'Core full or fuel unavailable'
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
        if u.key == 'thrusters' then owned = power.thrustersUnlocked() and 'Owned' or nil
        else owned = ('Lv %d'):format(power.upgrades[u.key] or 0) end
        local value
        if not cost then value = (u.key == 'thrusters' and 'Owned') or 'MAX'
        else value = ('%s  ->  %dg'):format(owned or '', cost) end
        rows[#rows + 1] = {
            text = u.name, value = value,
            color = cost and (M.ctx.gold() >= cost and COLOR_TEXT or COLOR_DIM) or COLOR_GOOD,
            action = cost and function()
                if M.ctx.gold() < cost then M.notice = 'Not enough gold'; return end
                if power.requestUpgrade(u.key) then M.notice = 'Installing upgrade...' end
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

-- One sand-coloured prompt under the tabs, like the Travel window's "Select a destination:".
local SUBTITLE = {
    'Convert items or your own magicka into power',
    'Tune the walker\'s drive systems',
    'Spend gold to improve the walker',
}

-- A single list line inside the boxed list: label at the left, value at the right. Selection is
-- the vanilla blue "active" colour and hover the bright-sand "over" colour, exactly as the game's
-- service lists. Adjust rows carry small framed - / + buttons flanking their value.
local function rowWidget(row, i, rowW)
    local id = 'row' .. i
    local selected = i == M.sel
    local color = (selected and COLOR_ACTIVE) or (hovered(id) and COLOR_OVER) or (row.color or COLOR_TEXT)
    local parts = {
        text(row.text, color, { position = v2(4, 0), relativePosition = v2(0, 0.5), anchor = v2(0, 0.5) }),
    }
    if row.adjust then
        local bw, valW = 24, 50
        local plusX = rowW - bw
        local valX = plusX - valW
        local minusX = valX - bw
        parts[#parts + 1] = text(row.value or '', color, { autoSize = false, position = v2(valX, 0),
            size = v2(valW, S.rowH), textAlignH = ALIGN_MID, textAlignV = ALIGN_MID })
        parts[#parts + 1] = button('minus', '-', v2(minusX, 0),
            function() M.sel = i; row.adjust(-1) end, { width = bw, height = S.rowH })
        parts[#parts + 1] = button('plus', '+', v2(plusX, 0),
            function() M.sel = i; row.adjust(1) end, { width = bw, height = S.rowH })
    else
        parts[#parts + 1] = text(row.value or '', color,
            { position = v2(-4, 0), relativePosition = v2(1, 0.5), anchor = v2(1, 0.5) })
    end
    local node = widget(nil, v2(rowW, S.rowH), parts)
    if row.action then node.events = clickEvents(id, function() M.sel = i; row.action() end) end
    return node
end

-- The rows stacked in a thin vanilla box frame (the game's list control).
local function listBox(rows, position)
    local rowW = S.width - 4 -- the box template eats ~2px of border each side
    local body = {}
    for i, row in ipairs(rows) do body[#body + 1] = rowWidget(row, i, rowW) end
    local listH = math.max(S.rowH, #rows * S.rowH)
    return {
        template = I.MWUI.templates.box,
        props = { position = position },
        content = ui.content {
            widget(nil, v2(rowW, listH), {
                { type = ui.TYPE.Flex, props = { position = v2(0, 0) }, content = ui.content(body) },
            }),
        },
    }, listH + 4
end

local function layout()
    local rows = M.rows
    if M.sel > #rows then M.sel = #rows end
    if M.sel < 1 then M.sel = 1 end
    local innerW = S.width
    local content, y = {}, 0

    -- Title, centred in header colour, with the live power reading at the right (like the
    -- Travel window's gold total).
    local frac = power.fraction()
    content[#content + 1] = widget(v2(0, y), v2(innerW, S.titleH), {
        text('Spidertron', COLOR_GOLD, { relativePosition = v2(0.5, 0.5), anchor = v2(0.5, 0.5) }),
        text(('%d%%'):format(math.floor(frac * 100 + 0.5)), frac > 0.2 and COLOR_GOOD or COLOR_BAD,
            { position = v2(-2, 0), relativePosition = v2(1, 0.5), anchor = v2(1, 0.5) }),
    })
    y = y + S.titleH

    -- Tabs as a row of vanilla framed buttons; the active one's label tinted blue.
    local tabX = 0
    for i, name in ipairs(TABS) do
        local b, w = button('tab' .. i, name, v2(tabX, y),
            function() if M.tab ~= i then M.tab, M.sel = i, 1 end end,
            { color = i == M.tab and COLOR_ACTIVE or nil })
        content[#content + 1] = b
        tabX = tabX + w + 4
    end
    y = y + S.btnH + 4

    -- Prompt line (or the transient notice when there is one).
    content[#content + 1] = widget(v2(0, y), v2(innerW, S.subH), {
        text(M.notice or SUBTITLE[M.tab] or '', M.notice and COLOR_GOLD or COLOR_TEXT,
            { position = v2(2, 0), relativePosition = v2(0, 0.5), anchor = v2(0, 0.5) }),
    })
    y = y + S.subH + 2

    -- The list.
    local box, boxH = listBox(rows, v2(0, y))
    content[#content + 1] = box
    y = y + boxH + S.gap

    -- Bottom line: keyboard hint at the left, a framed Close button right-aligned.
    local closeW = buttonWidth('Close')
    content[#content + 1] = widget(v2(0, y), v2(innerW - closeW - 6, S.btnH), {
        text('Q / E switch tabs', COLOR_DIM, { relativePosition = v2(0, 0.5), anchor = v2(0, 0.5) }),
    })
    content[#content + 1] = button('close', 'Close', v2(innerW - closeW, y), function() M.setOpen(false) end)
    y = y + S.btnH

    local outerW, outerH = innerW + 2 * S.pad, y + 2 * S.pad
    return {
        layer = 'Windows',
        template = I.MWUI.templates.boxSolidThick,
        props = { anchor = v2(0.5, 0.5), relativePosition = v2(0.5, 0.5), name = 'Spidertron_Menu' },
        content = ui.content {
            widget(nil, v2(outerW, outerH), {
                widget(v2(S.pad, S.pad), v2(innerW, y), content),
            }),
        },
    }
end

local function fingerprint()
    local p = { M.tab, M.sel, M.hover or '', M.notice or '', math.floor(power.fraction() * 100), screen().y }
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
    M.element, M.lastKey, M.hover = nil, nil, nil
end

-- True while the engine is in the Interface mode we opened (so player.lua can tell our mode
-- apart from the player opening some other window, and can notice an external close via Esc).
function M.modeActive() return M.open and I.UI.getMode() == I.UI.MODE.Interface end

function M.setOpen(on)
    on = on and true or false
    if on == M.open then return end
    M.open = on
    if on then
        M.sel, M.notice, M.hover = 1, nil, nil
        -- Interface mode gives us the mouse cursor and pauses the world; no stock windows shown.
        if I.UI.getMode() ~= I.UI.MODE.Interface then
            pcall(I.UI.addMode, I.UI.MODE.Interface, { windows = {} })
        end
        M._mode = true
        M.render()
    else
        M.destroy()
        if M._mode and I.UI.getMode() == I.UI.MODE.Interface then pcall(I.UI.removeMode, I.UI.MODE.Interface) end
        M._mode = false
    end
end

function M.toggle() M.setOpen(not M.open) end

-- Keyboard fallback. Returns true if the key was consumed.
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
