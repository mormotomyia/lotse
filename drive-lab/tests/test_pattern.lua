--[[ team.Pattern: in which order a chopper cuts a field (features/field_pattern.feature) ]]
local lu = require("luaunit")
local Pattern = require("team.Pattern")

--- cuts the passes in squares of 0.5 m: how often each is cut -> the share cut once, whether any is cut twice
local function cut(block, passes, width)
    local seen, once, twice = {}, 0, 0
    for _, p in ipairs(passes) do
        for a = 0.25, p.maize or p.length, 0.5 do
            for b = 0.25 - width / 2, width / 2, 0.5 do
                local x, z = Pattern.at(p, a, b)
                if x > block.x0 and x < block.x1 and z > block.z0 and z < block.z1 then
                    local k = math.floor(x * 2) * 100000 + math.floor(z * 2)
                    if seen[k] then twice = twice + 1 else seen[k] = true; once = once + 1 end
                end
            end
        end
    end
    return once * 0.25 / ((block.x1 - block.x0) * (block.z1 - block.z0)), twice
end

local function yaws(passes, n)
    local out = {}
    for i = 1, n do out[i] = math.floor(math.deg(passes[i].yaw) + 0.5) end
    return out
end

--- one working width to its left is not standing any more when a pass begins, the maize is on its right
local function assertFreeOnTheLeft(passes, width)
    for _, p in ipairs(passes) do
        local s = p.standing
        local x, z = Pattern.at(p, p.length / 2, width / 2 + 1)
        lu.assertFalse(x > s.x0 and x < s.x1 and z > s.z0 and z < s.z1)
        lu.assertEquals(p.side, "left")
    end
end

TestPattern = {}

