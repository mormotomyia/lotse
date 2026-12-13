--[[
Lesson 5: the first cut between two beds (features/opening_cut.feature), as one sees it from outside: where everyone
is and how full the wagons are. team.Behind, team.Rows and team.RowTeam decide; the lab judges what lands in which
wagon and who drives where. (What the pipe reaches: tests/test_pipe_behind.lua.)
The second of two beds 60 m wide is harvested (tests/fixture_field.lua, F.beds), the first one stands all the time.
]]
local lu = require("luaunit")
local F = dofile(LAB .. "/tests/fixture_field.lua")

-- the beds meet 60 m to the right of the field's left edge; the first cut goes along there, up the field (+z)
local WIDTH, LITRES, CAPACITY = 7.5, 10, 44500
local BORDER = WIDTH / 2 - 60
local LANE = { left = BORDER, right = BORDER - WIDTH, middle = BORDER - WIDTH / 2 }
local UP_TO_THE_PIPE = 15 / 3.6         -- m/s, the next one past the full one

--- how full a wagon has to be at the start to be full after so many m of the header's width
local function fullAfter(metres) return 1 - metres * WIDTH * LITRES / CAPACITY end

local function firstCut() return F.beds(200, "near", nil, { rows = 2 }) end
local function fullInTheLane() return F.beds(200, "near", { fullAfter(100) }, { rows = 2 }) end
--- full after 100 m of the third pass, the one beside the first cut; the mod reckons with less maize: else it would
--- have changed at the end of the pass before
local function fullBesideTheStrip() return F.beds(200, "near", { fullAfter(2 * 200 + 100) }, { rows = 4, expected = 5 }) end
local function wholeBed() return F.beds(300, "near", nil, nil, 2000) end

--- the lab has no complaints, all of it is in the wagons, and nothing is cut in the other bed
local function assertClean(r)
    F.assertAllInTheWagons(r)
    lu.assertTrue(r.field.harvested < 1.005, "cut in the other bed too: " .. r.field.harvested)
end

local function assertNoUnloaderReverses(r)
    for k = 2, 3 do
        for _, s in ipairs(r.vehicles[k].samples) do
            lu.assertTrue(s.speed > -0.01, string.format("%s reverses at t=%.1f", r.vehicles[k].name, s.t))
        end
    end
end

--- is a rig, tractor and wagon, between the maize on both sides of the first cut
local function inTheLane(s, dims)
    for _, b in ipairs({ { s.x, dims.tractorWidth }, { s.tx, dims.trailerWidth } }) do
        if b[1] + b[2] / 2 > LANE.left or b[1] - b[2] / 2 < LANE.right then return false end
    end
    return true
end

--- along a pass up the field: a rig's front, its wagon's rear end
local function front(s, dims) return s.z + dims.tractorFront end
local function rear(s, dims) return s.tz - dims.trailerRear end

--- the first sample from `from` on for which is(i) holds
local function first(r, from, is)
    for i = from, #r.vehicles[1].samples do if is(i) then return i end end
end

--- The change from A to B in pass `row`, up the field (200 m): the chopper stands not much longer than B drives up to
--- the pipe; B's place there is `behind` m behind the chopper's (along the pass).
--- -> the samples at which the chopper stops, goes on, and has done the pass
local function assertShortStop(r, row, afterMetres, behind)
    local h, a, b = r.vehicles[1].samples, r.vehicles[2].samples, r.vehicles[3].samples
    local stops = first(r, 1, function(i) return h[i].row == row and a[i].pipe.fill > 0.9 and h[i].speed < 0.02 end)
    lu.assertNotNil(stops, "the chopper never stopped for the change")
    lu.assertAlmostEquals(h[stops].cutTo, afterMetres, 3)
    lu.assertTrue(a[stops].pipe.fill > 0.99, "A is only " .. a[stops].pipe.fill .. " full")
    lu.assertEquals(b[stops].pipe.fill, 0)
    local goesOn = first(r, stops, function(i) return h[i].speed > 0.1 end)
    lu.assertNotNil(goesOn, "the chopper never went on")
    local way = h[stops].z - behind - b[stops].z
    local stood = h[goesOn].t - h[stops].t
    lu.assertTrue(stood < way / UP_TO_THE_PIPE + 5, string.format("it stood %.1f s, B had %.1f m to drive", stood, way))
    -- and the rest of this pass goes into B's wagon
    local atEnd = first(r, goesOn, function(i) return h[i].row ~= row end)
    lu.assertAlmostEquals(b[atEnd].pipe.fill * CAPACITY, (200 - h[stops].cutTo) * WIDTH * LITRES, 100)
    return stops, goesOn, atEnd
end

