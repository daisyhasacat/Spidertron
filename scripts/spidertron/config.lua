-- Shared tuning for the Spidertron prototype.
-- Units: Morrowind units (~70 units per metre).

local C = {}

-- Placeholder vanilla meshes. Their sizes are measured at runtime with
-- getBoundingBox(), so any mesh can be swapped in here.
-- Dwemer brass assembly.
C.MODELS = {
    body = 'meshes/spidertron/chassis_frame.nif', -- open-center chassis
    segment = 'meshes/spidertron/leg_pipe_capped.nif', -- capped Dwemer leg pipe
    foot = 'meshes/f/dwrv_mechlfoot00.nif', -- centurion foot
    thruster = 'meshes/spidertron/leg_thruster.nif',
    joint = 'meshes/m/misc_dwrv_gear00.nif', -- small gear on every hip and knee
}

-- Roof-mounted headlamps and a ceiling lantern.
C.LIGHTS_KEY = 'F'
C.LIGHTS = {
    { model = 'meshes/spidertron/cabin_lamp.nif', pos = { 0, 0, -36 }, radius = 235, color = { 1, 0.74, 0.43 } },
    { model = 'meshes/spidertron/headlamp.nif', pos = { -125, 90, 18 }, radius = 770, color = { 1, 0.86, 0.61 } },
    { model = 'meshes/spidertron/headlamp.nif', pos = { 125, 90, 18 }, radius = 770, color = { 1, 0.86, 0.61 } },
}

C.MINING = {
    key = 'Z',
    model = 'meshes/spidertron/mining_drill.nif',
    scale = 2.5,            -- Codex spawned it at 1.0 (far too small); bump it up
    forward = 0,            -- 0 = centred directly under the body (was 216, off to the front)
    pitchDeg = 0,           -- rotate so the bit points straight DOWN at the ground.
                            --   The drill mesh already points down (-Z) at 0; 180 flips it up,
                            --   -90/90 lay it horizontal. Change this if it faces the wrong way.
    spinSpeed = 12,         -- radians/sec the bit spins about its own axis while actively drilling
    stowHeight = -70,       -- drill origin below the cabin floor when retracted
    -- The drill telescopes down to the ground beneath the walker (measured each frame) and plants
    -- its tip there, instead of hanging at a fixed height in the air. groundGap is how far the
    -- drill's ORIGIN stays above the detected ground -- raise it if the bit sinks into the floor,
    -- lower it if the drill floats. extendHeight is only the fallback drop when no ground is found.
    groundGap = 40,
    extendHeight = -320,    -- fallback drop below the cabin floor when the ground can't be measured
    extendSpeed = 700,      -- telescoping speed (units/sec) as it extends out
    radius = 230,           -- horizontal search radius for an ore node under the body
    reach = 560,            -- how far below the body the drill can reach ore
    ore = { ebony = 'ingred_raw_ebony_01', glass = 'ingred_raw_glass_01' },
    -- Drilling feel. One Z press runs a drilling sequence (Simply Mining's own pick sounds, a HUD
    -- progress bar that stays visible while piloting, and the vein visibly shrinking) before the
    -- deposit is spent -- instead of silently vanishing. Yield, bonus pieces (extra diamonds and
    -- the like) and the drilling time all use Simply Mining's skill/difficulty maths, so a higher
    -- Mining (or Armorer) skill gives more ore faster. Items go into the Spidertron's hold.
    durationMult = 0.7,                    -- scales SM's skill-based drilling time (<1 = faster drill)
    hitInterval = 0.55,                    -- seconds between impact strikes
    hitVolume = 0.9,
    -- Simply Mining's pickaxe strike (sound/simplymining/action_mining_metal_01_0N.ogg, N=1..4),
    -- layered with the vanilla "Heavy Armor Hit" clang, exactly what the hand pick plays.
    hitSoundPattern = 'Sound/SimplyMining/Action_Mining_Metal_01_0%d.ogg',
    hitSoundVariants = 4,
    hitSoundId = 'Heavy Armor Hit',
    hitSoundFallback = 'Sound/Fx/FabBossClank.wav', -- if Simply Mining's sounds are missing
    shrinkTo = 0.3,                        -- fraction of its size a vein shrinks to as it's drilled out
}