function TestPattern:testTheSpiralGoesRoundAllFourSides()
    local block = { x0 = -60, x1 = 0, z0 = 0, z1 = 70 }
    local passes = Pattern.spiral(block, 7.5)
    lu.assertEquals(yaws(passes, 5), { 0, -90, 180, 90, 0 })
    lu.assertEquals({ passes[1].length, passes[2].length, passes[3].length, passes[4].length }, { 70, 52.5, 62.5, 45 })
    assertFreeOnTheLeft(passes, 7.5)
    local share, twice = cut(block, passes, 7.5)
    lu.assertAlmostEquals(share, 1, 1e-6)
    lu.assertEquals(twice, 0)
    lu.assertEquals(#Pattern.spiral(block, 7.5, 6), 6)
end

function TestPattern:testInTheMiddleOfTheSpiralOnlyTheLongSides()
    for _, size in ipairs({ { 60, 70 }, { 100, 90 }, { 80, 80 }, { 30, 25 } }) do
        local block = { x0 = -size[1], x1 = 0, z0 = 0, z1 = size[2] }
        local passes = Pattern.spiral(block, 7.5)
        for _, p in ipairs(passes) do
            local s = p.standing
            local long = math.max(s.x1 - s.x0, s.z1 - s.z0)
            lu.assertTrue(p.length >= 40 or p.length == long, p.length .. " of " .. long)
        end
        lu.assertAlmostEquals(cut(block, passes, 7.5), 1, 1e-6)
    end
end

function TestPattern:testTheBedGoesUpOneLongSideAndDownTheOther()
    local block = { x0 = -45, x1 = 0, z0 = 0, z1 = 150 }
    local passes = Pattern.bed(block, 7.5)
    lu.assertEquals(#passes, 6)
    lu.assertEquals(yaws(passes, 4), { 0, 180, 0, 180 })
    lu.assertEquals({ passes[1].x, passes[2].x, passes[3].x, passes[6].x }, { -3.75, -41.25, -11.25, -26.25 })
    for _, p in ipairs(passes) do lu.assertEquals(p.length, 150) end
    assertFreeOnTheLeft(passes, 7.5)
    local share, twice = cut(block, passes, 7.5)
    lu.assertAlmostEquals(share, 1, 1e-6)
    lu.assertEquals(twice, 0)
end

function TestPattern:testTheFieldIsSplitIntoBeds()
    for _, c in ipairs({ { 300, 300, 2, 2 }, { 300, 300, 3, 3 }, { 300, 250, 3, 3 }, { 200, 400, 2, 4 } }) do
        local w, l, n, ratio = c[1], c[2], c[3], c[4]
        local beds = Pattern.beds({ x0 = 0, x1 = w, z0 = 0, z1 = l }, n)
        lu.assertEquals(#beds, n)
        local area = 0
        for i, b in ipairs(beds) do
            local bw, bl = b.x1 - b.x0, b.z1 - b.z0
            lu.assertTrue(math.max(bw, bl) / math.min(bw, bl) >= ratio - 1e-9, "bed " .. i)
            area = area + bw * bl
        end
        lu.assertAlmostEquals(area, w * l, 1e-6)
    end
end

--- the passes over a field with nothing cut, the gate in the middle of a side (or at `at` m along it)
local WHOLE = { x0 = -120, x1 = 0, z0 = 0, z1 = 130 }
local function headland(yaw, rounds, pattern, at)
    local gates = { [90] = { x = 4, z = at or 65 }, [0] = { x = at or -60, z = 134 }, [-90] = { x = -124, z = at or 65 },
                    [180] = { x = at or -60, z = -4 } }
    local gate = gates[yaw]
    gate.yaw = math.rad(yaw)
    return Pattern.headland(WHOLE, 7.5, { rounds = rounds, gate = gate, radius = 9, front = 4, pattern = pattern }), gate
end

-- Scenario: The headland first: from the gate round to the gate, then further in
function TestPattern:testTheHeadlandGoesFromTheGateRoundToTheGate()
    for yaw, sides in pairs({ [90] = { 0, -90, 180, 90, 0 }, [0] = { -90, 180, 90, 0, -90 }, [-90] = { 180, 90, 0, -90, 180 },
                              [180] = { 90, 0, -90, 180, 90 } }) do
        local passes, gate = headland(yaw, 3)
        lu.assertEquals(yaws(passes, 5), sides)
        for i = 1, 5 do
            lu.assertEquals(passes[i].round, 1)
            lu.assertTrue(passes[i].opens)
            -- the grass is on its left, nothing but that
            local x, z = Pattern.at(passes[i], 20, 4)
            lu.assertFalse(x > WHOLE.x0 and x < WHOLE.x1 and z > WHOLE.z0 and z < WHOLE.z1)
        end
        -- the first one begins at the gate, the last one ends there and leads on to the next corner
        local along, aside = Pattern.along(passes[1], gate.x, gate.z)
        lu.assertTrue(math.abs(along) < 4 and math.abs(aside - 7.75) < 1e-6, along .. " " .. aside)
        along = Pattern.along(passes[5], gate.x, gate.z)
        lu.assertTrue(math.abs(along - passes[5].maize) < 5)
        lu.assertTrue(passes[5].length > passes[5].maize + 40)
        local share, twice = cut(WHOLE, passes, 7.5)
        lu.assertTrue(share > 0.999)
        lu.assertTrue(twice < 100, twice)
    end
end

function TestPattern:testAfterTheHeadlandTheSpiralOrTheBed()
    for _, yaw in ipairs({ 90, 0, -90, 180 }) do
        for _, rounds in ipairs({ 3, 4 }) do
            for _, pattern in ipairs({ "spiral", "bed" }) do
                local passes = headland(yaw, rounds, pattern)
                local count, last = {}, 0
                for i, p in ipairs(passes) do
                    count[p.round] = (count[p.round] or 0) + 1
                    lu.assertTrue(p.round >= last)
                    last = p.round
                    -- (through the maize as long as the room outside is too narrow to turn in)
                    lu.assertEquals(p.through or false, i == 1 or passes[i - 1].round <= rounds and math.abs(math.cos(p.yaw - passes[i - 1].yaw)) < 0.1)
                    if p.round > 1 then assertFreeOnTheLeft({ p }, 7.5) end
                    if pattern == "bed" and p.round > rounds then lu.assertTrue(math.abs(math.sin(p.yaw)) < 0.1) end
                end
                lu.assertEquals(count[1], 5)
                for n = 2, rounds do lu.assertEquals(count[n], 4, "round " .. n) end
                lu.assertTrue(cut(WHOLE, passes, 7.5) > 0.999)
            end
        end
    end
end
