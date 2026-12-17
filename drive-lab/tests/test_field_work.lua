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

--- by road to the user's silo: a field 45 m off a road of his network
local network
local function userNetwork()
    if not network then
        local f = assert(io.open(LAB .. "/networks/savegame3-snapshot.xml", "rb"))
        network = require("network.ADNetwork").parse(f:read("*a"))
        f:close()
    end
    return network
end
local function byTheRoad(more)
    local AD = require("network.ADNetwork")
    local q = { across = 60, length = 90, network = userNetwork(), silo = AD.markerByName(userNetwork(), "Silage-1").id, fills = { 0.75, 0.1 },
                place = { x = 1000 - (7.5 - 60) / 2, z = -1263 - 45 - 90 - 26.5, yaw = 0 } }
    for k, v in pairs(more or {}) do q[k] = v end
    return Work.new(q)
end

function TestFieldWork:testToTheSiloAndBack()
    local w = byTheRoad()
    local said, emptied, at = {}, 0, nil
    w:run(1500, function()
        local a = w.unloaders[1]
        said[w.work:does("A")] = true
        if a.wants.unload and not at then
            at = a.vehicle
            lu.assertAlmostEquals(at.speed, 0, 0.06)
        end
        if a.reads.fill == 0 and emptied == 0 then emptied = w.t end
        return w.work.phase == "done"
    end)
    lu.assertEquals(w.work.phase, "done", w:explain())
    assertClean(w)
    lu.assertTrue(w.crop:share() > 0.995)
    lu.assertTrue(emptied > 0, w:explain())
    for _, does in ipairs({ "pipe", "leaving", "toSilo", "unloads", "road" }) do lu.assertTrue(said[does] or false, does) end
end

function TestFieldWork:testTheTriggerIsRightAtTheMarker()
    local w = byTheRoad({ onlyAtTheMarker = true })
    local a = w.unloaders[1]
    w:run(900, function() return a.wants.unload end)
    lu.assertTrue(a.wants.unload, w:explain())
    lu.assertTrue(a.driver:isFinished())
    w:run(60, function() return w.work:does("A") == "road" end)
    lu.assertEquals(w.work:does("A"), "road", w:explain())
end

--- nothing takes the crop at the silo: it says so, and the rest goes on
function TestFieldWork:testTheSiloTakesNothing()
    local w = byTheRoad({ can = false })
    w:run(900, function() return w.unloaders[1].trouble ~= nil end)
    lu.assertEquals(w.unloaders[1].trouble, "nothing takes the crop where it stands", w:explain())
    lu.assertEquals(w.unloaders[1].vehicle.speed, 0)
    lu.assertEquals(w.work:does("A"), "yard")
end

--- the network and the first rows are worked out a little each frame (features/no_stutter.feature): the steps of Lua's machine
--- counted as in test_no_stutter.lua, 200000 are about a millisecond without the compiler
function TestFieldWork:testNothingTakesLong()
    self:takesNotLong({ dt = 1 / 60 }, 0.01)
    -- nothing cut: the headland worked out, the crew round its first corners through the maize (team.Corner)
    self:takesNotLong({ dt = 1 / 60, across = 120, length = 130, roundsCut = 0, openAround = 20, fills = { 0, 0 },
                        place = { x = 1056.25, z = -1464.5, yaw = 0 },
                        starts = { { x = -56.25, z = 150, yaw = math.pi }, { x = -60.25, z = 172, yaw = math.pi }, { x = 28, z = -16, yaw = 0 } } }, 0.05)
    -- the chopper and the one for its pipe come round the field over the open ground (work.Around)
    self:takesNotLong({ dt = 1 / 60, across = 120, length = 130, roundsCut = 0, openAround = 20, fills = { 0, 0 },
                        place = { x = 1056.25, z = -1464.5, yaw = 0 },
                        starts = { { x = -60, z = -14, yaw = math.pi / 2 }, { x = -130, z = 60, yaw = 0 }, { x = 28, z = -16, yaw = 0 } } }, 0.01)
end

