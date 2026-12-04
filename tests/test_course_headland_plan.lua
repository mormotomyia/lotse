--[[
Headland rules copied from Courseplay (scripts/course/HeadlandPlan.lua).
The first tests pin Courseplay's behaviour: the expected numbers were produced by running the original
Courseplay HeadlandConnector.getTransitionLength (cMaxHeadlandConnectorAngle = 35 degrees).
]]
local lu = require("luaunit")
dofile(ROOT .. "/mod/FS25_Lotse/scripts/course/HeadlandPlan.lua")

TestCourseHeadlandPlan = {}

-- pinned Courseplay behaviour --------------------------------------------------------------

function TestCourseHeadlandPlan:testTransitionLengthMatchesCourseplay()
    -- { lateral offset, turning radius, expected length, expected radius }
    local cases = {
        { 9, 6, 14.964793, 13.045160 },
        { 6, 10, 14.282857, 10.000000 },
        { 12, 3, 19.953057, 17.393547 },
        { 18, 6, 29.929586, 26.090320 },
        { 36, 6, 59.859171, 52.180640 },
        { 3, 0, 4.988264, 4.348387 },
    }
    for _, c in ipairs(cases) do
        local length, radius = HeadlandPlan.getTransitionLength(c[1], c[2])
        lu.assertAlmostEquals(length, c[3], 1e-5)
        lu.assertAlmostEquals(radius, c[4], 1e-5)
    end
end

function TestCourseHeadlandPlan:testHeadlandCountRoundedUpToMultipleOfVehicles()
    -- Courseplay FieldworkCourseMultiVehicle:init
    lu.assertEquals(HeadlandPlan.adjustHeadlandCount(1, 1), 1)
    lu.assertEquals(HeadlandPlan.adjustHeadlandCount(3, 1), 3)
    lu.assertEquals(HeadlandPlan.adjustHeadlandCount(1, 2), 2)
    lu.assertEquals(HeadlandPlan.adjustHeadlandCount(2, 2), 2)
    lu.assertEquals(HeadlandPlan.adjustHeadlandCount(3, 2), 4)
    lu.assertEquals(HeadlandPlan.adjustHeadlandCount(2, 4), 4)
    lu.assertEquals(HeadlandPlan.adjustHeadlandCount(5, 4), 8)
end

function TestCourseHeadlandPlan:testNoHeadlandStaysNoHeadland()
    lu.assertEquals(HeadlandPlan.adjustHeadlandCount(0, 3), 0)
end

function TestCourseHeadlandPlan:testHeadlandsAreDealtRoundRobin()
    -- Courseplay FieldworkCourseMultiVehicle:_setupHeadlandsForVehicles
    lu.assertEquals(HeadlandPlan.headlandsForVehicle(1, 2, 4), { 1, 3 })
    lu.assertEquals(HeadlandPlan.headlandsForVehicle(2, 2, 4), { 2, 4 })
    lu.assertEquals(HeadlandPlan.headlandsForVehicle(3, 4, 4), { 3 })
    lu.assertEquals(HeadlandPlan.headlandsForVehicle(1, 1, 3), { 1, 2, 3 })
    lu.assertEquals(HeadlandPlan.headlandsForVehicle(1, 2, 0), {})
end
