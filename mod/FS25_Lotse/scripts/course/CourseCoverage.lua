--[[
FS25_Lotse - CourseCoverage
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Grid over a field: per cell the time it is harvested first and by how many different passes.
Used by FieldCourse to decide on which side the crop is already gone (harvestedSide), and by the tests to
check that the courses cover the field. tests/test_course_coverage.lua describes the behaviour.

Time is measured in metres driven at the common speed (see ConflictChecker), including course.startDelay.
Swath rules:
  * a working segment connects two waypoints with section "headland" or "row", workingWidth wide
  * nothing is harvested between a turnStart and the next turnEnd, nor on "connect" sections
  * next to a turn on the headland (corner, headland end) the swath reaches workingWidth / 2 further
  * a pass is one headland round or one row (section, headlandIndex, rowIndex); a cell counts once per pass
]]

CourseCoverage = {}

local EPS = 1e-9

local WORKING = { headland = true, row = true }

---@param boundary table field polygon { { x, z }, ... }
---@param cellSize number m
function CourseCoverage.new(boundary, cellSize)
    local minX, minZ, maxX, maxZ = math.huge, math.huge, -math.huge, -math.huge
    for _, p in ipairs(boundary) do
        minX, maxX = math.min(minX, p.x), math.max(maxX, p.x)
        minZ, maxZ = math.min(minZ, p.z), math.max(maxZ, p.z)
    end
    local g = {
        boundary = boundary, cellSize = cellSize, minX = minX, minZ = minZ,
        nx = math.max(1, math.ceil((maxX - minX) / cellSize - EPS)),
        nz = math.max(1, math.ceil((maxZ - minZ) / cellSize - EPS)),
        time = {}, firstPass = {}, count = {}, lastPass = {}, nCourses = 0,
    }
    return g
end

local function cellIndex(g, x, z)
    local ix = math.floor((x - g.minX) / g.cellSize)
    local iz = math.floor((z - g.minZ) / g.cellSize)
    if ix < 0 or iz < 0 or ix >= g.nx or iz >= g.nz then
        return nil
    end
    return iz * g.nx + ix
end

--- earliest harvest time of the cell containing (x, z), nil if never harvested or outside the grid
function CourseCoverage.harvestTime(g, x, z)
    local idx = cellIndex(g, x, z)
    return idx and g.time[idx]
end

--- earliest harvest time and the pass (see passKey) that harvested the cell containing (x, z), nil if never
function CourseCoverage.harvestInfo(g, x, z)
    local idx = cellIndex(g, x, z)
    if idx == nil or g.time[idx] == nil then
        return nil
    end
    return g.time[idx], g.firstPass[idx]
end

--- identifies one pass (headland round or row) of a course added as number courseNo
function CourseCoverage.passKey(courseNo, wp)
    return string.format("%d:%s:%s:%s", courseNo, tostring(wp.section), tostring(wp.headlandIndex), tostring(wp.rowIndex))
end

--- mark the swath of the segment a -> b (times t0 at a, growing with distance)
local function addSegment(g, a, b, t0, hw, ext0, ext1, passKey)
    local dx, dz = b.x - a.x, b.z - a.z
    local len = math.sqrt(dx * dx + dz * dz)
    if len < EPS then
        return
    end
    dx, dz = dx / len, dz / len
    local nx, nz = dz, -dx
    local reach = hw + math.max(ext0, ext1)
    local x0 = math.min(a.x, b.x) - reach
    local x1 = math.max(a.x, b.x) + reach
    local z0 = math.min(a.z, b.z) - reach
    local z1 = math.max(a.z, b.z) + reach
    local c = g.cellSize
    local ix0 = math.max(0, math.floor((x0 - g.minX) / c))
    local ix1 = math.min(g.nx - 1, math.floor((x1 - g.minX) / c))
    local iz0 = math.max(0, math.floor((z0 - g.minZ) / c))
    local iz1 = math.min(g.nz - 1, math.floor((z1 - g.minZ) / c))
    for iz = iz0, iz1 do
        local cz = g.minZ + (iz + 0.5) * c
        for ix = ix0, ix1 do
            local cx = g.minX + (ix + 0.5) * c
            local px, pz = cx - a.x, cz - a.z
            local along = px * dx + pz * dz
            local lat = px * nx + pz * nz
            if along >= -ext0 - EPS and along <= len + ext1 + EPS and math.abs(lat) <= hw + EPS then
                local idx = iz * g.nx + ix
                local t = t0 + math.max(0, math.min(len, along))
                if g.time[idx] == nil or t < g.time[idx] then
                    g.time[idx] = t
                    g.firstPass[idx] = passKey
                end
                if g.lastPass[idx] ~= passKey then
                    g.lastPass[idx] = passKey
                    g.count[idx] = (g.count[idx] or 0) + 1
                end
            end
        end
    end
