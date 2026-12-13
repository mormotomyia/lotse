--[[
Lesson 5, the first part: the unloader beside the chopper (features/beside.feature). team.Beside (the mod side) works
out the unloader's way beside the chopper's course once, and each frame how fast each of the two may drive; Lab.runMany
moves them, fills the wagon and checks on its own whether the pipe reaches the wagon while the chopper harvests.
]]
local lu = require("luaunit")
local Lab = require("Lab")
local Course = require("drive.Course")
local Vehicles = require("sim.Vehicles")
local Beside = require("team.Beside")

--- a course of straights { length } and arcs { radius, degrees (> 0 left) }, from (0, 0) along +z
local function course(parts)
    local x, z, yaw = 0, 0, 0
    local pts = { { x = 0, z = 0 } }
    for _, p in ipairs(parts) do
        local length = p.radius and math.abs(math.rad(p.degrees)) * p.radius or p[1]
        local n = math.ceil(length / 0.5)
        local turn = p.radius and math.rad(p.degrees) / n or 0
        for _ = 1, n do
            yaw = yaw + turn / 2
            local step = p.radius and 2 * p.radius * math.sin(math.abs(turn) / 2) or length / n
            x, z = x + math.sin(yaw) * step, z + math.cos(yaw) * step
            yaw = yaw + turn / 2
            pts[#pts + 1] = { x = x, z = z }
        end
    end
    return { { reverse = false, points = pts } }
end

local S_BEND = { { 40 }, { radius = 25, degrees = -80 }, { 20 }, { radius = 25, degrees = 80 }, { 40 } }

--- the chopper H and the unloader A beside it; o: parts, side, speed, header, tractor, trailer, behind, fill,
--- litresPerMetre, holds, maxTime
local function drive(o)
    return Lab.runMany({ vehicles = {
        { name = "H", vehicle = "chopper", headerWidth = o.header, sections = course(o.parts), speed = o.speed or 10 / 3.6 },
        { name = "A", vehicle = "rig", tractor = o.tractor or "fendt1050", trailer = o.trailer or "cargos750",
          beside = { of = "H", side = o.side or "left", behind = o.behind, fill = o.fill,
                     litresPerMetre = o.litresPerMetre } },
    }, maxTime = o.maxTime or 300 }, { holds = o.holds })
end

local function assertPassed(r)
    lu.assertEquals(table.concat(r.failures, "; "), "")
    lu.assertTrue(r.finished)
end

local function besideOf(r) return r.vehicles[2].metrics.beside end

--- along the chopper: how far the unloader's tractor is ahead of the chopper at a sample
local function ahead(r, i)
    local h, a = r.vehicles[1].samples[i], r.vehicles[2].samples[i]
    return (a.x - h.x) * math.sin(h.yaw) + (a.z - h.z) * math.cos(h.yaw)
end

TestBeside = {}

function TestBeside:testOnAStraightThePipeIsOverTheWagonAllTheWay()
    for _, side in ipairs({ "left", "right" }) do
        local r = drive({ parts = { { 200 } }, side = side })
        assertPassed(r)
        local b = besideOf(r)
        lu.assertEquals(b.lost, 0, "metres harvested out of the pipe's reach")
        lu.assertAlmostEquals(b.harvested, 200, 1)
        lu.assertTrue(b.worstAlong <= 0.5, "off its place " .. b.worstAlong)
        -- on the side asked for, 7 m out (facing +z the left is +x)
        local s = r.vehicles[2].samples[#r.vehicles[2].samples]
        lu.assertAlmostEquals(s.x, side == "left" and 7 or -7, 0.1)
    end
end

function TestBeside:testTheUnloaderMovesForwardsWhileTheWagonFills()
    -- 44500 l in 250 m to 95 %
    local r = drive({ parts = { { 250 } }, litresPerMetre = 0.95 * 44500 / 250 })
    assertPassed(r)
    lu.assertAlmostEquals(besideOf(r).fill, 0.95, 0.01)
    lu.assertEquals(besideOf(r).lost, 0)
    lu.assertTrue(ahead(r, #r.vehicles[1].samples) - ahead(r, 1) > 6)
end

function TestBeside:testThroughBendsOnBothSides()
    for _, side in ipairs({ "left", "right" }) do
        local r = drive({ parts = S_BEND, side = side })
        assertPassed(r)
        lu.assertEquals(besideOf(r).lost, 0)
        -- in the middle of the right bend: the unloader on the right is on the inside and slower
        local i = 1
        while r.vehicles[1].samples[i].yaw > -math.rad(40) do i = i + 1 end
        local vh, va = r.vehicles[1].samples[i].speed, r.vehicles[2].samples[i].speed
        if side == "right" then lu.assertTrue(va < vh - 0.3) else lu.assertTrue(va > vh + 0.3) end
    end
end

function TestBeside:testTheChopperStopsAndDrivesOn()
    local r = drive({ parts = { { 150 } }, holds = { [1] = { from = 20, to = 30 } } })
    assertPassed(r)
    lu.assertEquals(besideOf(r).lost, 0)
    for i, s in ipairs(r.vehicles[1].samples) do
        if s.t > 26 and s.t < 30 then
            lu.assertAlmostEquals(s.speed, 0, 0.01)
            lu.assertTrue(r.vehicles[2].samples[i].speed < 0.2)
            lu.assertTrue(r.vehicles[2].samples[i].pipe.reached)
        end
    end
end

function TestBeside:testItComesUpFromBehindAndTheChopperWaits()
    local r = drive({ parts = { { 150 } }, behind = 60 })
    assertPassed(r)
    local b = besideOf(r)
    lu.assertEquals(b.lost, 0)
    lu.assertTrue(r.vehicles[2].metrics.maxSpeed > 20 / 3.6)
    lu.assertTrue(r.vehicles[2].metrics.maxSpeed <= 40 / 3.6 + 0.01)
    lu.assertTrue(b.worstAhead <= 1, "past its place " .. b.worstAhead)
    lu.assertTrue(b.waited > 3, "the chopper waited")
end

function TestBeside:testTheUnloaderIsHeldUpAndTheChopperStopsInTime()
    local r = drive({ parts = { { 200 } }, holds = { [2] = { from = 20, to = 40 } } })
    assertPassed(r)
    lu.assertEquals(besideOf(r).lost, 0)
    local stood = false
    for _, s in ipairs(r.vehicles[1].samples) do
        if s.t > 30 and s.t < 40 and s.speed < 0.01 then stood = true end
    end
    lu.assertTrue(stood, "the chopper stopped")
end

function TestBeside:testAFastChopper()
    local alone = Lab.runMany({ vehicles = { { name = "H", vehicle = "chopper", sections = course({ { 250 } }),
                                               speed = 20 / 3.6 } } })
    local r = drive({ parts = { { 250 } }, speed = 20 / 3.6 })
    assertPassed(r)
    lu.assertEquals(besideOf(r).lost, 0)
    lu.assertAlmostEquals(r.vehicles[1].metrics.time, alone.vehicles[1].metrics.time, 0.5)
end

function TestBeside:testAWideHeaderNeedsMoreRoom()
    local r = drive({ parts = { { 100 } }, header = 10.5 })
    assertPassed(r)
    local s = r.vehicles[2].samples[#r.vehicles[2].samples]
    lu.assertTrue(s.x - 2.9 / 2 - 10.5 / 2 >= 1)
end

function TestBeside:testABendTooTightForTheInsideIsSaidBeforehand()
    local chopper = Vehicles.chopper({ x = 0, z = 0, yaw = 0 })
    local rig = Vehicles.rig({ x = 0, z = 0, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    local c = Course.new(course({ { 40 }, { radius = 12, degrees = -90 }, { 40 } }))
    local way, why = Beside.way(c, chopper, rig, { side = "right" })
    lu.assertNil(way)
    lu.assertAlmostEquals(why.s, 40, 2)
    lu.assertTrue(why.radius < why.needed)
    lu.assertNotNil(Beside.way(c, chopper, rig, { side = "left" }), "on the outside it can")
end

function TestBeside:testTheWagonIsFullTheChopperSlowsDownAndStops()
    local r = drive({ parts = { { 200 } }, fill = 0.9, maxTime = 60 })
    local b = besideOf(r)
    lu.assertEquals(b.lost, 0)
    lu.assertTrue(b.fill > 0.99)
    local hs, as = r.vehicles[1].samples, r.vehicles[2].samples
    lu.assertAlmostEquals(hs[#hs].speed, 0, 0.01)
    for i, s in ipairs(as) do
        if i > 25 and s.pipe.fill < 0.979 then lu.assertAlmostEquals(hs[i].speed, 10 / 3.6, 0.05) end
        if s.pipe.fill > 0.99 then lu.assertTrue(hs[i].speed < 8 / 3.6) end
    end
end

--- the lab counts what is harvested onto a full wagon as lost
function TestBeside:testTheLabSeesCropLostOnAFullWagon()
    local r = Lab.runMany({ vehicles = {
        { name = "H", vehicle = "chopper", sections = course({ { 100 } }), speed = 3 },
        { name = "A", vehicle = "rig", tractor = "fendt1050", trailer = "cargos750", speed = 3,
          beside = { of = "H", side = "left", fill = 0.99 } } }, maxTime = 100 }, { team = false })
    lu.assertTrue(r.vehicles[2].metrics.beside.lost > 50)
end

function TestBeside:testEveryRigOfTheUserKeepsItsPlace()
    for _, tractor in ipairs({ "fendt930", "fendt1050", "axion960" }) do
        for _, trailer in ipairs({ "cargos750", "cargos760" }) do
            for _, side in ipairs({ "left", "right" }) do
                local r = drive({ parts = S_BEND, tractor = tractor, trailer = trailer, side = side,
                                  litresPerMetre = 240 })
                assertPassed(r)
                lu.assertEquals(besideOf(r).lost, 0, tractor .. " " .. trailer .. " " .. side)
            end
        end
    end
end

--- the lab's own check is worth something: without team.Beside's speeds it finds the crop on the ground
function TestBeside:testTheLabSeesCropLostWithoutTheTeamsSpeeds()
    local r = Lab.runMany({ vehicles = {
        { name = "H", vehicle = "chopper", sections = course({ { 100 } }), speed = 3 },
        { name = "A", vehicle = "rig", tractor = "fendt1050", trailer = "cargos750",
          beside = { of = "H", side = "left", behind = 40 } } }, maxTime = 100 }, { team = false })
    lu.assertTrue(r.vehicles[2].metrics.beside.lost > 10)
    lu.assertStrContains(table.concat(r.failures, "; "), "out of the pipe's reach")
end

--- an unloader that joins in the middle of a long row: its place is right from the first moment
function TestBeside:testItJoinsInTheMiddleOfARow()
    local Beside, Course, Vehicles = require("team.Beside"), require("drive.Course"), require("sim.Vehicles")
    local chopper = Vehicles.chopper({ x = 0, z = 140, yaw = 0 }, {})
    local rig = Vehicles.rig({ x = 7, z = 139, yaw = 0 }, { tractor = "fendt1050", trailer = "cargos750" })
    local course = Course.new({ { points = { { x = 0, z = -20 }, { x = 0, z = 280 } } } })
    local way = Beside.way(course, chopper, rig, { side = "left" })
    local _, _, behind = Beside.new(chopper, rig, course, way):update(0)
    local place = Beside.station(way, chopper, rig, 160, 0) - 30 - 20       -- (30 m of lead-in, the row from -20 on)
    lu.assertAlmostEquals(behind, place - 139, 0.1)
end