-- Body
C.BODY_DIAMETER = 730 -- body scaled so its widest horizontal extent is this
C.BODY_HEIGHT = 400 -- body centre above average foot height
C.BODY_MIN_CLEARANCE = 170 -- body centre never closer than this to whatever is under it
C.BODY_SPRING = 18 -- vertical spring stiffness (loose suspension)
C.BODY_DAMPING = 7
C.BODY_MAX_VSPEED = 320 -- lets the body rise fast enough to follow its feet up steep climbs
C.YAW_FOLLOW = 6 -- how fast the body turns toward its heading when not driven (1/s)

-- Legs: 8 legs, angles in degrees from body forward (clockwise seen from above)
C.LEG_ANGLES = { 30, 65, 115, 150, -150, -115, -65, -30 }
-- Alternating gait groups (tetrapod gait): neighbours are always in opposite groups.
C.LEG_GROUPS = { 1, 2, 1, 2, 1, 2, 1, 2 }
C.HIP_RADIUS = 324
C.HIP_Z = -5
C.FOOT_RADIUS = 540
C.UPPER_LEN = 360
C.LOWER_LEN = 420
C.FOOT_SIZE = 105 -- foot mesh scaled so its largest dimension is this
C.FOOT_ANKLE = 0.6 -- the lower leg attaches this far up the foot (fraction of its height)
C.FOOT_YAW = 0 -- degrees, turns the foot mesh if its toes don't point outward
C.JOINT_SIZE = 72 -- diameter of the hip/knee gears

-- The rider deck stays level as the legs pitch and roll. It can lift through the chassis.
-- Stable items use x right, y forward, z up from the measured rider deck surface.
-- The deck mesh and suspension post have their own attachment points.
C.CABIN_DROP = 240 -- distance below the chassis underside when lowered
C.CABIN_RISE = 85 -- distance above the chassis top when raised
C.CABIN_LIFT_TIME = 3 -- seconds from one end of the lift to the other
C.CABIN_LIFT_KEY = 'J'
C.CABIN_LOWER_KEY = 'Y'
C.CABIN_UPGRADE_KEY = 'V'
C.CABIN_DRIVE_PROFILES = {
    { name = 'Standard', speed = 1, turn = 1 },
    { name = 'Overdrive', speed = 1.25, turn = 1 },
    { name = 'Precision', speed = 0.8, turn = 1.35 },
}
C.CABIN_STEP_TIME = 0.8
C.CABIN_STEP_FOLD = 115 -- degrees up from the deployed position
C.CABIN_LIFT_FRAME_X = 312
C.CABIN_LIFT_DECK_X = 185
C.CABIN_GROUND_CLEARANCE = 12
C.CARGO_KEY = 'N'
C.CARGO_HEIGHT = 196
C.CARGO_GAP = 8
C.CARGO_SEARCH_RADIUS = 6000
C.CARGO_DOCK_TOLERANCE = 4
C.CARGO_DOCK_ANGLE = 1.5
C.CARGO_DOCK_TIMEOUT = 35
C.CARGO_LADDER_LENGTH = 270
C.CARGO_LADDER_REACH = 148
C.CABIN = {
    { kind = 'post', side = -1, model = 'meshes/i/in_dwe_pipe00_exp.nif' },
    { kind = 'mesh', deck = true, stable = true, name = '', model = 'meshes/tr/i/tr_in_dwrv_rnd_plat_01.nif', fitWidth = 420 },
    { kind = 'mesh', name = '', model = 'meshes/tr/x/tr_ex_dwrv_exhaust_01.nif', pos = { -221, -227, 0 }, scale = 0.6 },
    { kind = 'seat', stable = true, name = 'Spidertron Seat', model = 'meshes/f/furn_dwrv_chair00.nif', pos = { 0, -54, 0 }, yaw = 180, scale = 1 },
    { kind = 'storage', stable = true, name = 'Spidertron Storage', model = 'meshes/o/contain_dwrv_chest00.nif', pos = { 146, -74, 0 }, yaw = -90, scale = 0.45, capacity = 400 },
    { kind = 'post', side = 1, model = 'meshes/i/in_dwe_pipe00_exp.nif' },
    { kind = 'mesh', stable = true, name = '', model = 'meshes/spidertron/cabin_railing.nif', pos = { 0, 0, 0 } },
    { kind = 'steps', stable = true, name = '', model = 'meshes/spidertron/cabin_steps.nif', pos = { 0, 186, 0 } },
    { kind = 'mesh', roof = true, stable = true, name = '', model = 'meshes/spidertron/cabin_roof.nif', pos = { 0, -8, 0 } },
    { kind = 'storage', stable = true, name = 'Spidertron Port Locker', model = 'meshes/o/contain_dwrv_chest00.nif', pos = { -146, -74, 0 }, yaw = 90, scale = 0.45, capacity = 250 },
    { kind = 'storage', stable = true, name = 'Spidertron Aft Locker', model = 'meshes/o/contain_dwrv_chest00.nif', pos = { 0, -150, 0 }, scale = 0.45, capacity = 250 },
    { kind = 'console', stable = true, name = '', model = 'meshes/spidertron/cabin_controls.nif', pos = { 100, 33, 0 }, yaw = 20, scale = 0.72 },
    { kind = 'upgrade', stable = true, name = '', model = 'meshes/spidertron/cabin_upgrade_panel.nif', pos = { -107, 50, 0 }, yaw = -25, scale = 0.75 },
    { kind = 'cargo', stable = true, name = 'Spidertron Cargo Pod', model = 'meshes/spidertron/cargo_pod.nif', capacity = 1500 },
    { kind = 'ladder', stable = true, name = '', model = 'meshes/spidertron/cargo_ladder.nif', pos = { 0, 192, 0 } },
    { kind = 'launcher', stable = true, name = '', model = 'meshes/x/ex_dwrv_observ00.nif', scale = 0.05 },
}
for i, item in ipairs(C.CABIN) do
    if item.deck then C.CABIN_DECK_SLOT = i end
    if item.kind == 'launcher' then C.LAUNCHER_SLOT = i end
    if item.kind == 'cargo' then C.CARGO_SLOT = i end
    if item.kind == 'ladder' then C.CARGO_LADDER_SLOT = i end
