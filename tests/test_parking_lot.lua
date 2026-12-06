--[[
ParkingLot: where unloaders that are not needed wait (decided by the user): bays side by side at 45 degrees like
lorries on a big car park, every one driven into forwards and left forwards, nobody in another's way.
A lot lies along a line (the field edge, or the side of the road to the silo): origin, along (the direction the bays
follow each other), inward (from the line into the lot). Bays are numbered from the origin on.
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/harvest/ParkingLot.lua")

local P = ParkingLot.DEFAULTS

-- along the x axis, the lot towards +z
local function lot(n)
    return ParkingLot.new({ origin = { x = 0, z = 0 }, along = { x = 1, z = 0 }, inward = { x = 0, z = 1 }, bays = n })
end

TestParkingLot = {}

function TestParkingLot:testDefaults()
    lu.assertEquals(P.bayWidth, 4.5)        -- m, an unloader is 3 m wide
    lu.assertEquals(P.bayLength, 18)        -- m, an unloader is 16 m long
    lu.assertAlmostEquals(P.angle, math.pi / 4, 1e-12)
end

function TestParkingLot:testBaysAreSideBySideAt45Degrees()
    local l = lot(4)
    local bays = l:bays()
    lu.assertEquals(#bays, 4)
    for i, b in ipairs(bays) do
        -- facing between along and inward, 45 degrees to the line
        lu.assertAlmostEquals(math.sin(b.yaw), math.cos(math.pi / 4), 1e-9)
        lu.assertAlmostEquals(math.cos(b.yaw), math.sin(math.pi / 4), 1e-9)
        if i > 1 then
            -- one bay width apart across their direction: bayWidth / sin(45) along the line
            lu.assertAlmostEquals(b.x - bays[i - 1].x, P.bayWidth / math.sin(P.angle), 1e-9)
            lu.assertAlmostEquals(b.z, bays[i - 1].z, 1e-9)
        end
    end
end

function TestParkingLot:testEveryBayIsInsideTheLotAndTheBaysDoNotOverlap()
    local bays = lot(6):bays()
    for i, b in ipairs(bays) do
        for _, c in ipairs(b.corners) do
            lu.assertTrue(c.z >= P.setBack - 1e-9, "inside the lot, behind the line")
        end
        if i > 1 then
            -- across their direction the centres are exactly one bay width apart: side by side, not overlapping
            local a = bays[i - 1]
            local dx, dz = b.x - a.x, b.z - a.z
            local across = math.abs(dx * math.cos(b.yaw) - dz * math.sin(b.yaw))
            lu.assertAlmostEquals(across, P.bayWidth, 1e-9)
        end
    end
end

function TestParkingLot:testItsDepthIsWhatTheBaysNeed()
    -- from the line: setBack plus the bays at 45 degrees
    local expected = P.setBack + P.bayLength * math.sin(P.angle) + P.bayWidth * math.cos(P.angle)
    lu.assertAlmostEquals(lot(3):depth(), expected, 1e-9)
end

function TestParkingLot:testItsLengthAlongTheLineIsWhatTheBaysNeed()
    -- from the origin to the far corner of the last bay
    local l = lot(5)
    local last = l:bays()[5]
    local far = -math.huge
    for _, c in ipairs(last.corners) do far = math.max(far, c.x) end
    lu.assertAlmostEquals(l:length(), far, 1e-9)
    lu.assertAlmostEquals(ParkingLot.lengthFor(5), far, 1e-9)
end

function TestParkingLot:testEveryUnloaderGetsItsOwnBayAndKeepsIt()
    local l = lot(3)
    local a = l:claim("A")
    local b = l:claim("B")
    lu.assertNotEquals(a.i, b.i)
    lu.assertEquals(l:claim("A").i, a.i, "the same bay again")
    lu.assertEquals(l:bayOf("B").i, b.i)
end

function TestParkingLot:testAFreedBayIsTakenAgainAndAFullLotHasNone()
    local l = lot(2)
    local a = l:claim("A")
    l:claim("B")
    lu.assertNil(l:claim("C"))
    l:release("A")
    lu.assertNil(l:bayOf("A"))
    lu.assertEquals(l:claim("C").i, a.i)
end

function TestParkingLot:testUsableOnlyWhereEveryBayCanBeDriven()
    local l = lot(3)
    lu.assertTrue(l:isUsable(function() return true end))
    -- the third bay still on standing crop
    local last = l:bays()[3]
    lu.assertFalse(l:isUsable(function(x, z) return x < last.x - 3 end))
end

local function insideBay(b, x, z)
    local fx, fz = math.sin(b.yaw), math.cos(b.yaw)
    local along, across = (x - b.x) * fx + (z - b.z) * fz, (x - b.x) * fz - (z - b.z) * fx
    return math.abs(along) < P.bayLength / 2 and math.abs(across) < P.bayWidth / 2
end

function TestParkingLot:testTheWayOutIsForwardsAlongTheAisleAndRoundBackToTheLineAtTheEnd()
    -- decided by the user: out of the bay forwards, along the aisle behind the bays, at the end of the lot the curve
    -- back to the line (the road), no turning round, no circles
    local l = lot(4)
    local R = 6
    for _, b in ipairs(l:bays()) do
        local from = { x = b.x + math.sin(b.yaw) * 4, z = b.z + math.cos(b.yaw) * 4 }
        local path = l:exitPath(b, from, R)
        lu.assertAlmostEquals(path[1].x, from.x, 1e-9)
        lu.assertAlmostEquals(path[1].z, from.z, 1e-9)
        lu.assertAlmostEquals(path[1].yaw, b.yaw, 1e-9)
        local turned = 0
        for i = 2, #path do
            local p, q = path[i - 1], path[i]
            -- forwards: every step goes the way it faces
            lu.assertTrue((q.x - p.x) * math.sin(p.yaw) + (q.z - p.z) * math.cos(p.yaw) > 0, "forwards at " .. i)
            -- always turning the same way (no circles): along the x axis, inward +z, it turns from +z towards -z
            local d = q.yaw - p.yaw
            if d > math.pi then d = d - 2 * math.pi elseif d < -math.pi then d = d + 2 * math.pi end
            lu.assertTrue(d >= -1e-9, "one way round at " .. i)
            turned = turned + d
            -- curves no tighter than R
            local step = math.sqrt((q.x - p.x) ^ 2 + (q.z - p.z) ^ 2)
            lu.assertTrue(math.abs(d) <= step / R + 1e-6)
            -- never through another bay
            for _, o in ipairs(l:bays()) do
                if o ~= b then
                    lu.assertFalse(insideBay(o, q.x, q.z), string.format("bay %d: through bay %d at (%.1f, %.1f)", b.i, o.i, q.x, q.z))
                end
            end
        end
        lu.assertAlmostEquals(turned, math.pi * 3 / 4, 1e-6, "45 degrees into the aisle, 90 back to the line")
        -- at the end: beyond the end of the lot, on the line (the road side), facing out of the lot
        local e = path[#path]
        lu.assertTrue(e.x > l:length(), string.format("end at x %.1f", e.x))
        lu.assertTrue(e.z <= 0 + 1e-9, string.format("end at z %.1f", e.z))
        lu.assertAlmostEquals(math.cos(e.yaw), -1, 1e-6)
    end
end

function TestParkingLot:testTheWayIntoABayIsForwardsFromTheLine()
    -- the bay's pose is where it stops: it came in forwards along its yaw, from the line side
    local b = lot(1):bays()[1]
    local backX, backZ = b.x - math.sin(b.yaw) * P.bayLength / 2, b.z - math.cos(b.yaw) * P.bayLength / 2
    lu.assertTrue(backZ < b.z, "it drove in from the line")
    lu.assertAlmostEquals(backZ, P.setBack + P.bayWidth / 2 * math.cos(P.angle), 1e-9)
end
