--[[
A bunker silo is used only when it is open at both ends (features/bunker_silo_ends.feature): team.SiloEnds on its own.
The same file, byte for byte, in the branches bunker-silo and order-window.
The silo: the game's large one (11.5 m by 58 m inside), its start corner at (100, 200), along +z, its width towards -x.
The rays hit what the test says: an end wall across its middle, as the game's raycast would.
]]
local lu = require("luaunit")
local SiloEnds = require("team.SiloEnds")

local AREA = { sx = 105.75, sz = 200, wx = 94.25, wz = 200, hx = 105.75, hz = 258 }

--- does a ray cross a wall across the silo's middle at z (from x0 to x1)
local function crosses(ray, z, x0, x1)
    if math.abs(ray.dz) < 1e-9 then return false end
    local t = (z - ray.z) / ray.dz
    local x = ray.x + ray.dx * t
    return t >= 0 and t <= ray.length and x >= x0 and x <= x1
end

--- the silo itself, with end walls at these z (its own placeable: hit; anything else is not)
local function silo(walls)
    return function(ray)
        for _, z in ipairs(walls) do
            if crosses(ray, z, 94.25, 105.75) then return true end
        end
        return false
    end
end

TestSiloEnds = {}

-- Scenario: A bunker silo is used only when it is open at both ends
function TestSiloEnds:testTheRaysAlongItsMiddle()
    local rays = SiloEnds.rays(AREA)
    lu.assertEquals(#rays, 2)
    local front, back = rays[1], rays[2]
    -- from 2 m inside its front (the start corner's end) towards its back, 2 m longer than the silo, 2 m above the ground
    lu.assertEquals(front.closes, "back")
    lu.assertAlmostEquals(front.x, 100, 1e-9)
    lu.assertAlmostEquals(front.z, 202, 1e-9)
    lu.assertAlmostEquals(front.dz, 1, 1e-9)
    lu.assertAlmostEquals(front.length, 60, 1e-9)
    lu.assertAlmostEquals(front.height, 2, 1e-9)
    lu.assertEquals(back.closes, "front")
    lu.assertAlmostEquals(back.x, 100, 1e-9)
    lu.assertAlmostEquals(back.z, 256, 1e-9)
    lu.assertAlmostEquals(back.dz, -1, 1e-9)
end

-- Scenario: A bunker silo is used only when it is open at both ends
function TestSiloEnds:testOpenAtBothEnds()
    lu.assertEquals(SiloEnds.open(AREA, silo({})), { front = true, back = true })
    lu.assertTrue(SiloEnds.usable(AREA, silo({})))
end

-- Scenario: A bunker silo is used only when it is open at both ends
function TestSiloEnds:testClosedAtOneEnd()
    -- a back wall 0.25 m behind the inner area's end
    lu.assertEquals(SiloEnds.open(AREA, silo({ 258.25 })), { front = true, back = false })
    local ok, why = SiloEnds.usable(AREA, silo({ 258.25 }))
    lu.assertFalse(ok)
    lu.assertStrContains(why, "closed at one end")
    lu.assertStrContains(why, "open at both ends")
    -- a wall at the front (the start corner's end) instead
    lu.assertEquals(SiloEnds.open(AREA, silo({ 199.75 })), { front = false, back = true })
    lu.assertFalse((SiloEnds.usable(AREA, silo({ 199.75 }))))
    -- both
    ok, why = SiloEnds.usable(AREA, silo({ 199.75, 258.25 }))
    lu.assertFalse(ok)
    lu.assertStrContains(why, "closed at both ends")
end

-- Scenario: A bunker silo is used only when it is open at both ends
function TestSiloEnds:testTurnedOnTheMap()
    -- the same silo turned by 30 degrees about its start corner, a back wall
    local a = math.rad(30)
    local function turned(x, z)
        local dx, dz = x - AREA.sx, z - AREA.sz
        return AREA.sx + dx * math.cos(a) + dz * math.sin(a), AREA.sz - dx * math.sin(a) + dz * math.cos(a)
    end
    local area = {}
    area.sx, area.sz = turned(AREA.sx, AREA.sz)
    area.wx, area.wz = turned(AREA.wx, AREA.wz)
    area.hx, area.hz = turned(AREA.hx, AREA.hz)
    local wx, wz = turned(100, 258.25)
    local hits = function(ray)
        -- the wall's middle lies on the ray, beyond its start and within its length
        local t = (wx - ray.x) * ray.dx + (wz - ray.z) * ray.dz
        local off = math.abs((wx - ray.x) * ray.dz - (wz - ray.z) * ray.dx)
        return off < 1e-6 and t >= 0 and t <= ray.length
    end
    lu.assertEquals(SiloEnds.open(area, hits), { front = true, back = false })
end