end

-- Rider: sits on the seat while driving. Collision is switched off while seated.
C.SIT_ANIMATION = 'sdm_va_sitting_idle6' -- animations/xbase_anim/sdm_va_sitting.kf
C.SEAT_OFFSET = { 0, 0, 0 } -- rider's feet relative to the seat position (x, y, z)
-- Quick in-game tweaks (console: luap, then I.Spidertron.set('SEAT_HEIGHT', 50)):
C.SEAT_HEIGHT = 40 -- raise (+) or lower (-) the seated rider
C.SEAT_FORWARD = 0 -- move the seated rider forward (+) or back (-)

-- Mounting / dismounting
C.CROUCH_HEIGHT = 60 -- minimum body height above the feet before accounting for the cabin
C.CROUCH_MIN_CLEARANCE = 45
C.MOUNT_RANGE = 1000 -- K only works this close (activating the seat always works)
C.EXIT_DECK_FORWARD = 110 -- dismount: how far in front of the seat, on the deck, the rider is left
C.EXIT_HOLD = 0.15 -- seconds the rider is held on that spot so the SetPos bridge lands them
C.SPAWN_DISTANCE = 800 -- new spiders appear this far in front of the player

-- Stepping
C.STEP_THRESHOLD = 105 -- foot steps once its planted spot is this far from where it wants to be
C.STEP_FORCE = 380 -- a foot this far out of place makes its group's next turn urgent
C.STEP_TIME_SLOW = 0.5 -- longest step (slow walking)
-- Quickest step. This is the main lever for stride length at speed: step distance is
-- speed * step time, so a longer minimum step makes fast speeds (above ~STRIDE_TARGET /
-- STEP_TIME_MIN) take longer, bounding strides instead of a frantic shuffle. Only speeds
-- above that threshold are affected; slow/normal walking keeps its shorter steps.
C.STEP_TIME_MIN = 0.2
C.STRIDE_TARGET = 100 -- step time = this / speed, clamped to the two values above
C.STRIDE_FACTOR = 1.6 -- step trigger distance = speed * step time * this (at least STEP_THRESHOLD)
C.MAX_STRIDE = 640 -- longest stride; legs can't reach much further than this
C.LEAD_FACTOR = 0.75 -- feet land this fraction of one step's travel ahead of their rest spot
-- (a bigger lead at speed gives a planted foot a longer runway to trail before it must step,
-- which lengthens the stride)
C.MAX_LEAD = 320 -- ...but never further ahead than this
C.MAX_REACH_FACTOR = 1.0 -- a foot further than this x leg length from its hip steps at once
-- (near-full extension before a forced step lets the legs hold a long stride at high speed)
C.STEP_LIFT = 70 -- minimum arc height
C.STEP_CLEARANCE = 40 -- extra height above anything the swing passes over
C.STEP_SAMPLES = 6 -- ground probes along each swing path
C.STEP_OVERLAP = 0.85 -- other group may lift once this group is this far through its swing
C.STEP_EMERGENCY_STRETCH = 1.35 -- a leg stretched this far past its reach steps alone (recovery only)
C.STRAIN_BRAKE = 4 -- how hard the body slows while stretched legs wait for their turn (1/s)
C.STEP_MIN_REST = 0.08 -- a foot stays planted at least this long between steps
C.FOOT_SMOOTH = 22 -- display smoothing for feet (1/s); higher = snappier, lower = softer
C.FOOT_SMOOTH_MAX_LAG = 25 -- displayed foot never trails the simulated one by more than this

