--[[ team.Mow: one mower's way over a field, and that way driven by the simulated mower (features/mowing.feature) ]]
local lu = require("luaunit")
local Mow, Vehicles, Grass = require("team.Mow"), require("sim.Vehicles"), require("world.Grass")
local Course, Driver = require("drive.Course"), require("drive.Driver")

--- the user's big field: 600 m by 200 m of grass, the long side along z
local BLOCK = { x0 = -100, x1 = 100, z0 = 0, z1 = 600 }
local STRIP = 2         -- m beyond the edge of the field it may be driven on (a field road, a strip of grass)

local function mower(tools) return Vehicles.mower({ x = 120, z = -20, yaw = 0 }, tools and { tools = tools } or nil) end

--- the way driven by the simulated mower: what it cut, and what went wrong
local function drive(block, v, plan, q)
    q = q or {}
    v:place({ x = plan.start.x, z = plan.start.z, yaw = plan.start.yaw })
    local course = Course.new(plan.sections)
    for i, sec in ipairs(plan.sections) do
        course.sections[i].work, course.sections[i].goesOn, course.sections[i].pass = sec.work, sec.goesOn, sec.pass
    end
    local driver = Driver.new(v, course, { speed = q.speed or 4 })
    local grass = Grass.new(block)
    local out = { grass = grass, outside = 0, onGrass = 0, time = 0, worst = 0 }
    local dt = 0.05
    while not driver:isFinished() and out.time < (q.most or 4 * 3600) do
        local now = course.sections[driver:sectionIndex()]
        local cmd = driver:update(dt, { pose = v:pose(), speedCap = now and not now.work and plan.turnSpeed or nil })
        v:step(dt, cmd)
        out.time = out.time + dt
        local sec = course.sections[driver:sectionIndex()]
        if sec and sec.work then
            for _, b in ipairs(v:toolBoxes()) do grass:mow(b) end
        end
        -- nothing beyond the strip round the field
        for _, b in ipairs(v:outline()) do
            local fx, fz = math.sin(b.yaw), math.cos(b.yaw)
            for _, a in ipairs({ b.front, -b.rear }) do
                for _, s in ipairs({ b.width / 2, -b.width / 2 }) do
                    local x, z = b.x + fx * a + fz * s, b.z + fz * a - fx * s
                    local beyond = math.max(block.x0 - x, x - block.x1, block.z0 - z, z - block.z1)
                    out.worst = math.max(out.worst, beyond)
                end
            end
        end
        -- its wheels on grass that stands: only in the strip its tools cut now, or the next one (at the end of a side its
        -- front wheels roll onto the corner the next side cuts; in a corner it backs along that side's strip)
        local function inStrip(p, x, z)
            if not p then return false end
            local dx, dz = x - p.x, z - p.z
            local a, s = dx * math.sin(p.yaw) + dz * math.cos(p.yaw), dx * math.cos(p.yaw) - dz * math.sin(p.yaw)
            return a >= -1 and a <= p.length + 1 and math.abs(s) <= p.width / 2
        end
        if sec and sec.pass then
            for _, wheel in ipairs(v:wheels()) do
                if grass:stands(wheel.x, wheel.z) and not inStrip(plan.passes[sec.pass], wheel.x, wheel.z)
                        and not inStrip(plan.passes[sec.pass + 1], wheel.x, wheel.z) then
                    out.onGrass = out.onGrass + 1
                    out.firstOnGrass = out.firstOnGrass or string.format("%.1f %.1f (pass %d)", wheel.x, wheel.z, sec.pass)
                end
            end
        end
    end
    out.finished = driver:isFinished()
    return out
end

TestMow = {}

-- Scenario: One mower: the headland first, then lanes back and forth
function TestMow:testAsManyRoundsAsItNeedsToTurnIn()
    local v = mower()
    local plan = assert(Mow.plan(BLOCK, v))
    local M = plan.shape
    lu.assertAlmostEquals(plan.width, 8.3, 1e-9)
    lu.assertTrue(plan.width - plan.step <= 0.3, "the lanes overlap by at most 0.3 m")
    lu.assertTrue(plan.width - plan.step > 0, "but they overlap")
    -- room for its turn out of a lane: the bend, and its outline beyond it
    lu.assertTrue(plan.headland >= M.endOver + M.radius + M.reach, plan.headland)
    lu.assertTrue(plan.headland - plan.step < M.endOver + M.radius + M.reach + Mow.DEFAULTS.margin, "no round more than that")
    lu.assertEquals(plan.rounds, 2)
end

function TestMow:testTheHeadlandFirstThenLanesAlongTheLongSide()
    local plan = assert(Mow.plan(BLOCK, mower(), { from = { x = 120, z = -20 } }))
    local rounds, lanes = 0, 0
    for i, p in ipairs(plan.passes) do
        if p.round > 0 then
            rounds = rounds + 1
            lu.assertEquals(lanes, 0, "the headland comes first")
        else
            lanes = lanes + 1
            lu.assertAlmostEquals(math.abs(math.sin(p.yaw)), 0, 1e-9, "along the long side")
            local before = plan.passes[i - 1]
            if before.round == 0 then
                lu.assertAlmostEquals(math.cos(p.yaw - before.yaw), -1, 1e-9, "back and forth")
                lu.assertTrue(math.abs(p.x - before.x) <= 2 * plan.step + 1e-9)
            end
        end
    end
    lu.assertEquals(rounds, 4 * plan.rounds)
    lu.assertTrue(lanes >= 20)
end

-- Scenario: Lanes: one left out, no backing up at their ends
function TestMow:testItLeavesOutEveryOtherLaneAndTurnsForwards()
    local plan = assert(Mow.plan(BLOCK, mower(), { from = { x = 120, z = -20 } }))
    local order, seen = {}, {}
    for _, p in ipairs(plan.passes) do
        if p.round == 0 then
            order[#order + 1] = p.lane
            lu.assertNil(seen[p.lane], "each lane once")
            seen[p.lane] = true
        end
    end
    local n = #order
    lu.assertEquals({ order[1], order[2], order[3] }, { 1, 3, 5 })
    lu.assertEquals(order[n], 2, "the lanes left out on the way back")
    -- backing up between two lanes: only once, from the one series to the other
    local backs, lanes = 0, false
    for _, sec in ipairs(plan.sections) do
        local p = plan.passes[sec.pass]
        if p and p.round == 0 and sec.pass > 1 and plan.passes[sec.pass - 1].round == 0 and sec.reverse then backs = backs + 1 end
        lanes = lanes or (p and p.round == 0)
    end
    lu.assertTrue(lanes)
    lu.assertEquals(backs, 1)
    -- a front mower alone, 3.1 m: so many left out that its bend fits between two lanes
    local narrow = assert(Mow.plan(BLOCK, mower({ { ahead = 5, depth = 1.8, width = 3.1 } })))
    local first, second
    for _, p in ipairs(narrow.passes) do
        if p.round == 0 then
            if first then second = second or p.lane else first = p.lane end
        end
    end
    lu.assertTrue((second - first) * narrow.step >= 2 * narrow.shape.tightest, (second - first) .. " lanes apart")
    lu.assertTrue((second - first - 1) * narrow.step < 2 * narrow.shape.tightest, "no more than it needs")
    -- it begins at the corner nearer to where it stands
    lu.assertTrue(plan.start.x > 0 and plan.start.z < 50, plan.start.x .. " " .. plan.start.z)
    local other = assert(Mow.plan(BLOCK, mower(), { from = { x = -120, z = 650 } }))
    lu.assertTrue(other.start.x < 0 and other.start.z > 550, other.start.x .. " " .. other.start.z)
end

function TestMow:testAFieldTooSmallForIt()
    lu.assertEquals({ Mow.plan({ x0 = 0, x1 = 30, z0 = 0, z1 = 40 }, mower()) }, { nil, "tooSmall" })
end

-- Scenario: One mower: the headland first, then lanes back and forth
-- Scenario: The last lane is narrower
function TestMow:testDrivenEverySquareMetreIsMown()
    local v = mower()
    local plan = assert(Mow.plan(BLOCK, v, { from = { x = 120, z = -20 } }))
    local run = drive(BLOCK, v, plan)
    lu.assertTrue(run.finished, "it came to the end of its way in " .. run.time .. " s")
    local left = run.grass:uncut()
    lu.assertTrue(#left == 0, #left .. " squares of grass stand, the first at " .. (left[1] and (left[1].x .. " " .. left[1].z) or ""))
    lu.assertTrue(run.worst <= STRIP, "it was " .. run.worst .. " m beyond the edge of the field")
    lu.assertEquals(run.onGrass, 0, "its wheels on grass that stands, other than in front of its tools: " .. tostring(run.firstOnGrass))
end