--- A ends in the yard, beyond the gate
local function assertInTheYard(r)
    local s, G = r.vehicles[2].samples, r.field.gate
    local e = s[#s]
    lu.assertTrue((e.x - G.x) * math.sin(G.yaw) + (e.z - G.z) * math.cos(G.yaw) > 70, "A ends at " .. e.x .. ", " .. e.z)
end

TestOpeningCut = {}

function TestOpeningCut:testTheFirstCutGoesIntoTheWagonBehind()
    local r = firstCut()
    assertClean(r)
    assertNoUnloaderReverses(r)
    local H, A, B = r.vehicles[1], r.vehicles[2], r.vehicles[3]
    local seen = 0
    for i, h in ipairs(H.samples) do
        -- (both are in the lane by then)
        if h.row == 1 and h.cutTo > 80 and h.cutTo < 195 then
            seen = seen + 1
            local a, b = A.samples[i], B.samples[i]
            lu.assertTrue(a.pipe.reached)
            lu.assertTrue(inTheLane(a, A.dims) and inTheLane(b, B.dims), "out of the lane at t=" .. h.t)
            -- close behind the chopper, the other one behind it; each on its own side
            lu.assertAlmostEquals(h.z - H.dims.bodyRear - front(a, A.dims), 3.5, 0.6)
            lu.assertTrue(front(b, B.dims) < rear(a, A.dims))
            lu.assertTrue((a.x - LANE.middle) * (b.x - LANE.middle) < 0)
        end
    end
    lu.assertTrue(seen > 0, "never in the lane together")
end

function TestOpeningCut:testFullInTheMiddleOfTheLane()
    local r = fullInTheLane()
    assertClean(r)
    assertNoUnloaderReverses(r)
    local H, A, B = r.vehicles[1], r.vehicles[2], r.vehicles[3]
    local h, a, b = H.samples, A.samples, B.samples
    for _, s in ipairs(h) do if s.row then lu.assertTrue(s.speed > -0.01, "the chopper reverses at t=" .. s.t) end end
    local stops, goesOn, atEnd = assertShortStop(r, 1, 100, H.dims.bodyRear + 3.5 + B.dims.tractorFront)
    for i = goesOn, atEnd do lu.assertTrue(h[i].speed > 0.02, "the chopper stands again at t=" .. h[i].t) end

    -- B drives past A inside the lane, A stands until B is by
    lu.assertTrue(front(b[stops], B.dims) < rear(a[stops], A.dims), "B is not behind A")
    local past = first(r, stops, function(i) return rear(b[i], B.dims) > front(a[i], A.dims) end)
    lu.assertNotNil(past, "B never got past A")
    lu.assertTrue(front(b[past], B.dims) < 200)
    for i = stops, past do
        lu.assertTrue(inTheLane(a[i], A.dims) and inTheLane(b[i], B.dims), "out of the lane at t=" .. h[i].t)
        if i >= goesOn then lu.assertAlmostEquals(a[i].z, a[goesOn].z, 0.1) end
    end
    lu.assertTrue(a[past].z - a[stops].z < 1, "A drove on " .. a[past].z - a[stops].z)

    -- A follows, behind B all the time, out of the lane at its far end
    local out = first(r, past, function(i) return a[i].z > 200 end)
    lu.assertNotNil(out, "A never came to the end of the lane")
    for i = past, out do
        lu.assertTrue(inTheLane(a[i], A.dims), "A left the lane at " .. a[i].z)
        lu.assertTrue(b[i].z > a[i].z or not inTheLane(b[i], B.dims), "A is ahead of B at t=" .. h[i].t)
    end
    lu.assertTrue(b[out].tz > 200 or not inTheLane(b[out], B.dims), "B is still in the lane")
    assertInTheYard(r)
end

function TestOpeningCut:testChangingWhereTheStripIsNarrow()
    local r = fullBesideTheStrip()
    assertClean(r)
    assertNoUnloaderReverses(r)
    local H, A, B = r.vehicles[1], r.vehicles[2], r.vehicles[3]
    local a, b = A.samples, B.samples
    -- (beside the chopper B's tractor is about level with it)
    local stops = assertShortStop(r, 3, 100, 0)

    -- A drives on ahead, down the strip (the first cut) to its end, B behind it all the time
    local out = first(r, stops, function(i) return a[i].z > 200 end)
    lu.assertNotNil(out, "A never came to the end of the strip")
    for i = stops, out do
        lu.assertTrue(inTheLane(a[i], A.dims), "A left the strip at " .. a[i].z)
        lu.assertTrue(inTheLane(b[i], B.dims), "B left the strip at " .. b[i].z)
        lu.assertTrue(front(b[i], B.dims) < rear(a[i], A.dims), "B is beside A at t=" .. a[i].t)
    end
    lu.assertTrue(a[out].z > H.samples[out].z)
    assertInTheYard(r)
end

function TestOpeningCut:testTheWholeBedNextToAStandingOne()
    local r = wholeBed()
    assertClean(r)
    lu.assertEquals(#r.field.passes, 60 / WIDTH)
    -- (more than two wagons: they came back for it)
    lu.assertTrue(60 * 300 * LITRES > 2 * CAPACITY)
    lu.assertTrue(r.vehicles[2].metrics.beside.trips > 0 and r.vehicles[3].metrics.beside.trips > 0)
end
