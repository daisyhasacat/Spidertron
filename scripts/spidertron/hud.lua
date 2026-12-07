-- Spidertron cockpit HUD. Pure presentation: player.lua gathers the walker's state each
-- frame and calls render(state); this module lays it out and updates the elements in place
-- (never recreating them) so it's cheap to call every frame.
--
-- Styled after the Ashlander Architect build HUD: a quiet Dwemer-bronze panel pinned to the
-- top-right, with a title, a row of readout tiles, a row of toggle chips that light up when
-- active, and a two-column key/action list that O can fold away.
--
-- state = {
--   title   = 'SPIDERTRON',
--   profile = 'Overdrive',                              -- dim caption, right of the title
--   stats   = { { label = 'SPEED', value = '260' }, ... }, -- big value over small label
--   toggles = { { label = 'Brake', key = 'P', on = true }, ... },
--   controls = { { 'J', 'Raise' }, { 'Y', 'Lower' }, ... } or nil,  -- nil/empty folds the list
-- }

local ui = require('openmw.ui')
local util = require('openmw.util')
local I = require('openmw.interfaces')
local C = require('scripts.spidertron.config')

local v2 = util.vector2

-- Dwemer bronze: warm, low-saturation, readable over Morrowind's ash and stone.
local COLOR_DIM = util.color.rgb(0.60, 0.54, 0.42)
local COLOR_TEXT = util.color.rgb(0.88, 0.83, 0.70)
local COLOR_GOLD = util.color.rgb(0.96, 0.81, 0.46)
local COLOR_GOOD = util.color.rgb(0.58, 0.82, 0.55)
local COLOR_BAD = util.color.rgb(0.92, 0.40, 0.30)

-- A horizontal rule drawn from a border texture that always ships with the engine.
local LINE_TEXTURE = ui.texture { path = 'textures/menu_thin_border_top.dds' }

local M = {}
local element -- the single composite panel, kept and updated in place
local lastKey -- cheap change check so we skip rebuilds when nothing moved

---------------------------------------------------------------------------
-- Sizing: scales with the HUD layer height and the HUD_SCALE setting
---------------------------------------------------------------------------

local function screen() return ui.layers[ui.layers.indexOf('HUD')].size end

local function unit()
    local scale = tonumber(C.HUD_SCALE) or 1
    return screen().y / 720 * scale
end

local function px(n) return math.floor(n * unit() + 0.5) end

