--[[
An unloader's ways off the field and back (features/change_wagons.feature, silo_trips.feature): team.Round, forwards
only, on the harvested ground round the maize, whichever way round is shorter.
]]
local lu = require("luaunit")
local Round = require("team.Round")
local Vehicles = require("sim.Vehicles")
local Obstacles = require("world.Obstacles")

--- 45 m x 200 m of maize from (0, 0) on towards -x, 26 m of ground round it
local BLOCK = { x0 = -45, x1 = 0, z0 = 0, z1 = 200 }
local EDGE = { x0 = -71, x1 = 26, z0 = -26, z1 = 226 }
local GATES = { near = { x = -20, z = -26, yaw = math.pi }, far = { x = -20, z = 226, yaw = 0 },
                left = { x = 26, z = 100, yaw = math.pi / 2 }, right = { x = -71, z = 100, yaw = -math.pi / 2 } }

local function way(gate, more)
    local q = { edge = EDGE, gate = GATES[gate], from = { x = 8, z = 150, yaw = 0 }, standing = BLOCK, around = {} }
    for k, v in pairs(more or {}) do q[k] = v end
    return Round.off(Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" }), q), q
end
local function length(points)
    local s = 0
    for i = 2, #points do s = s + math.sqrt((points[i].x - points[i - 1].x) ^ 2 + (points[i].z - points[i - 1].z) ^ 2) end
    return s
end

TestRound = {}

function TestRound:testOutOfEveryGate()
    for name, G in pairs(GATES) do
        local points = way(name)
        lu.assertNotNil(points, name)
        local e = points[#points]
        lu.assertAlmostEquals((e.x - G.x) * math.sin(G.yaw) + (e.z - G.z) * math.cos(G.yaw), Round.DEFAULTS.yard, 0.1)
        lu.assertAlmostEquals((e.x - G.x) * math.cos(G.yaw) - (e.z - G.z) * math.sin(G.yaw),
                -Round.DEFAULTS.roadLane, 0.1)         -- (on the right)
        -- never near the maize or over the edge, but for the gate
        for _, p in ipairs(points) do
            lu.assertTrue(p.x > 1 or p.x < -46 or p.z < -1 or p.z > 201, name)
        end
    end
end

function TestRound:testTheShorterWayRound()
    lu.assertTrue(length(way("far")) < 200)
end

function TestRound:testItTurnsRoundWhereThereIsRoomForIt()
    -- (round the field to the near gate: more than 420 m; two rounds further in there is room to turn round)
    local further = { from = { x = -7, z = 150, yaw = 0 }, standing = { x0 = -30, x1 = -15, z0 = 0, z1 = 200 } }
    lu.assertTrue(length(way("near", further)) < 340)
    lu.assertTrue(length(way("near")) > 400)
end

function TestRound:testOnlyAheadIfItMayNotTurnBack()
    local points = way("near", { ahead = true })
    local far = -math.huge
    for _, p in ipairs(points) do far = math.max(far, p.z) end
    lu.assertTrue(far > 201)
    lu.assertTrue(length(points) > 350)
end

function TestRound:testRoundWhatIsInTheWay()
    local lane = { { x = -5, z = 0 }, { x = 5.5, z = 0 }, { x = 5.5, z = 215 }, { x = -5, z = 215 } }
    local points = way("far", { around = { lane } })
    lu.assertNotNil(points)
    local O = Obstacles.new({ lane })
    for _, p in ipairs(points) do lu.assertTrue(O:clearance({ { x = p.x, z = p.z, yaw = 0, front = 1, rear = 1, width = 2 } }) > 0) end
end

function TestRound:testNoWayWhereThereIsNone()
    lu.assertNil(way("far", { around = { { { x = -80, z = 205 }, { x = 40, z = 205 }, { x = 40, z = 210 }, { x = -80, z = 210 } } } }))
end

--- back to a lane beside the maize, 7 m from its edge, `along` m up the side
local function back(gate, along, more)
    local q = { edge = EDGE, gate = GATES[gate], to = { x = 4, z = along, yaw = 0 }, standing = BLOCK }
    for k, v in pairs(more or {}) do q[k] = v end
    return Round.back(Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" }), q)
end

function TestRound:testBackInThroughEveryGate()
    for name in pairs(GATES) do
        for _, along in ipairs({ 20, 60, 150 }) do
            local points = back(name, along)
            lu.assertNotNil(points, name .. along)
            local e = points[#points]
            lu.assertAlmostEquals(e.x, 4, 0.1)
            lu.assertAlmostEquals(e.z, along, 0.1)
        end
    end
end

function TestRound:testBackAgainstTheChoppersWayWhereThereIsRoomToTurn()
    -- the gate at the far end, the lane at the near one: with the chopper it is all the way round
    local _, length = back("far", 20, { to = { x = -11, z = 20, yaw = 0 }, standing = { x0 = -30, x1 = -15, z0 = 0, z1 = 200 } })
    lu.assertTrue(length < 480, length)
    local _, round = back("far", 20)
    lu.assertTrue(round > length + 50, round)
end

--- four rounds of a spiral are cut, the gate in the side ahead and to the side: no driving out to the corner of the field
function TestRound:testOffFromDeepInside()
    local E = { x0 = -142.75, x1 = 30.25, z0 = -26.5, z1 = 156.5 }
    local M = { x0 = -93.75, x1 = -18.75, z0 = 15, z1 = 107.5 }
    -- the others' lane beside it
    local lane = { { x = -93.75, z = 75 }, { x = -93.75, z = 9 }, { x = -102, z = 9 }, { x = -102, z = 75 } }
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    local points, _, seconds = Round.off(rig, { edge = E, gate = { x = -56.25, z = -26.5, yaw = math.pi }, standing = M,
                                                from = { x = -104.5, z = 15, yaw = math.pi }, around = { lane }, ahead = true })
    lu.assertNotNil(points)
    lu.assertTrue(length(points) < 190, length(points))     -- (60 m across, 41 m down, 80 m of road)
    -- (how long it takes is known with it)
    lu.assertTrue(seconds > length(points) / 7 and seconds < length(points) / 3, seconds)
end

function TestRound:testBackToALaneDeepInside()
    local E = { x0 = -142.75, x1 = 30.25, z0 = -26.5, z1 = 156.5 }
    local M = { x0 = -93.75, x1 = -18.75, z0 = 15, z1 = 107.5 }
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    -- beside the near side (towards +x), from a gate in the right one: round one corner
    local points = Round.back(rig, { edge = E, gate = { x = -142.75, z = 65, yaw = -math.pi / 2 }, standing = M,
                                     to = { x = -60, z = 6, yaw = math.pi / 2 } })
    lu.assertNotNil(points)
    lu.assertTrue(length(points) < 285, length(points))     -- (50 m of it round in the yard)
end

--- from where it waits to a lane beside another side, without the gate
function TestRound:testRoundFromAPlaceOnTheField()
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    local points = Round.back(rig, { edge = EDGE, gate = GATES.near, standing = BLOCK,
                                     from = { x = 8, z = 60, yaw = 0 }, to = { x = -49, z = 120, yaw = math.pi } })
    lu.assertNotNil(points)
    lu.assertAlmostEquals(points[1].x, 8, 0.1)
    lu.assertAlmostEquals(points[1].z, 60, 0.1)
    lu.assertTrue(length(points) < 330, length(points))
    for _, p in ipairs(points) do lu.assertTrue(p.z > 0 and p.z < 226) end
end

--- the closest two come to each other on their ways (middles of tractors and wagons), the second one `later` s later
local function closest(a, b, later)
    local every, best = Round.DEFAULTS.checkEvery, math.huge
    for m, p in ipairs(a) do
        local q = b[m - math.floor(later / every + 0.5)]
        if q then
            for _, u in ipairs({ { p.x, p.z }, { p.tx, p.tz } }) do
                for _, v in ipairs({ { q.x, q.z }, { q.tx, q.tz } }) do
                    best = math.min(best, math.sqrt((u[1] - v[1]) ^ 2 + (u[2] - v[2]) ^ 2))
                end
            end
        end
    end
    return best
end

--- one drives off the field, the other one comes back: never close to each other, whoever sets off when
function TestRound:testClearOfAnotherOnItsWay()
    local met, found = 0, 0
    for _, gate in ipairs({ "near", "left" }) do
        local _, _, _, out = Round.off(Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" }),
                { edge = EDGE, gate = GATES[gate], standing = BLOCK, from = { x = 8, z = 60, yaw = 0 }, ahead = true })
        for at = 0, 60, 10 do
            local _, _, _, alone = back(gate, 60)
            if closest(out, alone, at) < 4 then met = met + 1 end
            local points, _, _, trace = back(gate, 60, { others = { { trace = out, at = at } } })
            if points then
                found = found + 1
                lu.assertTrue(closest(out, trace, at) > 4.5, string.format("%s %d: %.1f m", gate, at, closest(out, trace, at)))
            end
        end
    end
    lu.assertTrue(met > 0, "they never met anyway")
    lu.assertTrue(found >= 5, found .. " ways")       -- (of 14: else it waits a little)
end

function TestRound:testEveryoneHasItsPlaceInTheYard()
    local a, b = Round.yard(GATES.left, 1), Round.yard(GATES.left, 2)
    lu.assertAlmostEquals(math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2), Round.DEFAULTS.bays, 0.01)
    local points = way("left", { place = 2 })
    lu.assertAlmostEquals(points[#points].x, b.x, 0.1)
    lu.assertAlmostEquals(points[#points].z, b.z, 0.1)
end

---------------------------------------------------------------------------------------------------------------------
-- in time slices (a game frame never waits for a way): Round.startOff, Round.startBack, job:step

local function rigs() return Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" }) end

--- off and back through every gate; one with another on its way; one where there is none
local function slicedWays()
    local all = {}
    for name, G in pairs(GATES) do
        all[name .. " off"] = { start = Round.startOff, whole = Round.off,
                                q = { edge = EDGE, gate = G, from = { x = 8, z = 150, yaw = 0 }, standing = BLOCK } }
        all[name .. " back"] = { start = Round.startBack, whole = Round.back,
                                 q = { edge = EDGE, gate = G, to = { x = 4, z = 60, yaw = 0 }, standing = BLOCK } }
    end
    for _, how in ipairs({ "off", "back" }) do
        all["lanes " .. how] = { start = how == "off" and Round.startOff or Round.startBack, whole = Round[how],
                                 q = { edge = EDGE, gate = GATES.left, [how == "off" and "from" or "to"] = { x = 8, z = 60, yaw = 0 },
                                       standing = BLOCK, with = { 10, 12, 14 }, against = { 3, 4.5 } } }
    end
    local _, _, _, out = Round.off(rigs(), { edge = EDGE, gate = GATES.left, standing = BLOCK, ahead = true,
                                             from = { x = 8, z = 60, yaw = 0 } })
    all.others = { start = Round.startBack, whole = Round.back,
                   q = { edge = EDGE, gate = GATES.left, to = { x = 4, z = 60, yaw = 0 }, standing = BLOCK,
                         others = { { trace = out, at = 20 } } } }
    all.none = { start = Round.startOff, whole = Round.off,
                 q = { edge = EDGE, gate = GATES.far, from = { x = 8, z = 150, yaw = 0 }, standing = BLOCK,
                       around = { { { x = -80, z = 205 }, { x = 40, z = 205 }, { x = 40, z = 210 }, { x = -80, z = 210 } } } } }
    return all
end

--- steps the job to its end, `units` a slice -> its result, the slices it took, the most units one of them used
local function finish(job, units)
    local slices, most = 0, 0
    repeat
        local done = job:step(units)
        slices, most = slices + 1, math.max(most, job.lastUnits)
        lu.assertTrue(slices < 1e6, "it never ends")
    until done
    return job.result, slices, most
end

TestRoundSlices = {}

function TestRoundSlices:testInSlicesItFindsTheSameWay()
    for name, w in pairs(slicedWays()) do
        local points, length, seconds, trace = w.whole(rigs(), w.q)
        local r, slices = finish(w.start(rigs(), w.q), 100)
        lu.assertEquals(r.points, points, name)
        lu.assertEquals(r.trace, trace, name)
        if points then
            lu.assertEquals({ r.length, r.seconds }, { length, seconds }, name)
        else
            lu.assertEquals(r.met, length, name)
        end
        lu.assertTrue(name == "none" or slices > 5, name .. ": " .. slices .. " slices")
    end
end

function TestRoundSlices:testASliceKeepsItsUnits()
    for name, w in pairs(slicedWays()) do
        local job = w.start(rigs(), w.q)
        local _, _, most = finish(job, 100)
        lu.assertTrue(most < 100 + Round.MOST_AT_ONCE, string.format("%s: %.0f units in a slice of 100", name, most))
        local other = w.start(rigs(), w.q)
        finish(other, 3000)
        lu.assertAlmostEquals(other.units, job.units, 1e-6 * job.units)
    end
end

--- a piece of the work that forgets to hand on shows here: the steps of the Lua machine in one slice are counted
function TestRoundSlices:testNothingRunsOnWithoutHandingOn()
    local every, most, where = 100, 0, nil
    for name, w in pairs(slicedWays()) do
        jit.off()
        jit.flush()
        local since = 0
        local job = w.start(rigs(), w.q)
        -- (a hook belongs to all coroutines in LuaJIT)
        debug.sethook(function() since = since + every end, "", every)
        local ok, why = pcall(function()
            repeat
                since = 0
                local done = job:step(1)
                if since > most then most, where = since, name end
            until done
        end)
        debug.sethook()
        jit.on()
        lu.assertTrue(ok, tostring(why))
    end
    lu.assertTrue(most <= 100000, string.format("%s: %d steps of the Lua machine at once", tostring(where), most))
end

function TestRoundSlices:testASliceCanBeGivenTimeInstead()
    local now, asked = 0, 0
    local w = slicedWays()["near back"]
    local job = w.start(rigs(), w.q, { clock = function() now, asked = now + 0.0001, asked + 1 return now end })
    local slices = 0
    repeat
        asked = 0
        local done = job:step(nil, 0.001)
        slices = slices + 1
        lu.assertTrue(asked <= 12, asked .. " looks at the clock")
    until done
    lu.assertTrue(slices > 5)
    lu.assertEquals(job.result.points, (w.whole(rigs(), w.q)))
end

--- several at once with one model of the rig, one of them dropped: none notices the others
function TestRoundSlices:testSeveralAtOnceDoNotMix()
    local jobs, ways, rig = {}, slicedWays(), rigs()
    for name, w in pairs(ways) do jobs[name] = w.start(rig, w.q) end
    local dropped = ways.others.start(rig, ways.others.q)
    local left = true
    while left do
        left = false
        for _, job in pairs(jobs) do if not job:step(60) then left = true end end
        if dropped.units < 200 then dropped:step(60) else dropped:abandon() end
    end
    lu.assertTrue(dropped:step(60))
    lu.assertNil(dropped.result)
    for name, job in pairs(jobs) do lu.assertEquals(job.result.points, (ways[name].whole(rigs(), ways[name].q)), name) end
end

function TestRoundSlices:testAnErrorComesOutOfTheStep()
    local job = Round.startOff(rigs(), { edge = EDGE, gate = GATES.near })
    lu.assertError(function() finish(job, 1000) end)
end

---------------------------------------------------------------------------------------------------------------------
-- the way is driven in thought by team.Round's own reckoning: it must come out as the vehicle drives it

local Course = require("drive.Course")
local Driver = require("drive.Driver")

--- the rig driven along a way as the mod drives it, step by step -> its trace as Round's, the seconds it takes, the
--- least clearance (as team.Round looks: every checkEvery s)
local function driven(q, points, start)
    local D, rig = Round.DEFAULTS, rigs()
    local polygons = { }
    local M = q.standing
    if M then polygons[1] = { { x = M.x0, z = M.z0 }, { x = M.x1, z = M.z0 }, { x = M.x1, z = M.z1 }, { x = M.x0, z = M.z1 } } end
    for _, p in ipairs(q.around or {}) do polygons[#polygons + 1] = p end
    local O = Obstacles.new(polygons)
    rig:place({ x = start.x, z = start.z, yaw = start.yaw, speed = 10 / 3.6 })
    local driver = Driver.new(rig, Course.new({ { points = points } }),
            { speed = D.speed, lateralAcceleration = D.lateralAcceleration })
    local t, nextCheck, trace, clear = 0, 0, {}, math.huge
    while not driver:isFinished() do
        if t >= nextCheck then
            nextCheck = nextCheck + D.checkEvery
            lu.assertFalse(rig:isJackknifed())
            clear = math.min(clear, O:clearance(rig:outline()))
            trace[#trace + 1] = { x = rig.x, z = rig.z, tx = rig.tx, tz = rig.tz }
        end
        rig:step(0.05, driver:update(0.05, { pose = rig:pose(), trailer = rig:trailerPose() }))
        t = t + 0.05
    end
    return trace, t, clear
end

function TestRound:testTheVehicleDrivesItAsReckoned()
    for name, w in pairs(slicedWays()) do
        local q = w.q
        local points, _, seconds, trace = w.whole(rigs(), q)
        if points then
            local real, t, clear = driven(q, points, q.from or Round.yard(q.gate))
            lu.assertTrue(clear > Round.DEFAULTS.clear - 0.1, string.format("%s: %.2f m clear", name, clear))
            lu.assertAlmostEquals(seconds, t, 1, name)
            for k = 1, math.min(#real, #trace) do
                local a, b = real[k], trace[k]
                -- (half a second ahead or behind at most: the others are kept clear of for 8 s before and after)
                local far = Round.DEFAULTS.speed / 2
                lu.assertTrue((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2 < far ^ 2 and (a.tx - b.tx) ^ 2 + (a.tz - b.tz) ^ 2 < far ^ 2,
                        string.format("%s: %.1f m off after %.1f s", name, math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2), k * 0.3))
            end
        end
    end
end

--- team.Round looks at the obstacles without their grid (world.Obstacles): as near as they really are
function TestRound:testTheExactLookAtTheObstaclesSaysWhatTheDistanceSays()
    local polygons = { { { x = 0, z = 0 }, { x = 10, z = 0 }, { x = 10, z = 10 }, { x = 0, z = 10 } },
                       { { x = 20, z = 0 }, { x = 30, z = 0 }, { x = 30, z = 4 }, { x = 24, z = 4 }, { x = 24, z = 10 }, { x = 20, z = 10 } },
                       { { x = -30, z = -8 }, { x = -5, z = -14 }, { x = -28, z = -20 } } }
    local O = Obstacles.new(polygons, { cell = 0.1, sampleStep = 0.1 })
    math.randomseed(7)
    local function random(lo, hi) return lo + (hi - lo) * math.random() end
    local clear, all = 0, 1500
    for _ = 1, all do
        local x, z = random(-45, 45), random(-35, 25)
        lu.assertAlmostEquals(O:distanceTo(x, z), Obstacles.exactDistance(polygons, x, z), 1e-9)
        local box = { x = x, z = z, yaw = random(-4, 4), front = random(0, 6), rear = random(0, 7), width = random(0.2, 10) }
        local gap, far = random(0.1, 2), nil
        far = O:clearance({ box })
        -- (the samples miss a little)
        if math.abs(far - gap) > 0.1 then lu.assertEquals(O:boxesClear({ box }, gap), far > gap) end
        if far > gap then clear = clear + 1 end
    end
    lu.assertTrue(clear > all / 5 and clear < all * 4 / 5, clear .. " of " .. all .. " clear")
    lu.assertTrue(Obstacles.new({}):boxesClear({ { x = 0, z = 0, yaw = 0, front = 4, rear = 2, width = 3 } }, 1))
    lu.assertEquals(Obstacles.new({}):distanceTo(0, 0), math.huge)
end

---------------------------------------------------------------------------------------------------------------------
-- a field in beds worked by several choppers: the lane between two blocks of maize, off it at its end and into it at its
-- beginning, whichever way round the field is shorter

local OUT = 22.5 + 4            -- m of headland and strip round the maize

--- `across` m x `length` m of maize from (0, 0) on towards -x, in `beds` beds, a lane `lane` m wide cut between them
local function inBeds(across, length, beds, lane)
    local f = { edge = { x0 = -across - OUT, x1 = OUT, z0 = -OUT, z1 = length + OUT }, blocks = {}, lanes = {}, length = length,
                across = across }
    local x1 = 0
    for b = 1, beds do
        local x0 = -across * b / beds + (b < beds and lane / 2 or 0)
        f.blocks[b] = { x0 = x0, x1 = x1, z0 = 0, z1 = length }
        if b < beds then f.lanes[b] = x0 - lane / 2 end
        x1 = x0 - lane
    end
    f.gates = { near = { x = -across / 2, z = -OUT, yaw = math.pi }, far = { x = -across / 2, z = length + OUT, yaw = 0 },
                left = { x = OUT, z = length / 2, yaw = math.pi / 2 },
                right = { x = -across - OUT, z = length / 2, yaw = -math.pi / 2 } }
    return f
end

local FIELDS = { { 200, 600, 3, 7.5 }, { 300, 900, 3, 7.5 }, { 300, 900, 4, 7.5 }, { 200, 600, 3, 15 } }

--- what stands, as a request has it: one block, the others as polygons
local function standingIn(f, q)
    q.edge, q.standing, q.around = f.edge, f.blocks[1], {}
    for b = 2, #f.blocks do
        local M = f.blocks[b]
        q.around[b - 1] = { { x = M.x0, z = M.z0 }, { x = M.x1, z = M.z0 }, { x = M.x1, z = M.z1 }, { x = M.x0, z = M.z1 } }
    end
    return q
end

--- the way round the field with square corners, from the end of a lane at x (the side z of the edge) to the gate, the
--- shorter way round; and the road
local function square(f, x, z, gate)
    local E, G = f.edge, f.gates[gate]
    local W, H = E.x1 - E.x0, E.z1 - E.z0
    -- round the edge: from (x1, z0) up, over, down, back
    local function at(px, pz)
        if px >= E.x1 - 0.01 then return pz - E.z0 elseif pz >= E.z1 - 0.01 then return H + E.x1 - px
        elseif px <= E.x0 + 0.01 then return H + W + E.z1 - pz else return 2 * H + W + px - E.x0 end
    end
    local d = math.abs(at(x, z) - at(G.x, G.z))
    return math.min(d, 2 * (W + H) - d) + Round.DEFAULTS.yard
end

local function assertBetweenTheBlocks(q, points, name)
    local _, _, clear = driven(q, points, q.from or Round.yard(q.gate))
    lu.assertTrue(clear > Round.DEFAULTS.clear - 0.1, string.format("%s: %.2f m to the maize", name, clear))
end

TestRoundBeds = {}

function TestRoundBeds:testOffALaneBetweenTwoBlocks()
    for n, size in ipairs(FIELDS) do
        local f = inBeds(unpack(size))
        for side in pairs(f.gates) do
            for b, x in ipairs(f.lanes) do
                for _, yaw in ipairs({ 0, math.pi }) do
                    local z = f.length / 2 + 20
                    local q = standingIn(f, { gate = f.gates[side], from = { x = x, z = z, yaw = yaw }, ahead = b == 1 })
                    local name = string.format("field %d, gate %s, lane %d, %s", n, side, b, yaw == 0 and "up" or "down")
                    local points, length = Round.off(rigs(), q)
                    lu.assertNotNil(points, name)
                    local ends = yaw == 0 and f.edge.z1 or f.edge.z0
                    local most = math.abs(ends - z) + square(f, x, ends, side)
                    lu.assertTrue(length < most + 10, string.format("%s: %.0f m, round the edge %.0f", name, length, most))
                    assertBetweenTheBlocks(q, points, name)
                end
            end
        end
    end
end

--- where the change is near the end of the lane there is just the headland to turn on
function TestRoundBeds:testOffJustBeforeTheEndOfTheLane()
    local f = inBeds(200, 600, 3, 7.5)
    for side in pairs(f.gates) do
        local q = standingIn(f, { gate = f.gates[side], from = { x = f.lanes[2], z = f.length - 4, yaw = 0 } })
        local points, length = Round.off(rigs(), q)
        lu.assertNotNil(points, side)
        lu.assertTrue(length < 4 + OUT + square(f, f.lanes[2], f.edge.z1, side) + 10, side .. " " .. length)
        assertBetweenTheBlocks(q, points, side)
    end
end

function TestRoundBeds:testBackIntoALaneBetweenTwoBlocks()
    for n, size in ipairs(FIELDS) do
        local f = inBeds(unpack(size))
        for side in pairs(f.gates) do
            for b, x in ipairs(f.lanes) do
                for _, yaw in ipairs({ 0, math.pi }) do
                    for _, on in ipairs({ 20, 200 }) do
                        local z = yaw == 0 and on or f.length - on
                        local q = standingIn(f, { gate = f.gates[side], to = { x = x, z = z, yaw = yaw } })
                        local name = string.format("field %d, gate %s, lane %d, %s, %d m in it", n, side, b, yaw == 0 and "up" or "down", on)
                        local points, length = Round.back(rigs(), q)
                        lu.assertNotNil(points, name)
                        local e = points[#points]
                        lu.assertAlmostEquals(e.x, x, 0.1)
                        lu.assertAlmostEquals(e.z, z, 0.1)
                        local most = on + OUT + square(f, x, yaw == 0 and f.edge.z0 or f.edge.z1, side)
                        -- (50 m of it round in the yard)
                        lu.assertTrue(length < most + 60, string.format("%s: %.0f m, round the edge %.0f", name, length, most))
                        assertBetweenTheBlocks(q, points, name)
                    end
                end
            end
        end
    end
end

--- gates anywhere along the sides, to a little before the corners of the maize
function TestRoundBeds:testTheGateFurtherAlongTheSide()
    local f = inBeds(200, 600, 3, 7.5)
    local x = f.lanes[1]
    for _, G in ipairs({ { x = OUT, z = 30, yaw = math.pi / 2 }, { x = OUT, z = 570, yaw = math.pi / 2 },
                         { x = -200 - OUT, z = 30, yaw = -math.pi / 2 }, { x = x + 3, z = -OUT, yaw = math.pi },
                         { x = x - 15, z = -OUT, yaw = math.pi }, { x = -30, z = -OUT, yaw = math.pi } }) do
        f.gates.here = G
        local name = string.format("gate %.0f %.0f", G.x, G.z)
        local off = standingIn(f, { gate = G, from = { x = x, z = 40, yaw = math.pi } })
        local points, length = Round.off(rigs(), off)
        lu.assertNotNil(points, name)
        local round = OUT + square(f, x, f.edge.z0, "here")
        lu.assertTrue(length < 40 + round + 10, string.format("%s: off %.0f m, round the edge %.0f", name, length, 40 + round))
        assertBetweenTheBlocks(off, points, name)
        local back = standingIn(f, { gate = G, to = { x = x, z = 40, yaw = 0 } })
        points, length = Round.back(rigs(), back)
        lu.assertNotNil(points, name)
        lu.assertTrue(length < 40 + round + 60, string.format("%s: back %.0f m, round the edge %.0f", name, length, 40 + round))
        assertBetweenTheBlocks(back, points, name)
    end
end

--- out of one lane and into another, without the gate: either way round
function TestRoundBeds:testFromLaneToLane()
    local f = inBeds(300, 900, 4, 7.5)
    for _, c in ipairs({ { 1, 3 }, { 3, 1 }, { 1, 2 }, { 2, 1 } }) do
        -- (on at the end of the one into the other one's beginning there)
        local q = standingIn(f, { gate = f.gates.near, from = { x = f.lanes[c[1]], z = 800, yaw = 0 },
                                  to = { x = f.lanes[c[2]], z = 860, yaw = math.pi } })
        local points, length = Round.back(rigs(), q)
        lu.assertNotNil(points, c[1] .. " to " .. c[2])
        lu.assertTrue(length < 100 + 40 + 2 * OUT + math.abs(f.lanes[c[1]] - f.lanes[c[2]]), length)
        assertBetweenTheBlocks(q, points, c[1] .. " to " .. c[2])
    end
    -- from beside the field's edge into a lane: against the chopper's way round it is much shorter
    local q = standingIn(f, { gate = f.gates.near, from = { x = -300 - 4, z = 800, yaw = 0 }, to = { x = f.lanes[3], z = 860, yaw = math.pi } })
    local points, length = Round.back(rigs(), q)
    lu.assertNotNil(points)
    lu.assertTrue(length < 300, length)
    assertBetweenTheBlocks(q, points, "from the edge")
end

function TestRound:testOutOfALaneOnlyTheChoppersWay()
    -- two beds, a lane between them, the gate nearer the other way round: at its end it turns right all the same
    local E = { x0 = -142.75, x1 = 30.25, z0 = -26.5, z1 = 226.5 }
    local q = { edge = E, gate = { x = 30.25, z = 180, yaw = math.pi / 2 }, from = { x = -59, z = 201, yaw = 0 },
                standing = { x0 = -116, x1 = -64, z0 = 0, z1 = 200 }, around = { { { x = -56, z = 0 }, { x = 4, z = 0 },
                { x = 4, z = 200 }, { x = -56, z = 200 } } } }
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    local free = Round.off(rig, q)
    q.withOnly = true
    local with = Round.off(rig, q)
    lu.assertNotNil(free)
    lu.assertNotNil(with)
    lu.assertTrue(length(with) > length(free) + 100)
    for i = 1, 60 do lu.assertTrue(with[i].x < -58.5, i .. " " .. with[i].x) end
end

function TestRound:testBackFromAPlaceOnTheRoad()
    -- it waits on the road before the gate: from there on, not from the yard
    local G = GATES.near
    local at = { x = G.x - Round.DEFAULTS.roadLane, z = G.z - 22, yaw = 0 }
    local points, _, seconds = back("near", 60, { onRoad = at })
    lu.assertNotNil(points)
    lu.assertAlmostEquals(points[1].x, at.x, 0.1)
    lu.assertAlmostEquals(points[1].z, at.z, 0.1)
    lu.assertAlmostEquals(points[#points].z, 60, 0.1)
    local _, _, whole = back("near", 60)
    lu.assertTrue(seconds < whole - 15)
end

function TestRound:testItTurnsRoundOnTheFieldWhereThatIsShorter()
    -- it waits far up beside the maize, its place is further down the same side: back down and round, not once round the field
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    local maize = { x0 = -60, x1 = -15, z0 = 0, z1 = 600 }
    local points = Round.back(rig, { edge = { x0 = -86, x1 = 26, z0 = -26, z1 = 626 }, gate = { x = -20, z = -26, yaw = math.pi },
                                     standing = maize, from = { x = 16, z = 560, yaw = 0 }, to = { x = -9, z = 200, yaw = 0 } })
    lu.assertNotNil(points)
    lu.assertTrue(length(points) < 560, length(points))
end

--- one drives on ahead of it the same way: that is no meeting (it keeps its distance: traffic.Traffic)
function TestRound:testBehindAnotherTheSameWay()
    local first = back("near", 60)
    local _, _, _, trace = back("near", 150)        -- (it drives on further up the same side)
    lu.assertNotNil(first)
    local points = back("near", 60, { others = { { trace = trace, at = 4 } } })
    lu.assertNotNil(points)
    lu.assertAlmostEquals(length(points), length(first), 1)
    -- but not where the other one has come to the end of its way and stands
    local _, _, _, own = back("near", 60)
    lu.assertNil(back("near", 60, { others = { { trace = { own[#own] }, at = 0 } } }))
end

---------------------------------------------------------------------------------------------------------------------
-- several crews on one field: the lanes round it are roads, one for each direction (q.with, q.against). Along a side a
-- way is exactly on one of them, but for short stretches where it joins or leaves it

local WITH, AGAINST = { 10, 12, 14 }, { 3, 4.5 }
local SHORT = 3 * 1.25 * 11.1       -- m: three of its wide bends' radii
local HEADINGS = { 0, -math.pi / 2, math.pi, math.pi / 2 }      -- with the chopper: up the left side, over, down, back

--- how a way keeps to the lanes, looked at point by point -> what is wrong with it (nil: nothing)
---   on a lane: not further than 0.3 m from one of its direction, along the side
---   in the field's middle: on its line into or out of a lane between two blocks, or straight across to it
---   all the rest is joining, leaving, a corner, the gate: never longer than it takes, never long at a slant
local function offTheLanes(q, points)
    local E = q.edge
    local function inset(side, p)
        if side == 1 then return E.x1 - p.x elseif side == 2 then return E.z1 - p.z
        elseif side == 3 then return p.x - E.x0 else return p.z - E.z0 end
    end
    local function middle(p)
        for side = 1, 4 do if inset(side, p) < 30 then return false end end
        return true
    end
    local between, slanting, wrong, longest = 0, 0, 0, 0
    for i = 2, #points do
        local a, p = points[i - 1], points[i]
        local dx, dz = p.x - a.x, p.z - a.z
        local l = math.sqrt(dx * dx + dz * dz)
        local yaw = math.atan2(dx, dz)
        local inField = p.x > E.x0 and p.x < E.x1 and p.z > E.z0 and p.z < E.z1
        local upright = math.abs(math.sin(2 * yaw)) < 0.06
        local lane = false
        for side, h in ipairs(HEADINGS) do
            local along, d = math.cos(yaw - h), inset(side, p)
            if d < 17 and inField then
                for _, m in ipairs(along > 0 and q.with or q.against) do
                    if math.abs(along) > 0.998 and math.abs(d - m) < 0.3 then lane = true end
                end
                -- (along the side in the lane of those who come the other way: closer than 4.6 m to them)
                if along > 0.94 and d < 4.5 + 4.6 or along < -0.94 and d > 10 - 4.6 then
                    wrong = wrong + l
                    if wrong > SHORT then return string.format("%.0f m in the others' lane at %.0f %.0f", wrong, p.x, p.z) end
                end
            end
        end
        -- (beside a place further in: its own line, along the side but off the lanes)
        local across = false
        for _, t in ipairs({ q.from or q.to, q.to or q.from }) do
            local s = math.abs((p.x - t.x) * math.cos(t.yaw) - (p.z - t.z) * math.sin(t.yaw))
            for side, h in ipairs(HEADINGS) do
                if math.cos(t.yaw - h) > 0.9 and inset(side, t) > 30 and s < 0.3 and upright then across = true end
            end
        end
        if lane or not inField or across or upright and middle(p) then
            between, slanting, wrong = 0, 0, 0
        else
            between = between + l
            longest = math.max(longest, between)
            if not upright and math.abs(math.sin(2 * yaw)) < 0.6 then slanting = slanting + l end
            if between > 2 * SHORT then return string.format("%.0f m off the lanes at %.0f %.0f", between, p.x, p.z) end
            if slanting > SHORT then return string.format("%.0f m at a slant at %.0f %.0f", slanting, p.x, p.z) end
        end
    end
    return nil, longest
end

--- fields split into beds, one crew each: a lane cut between them, or still shut
local CREWS = { { 120, 200, 2 }, { 200, 300, 3 }, { 200, 600, 2 }, { 200, 600, 3 } }

--- calls visit(name, how ("off" / "back"), q) for every way a crew asks for
local function forTheCrews(visit)
    for _, size in ipairs(CREWS) do
        local f = inBeds(size[1], size[2], size[3], 15)
        local L = size[2]
        -- beside the outermost rows (the chopper's lane, the waiting place), from below up and from above down
        local places = {}
        for _, aside in ipairs({ 4.5, 10 }) do
            places[#places + 1] = { x = aside, yaw = 0, what = "left side " .. aside }
            places[#places + 1] = { x = -size[1] - aside, yaw = math.pi, what = "right side " .. aside }
        end
        for b, x in ipairs(f.lanes) do
            places[#places + 1] = { x = x - 3, yaw = 0, what = "lane " .. b .. " up", inside = true }
            places[#places + 1] = { x = x + 3, yaw = math.pi, what = "lane " .. b .. " down", inside = true }
        end
        for gate, G in pairs(f.gates) do
            for _, p in ipairs(places) do
                local function at(along) return { x = p.x, z = p.yaw == 0 and along or L - along, yaw = p.yaw } end
                for _, along in ipairs({ 30, L / 2, L - 30, L + 1 }) do
                    local q = standingIn(f, { gate = G, from = at(along), with = WITH, against = AGAINST, withOnly = p.inside, place = 2 })
                    visit(string.format("%dx%d in %d, gate %s, off from %s at %.0f", size[1], L, size[3], gate, p.what, along), "off", q)
                end
                for _, along in ipairs({ 0, 20, 45, L / 2, L - 60 }) do
                    local q = standingIn(f, { gate = G, to = at(along), with = WITH, against = AGAINST, place = 3 })
                    visit(string.format("%dx%d in %d, gate %s, back to %s at %.0f", size[1], L, size[3], gate, p.what, along), "back", q)
                end
            end
        end
    end
end

TestRoundLanes = {}

function TestRoundLanes:testEveryWayKeepsToTheLanes()
    local all, none, wrong = 0, {}, {}
    forTheCrews(function(name, how, q)
        local points = Round[how](rigs(), q)
        all = all + 1
        if not points then
            none[#none + 1] = name
        else
            local what = offTheLanes(q, points)
            if what then wrong[#wrong + 1] = name .. ": " .. what end
        end
    end)
    lu.assertEquals(#wrong, 0, string.format("%d of %d ways:\n%s", #wrong, all, table.concat(wrong, "\n", 1, math.min(#wrong, 40))))
    -- (there is hardly ever none)
    lu.assertTrue(#none <= all / 100, string.format("%d of %d have no way:\n%s", #none, all, table.concat(none, "\n", 1, math.min(#none, 40))))
end

--- rows later the outermost beds are narrow, the places beside them further in: nothing but the lanes by the edge is a road
function TestRoundLanes:testFromFurtherInTheFieldToo()
    local all, none, wrong = 0, {}, {}
    for _, size in ipairs({ { 120, 200 }, { 200, 600 } }) do
        local f = inBeds(size[1], size[2], 2, 15)
        local L = size[2]
        f.blocks[1].x1, f.blocks[2].x0 = -15, -size[1] + 15
        for gate, G in pairs(f.gates) do
            for _, place in ipairs({ { x = -15 + 5, yaw = 0 }, { x = -size[1] + 15 - 5, yaw = math.pi } }) do
                for _, along in ipairs({ 5, 45, L / 2 - 30, L / 2, L / 2 + 30, L - 20 }) do
                    local p = { x = place.x, z = place.yaw == 0 and along or L - along, yaw = place.yaw }
                    for _, how in ipairs({ "off", "back" }) do
                        local q = standingIn(f, { gate = G, with = WITH, against = AGAINST, [how == "off" and "from" or "to"] = p })
                        local points = Round[how](rigs(), q)
                        local name = string.format("%dx%d, gate %s, %s %.0f %.0f %.0f", size[1], L, gate, how, p.x, p.z, math.deg(p.yaw))
                        all = all + 1
                        if points then
                            local what = offTheLanes(q, points)
                            if what then wrong[#wrong + 1] = name .. ": " .. what end
                        else none[#none + 1] = name end
                    end
                end
            end
        end
    end
    lu.assertEquals(#wrong, 0, string.format("%d of %d ways:\n%s", #wrong, all, table.concat(wrong, "\n")))
    lu.assertEquals(#none, 0, table.concat(none, "\n"))
end

--- the gate is beside the place: straight across the lanes, not once round the field
function TestRoundLanes:testStraightAcrossToAGateCloseBy()
    local f = inBeds(150, 260, 2, 15)
    for _, side in ipairs({ { gate = "left", x = 4.5, yaw = 0, on = 1 }, { gate = "right", x = -150 - 4.5, yaw = math.pi, on = -1 } }) do
        for _, before in ipairs({ 8, 12, 25 }) do
            local q = standingIn(f, { gate = f.gates[side.gate], with = WITH, against = AGAINST, withOnly = true,
                                      from = { x = side.x, z = 130 - side.on * before, yaw = side.yaw } })
            local points, length = Round.off(rigs(), q)
            local name = side.gate .. " " .. before
            lu.assertNotNil(points, name)
            lu.assertTrue(length < 80 + 26 + 45, string.format("%s: off %.0f m", name, length))
            lu.assertNil((offTheLanes(q, points)), name)
            q = standingIn(f, { gate = f.gates[side.gate], with = WITH, against = AGAINST,
                                to = { x = side.x, z = 130 + side.on * (before + 3), yaw = side.yaw } })
            points, length = Round.back(rigs(), q)
            lu.assertNotNil(points, name)
            -- (50 m of it round in the yard)
            lu.assertTrue(length < 80 + 26 + 45 + 50, string.format("%s: back %.0f m", name, length))
            lu.assertNil((offTheLanes(q, points)), name)
        end
    end
end

--- at the end of a strip between two beds, pulled out to the side, its crew beside it up to a little beyond the end (its
--- wagon may not cut in there)
local function besideItsCrew(gate, more)
    local E = { x0 = -222.75, x1 = 30.25, z0 = -26.5, z1 = 326.5 }
    local function box(x0, x1, z0, z1) return { { x = x0, z = z0 }, { x = x1, z = z0 }, { x = x1, z = z1 }, { x = x0, z = z1 } } end
    local q = { edge = E, gate = gate, with = WITH, against = AGAINST, withOnly = true, place = 2,
                standing = { x0 = -122, x1 = -70.4, z0 = 0, z1 = 300 }, from = { x = -132.8, z = 0, yaw = math.pi },
                around = { box(-130.4, -122, -6, 60), box(-62.9, -3.75, 0, 300), box(-196.25, -137, 0, 300) } }
    for k, v in pairs(more or {}) do q[k] = v end
    return q
end

function TestRoundLanes:testOutOfAStripBesideItsCrew()
    for name, gate in pairs({ far = { x = -96, z = 326.5, yaw = 0 }, near = { x = -96, z = -26.5, yaw = math.pi },
                              left = { x = 30.25, z = 150, yaw = math.pi / 2 } }) do
        local q = besideItsCrew(gate)
        local points = Round.off(rigs(), q)
        lu.assertNotNil(points, name)
        lu.assertNil((offTheLanes(q, points)), name)
    end
end

--- only the choppers' way round, but the gate is in the side the strip leads to: to it at once, not once round the field
function TestRoundLanes:testOutOfAStripToAGateOnTheOtherHand()
    for _, aside in ipairs({ 15, 30, 45, 70 }) do
        local q = besideItsCrew({ x = -132.8 - aside, z = -26.5, yaw = math.pi })
        local points, length = Round.off(rigs(), q)
        lu.assertNotNil(points, aside)
        lu.assertTrue(length < aside + 26 + 80 + 20, string.format("%d m aside: %.0f m", aside, length))
        lu.assertNil((offTheLanes(q, points)), aside)
    end
end

--- somebody stands in the short way: it waits a little rather than going all round the field; far shorter ways round are fine
function TestRoundLanes:testItRatherWaitsThanGoingRoundTheField()
    local f = inBeds(200, 600, 2, 15)
    local q = standingIn(f, { gate = f.gates.left, to = { x = f.lanes[1] + 3, z = 560, yaw = math.pi }, with = WITH, against = AGAINST })
    local points, length = Round.back(rigs(), q)
    lu.assertNotNil(points)
    lu.assertTrue(length < 650, length)
    local stands = {}
    for k = 1, 1000 do stands[k] = { x = f.edge.x1 - 10, z = 450, tx = f.edge.x1 - 4, tz = 450 } end
    q.others = { { trace = stands, at = 0 } }
    local none, met = Round.back(rigs(), q)
    lu.assertNil(none)
    lu.assertTrue(met)
end