-- Footing search: each step scores candidate footholds around the ideal spot.
-- Costs are in "units of distance from the ideal spot"; the cheapest foothold wins.
C.FOOTING_DISTANCE_COST = 1 -- per unit away from the ideal spot
C.FOOTING_LEVEL_FREE = 400 -- height difference from the other feet that costs nothing (climbing)
C.FOOTING_LEVEL_COST = 1.2 -- per unit beyond that (avoids pits and things too tall to climb)
C.FOOTING_REACH_COST = 3 -- per unit beyond normal leg reach (needs leaning)
C.FOOTING_WET_COST = 1000 -- standing in water: only if there's nothing dry
C.FOOTING_DEPTH_COST = 2.5 -- extra per unit the foothold sits below the water surface: prefer
-- the shallowest wet footing (and rocks that break the surface) over the deep sea floor
C.FOOTING_BLOCKED_COST = 600 -- the leg would pass through a wall or object
C.FOOTING_EDGE_FREE = 30 -- unevenness under the foot that costs nothing
C.FOOTING_EDGE_COST = 3 -- per unit beyond that (ledges, wall tops, steep spots)
C.FOOT_SPACING = 80 -- feet closer than this to each other cost extra
C.WATER_DEPTH_OK = 10 -- ground this little under the water surface still counts as dry

-- Leaning: reaching across water or gaps
C.LEAN_REACH = 260 -- extra reach while leaning (the legs are loosely attached)
C.LEAN_PITCH = 12 -- degrees the platform pitches toward travel when fully leaning
C.LEAN_CROUCH = 0.3 -- body height drops by this fraction when fully leaning
C.LEAN_RATE = 2 -- how fast it leans in and straightens up (1/s)
C.MAX_TILT = 24 -- platform tilts with the ground under its feet, up to this many degrees
C.TILT_RATE = 3

