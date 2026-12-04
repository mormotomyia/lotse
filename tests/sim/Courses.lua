--[[
FS25_Lotse - SimCourses (test helper)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Small hand-made courses in the format of docs/course-format.md for the driver tests.
]]

SimCourses = {}

local function course(waypoints)
    return { vehicleIndex = 1, nVehicles = 1, workingWidth = 9, strategy = "single", waypoints = waypoints }
end

--- points from (x0, z0) to (x1, z1), both included, at most `spacing` apart
local function line(list, x0, z0, x1, z1, spacing, fields)
    local len = math.sqrt((x1 - x0) ^ 2 + (z1 - z0) ^ 2)
    local n = math.max(1, math.ceil(len / spacing - 1e-9))
    for i = 0, n do
        local wp = { x = x0 + (x1 - x0) * i / n, z = z0 + (z1 - z0) * i / n }
        for k, v in pairs(fields or {}) do
            wp[k] = v
        end
        table.insert(list, wp)
    end
    return list
end

--- one row along +z from (0, 0) to (0, length)
function SimCourses.straight(length, spacing, harvestedSide)
    return course(line({}, 0, 0, 0, length, spacing or 5,
                       { section = "row", rowIndex = 1, harvestedSide = harvestedSide or "right" }))
end

--- two rows: row 1 along +z at x = 0, row 2 back along -z at x = +rowSpacing ("left") or -rowSpacing ("right")
function SimCourses.twoRows(rowLength, rowSpacing, side, spacing)
    local sign = side == "right" and -1 or 1
    local first = side == "right" and "left" or "right"   -- moving toward the left: the right side is done
    local wps = line({}, 0, 0, 0, rowLength, spacing or 5, { section = "row", rowIndex = 1, harvestedSide = first })
    wps[#wps].turnStart = true
    -- row 2 faces back: the done side (toward row 1) is now on the other hand
    local secondSide = first == "right" and "left" or "right"
    local second = {}
    line(second, sign * rowSpacing, rowLength, sign * rowSpacing, 0, spacing or 5,
         { section = "row", rowIndex = 2, harvestedSide = secondSide })
    second[1].turnEnd = true
    for _, wp in ipairs(second) do
        table.insert(wps, wp)
    end
    return course(wps)
end

--- n rows of rowLength, each rowSpacing further to the left (+x), alternating +z / -z, with turns between them
function SimCourses.rows(n, rowLength, rowSpacing)
    local wps = {}
    for r = 1, n do
        local up = r % 2 == 1
        local x = (r - 1) * rowSpacing
        -- up (+z): the right side (-x) is done; down (-z): the done side -x is on its left
        local row = line({}, x, up and 0 or rowLength, x, up and rowLength or 0, 5,
                         { section = "row", rowIndex = r, harvestedSide = up and "right" or "left" })
        if r == 1 then
            for _, wp in ipairs(row) do
                wp.harvestedSide = nil          -- opening cut: both sides still standing
            end
        end
        if r > 1 then
            row[1].turnEnd = true
        end
        if r < n then
            row[#row].turnStart = true
        end
        for _, wp in ipairs(row) do
            table.insert(wps, wp)
        end
    end
    return course(wps)
end

--- straight 20 m along +z, then a gentle arc to the given side, then straight 20 m; points 2 m apart
function SimCourses.curve(radius, angle, side)
    local sign = side == "right" and -1 or 1
    local wps = line({}, 0, 0, 0, 20, 2, { section = "row", rowIndex = 1, harvestedSide = "right" })
    local n = math.ceil(radius * angle / 2)
    for i = 1, n do
        local a = angle * i / n
        table.insert(wps, { x = sign * radius * (1 - math.cos(a)), z = 20 + radius * math.sin(a), section = "row",
                            rowIndex = 1, harvestedSide = "right" })
    end
    local last = wps[#wps]
    local dx, dz = sign * math.sin(angle), math.cos(angle)
    for i = 1, 10 do
        table.insert(wps, { x = last.x + dx * 2 * i, z = last.z + dz * 2 * i, section = "row", rowIndex = 1,
                            harvestedSide = "right" })
    end
    return course(wps)
end
