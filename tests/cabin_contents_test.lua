-- luajit tests/cabin_contents_test.lua  (run from the repo root)
-- Mocks just enough of openmw.* to drive scripts/spidertron/cabin_contents.lua.
local function vec(x, y, z)
    return setmetatable({ x = x, y = y, z = z }, {
        __add = function(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end,
        __sub = function(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end,
        __index = { length = function(v) return math.sqrt(v.x^2 + v.y^2 + v.z^2) end },
    })
end
local identity
identity = setmetatable({}, {
    __mul = function(_, v) return v end,
    __index = { inverse = function() return identity end },
})

local T = { Player = 'Player', NPC = 'NPC', Creature = 'Creature', Activator = 'Activator',
    Static = 'Static', Container = 'Container', Miscellaneous = 'Misc' }
local cell = { id = 'interior', isExterior = false, objects = {} }
function cell:getAll() return self.objects end
function cell:isInSameSpace(obj) return obj.cell == self end

package.loaded['openmw.world'] = { getCellById = function() return cell end }
package.loaded['openmw.types'] = T
package.loaded['openmw.util'] = { vector3 = vec }

local nextId = 0
local function object(opts)
    nextId = nextId + 1
    local obj = { id = 'obj' .. nextId, type = opts.type or T.Container, contentFile = opts.contentFile,
        position = opts.pos, startingPosition = opts.start or opts.pos, rotation = identity, cell = cell, enabled = true, count = 1, valid = true }
    function obj:isValid() return self.valid end
    function obj:hasScript() return false end
    function obj:getBoundingBox() return { center = self.position, halfSize = vec(20, 20, 20) } end
    function obj:teleport(_, pos) self.position = pos end
    cell.objects[#cell.objects + 1] = obj
    return obj
end

local CabinContents = dofile('scripts/spidertron/cabin_contents.lua')
local function frame(x) return { origin = vec(x, 0, 0), rotation = identity, height = 200 } end

local failures, count = 0, 0
local function test(name, fn)
    count = count + 1
    cell.objects = {}
    local ok, err = pcall(fn)
    if not ok then failures = failures + 1; print('FAIL ' .. name .. ': ' .. tostring(err)) end
end

test('plugin objects the cabin parks against are left behind', function()
    local cabin = CabinContents.new()
    local crate = object({ pos = vec(150, 0, 20), contentFile = 'morrowind.esm' })
    cabin.update(frame(0), cell, 1, {})
    cabin.update(frame(0), cell, 1, {}) -- rest scan
    cabin.update(frame(500), cell, 0.016, {})
    assert(crate.position.x == 150, 'crate moved with the cabin')
    assert(cabin.changedIds() == nil, 'crate reported as cabin contents')
end)

test('items the player dropped ride along', function()
    local cabin = CabinContents.new()
    local dropped = object({ pos = vec(50, 0, 10), type = T.Miscellaneous })
    cabin.update(frame(0), cell, 1, {})
    cabin.update(frame(500), cell, 0.016, {})
    assert(dropped.position.x == 550, 'dropped item stayed behind')
end)

test('plugin objects the player moved onto the deck ride along', function()
    local cabin = CabinContents.new()
    local crate = object({ pos = vec(60, 0, 10), start = vec(-2000, 300, 0), contentFile = 'morrowind.esm' })
    cabin.update(frame(0), cell, 1, {})
    cabin.update(frame(0), cell, 1, {})
    cabin.update(frame(500), cell, 0.016, {})
    assert(crate.position.x == 560, 'moved crate stayed behind')
end)

test('a plugin object nudged a hair is still treated as unmoved', function()
    local cabin = CabinContents.new()
    local crate = object({ pos = vec(150, 0, 20), start = vec(150, 1, 20), contentFile = 'morrowind.esm' })
    cabin.update(frame(0), cell, 1, {})
    cabin.update(frame(500), cell, 0.016, {})
    assert(crate.position.x == 150, 'unmoved crate carried')
end)

test('Ashlander Architect placements ride along and survive a save', function()
    local cabin = CabinContents.new()
    local table_ = object({ pos = vec(60, 0, 10) })
    cabin.update(frame(0), cell, 1, {})
    cabin.onPlacement(table_)
    cabin.update(frame(0), cell, 1, {})
    local loaded = CabinContents.new(); loaded.load(cabin.save())
    loaded.update(frame(0), cell, 1, {})
    loaded.update(frame(500), cell, 0.016, {})
    assert(table_.position.x == 560, 'placement lost on load')
end)

print(string.format('%d/%d cabin contents tests passed', count - failures, count))
os.exit(failures == 0 and 0 or 1)