end

--- add all working segments of a course (uses course.workingWidth and course.startDelay)
---@return number courseNo, numbering the added courses 1, 2, ... (for passKey)
function CourseCoverage.addCourse(g, course)
    g.nCourses = g.nCourses + 1
    local hw = course.workingWidth / 2
    local wps = course.waypoints
    local t = course.startDelay or 0
    for i = 1, #wps - 1 do
        local a, b = wps[i], wps[i + 1]
        local len = math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
        if WORKING[a.section] and WORKING[b.section] and not a.turnStart then
            local ext0 = (a.turnEnd and a.section == "headland") and hw or 0
            local ext1 = (b.turnStart and b.section == "headland") and hw or 0
            addSegment(g, a, b, t, hw, ext0, ext1, CourseCoverage.passKey(g.nCourses, b))
        end
        t = t + len
    end
    return g.nCourses
end

--- coverage of the field: fieldArea (m2), coveredFraction, doubleFraction, largestGap (m2, largest connected
--- area inside the field that is never harvested)
function CourseCoverage.stats(g)
    local inside = {}
    local nInside, nCovered, nDouble = 0, 0, 0
    for iz = 0, g.nz - 1 do
        local cz = g.minZ + (iz + 0.5) * g.cellSize
        for ix = 0, g.nx - 1 do
            local cx = g.minX + (ix + 0.5) * g.cellSize
            if CourseGeometry.isInside(g.boundary, cx, cz) then
                local idx = iz * g.nx + ix
                inside[idx] = true
                nInside = nInside + 1
                local n = g.count[idx] or 0
                if n >= 1 then
                    nCovered = nCovered + 1
                end
                if n >= 2 then
                    nDouble = nDouble + 1
                end
            end
        end
    end
    -- largest 4-connected area of field cells that are never harvested
    local seen, largest = {}, 0
    for idx in pairs(inside) do
        if not g.count[idx] and not seen[idx] then
            local size, stack = 0, { idx }
            seen[idx] = true
            while #stack > 0 do
                local cur = table.remove(stack)
                size = size + 1
                local ix, iz = cur % g.nx, math.floor(cur / g.nx)
                local neighbours = {}
                if ix > 0 then table.insert(neighbours, cur - 1) end
                if ix < g.nx - 1 then table.insert(neighbours, cur + 1) end
                if iz > 0 then table.insert(neighbours, cur - g.nx) end
                if iz < g.nz - 1 then table.insert(neighbours, cur + g.nx) end
                for _, nb in ipairs(neighbours) do
                    if inside[nb] and not g.count[nb] and not seen[nb] then
                        seen[nb] = true
                        table.insert(stack, nb)
                    end
                end
            end
            largest = math.max(largest, size)
        end
    end
    local cellArea = g.cellSize * g.cellSize
    return {
        fieldArea = nInside * cellArea,
        coveredFraction = nInside > 0 and nCovered / nInside or 0,
        doubleFraction = nInside > 0 and nDouble / nInside or 0,
        largestGap = largest * cellArea,
    }
end
