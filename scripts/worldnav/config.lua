-- WorldNav: long-distance navigation over the exterior world.
-- Units: Morrowind units (cell = 8192). Generic: nothing here is Spidertron-specific
-- except the default walker limits, which any mod can change before the analysis runs.

local N = {}

N.VERSION = 1 -- bump to invalidate stored nets after format/algorithm changes

-- Tile graph: each exterior cell is split into TILES x TILES tiles, one node per tile.
N.CELL_SIZE = 8192
N.TILES = 4 -- 2048-unit tiles
N.NODE_SAMPLES = 5 -- candidate spots per tile side when choosing the node position
N.EDGE_STEP = 256 -- terrain is sampled this often along every edge

-- What the walker can cross
N.MAX_GRADE = 1.1 -- steepest rise per horizontal unit between two samples (~48 degrees)
N.MAX_STEP = 300 -- ...but any single rise up to this height is fine (steps, ledges)
N.MAX_WADE = 180 -- deepest water it walks through
N.WADE_COST = 4 -- cost multiplier per 100 units of water depth
N.SLOPE_COST = 2.5 -- cost multiplier per unit of average grade
N.ROAD_COST = 0.6 -- multiplier for edges between tiles with authored pathgrids (roads, towns)

-- Places (named exterior cells) and the net between them
N.NET_RADIUS_CELLS = 7 -- link each place to the places reachable within this many cells
N.NET_MAX_LINKS = 6

-- Analysis budget (milliseconds of real time per frame)
N.BUILD_BUDGET_MS = 6
N.SEARCH_BUDGET_MS = 4

-- Route smoothing: shortcut over tile nodes when the straight line is passable
N.SMOOTH_MAX = 6000

return N