--- not only the start: every frame of a whole field with nothing cut, by road (the unloaders' ways grow on the road, the
--- corners of each round are worked out)
function TestFieldWork:testNothingTakesLongTheWholeField()
    local w = self:takesNotLong({ dt = 1 / 60, across = 120, length = 130, roundsCut = 0, openAround = 20, fills = { 0, 0 },
                                  place = { x = 1056.25, z = -1464.5, yaw = 0 },
                                  starts = { { x = -56.25, z = 150, yaw = math.pi }, { x = -60.25, z = 172, yaw = math.pi }, { x = 28, z = -16, yaw = 0 } } })
    assertDone(w)
    -- (nothing left standing: every square of the lab's maize cut)
    lu.assertEquals(w.crop.nCut, w.crop.nRows)
end

--- share: until that much of the crop is cut; nil: until the field is done (then -> the lab, to look at)
function TestFieldWork:takesNotLong(q, share)
    -- (the user, 2026-12-15: 5 ms a frame for the whole mod at most, 3 wanted: the crew 2 at most)
    local EVERY, MOST = 500, 2 * 200000
    local over, whens = 0, {}
    jit.off()
    jit.flush()
    local w = byTheRoad(q)
    local steps, most, at, phase = 0, 0, 0, nil
    local update = w.work.update
    w.work.update = function(work, dt)
        steps = 0
        debug.sethook(function() steps = steps + EVERY end, "", EVERY)
        update(work, dt)
        debug.sethook()
        if steps > most then most, at, phase = steps, work.time, work.phase end
        if steps > MOST then
            over = over + 1
            if over <= 12 then whens[over] = string.format("%.1f s %d", work.time, steps) end
        end
    end
    local ok, why = pcall(function()
        if share then w:run(400, function() return w.work.phase == "work" and w.crop:share() > share end)
        else w:run(3000) end
    end)
    jit.on()
    debug.sethook()
    assert(ok, why)
    lu.assertTrue(over == 0, string.format("%d frames over, the most %d steps at %.1f s, %s (%s)", over, most, at, tostring(phase),
            table.concat(whens, ", ")))
    if share then lu.assertEquals(w.work.phase, "work", w:explain()) end
    return w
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

---------------------------------------------------------------------------------------------------------------------
-- what the player may say: pause, go on, replace, stop (features/crew_in_game.feature)
---------------------------------------------------------------------------------------------------------------------

--- the player drives rig r: `steps` = { { seconds, curvature, speed } ... } one after the other, then it stands
local function drives(w, r, steps)
    local t0 = w.t
    r.player = function()
        local t = w.t - t0
        for _, s in ipairs(steps) do
            if t < s[1] then return { curvature = s[2], speed = s[3] } end
            t = t - s[1]
        end
        return { curvature = 0, speed = 0 }
    end
end

function TestFieldWork:testAPausedUnloaderStandsTheOthersGoOn()
    local w = Work.new({ across = 45, length = 60 })
    w:run(600, function() return w.crop:share() > 0.15 end)
    lu.assertEquals(w.work:does("B"), "behind")
    lu.assertTrue(w.work:pause("B"))
    local b, cut = w.unloaders[2], w.crop:share()
    local x, z = b.vehicle.x, b.vehicle.z
    w:run(60)
    lu.assertNil(b.command)
    lu.assertEquals(w.work:does("B"), "paused")
    lu.assertAlmostEquals(b.vehicle.x, x, 0.5)
    lu.assertAlmostEquals(b.vehicle.z, z, 2)
    lu.assertTrue(w.crop:share() > cut + 0.1, w:explain())
    lu.assertTrue(w.work:goOn("B", "asBefore"))
    w:run(1200)
    assertDone(w)
end

--- paused at the pipe and driven on by the player: the chopper harvests only as long as its pipe still reaches the wagon; let go on, it comes back to where it was
function TestFieldWork:testLetGoOnItComesBackToWhereItWas()
    local w = Work.new({ across = 45, length = 60 })
    w:run(600, function() return w.crop:share() > 0.04 and w.work:does("H") == "harvests" end)
    local a = w.unloaders[1]
    lu.assertEquals(w.work:does("A"), "pipe")
    lu.assertTrue(w.work:pause("A"))
    drives(w, a, { { 6, 0, 2 } })
    w:run(12)
    local cut = w.crop:share()
    w:run(10)
    lu.assertAlmostEquals(w.chopper.vehicle.speed, 0, 1e-6)
    lu.assertEquals(w.crop:share(), cut)
    lu.assertTrue(w.work:goOn("A", "asBefore"))
    w:run(10)
    lu.assertEquals(w.work:does("A"), "back", w:explain())
    w:run(1200)
    assertDone(w)
end

--- by road: the one at the pipe is paused, driven out of the lane, and replaced: the next one takes its place and the crew goes on
--- without it, through the turns too; let go on, it drives off the field from where it stands, to the silo, and is the next one
--- in the queue
function TestFieldWork:testReplacedTheNextOneTakesItsPlace()
    local w = byTheRoad({ fills = { 0.3, 0.1 } })
    w:run(900, function() return w.work.phase == "work" and w.crop:share() > 0.05 and w.work:does("H") == "harvests" end)
    lu.assertEquals(w.work:does("A"), "pipe")
    local a = w.unloaders[1]
    lu.assertTrue(w.work:pause("A"))
    -- (onto the headland, out of the lane)
    drives(w, a, { { 4, 0, 2 }, { 6, 0.1, 2 }, { 6, -0.1, 2 }, { 6, 0, 2 } })
    w:run(25)
    lu.assertTrue(w.work:replace("A"))
    local cut = w.crop:share()
    w:run(240)
    lu.assertEquals(w.work:does("A"), "paused")
    lu.assertEquals(w.work.team.lead, 2)
    lu.assertTrue(w.crop:share() > cut + 0.1, w:explain())
    lu.assertTrue(w.work:goOn("A", "next"))
    local said = {}
    w:run(2500, function() said[w.work:does("A")] = true; return w.work.phase == "done" end)
    lu.assertEquals(w.work.phase, "done", w:explain())
    assertClean(w)
    lu.assertTrue(w.crop:share() > 0.995)
    for _, does in ipairs({ "toSilo", "unloads", "road" }) do lu.assertTrue(said[does] or false, does) end
end

function TestFieldWork:testWhatCannotBePausedOrReplaced()
    local w = Work.new({ across = 45, length = 60 })
    w:run(600, function() return w.crop:share() > 0.04 end)
    local ok, why = w.work:pause("H")
    lu.assertFalse(ok)
    lu.assertEquals(why, "the chopper cannot be paused yet")
    lu.assertFalse((w.work:pause("X")))
    lu.assertFalse((w.work:goOn("A", "asBefore")))
    lu.assertTrue(w.work:pause("A"))
    -- (without a silo there is nowhere the one at the pipe could go)
    ok, why = w.work:replace("A")
    lu.assertFalse(ok)
    lu.assertEquals(why, "nobody can take over here")
end

function TestFieldWork:testStopped()
    local w = Work.new({ across = 45, length = 60 })
    w:run(600, function() return w.crop:share() > 0.04 end)
    w.work:stop()
    lu.assertEquals(w.work.phase, "stopped")
    -- (w:run ends with the work: frame by frame)
    for _ = 1, 20 / w.dt do w:step() end
    for _, r in ipairs(w.vehicles) do
        lu.assertNil(r.command)
        lu.assertNil(r.wants.work)
        lu.assertEquals(r.wants.header, "up")
        lu.assertAlmostEquals(r.vehicle.speed, 0, 0.05)
    end
    lu.assertFalse((w.work:pause("A")))
end

--- a second unloader put into the order while the crew is at work (the user, 2026-12-15): it gets work like one that came back
--- empty: off the field from where it stands, by road to the silo and back, and to the crew when it is needed. It stands on the
--- headland (from elsewhere on the map it does not find its way yet, as nobody of the crew does)
function TestFieldWork:testOneMoreJoinsTheCrewAtWork()
    local w = byTheRoad({ fills = { 0.3, 0 }, aside = 1, starts = { { x = 10, z = -14, yaw = 0 }, { x = 19, z = -18, yaw = 0 }, { x = -66, z = 40, yaw = 0 } } })
    local b = w.unloaders[2]
    w:run(900, function() return w.work.phase == "work" and w.crop:share() > 0.03 end)
    lu.assertNil(w.work:does("B"))
    lu.assertTrue(w.work:add(b))
    local said = {}
    w:run(2500, function() said[tostring(w.work:does("B"))] = true; return w.work.phase == "done" end)
    lu.assertEquals(w.work.phase, "done", w:explain())
    assertClean(w)
    lu.assertTrue(w.crop:share() > 0.995)
    lu.assertTrue(said.pipe or false, w:explain())
end

--- added before they have set off: worked out again with it
function TestFieldWork:testOneMoreBeforeTheySetOff()
    local w = Work.new({ across = 45, length = 60, aside = 1 })
    w:step()
    lu.assertEquals(w.work.phase, "preparing")
    lu.assertTrue(w.work:add(w.unloaders[2]))
    w:run(1200)
    assertDone(w)
    local ok, why = w.work:add({ id = "C" })
    lu.assertFalse(ok)
    lu.assertEquals(why, "nothing is under way")
end

--- more unloaders than two (the user, 2026-12-15: usual with long ways to the silo): by road those beyond the first two leave the
--- field at once and wait on the way back from the silo; without a road where they stand, until the crew needs one
function TestFieldWork:testThreeUnloadersByRoad()
    local w = byTheRoad({ unloaders = 3, fills = { 0.7, 0.7, 0 },
                          starts = { { x = 10, z = -14, yaw = 0 }, { x = 19, z = -18, yaw = 0 }, { x = 28, z = -16, yaw = 0 }, { x = -66, z = 40, yaw = 0 } } })
    local said = {}
    w:run(3000, function() said[tostring(w.work:does("C"))] = true; return w.work.phase == "done" end)
    lu.assertEquals(w.work.phase, "done", w:explain())
    assertClean(w)
    lu.assertTrue(w.crop:share() > 0.995)
    lu.assertTrue(said.pipe or false, w:explain())
end

function TestFieldWork:testThreeUnloadersWithoutASilo()
    local w = Work.new({ across = 45, length = 60, unloaders = 3,
                         starts = { { x = 10, z = -14, yaw = 0 }, { x = 19, z = -18, yaw = 0 }, { x = 28, z = -16, yaw = 0 }, { x = -55, z = 30, yaw = 0 } } })
    w:run(1500)
    lu.assertEquals(w.work.phase, "done", w:explain())
    assertClean(w)
end

--- nothing cut (features/headland.feature): the chopper cuts the headland itself; it and the one at its pipe stand on the track
--- beyond the gate (where the mod puts the gate: team.Trips.connect), the other one off the field elsewhere
function TestFieldWork:testNothingCutByRoad()
    local w = byTheRoad({ across = 120, length = 130, roundsCut = 0, openAround = 20, fills = { 0, 0 }, place = { x = 1056.25, z = -1464.5, yaw = 0 },
                          starts = { { x = -56.25, z = 150, yaw = math.pi }, { x = -60.25, z = 172, yaw = math.pi }, { x = 28, z = -16, yaw = 0 } } })
    local said = {}
    w:run(3000, function() said[tostring(w.work:does("B"))] = true; return w.work.phase == "done" end)
    lu.assertEquals(w.work.field.rounds, 3)
    lu.assertEquals(w.work.field.gate.z, 134)
    assertDone(w)
    lu.assertTrue(said.road and said.pipe or false, w:explain())
end

--- the same field at other frame rates (20: testNothingCutByRoad, 60: testNothingTakesLongTheWholeField): out of each corner
--- through the maize the chopper is on its line, its header leaves nothing standing that a wagon drives over later
function TestFieldWork:testNothingCutAtAnyFrameRate()
    for _, fps in ipairs({ 30, 144 }) do
        local w = byTheRoad({ dt = 1 / fps, across = 120, length = 130, roundsCut = 0, openAround = 20, fills = { 0, 0 },
                              place = { x = 1056.25, z = -1464.5, yaw = 0 },
                              starts = { { x = -56.25, z = 150, yaw = math.pi }, { x = -60.25, z = 172, yaw = math.pi }, { x = 28, z = -16, yaw = 0 } } })
        w:run(3000)
        lu.assertEquals(w.work.phase, "done", fps .. " frames a second\n" .. w:explain())
        lu.assertEquals(fps .. ": " .. table.concat(w.log, "; "), fps .. ": ")
        assertDone(w)
        -- (nothing left standing: every square of the lab's maize cut)
        lu.assertEquals(w.crop.nCut, w.crop.nRows, fps .. " frames a second")
    end
end

--- the game time from the order until the chopper sets off (team.Thinking: 1 ms of thinking a frame) -> seconds, w
local function setsOffAfter(q)
    local w = byTheRoad(q)
    local v = w.chopper.vehicle
    local x, z = v.x, v.z
    w:run(120, function() return (v.x - x) ^ 2 + (v.z - z) ^ 2 > 0.25 end)
    lu.assertNotEquals(w.work.phase, "failed", w:explain())
    return w.t, w
end

--- with nothing cut the crew sets off soon (features/headland.feature): it stood a minute while the field was looked at.
--- The first order on a field: the corner driven in thought for each number of rounds, the way by road and its junctions;
--- a second one with the same rigs knows the rounds
function TestFieldWork:testTheCrewSetsOffSoon()
    local FIRST, AGAIN = 12, 6           -- s
    require("team.Headland").forget()
    for _, rigs in ipairs({ { "fendt1050", "cargos750", 3 }, { "axion960", "cargos760", 4 } }) do
        local q = { across = 120, length = 130, roundsCut = 0, openAround = 20, fills = { 0, 0 }, place = { x = 1056.25, z = -1464.5, yaw = 0 },
                    starts = { { x = -56.25, z = 150, yaw = math.pi }, { x = -60.25, z = 172, yaw = math.pi }, { x = 28, z = -16, yaw = 0 } },
                    tractor = rigs[1], trailer = rigs[2] }
        local first, w = setsOffAfter(q)
        local again, w2 = setsOffAfter(q)
        lu.assertEquals({ w.work.field.rounds, w2.work.field.rounds }, { rigs[3], rigs[3] })
        lu.assertTrue(first <= FIRST and again <= AGAIN, string.format("%s with %s: it sets off after %.1f s, the second time after %.1f s",
                rigs[1], rigs[2], first, again))
    end
end


--- one fetched from off the field (FieldWork:fetch) drives onto the road over open ground first: where the junctions on its way
--- are is counted from where it is, not from where the road begins (they were 156 m too early: it would have stopped at
--- the wrong places)
function TestFieldWork:testOneFetchedKnowsWhereTheJunctionsAre()
    local Junctions = require("traffic.Junctions")
    local w = byTheRoad({ across = 120, length = 130, roundsCut = 0, openAround = 20, fills = { 0, 0 }, place = { x = 1056.25, z = -1464.5, yaw = 0 },
                          starts = { { x = -56.25, z = 150, yaw = math.pi }, { x = -60.25, z = 172, yaw = math.pi }, { x = 28, z = -16, yaw = 0 } } })
    local seen, checked = {}, 0
    w:run(400, function()
        local traffic = w.work.traffic
        for _, u in ipairs(w.work.unloaders) do
            local r = u.index and traffic.vehicles[u.index]
            if r and r.route and r.routeS and seen[u] ~= r.route then
                seen[u] = r.route
                local s = Junctions.routeS(r.run, traffic.network.g, r.route)
                for i = 1, #r.route do lu.assertAlmostEquals(r.routeS[i], s[i], 0.5, string.format("%s, node %d of its route", u.name or "?", i)) end
                checked = checked + 1
            end
        end
        return w.work.phase == "work" and w.crop:share() > 0.05
    end)
    lu.assertTrue(checked >= 1, w:explain())
end


--- a field has no gate of its own (the user, 2026-12-16): it is where the chopper stands, not where the way by road to the silo
--- is best. The road runs along the top of this field; the best way by road would have the gate in its middle (x -60)
function TestFieldWork:testTheChopperBeginsWhereItStands()
    local w = byTheRoad({ across = 120, length = 130, roundsCut = 0, openAround = 20, fills = { 0, 0 }, place = { x = 1056.25, z = -1464.5, yaw = 0 },
                          starts = { { x = -20, z = 150, yaw = math.pi }, { x = -60.25, z = 172, yaw = math.pi }, { x = 28, z = -16, yaw = 0 } } })
    w:run(3000, function() return w.work.phase == "done" end)
    lu.assertEquals(w.work.field.gate.z, 134)
    lu.assertTrue(math.abs(w.work.field.gate.x - -20) <= 15, tostring(w.work.field.gate.x) .. " " .. w:explain())
    assertDone(w)
end

--- the time from when they set off to their places until it is given up
local function untilFailed(w)
    local from
    w:run(600, function()
        if w.work.phase == "approach" and not from then from = w.t end
        return w.work.phase == "failed" or w.crop:share() > 0
    end)
    return w.t - (from or 0)
end

--- on a side of the field away from the road, with no open ground round it to drive round on: it does not start, and says where
--- to drive the chopper, at once (the player waits for nothing: there is no way along the strip by the maize either)
function TestFieldWork:testTheChopperOnAnotherSide()
    local w = byTheRoad({ across = 120, length = 130, roundsCut = 0, fills = { 0, 0 }, place = { x = 1056.25, z = -1464.5, yaw = 0 },
                          starts = { { x = -60, z = -14, yaw = math.pi / 2 }, { x = -60.25, z = 172, yaw = math.pi }, { x = 28, z = -16, yaw = 0 } } })
    local took = untilFailed(w)
    lu.assertEquals(w.work.phase, "failed", w:explain())
    lu.assertEquals(w.work.why, "H finds no way to the side of the field by the road: drive it there")
    lu.assertTrue(took < 3, string.format("it took %.1f s", took))
end

--- the same for the one for its pipe: the chopper by the road, it on another side without open ground
function TestFieldWork:testThePipeUnloaderOnAnotherSide()
    local w = byTheRoad({ across = 120, length = 130, roundsCut = 0, fills = { 0, 0 }, place = { x = 1056.25, z = -1464.5, yaw = 0 },
                          starts = { { x = -56.25, z = 150, yaw = math.pi }, { x = -130, z = 60, yaw = 0 }, { x = 28, z = -16, yaw = 0 } } })
    local took = untilFailed(w)
    lu.assertEquals(w.work.phase, "failed", w:explain())
    lu.assertEquals(w.work.why, "A finds no way to where it begins: no way round the field over the open ground")
    -- (the chopper drives to its place first)
    lu.assertTrue(took < 30, string.format("it took %.1f s", took))
end

--- how far the outlines of these rigs ever were beyond the open ground round the field (the gate's track is open too), and the
--- header down while they came to their places. (world.CropField counts the open ground from the maize's edge, the mod from the
--- strip's beyond it, as team.Rows:outward: so far it may be beyond it)
local function watchTheWayRound(w, ids)
    local seen = { beyond = 0, headerDown = false, x0 = math.huge, x1 = -math.huge }
    return seen, function()
        if w.work.phase == "approach" then
            for _, id in ipairs(ids) do
                local v = w.byId[id].vehicle
                for _, b in ipairs(v:outline()) do
                    local s, c = math.sin(b.yaw), math.cos(b.yaw)
                    for _, p in ipairs({ { b.front, b.width / 2 }, { b.front, -b.width / 2 }, { -b.rear, b.width / 2 }, { -b.rear, -b.width / 2 } }) do
                        local x, z = b.x + s * p[1] + c * p[2], b.z + c * p[1] - s * p[2]
                        seen.beyond = math.max(seen.beyond, w.crop:outside(x, z))
                    end
                end
                seen.x0, seen.x1 = math.min(seen.x0, v.x), math.max(seen.x1, v.x)
            end
            if w.chopper.wants.header ~= "up" or w.header > 0 then seen.headerDown = true end
        end
        return w.work.phase == "done"
    end
end

--- the same with open ground round the field (the user, 2026-12-16): it drives round over it to the road, the way it faces, and
--- begins at the place by the road nearest to where it stood
function TestFieldWork:testRoundTheFieldToTheRoad()
    local w = byTheRoad({ across = 120, length = 130, roundsCut = 0, openAround = 20, fills = { 0, 0 }, place = { x = 1056.25, z = -1464.5, yaw = 0 },
                          starts = { { x = -60, z = -14, yaw = math.pi / 2 }, { x = -60.25, z = 172, yaw = math.pi }, { x = 28, z = -16, yaw = 0 } } })
    local seen, done = watchTheWayRound(w, { "H" })
    w:run(3000, done)
    lu.assertEquals(w.work.field.gate.z, 134, w:explain())
    lu.assertTrue(math.abs(w.work.field.gate.x - -60) <= 1, tostring(w.work.field.gate.x))
    lu.assertTrue(seen.beyond < w.field.strip + 0.3, "beyond " .. seen.beyond)
    lu.assertFalse(seen.headerDown)
    -- (it faced the corner at +x: round that one)
    lu.assertTrue(seen.x1 > 7.75, "x " .. seen.x1)
    assertDone(w)
end

--- the one for the pipe stands on yet another side: it comes round over the open ground to its place by the gate too
function TestFieldWork:testThePipeUnloaderComesRoundToo()
    local w = byTheRoad({ across = 120, length = 130, roundsCut = 0, openAround = 20, fills = { 0, 0 }, place = { x = 1056.25, z = -1464.5, yaw = 0 },
                          starts = { { x = -60, z = -14, yaw = math.pi / 2 }, { x = -130, z = 60, yaw = 0 }, { x = 28, z = -16, yaw = 0 } } })
    local seen, done = watchTheWayRound(w, { "H", "A" })
    local at
    w:run(3000, function()
        if w.work.phase == "work" and not at then at = { x = w.byId.A.vehicle.x, z = w.byId.A.vehicle.z } end
        return done()
    end)
    lu.assertTrue(seen.beyond < w.field.strip + 0.3, "beyond " .. seen.beyond)
    assertDone(w)
    -- (it sets off from its place on the track, where the crew has it: not from further on along its way)
    local place = w.work.team.ways[1].course.sections[1].points[1]
    lu.assertTrue((at.x - place.x) ^ 2 + (at.z - place.z) ^ 2 < 1, string.format("it set off at %.1f %.1f, its place %.1f %.1f", at.x, at.z, place.x, place.z))
end

--- the one for the pipe on the track beyond another gate on the road side (a bug found 2026-12-16: it came to a place further on
--- along its way and set off from there; the one fetched by road then stood on the road for good)
function TestFieldWork:testThePipeUnloaderOnTheTrackOfAnotherGate()
    local w = byTheRoad({ across = 120, length = 130, roundsCut = 0, openAround = 20, fills = { 0, 0 }, place = { x = 1056.25, z = -1464.5, yaw = 0 },
                          starts = { { x = -50, z = 150, yaw = math.pi }, { x = -60.25, z = 172, yaw = math.pi }, { x = 28, z = -16, yaw = 0 } } })
    w:run(4000, function() return w.work.phase == "done" end)
    assertDone(w)
end

--- the way of the one for the pipe is worked out while the chopper drives round to its place (where it will stand then): when it
--- is there, the next one sets off at once; still only one of them drives at a time
function TestFieldWork:testThePipeUnloadersWayIsKnownWhenTheChopperIsThere()
    for _, s in ipairs({ { { x = -60, z = -14, yaw = math.pi / 2 }, { x = -130, z = 60, yaw = 0 } },
                         { { x = 17, z = 60, yaw = 0 }, { x = -60.25, z = 172, yaw = math.pi } } }) do
        local w = byTheRoad({ across = 120, length = 130, roundsCut = 0, openAround = 20, fills = { 0, 0 }, place = { x = 1056.25, z = -1464.5, yaw = 0 },
                              starts = { s[1], s[2], { x = 28, z = -16, yaw = 0 } } })
        local there, sets
        w:run(600, function()
            local moving = 0
            for _, r in ipairs(w.vehicles) do if math.abs(r.vehicle.speed) > 0.1 then moving = moving + 1 end end
            lu.assertTrue(moving <= 1)
            if w.work.phase == "approach" and w.work.turn == 2 and not there then there = w.t end
            if there and math.abs(w.byId.A.vehicle.speed) > 0.05 then sets = w.t end
            return sets ~= nil or w.work.phase ~= "approach" and w.work.phase ~= "preparing"
        end)
        lu.assertNotNil(sets, w:explain())
        lu.assertTrue(sets - there < 2, string.format("it set off %.1f s after the chopper was there", sets - there))
    end
end

--- from the far end of the road side it comes to its place a little beside it (0.2 m, within what counts as there): it still
--- waits before the maize until its wagon is at the pipe (how far round its bend into the maize it is, not along the row)
function TestFieldWork:testTheChopperSetsOffFromALittleBesideItsPlace()
    local w = byTheRoad({ across = 120, length = 130, roundsCut = 0, openAround = 20, fills = { 0, 0 }, place = { x = 1056.25, z = -1464.5, yaw = 0 },
                          starts = { { x = -110, z = 150, yaw = math.pi }, { x = -60.25, z = 172, yaw = math.pi }, { x = 28, z = -16, yaw = 0 } } })
    w:run(3000, function() return w.work.phase == "done" end)
    assertDone(w)
end

function TestFieldWork:testFourUnloadersByRoad()
    local w = byTheRoad({ unloaders = 4, fills = { 0.7, 0.7, 0, 0 }, starts = { { x = 10, z = -14, yaw = 0 }, { x = 19, z = -18, yaw = 0 },
                          { x = 28, z = -16, yaw = 0 }, { x = -66, z = 40, yaw = 0 }, { x = -66, z = 75, yaw = 0 } } })
    local said = {}
    w:run(3000, function() said[tostring(w.work:does("C")) .. " C"] = true; said[tostring(w.work:does("D")) .. " D"] = true
        return w.work.phase == "done" end)
    lu.assertEquals(w.work.phase, "done", w:explain())
    assertClean(w)
    lu.assertTrue(w.crop:share() > 0.995)
    lu.assertTrue(said["pipe C"] or said["pipe D"] or false, w:explain())
end

--- put in while it stands off the field, beside the way back from the silo: it drives onto the road, by road to the
--- field as the others come back from the silo, and is the next one in the queue
function TestFieldWork:testOneMoreComesByRoad()
    local w = byTheRoad({ fills = { 0.7, 0 }, aside = 1 })
    w:run(900, function() return w.work.phase == "work" and w.work.trips.ways[1].out ~= nil and w.crop:share() > 0.02 end)
    -- (beside the way back from the silo, 15 m off the road, facing along it)
    local back = w.work.trips.ways[1].back
    local g = w.work.road.g
    local a, b = g.byId[back.nodes[math.floor(#back.nodes / 2)] ], g.byId[back.nodes[math.floor(#back.nodes / 2) + 1] ]
    local yaw = math.atan2(b.x - a.x, b.z - a.z)
    local u = w.unloaders[2]
    u.vehicle = u.make({ x = a.x + 15 * math.cos(yaw), z = a.z - 15 * math.sin(yaw), yaw = yaw })
    w.vehicles[3] = u
    lu.assertTrue(w.work:add(u))
    local said = {}
    w:run(3000, function() said[tostring(w.work:does("B"))] = true; return w.work.phase == "done" end)
    lu.assertEquals(w.work.phase, "done", w:explain())
    assertClean(w)
    lu.assertTrue(w.crop:share() > 0.995)
    lu.assertTrue(said.road and said.pipe or false, w:explain())
end

--- far off the roads it knows: it says so
function TestFieldWork:testOneMoreTooFarOff()
    local w = byTheRoad({ fills = { 0.3, 0 }, aside = 1 })
    w:run(900, function() return w.work.phase == "work" and w.crop:share() > 0.02 end)
    local u = w.unloaders[2]
    u.vehicle = u.make({ x = 3000, z = 3000, yaw = 0 })
    lu.assertTrue(w.work:add(u))
    w:run(30)
    lu.assertEquals(u.trouble, "it stands too far from the roads between the field and the silo: drive it nearer")
end

--- the end of an order (the user, 2026-12-14): the chopper folds and stands at the edge of the field, in nobody's way; every unloader
--- unloads at the silo and stays there, empty, where it is in nobody's way (team.Trips: the places to rest nearest the silo)
function TestFieldWork:testTheEndOfAnOrder()
    local w = byTheRoad({ fills = { 0.3, 0.1 } })
    w:run(3000)
    assertDone(w)
    local c, E = w.chopper, require("team.Rows").edge(w.work.field)
    lu.assertTrue(c.wants.fold, w:explain())
    local v = c.vehicle
    local toEdge = math.min(v.x - E.x0, E.x1 - v.x, v.z - E.z0, E.z1 - v.z)
    lu.assertTrue(toEdge > 0 and toEdge < 8, toEdge .. "\n" .. w:explain())
    for _, u in ipairs(w.unloaders) do
        lu.assertEquals(u.reads.fill, 0, w:explain())
        lu.assertEquals(w.work.team.state[u.number], "parked", w:explain())
        lu.assertFalse(require("team.Rows").isInside(E, u.vehicle), w:explain())
    end
end

--- without a silo the unloaders stay where their ways end
function TestFieldWork:testTheEndWithoutASilo()
    local w = Work.new({ across = 45, length = 60 })
    w:run(1200)
    assertDone(w)
    lu.assertTrue(w.chopper.wants.fold)
end

--- a bunker silo open at both ends beyond the marker "Silage-2" (the lab's lesson 6: 11.5 m by 45 m inside), and the world's
--- silo in the field's frame, as the lab has it (its walls, along and across)
local SILAGE_2 = { area = { sx = 895, sz = -1137.25, wx = 895, wz = -1148.75, hx = 940, hz = -1137.25 }, open = { front = true, back = true } }
local function byTheBunkerSilo(more)
    local AD, Lab = require("network.ADNetwork"), require("Lab")
    local q = { bunker = { area = SILAGE_2.area, hitsItself = Lab.bunkerRay(SILAGE_2) }, silo = AD.markerByName(userNetwork(), "Silage-2").id }
    for k, v in pairs(more or {}) do q[k] = v end
    local w = byTheRoad(q)
    w.silo = Lab.bunkerOnField({ bunker = SILAGE_2, at = w.q.place })
    -- (each frame: is a corner of an unloader beside the silo's inner area while it is in there, does it back in there)
    w.inSilo = {}
    local step = w.step
    function w.step(self)
        step(self)
        for k, u in ipairs(self.unloaders) do
            local seen = self.inSilo[k] or { first = math.huge, last = -math.huge }
            self.inSilo[k] = seen
            local along, across = self.silo.frame(u.vehicle.tx, u.vehicle.tz)
            if math.abs(across) < self.silo.width / 2 and along > -5 and along < self.silo.length + 5 then
                seen.first, seen.last = math.min(seen.first, along), math.max(seen.last, along)
                if u.vehicle.speed < -0.05 then seen.backs = true end
            end
            for _, b in ipairs(u.vehicle:outline()) do
                local s, c = math.sin(b.yaw), math.cos(b.yaw)
                for _, p in ipairs({ { b.front, b.width / 2 }, { b.front, -b.width / 2 }, { -b.rear, b.width / 2 }, { -b.rear, -b.width / 2 } }) do
                    local a, x = self.silo.frame(b.x + s * p[1] + c * p[2], b.z + c * p[1] - s * p[2])
                    if a > 0 and a < self.silo.length and math.abs(x) > self.silo.width / 2 and math.abs(x) < self.silo.width / 2 + 0.5 then
                        self.wall = self.wall or string.format("%s touched a wall of the bunker silo at %.0f s", u.id, self.t)
                    end
                end
            end
        end
    end
    return w
end

-- Scenario: Into a bunker silo open at both ends
function TestFieldWork:testThroughABunkerSilo()
    local w = byTheBunkerSilo()
    w:run(1500, function() return #w.tipped > 0 and w.unloaders[w.tipped[1].k].reads.fill == 0 and w.work:does(w.unloaders[w.tipped[1].k].id) == "road" end)
    lu.assertTrue(#w.tipped > 0, w:explain())
    local k = w.tipped[1].k
    -- tipped while it drove, at its rear, in the silo
    local moving = 0
    for _, s in ipairs(w.tipped) do
        if s.k == k then
            if s.speed > 0.5 then moving = moving + 1 end
            local along, across = w.silo.frame(s.x, s.z)
            lu.assertTrue(along > -1 and along < w.silo.length + 1 and math.abs(across) < w.silo.width / 2, string.format("tipped at %.1f, %.1f", along, across))
        end
    end
    lu.assertTrue(moving > 0.8 * #w.tipped, moving .. " of " .. #w.tipped .. " frames while it drove")
    lu.assertEquals(w.unloaders[k].reads.fill, 0)
    -- through it and out of the other end, never backing
    local seen = w.inSilo[k]
    lu.assertTrue(seen.first < 1 and seen.last > w.silo.length, string.format("%.1f .. %.1f", seen.first, seen.last))
    lu.assertNil(seen.backs)
    lu.assertNil(w.wall)
    assertClean(w)
    lu.assertNil(w.unloaders[k].wants.unload, "a bunker silo has no trigger")
end

-- Scenario: The end of an order with a bunker silo
function TestFieldWork:testTheEndOfAnOrderWithABunkerSilo()
    -- (so full at first that both have crop in their wagons when the last is cut: both go to the silo)
    local w = byTheBunkerSilo({ fills = { 0.5, 0.3 } })
    w:run(3000)
    assertDone(w)
    lu.assertNil(w.wall)
    lu.assertTrue(w.chopper.wants.fold, w:explain())
    local E = require("team.Rows").edge(w.work.field)
    for k, u in ipairs(w.unloaders) do
        lu.assertEquals(u.reads.fill, 0, w:explain())
        lu.assertEquals(w.work.team.state[u.number], "parked", w:explain())
        lu.assertFalse(require("team.Rows").isInside(E, u.vehicle), w:explain())
        lu.assertTrue(w.inSilo[k].last > w.silo.length, "through the silo: " .. w.inSilo[k].last)
        lu.assertTrue(not u.wants.tip, "it tips no more")
    end
end
