--[[
Who may go where at the end of a field with several crews on it (features/several_choppers.feature): team.Ends, with
crews that are only moved by hand here.
]]
local lu = require("luaunit")
local Ends = require("team.Ends")

local FIELD = { across = 180, length = 600, width = 7.5, headland = 22.5, strip = 4 }

--- a crew in bed `bed` (60 m wide, from x = 3.75 on towards -x), its chopper `toEnd` m before the end of row i
local function crew(bed, i, toEnd)
    local c = { bed = bed, row = i, turning = false, beside = true, over = false, chopperWay = { speed = 2.5 }, others_ = {},
                boxes = {}, rows = { rows = {} }, field = { block = { x1 = 3.75 - 60 * (bed - 1), x0 = 3.75 - 60 * bed } } }
    for j = 1, 8 do
        c.rows.rows[j] = { length = 600, pass = { yaw = j % 2 == 1 and 0 or math.pi, strip = j < 3 and 7.5 or 15, width = 7.5 } }
    end
    function c:stands(left)
        self.left = left
        local up = self.row % 2 == 1
        self.chopper = { x = up and self.field.block.x1 - 3.75 or self.field.block.x0 + 3.75, z = up and 600 - left or left }
    end
    function c:toEnd() return self.left end
    function c:members() return {} end
    function c:others() return self.others_ end
    function c:isAheadOfThem() return false end
    c.rest, c.sure = {}, true
    function c:isSure() return self.sure end
    function c:canTurn() return not self.full end
    function c:isBehindThem() return false end
    function c:comesTooEarly() return false end
    function c:waitsFor(k) return self.waited == k end
    function c:restOfWay(k) return self.rest[k] or {} end
    function c:against() return false end
    function c:isWithThem() return false end
    function c:box(k) return self.boxes[k] end
    function c:ahead(_, _, far) return self.room and self.room < far and self.room or nil end
    c:stands(toEnd)
    return c
end

TestEnds = {}

function TestEnds:testCrewsOrTheOthers()
    local a = crew(1, 2, 30)
    local ends = Ends.new(FIELD, { a })
    ends:update(0.1)
    lu.assertFalse(ends:holds(a))
    -- it turns; a full one comes to that end: it waits
    a.row, a.turning = 3, true
    a.chopper = { x = -30, z = -15 }
    a.others_, a.boxes[7], a.room = { 7 }, { x = 20, z = 60, tx = 20, tz = 68 }, 30
    ends:update(0.1)
    lu.assertEquals(ends:room(a, 7), 30)
    -- the crew is in its row again: the full one may go, and a crew that comes then waits until it is through
    a.turning, a.chopper = false, { x = 0, z = 40 }
    ends:update(0.1)
    lu.assertEquals(ends:room(a, 7), math.huge)
    a.boxes[7], a.room = { x = 0, z = -15, tx = 8, tz = -15 }, nil
    a.row = 4
    a:stands(30)
    ends:update(0.1)
    lu.assertTrue(ends:holds(a))
    a.others_ = {}
    ends:update(0.1)
    lu.assertFalse(ends:holds(a))
end

function TestEnds:testWithAFullWagonItDoesNotAskForTheEnd()
    -- its wagon will not last through the turn and nobody is behind it: the end is free for whoever drives through
    local a = crew(1, 2, 30)
    a.full = true
    a.others_, a.boxes[7], a.room = { 7 }, { x = 20, z = 60, tx = 20, tz = 68 }, 30
    local ends = Ends.new(FIELD, { a })
    ends:update(0.1)
    lu.assertTrue(ends:holds(a))
    lu.assertEquals(ends:room(a, 7), math.huge)
    -- the next one is there
    a.full, a.others_ = false, {}
    ends:update(0.1)
    lu.assertFalse(ends:holds(a))
end

function TestEnds:testCrewsTurnTogether()
    -- at the far end the third one goes to the edge of the field, the second one into its strip, the first one into the
    -- second one's: all at once
    local crews = { crew(1, 1, 40), crew(2, 1, 41), crew(3, 1, 42) }
    local ends = Ends.new(FIELD, crews)
    ends:update(0.1)
    for n, c in ipairs(crews) do lu.assertFalse(ends:holds(c), n) end
    -- the first one turns, the second one is not out of the strip yet: it may not go into it
    crews[1].row, crews[1].turning, crews[1].room = 2, true, 20
    crews[1].chopper = { x = -20, z = 615 }
    crews[2]:stands(5)
    ends:update(0.1)
    lu.assertEquals(ends:room(crews[1], "chopper"), 20)
    crews[2].row, crews[2].turning = 2, true
    crews[2].chopper = { x = -85, z = 615 }
    ends:update(0.1)
    lu.assertEquals(ends:room(crews[1], "chopper"), math.huge)