-- Climbing: walls and objects up to this high above the feet are walked over
C.CLIMB_HEIGHT = 300
C.CLIMB_APPROACH_SPEED = 40 -- creep speed while the body rises to clear a wall
C.CLIMB_HOLD = 1.2 -- seconds the body stays raised after last touching the wall
-- Steep terrain: ground rising ahead at up to this gradient (degrees) is treated as a
-- walkable slope (the legs step up it and the body climbs with them) rather than a wall
-- that stops the spider. Steep mountains (e.g. Ghostgate's north face up to Dagoth Ur)
-- need this high. Beyond it, a rise is a cliff and the wall/stop logic takes over.
C.MAX_CLIMB_SLOPE = 55
C.CLIMB_SPEED = 160 -- forward pace held while climbing a steep slope, so the body (which
-- rises to follow its feet) keeps up and doesn't dip into the hillside

-- Ground probing
C.PROBE_UP = 500 -- ray starts this far above the body
C.PROBE_DOWN = 600 -- and ends this far below it (searched in short windows)
C.PROBE_DEEP = 3000 -- if nothing is found, keep looking this much further down (cliffs, drops)

-- Driving (while riding)
C.DRIVE_SPEED = 260 -- forward speed, units/s
C.DRIVE_BOOST = 1.8 -- multiplier while Shift is held
C.REVERSE_FACTOR = 0.5
C.DRIVE_ACCEL = 500 -- units/s^2, so starts and stops ease in
C.TURN_SPEED = 60 -- degrees/s
C.TURN_ACCEL = 180 -- degrees/s^2, so turning eases in and out

-- Cockpit HUD size multiplier (1 = scaled to screen height; raise for a bigger panel)
C.HUD_SCALE = 1

-- While riding, disable ALL of the player's own controls -- movement, activation, attacking,
-- spellcasting, and opening the inventory/journal/quick-keys/right-click menu -- so only the
-- Spidertron controls respond. The Esc main menu and console stay available. Turret fire still
-- works (it reads the Use button directly).
C.LOCK_PLAYER_ACTIONS = true
-- While riding, hide the default game HUD (health/magicka bars, crosshair, compass, effect
-- icons) for a clean cockpit view. The Spidertron panel stays up; note engine pop-up messages
-- are also hidden while this is on, so cockpit state is read from the panel instead.
C.HIDE_GAME_HUD = true

-- Camera while aboard (Lua-driven third person; mouse orbits, wheel zooms)
C.CAMERA_DISTANCE = 950
C.CAMERA_MIN_DISTANCE = 250
C.CAMERA_MAX_DISTANCE = 1800
C.CAMERA_ZOOM_STEP = 80
C.CAMERA_PITCH = 18 -- degrees down at the start
C.CAMERA_MIN_PITCH = -35
C.CAMERA_MAX_PITCH = 75
C.CAMERA_FOCUS_HEIGHT = 95 -- orbit centre above the suspended rider deck
C.CAMERA_SENSITIVITY = 0.004 -- radians per mouse pixel
C.CAMERA_RECENTER_DELAY = 1.5 -- seconds of untouched mouse before drifting back behind
C.CAMERA_RECENTER_RATE = 1.5

-- Camera-relative steering (toggle with CAM_STEER_KEY while riding): the camera's forward is
-- treated as the walker's front, so it crab-walks in whatever direction the camera faces
-- (and strafes with A/D) without rotating the body. Off = tank controls (A/D turn in place).
C.CAMERA_RELATIVE_STEERING = false -- default state when you board
C.CAM_STEER_KEY = 'C' -- toggles it on/off while aboard

-- Jumping (while riding)
C.JUMP_CROUCH_TIME = 0.24
C.JUMP_CROUCH_FACTOR = 0.7
C.JUMP_CROUCH_PITCH = 5
C.JUMP_SPEED = 650
C.JUMP_FORWARD_SPEED = 160 -- extra forward impulse at full walking speed
C.JUMP_GRAVITY = 1300
C.JUMP_MAX_FALL = 1250
C.JUMP_PUSH_TIME = 0.045
C.JUMP_LIFT_TIME = 0.24
C.JUMP_AIR_SPREAD = 0.83
C.JUMP_AIR_DROP = 175
C.JUMP_AIR_PITCH = 8
C.JUMP_REACH_TIME = 0.5
C.JUMP_LAND_HEIGHT = 0.8 -- fraction of BODY_HEIGHT above supported feet at touchdown
C.THRUSTER_KEY = 'E'
C.THRUSTER_ACCEL = 2100 -- greater than gravity, so boosting can recover a descent
C.THRUSTER_MAX_RISE = 580
C.THRUSTER_STEER_RATE = 2.8
C.THRUSTER_FX = 'meshes/spidertron/thruster_exhaust.nif'
C.JUMP_CONTACT_TOLERANCE = 8
C.JUMP_LAND_SQUASH = 0.55 -- body height multiplier right after landing, eases back to 1
C.JUMP_LAND_TIME = 0.5 -- seconds to recover from the landing squash

-- Anchoring (P): stands fully upright, then drives its straight legs into the ground until
-- only the body is above it. P again (or K / L) pulls them out again.
C.PARK_FOOT_RADIUS = 400 -- feet gather this far out before standing up
C.PARK_LEG_STRAIGHT = 0.96 -- how straight the legs get standing upright (fraction of full length)
C.PARK_BODY_CLEARANCE = 12 -- cabin bottom this far above the ground once anchored
C.PARK_GATHER_TIME = 1.0
C.PARK_RISE_TIME = 1.1
C.PARK_HOLD_TIME = 0.4 -- pause at full height
C.PARK_DRILL_TIME = 2.2 -- legs boring into (or out of) the ground
C.PARK_SHAKE = 5 -- shudder while boring

-- Follow mode (L): walks after you along the navmesh.
-- Change in game: luap, then I.Spidertron.followDistance(1200)
C.FOLLOW_DISTANCE = 900 -- stops when its body is this close to you
C.FOLLOW_SLACK = 200 -- ...and sets off again once you're this much further away
C.FOLLOW_MIN_DISTANCE = 650 -- backs away if you get closer than this (its feet reach ~540 out)
C.FOLLOW_RUN_EXTRA = 900 -- hurries (Run speed) when this much further than FOLLOW_DISTANCE
C.FOLLOW_SPRINT_EXTRA = 1800 -- ...and sprints when this much further
C.FOLLOW_SPRINT_BOOST = 2.8 -- sprint speed = DRIVE_SPEED x this
C.FOLLOW_CATCHUP_DISTANCE = 6000 -- further than this (fast travel etc.): rebuilt behind you
C.FOLLOW_REPATH = 0.5 -- seconds between navmesh path updates
C.FOLLOW_LOOKAHEAD = 250 -- path points closer than this are treated as reached
C.FOLLOW_STUCK_TIME = 2.5 -- seconds without progress before it backs up / jumps
C.FOLLOW_BACKUP_TIME = 1.2

-- Ordered move: H sends the spider to the spot you're looking at (parks there on arrival).
C.GOTO_KEY = 'H' -- avoid vanilla binds (T is Rest); any free key works here
C.GOTO_ARRIVE = 400 -- its body stops this close to the marked spot
C.GOTO_MAX_RANGE = 20000 -- how far out you can mark a destination
C.GOTO_MAX_TRIES = 8 -- gives up (parks) after this many stuck recoveries

-- Autopilot descents: while following or travelling, the walker leaps off a steep drop ahead
-- and rides its thrusters down at a controlled speed instead of tumbling or getting stuck at
-- the edge. (Thrusters are always available; they just auto-engage to cushion autopilot falls.)
C.AUTO_DROP_LOOKAHEAD = 280 -- how far ahead it checks for an edge (units)
C.AUTO_DROP_MIN = 350 -- a fall taller than this past the edge triggers a leap (> CLIMB_HEIGHT)
C.AUTO_DROP_PROBE = 6000 -- how far down it looks for the ground past the edge
C.AUTO_DESCENT_SPEED = 380 -- fall speed (units/s) the thrusters hold while descending on autopilot

-- Obstacle avoidance: thin tall things (tree trunks, silt strider legs) slip past the head-on
-- probe and clip the wide cabin, and simply stopping at them looks bad. So while driving forward
-- we also cast cabin-height whiskers down both sides of the body's path and, when one side is
-- blocked and the other is open, veer toward the opening -- a best-effort steer round rather
-- than a dead stop. Head-on walls (both whiskers blocked) still fall through to the stop logic.
C.AVOID_ENABLED = true
C.AVOID_WIDTH = 300 -- lateral offset of the side whiskers (~body half-width); what must clear
C.AVOID_REACH = 480 -- how far ahead the whiskers look for a thin obstacle (units)
C.AVOID_TURN = 150 -- max steer the avoidance adds, degrees/s (on top of normal steering)
C.AVOID_MIN_SPEED = 40 -- only steer once moving at least this fast (units/s)

-- Walking around on the deck while the walker moves (passenger carry). Your spot on the deck is
-- driven by your own movement input (not your world position), so the carry's one-frame lag
-- can't drag you off the back when it outruns you, and you're kept within the deck edge.
C.DECK_WALK_SPEED = 200 -- how fast you move around the deck (units/s)
C.DECK_RUN_SPEED = 450 -- ...when holding Run
C.DECK_HALF = 185 -- half-width of the walkable deck; you can't walk past this onto thin air

-- Spidertron Remote: an equippable control ring (added to your inventory automatically). While
-- it is worn you can command the walker on foot from any distance -- send it to the spot you
-- look at, toggle follow, and fire at what you look at. Without it, those on-foot orders are
-- unavailable.
C.REMOTE_ITEM_NAME = 'Spidertron Remote'
C.REMOTE_FOLLOW_KEY = 'L' -- toggle follow / park
C.REMOTE_GOTO_KEY = 'H' -- order it to the spot you're looking at
C.REMOTE_FIRE_KEY = 'I' -- fire a volley at what you're looking at (B is Ashlander Architect build)

-- Carrying a rider who's standing (not driving) on the deck while it moves on its own.
C.CARRY_GRACE = 0.4 -- holds the lock this long through pauses between steps before letting go

-- Weapons: guided missiles fired from above the chassis. The missile mesh flies through the
-- air, rotating to point along its path, until it reaches its target, where it bursts into a
-- fireball (the fire effect's explosion VFX) and is removed.
-- Riding: Use (left mouse) fires at the crosshair; B does the same, also on foot near the spider. G toggles the auto-turret, which fires
-- at hostiles (anything that attacked you recently, or has its weapon drawn with high Fight).
C.WEAPON = {
    AUTO_FIRE = true, -- turret on at start
    FIRE_KEY = 'I', -- fire at what you're looking at (B is Ashlander Architect build)
    REMOTE_RANGE = 2500, -- how close to the spider you must be to use it on foot
    EFFECT = 'firedamage', -- magic effect whose explosion VFX, colours and sounds are used
    SHAFT_LIP_Z = 1411.5, -- observatory model coordinates
    LAUNCH_MODEL_SCALE = 0.24,
    BOLT_TAIL_LENGTH = 48,
    RANGE = 5000,
    DAMAGE = 18, -- health per bolt (before armor/difficulty)
    SPLASH_RADIUS = 320,
    SPLASH_FACTOR = 0.5, -- other hostiles in the blast take up to this fraction
    VOLLEY = 3, -- bolts per volley
    VOLLEY_INTERVAL = 0.15,
    TURRET_COOLDOWN = 2.5, -- seconds between auto-turret volleys (manual fire has no limit)
    LAUNCH_SPEED = 700, -- straight up out of the roof...
    LAUNCH_TIME = 0.3, -- ...for this long
    SPEED = 1400, -- cruise speed
    ACCEL = 2500,
    TURN_RATE = 220, -- degrees/s while cruising
    TURN_RATE_LAUNCH = 400, -- degrees/s just after launch (the tip-over)
    REPLAN = 0.25, -- seconds between path updates
    ARC_HEIGHTS = { 250, 500, 900, 1500 }, -- tried in turn to fly over obstacles
    FLY_HEIGHT = 160, -- height above the navmesh when flying round obstacles
    WAYPOINT_RADIUS = 160,
    LOOKAHEAD = 0.25, -- seconds of flight checked ahead for obstacles
    AVOID_PUSH = 0.6, -- how hard bolts veer away from surfaces ahead
    HIT_RADIUS = 110,
    LIFETIME = 8,
    AIM_CONE = 12, -- degrees around the crosshair to pick up an actor (manual fire)
    AGGRO_MEMORY = 30, -- seconds an attacker stays a target
    HOSTILE_FIGHT = 80, -- Fight at or above this + weapon drawn = hostile
    FRIENDLY_FIRE = false, -- false: refuse to fire on NPCs that aren't fighting you (hostile
                           -- creatures and aggressors are always fair game). true: no block.
    -- The in-flight projectile: a custom missile mesh (not the effect's fireball bolt). It's
    -- turned to point along its flight path each frame; if your model's nose doesn't point +Y,
    -- correct it with the orientation offsets below (degrees).
    BOLT_MODEL = 'meshes/spidertron/dwemer_seeker_bolt.nif',
    BOLT_YAW_OFFSET = 0,
    BOLT_PITCH_OFFSET = 0,
    BOLT_ROLL_OFFSET = 0,
    BOLT_SCALE = 1.0, -- size of the missile in flight (the custom mesh is full-size; tune to taste)
    TRAIL_SCALE = 1.35,
    TRAIL_SOUND = 'Sound/Fx/envrn/fire.wav',
    TRAIL_VOLUME = 0.55,
    FX_SCALE = 2.5, -- size of the explosions
}

-- Sound (vanilla Morrowind files). Volumes multiply C.SOUND.volume.
C.SOUND = {
    enabled = true,
    volume = 1,
    stepLeft = { 'Sound/Cr/centspd/spidLEFT.wav', 'Sound/Cr/fabhulk/fabHulkFoot01.wav', 'Sound/Cr/fabhulk/fabHulkFoot03.wav' },
    stepRight = { 'Sound/Cr/centspd/spidRIGHT.wav', 'Sound/Cr/fabhulk/fabHulkFoot02.wav', 'Sound/Cr/fabhulk/fabHulkFoot04.wav' },
    stepLeftVolume = 0.5, stepRightVolume = 0.5,
    hum = 'Sound/Fx/enghum.wav', humVolume = 0.35, -- idle engine loop (always on)
    walk = 'Sound/Fx/FabBossGryo.wav', walkVolume = 0.3, -- machinery loop while walking
    thrust = 'Sound/Fx/envrn/steam.wav', thrustVolume = 0.65, thrustPitch = 0.85,
    servo = 'Sound/Fx/FabBossWhir.wav', servoVolume = 0.7, -- crouch, rise, lower
    launch = 'Sound/Cr/centstm/steamATTACK.wav', launchVolume = 0.9, -- jump take-off
    land = 'Sound/Cr/centstm/steamfall.wav', landVolume = 1,
    clank = 'Sound/Fx/FabBossClank.wav', clankVolume = 0.8,
    lever = 'Sound/Fx/Lever1.wav', leverVolume = 0.8, -- climbing on / off
}

-- Power management. The walker runs off a Dwemer core: a battery that trickle-charges on its
-- own and is drained by moving, jumping, thrusting and firing missiles. When it's flat, those
-- actions cut out until it recovers. Recharge faster by channelling your own magicka (hold the
-- recharge key) or by burning a filled soul gem (press it when your magicka is spent).
C.POWER = {
    ENABLED = true,
    CAPACITY = 1000, -- battery size (power units)
    START_FULL = true, -- spawn with a full battery
    PASSIVE_REGEN = 6, -- units/sec the core trickles back on its own
    -- Limp mode: at or under this charge fraction (0.1 = 10%, and including a dead battery) the
    -- legs can only crawl -- top speed is capped to LOW_SPEED_FACTOR of the base drive speed, so
    -- you can always limp to a recharge instead of seizing up completely.
    LOW_FRACTION = 0.1,
    LOW_SPEED_FACTOR = 0.1,
    -- Drains:
    DRAIN_MOVE = 0.03, -- per unit of ground travelled (≈ speed × this, per second)
    DRAIN_JUMP = 70, -- per jump launch
    DRAIN_THRUSTER = 110, -- units/sec while the thrusters burn
    DRAIN_ROCKET = 45, -- per missile launched (a 3-shot volley costs 3× this)
    -- Recharge from the pilot / cargo:
    RECHARGE_KEY = 'R', -- hold while riding to channel your magicka into the core
    MAGICKA_RATE = 70, -- battery units/sec gained while channelling
    MAGICKA_COST = 1.0, -- magicka spent per battery unit gained
    SOULGEM_FACTOR = 3.0, -- battery units per point of a burned soul gem's soul value
    SOULGEM_DEFAULT = 120, -- assumed soul value if the creature record can't be read
    POTION_FACTOR = 2.0, -- battery units per point of a magicka-restore potion's restore
    MAGICKA_BURST = 150, -- magicka drawn by one "channel magicka" pick in the manage menu
    -- Upgrades bought with gold from the manage menu. step = gain per level; buying level n
    -- (0-based) costs round(baseCost * costMul^n). Thrusters are a one-off unlock.
    UPGRADES = {
        thrusters = { cost = 4000 },
        capacity = { step = 400, maxLevel = 5, baseCost = 1500, costMul = 1.6 },
        regen    = { step = 4,   maxLevel = 5, baseCost = 1200, costMul = 1.6 },
        recharge = { step = 25,  maxLevel = 5, baseCost = 1200, costMul = 1.6 },
    },
}

-- The manage/configure menu, opened with this key while riding. Keyboard-driven: Up/Down to
-- move, Left/Right to adjust, Enter to use/buy, Q/E to switch tab, the key again to close.
C.MENU_KEY = 'M'
C.SPEED_LIMIT_MIN = 0.25 -- lowest the Drive-tab speed limiter goes (fraction of top speed)

C.DEBUG_STEPS = false -- log every step to openmw.log
C.DEBUG_FOLLOW = false -- log follow state once a second
C.DEBUG_WEAPONS = false -- log every bolt

return C
