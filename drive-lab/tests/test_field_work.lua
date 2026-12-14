--[[
One chopper and its unloaders on a field, from where they stand to the end (features/crew_in_game.feature): work.FieldWork,
with simulated vehicles (fixture_work.lua).
]]
local lu = require("luaunit")
local Work = dofile(LAB .. "/tests/fixture_work.lua")

TestFieldWork = {}

--- all went into the wagons, nobody touched anybody or drove through the crop
local function assertClean(w)
    lu.assertNil(w.touched)
    lu.assertEquals(w.lost, 0)
    lu.assertEquals(table.concat(w.log, "; "), "")
end

local function assertDone(w)
    lu.assertEquals(w.work.phase, "done", w:explain())
    assertClean(w)
    lu.assertTrue(w.crop:share() > 0.995, w.crop:share())
    lu.assertAlmostEquals(w.took, w.field.across * w.field.length * (w.q.litres or 10), 100)
    for _, r in ipairs(w.vehicles) do
        lu.assertNil(r.command)
        lu.assertNil(r.wants.work)
        lu.assertEquals(r.wants.header, "up")
        lu.assertAlmostEquals(r.vehicle.speed, 0, 0.05)
    end
end

function TestFieldWork:testAWholeField()
    local w = Work.new({ across = 45, length = 60 })
    local most, phases = 0, {}
    lu.assertTrue(w:run(1200, function()
        if w.work.phase ~= phases[#phases] then phases[#phases + 1] = w.work.phase end
        most = math.max(most, w.outside)
        return w.work.phase == "done"
    end), w:explain())
    lu.assertEquals(phases, { "preparing", "approach", "work", "done" })
    assertDone(w)
    lu.assertTrue(most <= 4, most)
    lu.assertAlmostEquals(w.work:share(), 0, 1e-9)
end

function TestFieldWork:testOneUnloader()
    local w = Work.new({ across = 45, length = 60, unloaders = 1 })
    w:run(1200)
    assertDone(w)
end

function TestFieldWork:testOnlyOneDrivesAtATimeUntilAllAreAtTheirPlaces()
    local w = Work.new({ across = 45, length = 60 })
    local said = {}
    w:run(300, function()
        local moving = 0
        for _, r in ipairs(w.vehicles) do if math.abs(r.vehicle.speed) > 0.1 then moving = moving + 1 end end
        if w.work.phase ~= "work" then lu.assertTrue(moving <= 1) end
        lu.assertEquals(w.crop:share(), 0)
        for _, r in ipairs(w.vehicles) do said[r.id .. " " .. w.work:does(r.id)] = true end
        return w.work.phase == "work"
    end)
    lu.assertEquals(w.work.phase, "work", w:explain())
    lu.assertEquals(said, { ["H prepares"] = true, ["A prepares"] = true, ["B prepares"] = true, ["H waits"] = true, ["A waits"] = true, ["B waits"] = true,
                            ["H toItsPlace"] = true, ["A toItsPlace"] = true, ["B toItsPlace"] = true, ["A pipe"] = true, ["B behind"] = true })
end

--- the header is down before the crop begins, and lifted in the turn
function TestFieldWork:testTheHeader()
    local w = Work.new({ across = 45, length = 60 })
    local before, up, down = nil, 0, 0
    w:run(600, function()
        local h = w.chopper.wants.header
        if h ~= before then
            if h == "up" then up = up + 1 else down = down + 1 end
            before = h
        end
        -- (it is never in the crop with the header up)
        if w.header < 1.9 then lu.assertEquals(w.crop:standing(w.chopper.vehicle:outline()[2]), 0) end
        return down >= 3 and up >= 4
    end)
    lu.assertTrue(down >= 3 and up >= 4)
    assertClean(w)
end

function TestFieldWork:testThePipeMissesTheWagon()
    local w = Work.new({ across = 45, length = 60 })
    w:run(600, function() return w.crop:share() > 0.08 end)
    w.pipeBroken = true
    w:run(4)
    lu.assertEquals(w.chopper.vehicle.speed, 0)
    local cut = w.crop:share()
    w:run(5)
    lu.assertEquals(w.crop:share(), cut)
    w.pipeBroken = false
    w:run(1200)
    assertDone(w)
end

--- the game says little about how much really stands: it is known after some rows
function TestFieldWork:testHowMuchReallyStands()
    local w = Work.new({ across = 45, length = 60, litres = 16, expected = 10 })
    w:run(1200)
    assertDone(w)
    lu.assertAlmostEquals(w.work.litres, 16, 0.5)
    lu.assertAlmostEquals(w.work.team.litres, 16, 0.5)
end

function TestFieldWork:testFullWithoutASilo()
    local w = Work.new({ across = 60, length = 90, fills = { 0.9, 0 } })
    w:run(700, function() return w.work.why ~= nil end)
    w:run(5)
    lu.assertEquals(w.work.why, "the wagon is full, and there is no silo it could drive to")
    lu.assertEquals(w.chopper.vehicle.speed, 0)
    assertClean(w)
end

--- the field not given, but looked at on the map: it lies turned there, and not where the lab has it
function TestFieldWork:testAFieldOfTheMap()
    local at = { x = -700, z = 400, yaw = 2 }
    local FieldShape = require("work.FieldShape")
    local points = {}
    for i, p in ipairs({ { 26.25, -22.5 }, { 26.25, 82.5 }, { -63.75, 82.5 }, { -63.75, -22.5 } }) do
        points[i] = {}
        points[i].x, points[i].z = FieldShape.onMap(at, p[1], p[2])
    end
    local w
    w = Work.new({ across = 45, length = 60, place = at, map = { points = points, width = 7.5, litres = 10, from = at,
        isFree = function() return true end,
        stands = function(x, z) x, z = FieldShape.seenFrom(at, x, z); return x < 3.75 and x > -41.25 and z > 0 and z < 60 end } })
    w:run(60, function() return w.work.phase ~= "preparing" end)
    lu.assertEquals(w.work.phase, "approach", w:explain())
    local f = w.work.field
    lu.assertAlmostEquals(f.at.x, at.x, 0.6)
    lu.assertAlmostEquals(f.at.z, at.z, 0.6)
    lu.assertAlmostEquals(math.cos(f.at.yaw - at.yaw), 1, 1e-6)
    lu.assertEquals(w.seenAt, f.at)
    w:run(1200)
    lu.assertEquals(w.work.phase, "done", w:explain())
    assertClean(w)
    lu.assertTrue(w.crop:share() > 0.99, w.crop:share())
end

-- what is not started, and why
function TestFieldWork:testWhatItDoesNotStart()
    local function why(q)
        local w = Work.new(q)
        w:run(60)
        lu.assertEquals(w.work.phase, "failed")
        for _, r in ipairs(w.vehicles) do lu.assertNil(r.command) end
        return w.work.why
    end
    lu.assertEquals(why({ unloaders = 0 }), "a chopper needs an unloader")
    lu.assertEquals(why({ map = { points = { { x = 0, z = 0 }, { x = 200, z = 0 }, { x = 0, z = 200 } } } }):sub(1, 28), "the field is not a rectangle")
end

--- somebody else's vehicle on the headland
function TestFieldWork:testAStrangerOnTheWay()
    local w = Work.new({ across = 45, length = 60 })
    w:run(600, function() return w.crop:share() > 0.02 end)
    -- in the first row's lane, ahead of the unloader
    local v = w.unloaders[1].vehicle
    w.work.others = { { x = v.x, z = 45, yaw = 1, front = 2, rear = 2, width = 2 } }
    w:run(60)
    lu.assertEquals(v.speed, 0)
    local front = v.z + v.tractorFront
    lu.assertTrue(front < 43 and front > 33, front)
    lu.assertEquals(w.chopper.vehicle.speed, 0)
    w.work.others = {}
    w:run(1200)
    assertDone(w)
end