end

function TestEnds:testNotBeforeTheNeighbourComes()
    -- the second one is far behind: the first one waits in its own row, not at the end of the field
    local crews = { crew(1, 1, 30), crew(2, 1, 300) }
    local ends = Ends.new(FIELD, crews)
    ends:update(0.1)
    lu.assertTrue(ends:holds(crews[1]))
    crews[2]:stands(50)
    ends:update(0.1)
    lu.assertFalse(ends:holds(crews[1]))
end

function TestEnds:testWhoHasWaitedLongerGoesFirst()
    local a, b = crew(1, 2, 30), crew(2, 2, 500)
    local ends = Ends.new(FIELD, { a, b })
    ends:update(0.1)
    a.row, a.turning, a.chopper = 3, true, { x = -30, z = -15 }
    a.others_, a.boxes[7], a.room = { 7 }, { x = 20, z = 60, tx = 20, tz = 68 }, 30
    ends:update(0.1)
    -- the second crew comes while the first one still turns: the full one has waited longer
    b:stands(30)
    ends:update(0.1)
    lu.assertTrue(ends:holds(b))
end

function TestEnds:testNotAgainstOneWhoComesTheOtherWay()
    -- two that drive through on their own, against each other on the same lane: one after the other
    local a = crew(1, 2, 400)
    a.others_, a.room = { 7, 8 }, 30
    a.boxes[7], a.boxes[8] = { x = 20, z = 60, tx = 20, tz = 68 }, { x = -60, z = 60, tx = -60, tz = 68 }
    function a:against(k, other, n) return k == 8 and other == a and n == 7 or k == 7 and n == 8 end
    local ends = Ends.new(FIELD, { a })
    ends:update(0.1)
    lu.assertEquals(ends:room(a, 7), math.huge)
    lu.assertEquals(ends:room(a, 8), 30)
    lu.assertTrue(ends:stops(a, 8))
    lu.assertFalse(ends:stops(a, 7))
end

function TestEnds:testTheFullOneInTheStripGoesOutBeforeTheNextCrew()
    -- the first crew is let in and waits for the strip; a full one of the second crew is still in it, at its end
    local crews = { crew(1, 1, 40), crew(2, 1, 41) }
    local ends = Ends.new(FIELD, crews)
    ends:update(0.1)
    for n, c in ipairs(crews) do c.row, c.turning, c.chopper = 2, true, { x = n == 1 and -20 or -90, z = 615 } end
    crews[2].others_, crews[2].boxes[7], crews[2].room = { 7 }, { x = -58, z = 570, tx = -58, tz = 562 }, 10
    ends:update(0.1)
    lu.assertEquals(ends:room(crews[2], 7), math.huge)
end