---------------------------------------------------------------------------
-- Building blocks (mirrors Ashlander Architect's buildui.lua)
---------------------------------------------------------------------------

local function text(s, size, color, extra)
    local props = { text = tostring(s), textSize = px(size), textColor = color or COLOR_TEXT,
        textShadow = true, textShadowColor = util.color.rgba(0, 0, 0, 0.8) }
    for k, v in pairs(extra or {}) do props[k] = v end
    return { type = ui.TYPE.Text, template = I.MWUI.templates.textNormal, props = props }
end

-- Fixed-size text cell, aligned inside its box.
local function textBox(s, size, color, w, h, alignH)
    return text(s, size, color, {
        autoSize = false, size = v2(w, h),
        textAlignH = alignH or ui.ALIGNMENT.Start, textAlignV = ui.ALIGNMENT.Center,
    })
end

local function gap(w, h) return { props = { size = v2(w or 0, h or 0) } } end

local function flex(horizontal, content, extra)
    local props = { horizontal = horizontal, arrange = ui.ALIGNMENT.Center, align = ui.ALIGNMENT.Center }
    for k, v in pairs(extra or {}) do props[k] = v end
    return { type = ui.TYPE.Flex, props = props, content = ui.content(content) }
end

local function padded(inner)
    return { template = I.MWUI.templates.padding, content = ui.content { inner } }
end

local function boxed(inner, thick)
    return {
        template = thick and I.MWUI.templates.boxTransparentThick or I.MWUI.templates.boxTransparent,
        content = ui.content { padded(inner) },
    }
end

local function rule(width)
    return { type = ui.TYPE.Image,
        props = { resource = LINE_TEXTURE, tileH = true, size = v2(width, math.max(1, px(1))) } }
end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------

local LINE_H = 16

local function headerRow(state, width)
    return flex(true, {
        textBox(state.title or 'SPIDERTRON', 18, COLOR_GOLD, math.floor(width * 0.6), px(24)),
        textBox(state.profile or '', 12, COLOR_DIM, width - math.floor(width * 0.6), px(24), ui.ALIGNMENT.End),
    })
end

local function statRow(stats, width)
    if not stats or #stats == 0 then return nil end
    local cellW = math.floor(width / #stats)
    local cells = {}
    for _, st in ipairs(stats) do
        cells[#cells + 1] = flex(false, {
            textBox(st.value or '-', 17, st.color or COLOR_TEXT, cellW, px(22), ui.ALIGNMENT.Center),
            textBox(st.label or '', 10, COLOR_DIM, cellW, px(13), ui.ALIGNMENT.Center),
        })
    end
    return flex(true, cells)
end

local function chip(t)
    local on = t.on
    local caption = t.key and t.key ~= '' and (t.label .. '  ' .. t.key) or t.label
    local inner = text(caption, 12, on and (t.onColor or COLOR_GOLD) or COLOR_DIM)
    if on then return boxed(inner, true) end
    return { template = I.MWUI.templates.padding, content = ui.content { inner }, props = { alpha = 0.6 } }
end

local function toggleRow(toggles)
    if not toggles or #toggles == 0 then return nil end
    local chips = {}
    for i, t in ipairs(toggles) do
        if i > 1 then chips[#chips + 1] = gap(px(5), 0) end
        chips[#chips + 1] = chip(t)
    end
    return flex(true, chips)
end

local function controlCell(pair, keyW, actW)
    return flex(true, {
        textBox(pair[1], 12, COLOR_GOLD, keyW, px(LINE_H), ui.ALIGNMENT.End),
        gap(px(6), 0),
        textBox(pair[2], 12, COLOR_TEXT, actW, px(LINE_H)),
    })
end

-- Two columns of key/action pairs.
local function controlsBlock(controls, width)
    if not controls or #controls == 0 then return nil end
    local keyW, colGap = px(46), px(14)
    local colW = math.floor((width - colGap) / 2)
    local actW = colW - keyW - px(6)
    local rows = {}
    for i = 1, #controls, 2 do
        local left = controlCell(controls[i], keyW, actW)
        local right = controls[i + 1] and controlCell(controls[i + 1], keyW, actW) or gap(colW, px(LINE_H))
        rows[#rows + 1] = flex(true, { left, gap(colGap, 0), right })
    end
    return flex(false, rows, { arrange = ui.ALIGNMENT.Start })
end

---------------------------------------------------------------------------
-- Power gauge
---------------------------------------------------------------------------

-- A horizontal fill bar: a dim track with a coloured fill drawn over it. Both are the border
-- texture tinted to a flat colour (no extra texture dependency), the fill clipped to `fraction`.
local function bar(fraction, width, color)
    local h = px(11)
    local fillW = math.max(0, math.min(width, math.floor(width * (fraction or 0) + 0.5)))
    local track = { type = ui.TYPE.Image,
        props = { resource = LINE_TEXTURE, tileH = true, size = v2(width, h), color = COLOR_DIM, alpha = 0.3 } }
    local fill = { type = ui.TYPE.Image,
        props = { resource = LINE_TEXTURE, tileH = true, size = v2(fillW, h), color = color, position = v2(0, 0) } }
    return { type = ui.TYPE.Container, props = { size = v2(width, h) }, content = ui.content { track, fill } }
end

local function powerColor(frac)
    if frac > 0.5 then return COLOR_GOOD elseif frac > 0.2 then return COLOR_GOLD else return COLOR_BAD end
end

local function powerSection(pw, width)
    if not pw then return nil end
    local frac = pw.fraction or 0
    local col = powerColor(frac)
    local labelW = math.floor(width * 0.38)
    local header = flex(true, {
        textBox('POWER', 11, COLOR_DIM, labelW, px(14)),
        textBox(('%d%%   %d/%d'):format(math.floor(frac * 100 + 0.5), pw.charge or 0, pw.capacity or 0),
            11, col, width - labelW, px(14), ui.ALIGNMENT.End),
    })
    -- Net power flow this frame: generating (+), draining (- with the biggest culprit), or idle.
    local rate = pw.rate or 0
    local rateStr, rateCol
    if rate >= 0.5 then
        rateStr, rateCol = ('+%d/s  charging'):format(math.floor(rate + 0.5)), COLOR_GOOD
    elseif rate <= -0.5 then
        rateStr, rateCol = ('%d/s%s'):format(math.ceil(rate - 0.5), pw.source and ('  ' .. pw.source) or ''), COLOR_BAD
    else
        rateStr, rateCol = 'steady', COLOR_DIM
    end
    return flex(false, {
        header, gap(0, px(3)), bar(frac, width, col), gap(0, px(2)), text(rateStr, 10, rateCol),
    }, { arrange = ui.ALIGNMENT.Start })
end

---------------------------------------------------------------------------
-- Assembly
---------------------------------------------------------------------------

local function fingerprint(state)
    local parts = { state.title, state.profile }
    for _, s in ipairs(state.stats or {}) do parts[#parts + 1] = (s.label or '') .. '=' .. (s.value or '') end
    for _, t in ipairs(state.toggles or {}) do parts[#parts + 1] = (t.label or '') .. (t.on and '1' or '0') end
    parts[#parts + 1] = (state.controls and #state.controls or 0) .. ''
    if state.power then
        -- quantise so the bar/readout refresh in steps rather than every frame
        parts[#parts + 1] = ('P%d%d'):format(math.floor((state.power.fraction or 0) * 100 + 0.5),
            (state.power.rate or 0) >= 0.5 and 1 or (state.power.rate or 0) <= -0.5 and 2 or 0)
    end
    return table.concat(parts, '|')
end

local function layout(state)
    local width = px(300)
    local rows = { headerRow(state, width), gap(0, px(6)) }

    local stats = statRow(state.stats, width)
    if stats then rows[#rows + 1] = stats; rows[#rows + 1] = gap(0, px(7)) end

    local toggles = toggleRow(state.toggles)
    if toggles then rows[#rows + 1] = toggles end

    local pwr = powerSection(state.power, width)
    if pwr then rows[#rows + 1] = gap(0, px(8)); rows[#rows + 1] = pwr end

    local controls = controlsBlock(state.controls, width)
    if controls then
        rows[#rows + 1] = gap(0, px(6))
        rows[#rows + 1] = rule(width)
        rows[#rows + 1] = gap(0, px(6))
        rows[#rows + 1] = controls
    end

    return {
        layer = 'HUD',
        template = I.MWUI.templates.boxTransparentThick,
        props = { relativePosition = v2(0.985, 0.11), anchor = v2(1, 0) },
        content = ui.content { padded(flex(false, rows, { arrange = ui.ALIGNMENT.Start })) },
    }
end

---------------------------------------------------------------------------
-- API
---------------------------------------------------------------------------

function M.render(state)
    local key = fingerprint(state)
    if element and key == lastKey then return end
    lastKey = key
    local l = layout(state)
    if element then
        element.layout = l
        element:update()
    else
        element = ui.create(l)
    end
end

function M.destroy()
    if element then element:destroy() end
    element, lastKey = nil, nil
end

-- Palette, exported so player.lua can colour stat values consistently.
M.COLOR_DIM, M.COLOR_TEXT, M.COLOR_GOLD, M.COLOR_GOOD, M.COLOR_BAD =
    COLOR_DIM, COLOR_TEXT, COLOR_GOLD, COLOR_GOOD, COLOR_BAD

return M