function TestEnds:testInAWideStripTheFullOneWaitsForTheTurningCrews()
    -- (field 54 of tools/sweep_several.lua: it drove in between the next crew's chopper and its wagon)
    local crews = { crew(1, 1, 40), crew(2, 1, 41) }
    for _, c in ipairs(crews) do for _, r in ipairs(c.rows.rows) do r.pass.strip = 45 end end
    local ends = Ends.new(FIELD, crews)
    ends:update(0.1)
    for n, c in ipairs(crews) do c.row, c.turning, c.chopper = 2, true, { x = n == 1 and -20 or -90, z = 615 } end
    crews[2].others_, crews[2].boxes[7], crews[2].room = { 7 }, { x = -58, z = 570, tx = -58, tz = 562 }, 10
    ends:update(0.1)
    lu.assertEquals(ends:room(crews[2], 7), 10)
end

function TestEnds:testNotIntoAStripAgainstTheCrewInIt()
    -- the first crew comes down the strip towards the near end; an empty one wants up it for the second crew
    local crews = { crew(1, 2, 300), crew(2, 1, 500) }
    local ends = Ends.new(FIELD, crews)
    crews[2].others_, crews[2].boxes[7], crews[2].room = { 7 }, { x = -100, z = -60, tx = -100, tz = -68 }, 30
    crews[2].rest[7] = { { x = -70, z = -15, yaw = math.pi / 2 }, { x = -59, z = 100, yaw = 0 } }
    ends:update(0.1)
    lu.assertEquals(ends:room(crews[2], 7), 30)
    -- behind a crew that goes the same way: yes
    crews[1].row = 1
    crews[1]:stands(400)
    ends:update(0.1)
    lu.assertEquals(ends:room(crews[2], 7), math.huge)
end

function TestEnds:testWithoutAWagonItGivesTheEndFree()
    -- let in, then its wagon is full and drives off: it stands in its row, and the empty one it waits for comes through
    local a = crew(1, 2, 30)
    local ends = Ends.new(FIELD, { a })
    ends:update(0.1)
    lu.assertFalse(ends:holds(a))
    a.beside = false
    a.others_, a.boxes[7], a.room = { 7 }, { x = -56, z = -60, tx = -56, tz = -68 }, 30
    ends:update(0.1)
    lu.assertTrue(ends:holds(a))
    lu.assertEquals(ends:room(a, 7), math.huge)
end

function TestEnds:testNotPastOneThatStandsBeforeIt()
    -- two one behind the other before the gate; the first one may not go in yet: so the second one is not let in either
    local a = crew(1, 2, 400)
    a.others_, a.ways = { 7, 8 }, {}
    a.boxes[7], a.boxes[8] = { x = -56, z = -48, tx = -56, tz = -56 }, { x = -56, z = -69, tx = -56, tz = -77 }
    function a:ahead(k) return k == 7 and 5 or k == 8 and 26 or nil end
    local b = crew(2, 2, 500)
    b.others_, b.boxes[9] = { 9 }, { x = -100, z = -15, tx = -92, tz = -15 }
    function a:against(k, _, n) return k == 7 and n == 9 end
    for z = -69, 0, 2 do a.rest[8] = a.rest[8] or {}; a.rest[8][#a.rest[8] + 1] = { x = -56, z = z, yaw = 0 } end
    local ends = Ends.new(FIELD, { a, b })
    ends:update(0.1)
    ends:update(0.1)
    lu.assertTrue(ends:room(a, 7) < math.huge)
    lu.assertTrue(ends:room(a, 8) < math.huge)
end

function TestEnds:testWhoIsLetInHasItsStripBooked()
    -- one is let in at the far end on its way down a strip, another wants up the same one at the near end, neither in it yet
    local a, b = crew(1, 2, 400), crew(2, 4, 400)
    a.rows.rows[2].pass.strip, b.rows.rows[4].pass.strip = math.huge, math.huge
    a.others_, a.boxes[7] = { 7 }, { x = 20, z = 560, tx = 20, tz = 552 }
    b.others_, b.boxes[8] = { 8 }, { x = -60, z = -48, tx = -60, tz = -56 }
    function a:ahead(_, inside) return inside(0, 610) and 20 or nil end
    function b:ahead(_, inside) return inside(0, -10) and 10 or nil end
    a.rest[7] = { { x = 0, z = 610, yaw = -1.5 }, { x = -56, z = 300, yaw = math.pi } }
    b.rest[8] = { { x = -60, z = -10, yaw = 0 }, { x = -60, z = 300, yaw = 0 } }
    local ends = Ends.new(FIELD, { a, b })
    ends:update(0.1)
    ends:update(0.1)
    lu.assertTrue((ends:room(a, 7) == math.huge) ~= (ends:room(b, 8) == math.huge), "both or none")
end

function TestEnds:testNotWhereTheNeighbourMayStillHaveToStop()
    -- the second one will be out of the strip soon, but its wagon is nearly full: it may have to stand before that
    local crews = { crew(1, 1, 40), crew(2, 1, 41) }
    crews[2].sure = false
    local ends = Ends.new(FIELD, crews)
    ends:update(0.1)
    lu.assertTrue(ends:holds(crews[1]))
    lu.assertFalse(ends:holds(crews[2]))
end

function TestEnds:testWhereItStandsNowIsNoStripItWantsInto()
    -- two stand in one line in the middle of the field, one before each end, both on their way out of there
    local a, b = crew(1, 8, 400), crew(2, 8, 400)
    a.rows.rows[8].pass.strip, b.rows.rows[8].pass.strip = math.huge, math.huge
    a.others_, a.boxes[7], a.rest[7] = { 7 }, { x = -30, z = 582, yaw = 0 },
            { { x = -30, z = 583, yaw = 0 }, { x = -30, z = 592, yaw = 0 }, { x = -30, z = 610, yaw = -1 } }
    b.others_, b.boxes[8], b.rest[8] = { 8 }, { x = -31, z = 18, yaw = math.pi },
            { { x = -31, z = 17, yaw = math.pi }, { x = -31, z = 8, yaw = math.pi }, { x = -31, z = -10, yaw = 2 } }
    function a:ahead(_, inside) return inside(0, 610) and 5 or nil end
    function b:ahead(_, inside) return inside(0, -10) and 5 or nil end
    local ends = Ends.new(FIELD, { a, b })
    ends:update(0.1)
    lu.assertEquals(ends:room(a, 7), math.huge)
    lu.assertEquals(ends:room(b, 8), math.huge)
end

function TestEnds:testOneAtATimeAgainstEachOtherAtAGateInTheLongSide()
    local field = { across = 180, length = 600, width = 7.5, headland = 22.5, strip = 4, gate = { x = 30.25, z = 300, yaw = math.pi / 2 } }
    local a = crew(1, 2, 400)
    a.others_ = { 7, 8 }
    a.boxes[7], a.boxes[8] = { x = 22, z = 240, tx = 22, tz = 232, yaw = 0 }, { x = 60, z = 296, tx = 68, tz = 296, yaw = -1.57 }
    function a:ahead(k, inside) return (inside(20, 300)) and (k == 7 and 20 or 25) or nil end
    function a:against(k, _, n) return k ~= n end
    local ends = Ends.new(field, { a })
    ends:update(0.1)
    lu.assertTrue((ends:room(a, 7) == math.huge) ~= (ends:room(a, 8) == math.huge), "both or none")

end


function TestEnds:testItsWagonMayComeToACrewThatStandsAtTheEnd()
    -- just into its row, still at the end of the field, its wagon is full and gone: the next one has to come in there
    local a = crew(1, 2, 30)
    local ends = Ends.new(FIELD, { a })
    ends:update(0.1)
    a.row, a.turning, a.chopper = 3, true, { x = -30, z = -15 }
    ends:update(0.1)
    a.turning, a.beside, a.chopper = false, false, { x = 0, z = 8 }
    a.others_, a.boxes[7], a.room, a.waited = { 7 }, { x = 22, z = 60, tx = 22, tz = 68 }, 30, 7
    ends:update(0.1)
    lu.assertEquals(ends:room(a, 7), math.huge)
end

function TestEnds:testBesideTheEndItIsNotInThereYet()
    -- it comes along the edge of the place the crew turns at: that does not let it in
    local a = crew(1, 2, 30)
    local ends = Ends.new(FIELD, { a })
    ends:update(0.1)
    a.row, a.turning, a.chopper = 3, true, { x = -30, z = -15 }
    a.others_, a.boxes[7], a.room = { 7 }, { x = 22, z = 16, tx = 26, tz = 23 }, 3
    ends:update(0.1)
    ends:update(0.1)
    lu.assertEquals(ends:room(a, 7), 3)
end

function TestEnds:testItWaitsStraightOnItsLane()
    -- straight down a lane for 40 m, then a bend to the side (2 m points, as drive.Course has them)
    local points, yaw, x, z = {}, math.pi, 25.75, 60
    for i = 0, 35 do
        points[#points + 1] = { x = x, z = z, yaw = yaw, s = 2 * i }
        if i >= 20 then yaw = yaw + 0.1 end
        x, z = x + 2 * math.sin(yaw), z + 2 * math.cos(yaw)
    end
    -- room to somewhere on the straight: as it is
    lu.assertEquals(Ends.straightRoom(points, 1, 0, 30), 30)
    -- into the bend: back to its beginning (what is ahead of it is straight there)
    local room = Ends.straightRoom(points, 1, 0, 46)
    lu.assertTrue(room <= 40 and room >= 34, room)
    -- the same from where it is by then
    lu.assertAlmostEquals(Ends.straightRoom(points, 11, 20, 26), room - 20, 0.01)
    -- it is past that already, or the bend began long before: where it was to stop
    lu.assertEquals(Ends.straightRoom(points, 23, 44, 2), 2)
    lu.assertEquals(Ends.straightRoom(points, 1, 0, 66), 66)
    lu.assertEquals(Ends.straightRoom(points, 1, 0, math.huge), math.huge)
    -- waiting for a crew to come by it may stand further back, but along the side, not squarely across the lanes
    local across = {}
    for i = 0, 40 do across[i + 1] = { x = i < 20 and 0 or 2 * (i - 20), z = i < 20 and -2 * i or -40, yaw = i < 20 and math.pi or math.pi / 2, s = 2 * i } end
    lu.assertEquals(Ends.straightRoom(across, 1, 0, 65), 65)
    local aside = Ends.straightRoom(across, 1, 0, 65, 60, 0)
    lu.assertTrue(aside <= 40 and aside >= 36, aside)
end
