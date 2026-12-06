-- Step definitions for land_order.feature: where each land starts and how it is worked. The steps "a field of ...",
-- "... harvest it in lands", "the field has been harvested" and the one about neighbouring rows are in
-- field_steps.lua (FieldSim).
local lu = require("luaunit")

--- the row indices a course harvests, in driving order
local function rowOrder(course)
    local out = {}
    for _, wp in ipairs(course.waypoints) do
        if wp.section == "row" and wp.rowIndex ~= out[#out] then
            table.insert(out, wp.rowIndex)
        end
    end
    return out
end

--- the opening cut of a middle land: its first row, with rows of its own land on both sides; nil for other lands
local function openingCut(course)
    local order, own = rowOrder(course), {}
    for _, r in ipairs(order) do
        own[r] = true
    end
    local r0 = order[1]
    if r0 and own[r0 - 1] and own[r0 + 1] then
        return r0
    end
end

--- "1, 3" -> { 1, 3 }, "none" -> {}
local function parseList(text)
    local out = {}
    for v in text:gmatch("%d+") do
        table.insert(out, tonumber(v))
    end
    return out
end

local function landsWhere(courses, pred)
    local out = {}
    for v, c in ipairs(courses) do
        if pred(c) then
            table.insert(out, v)
        end
    end
    return out
end

Steps:define("^a field course of ([%d%.]+) m by ([%d%.]+) m for (%d+) choppers?$", function(world, w, h, n)
    local W, H, d = tonumber(w), tonumber(h), FieldSim.DEFAULTS
    local courses, err = FieldCourse.generate({
        boundary = { { x = 0, z = 0 }, { x = W, z = 0 }, { x = W, z = H }, { x = 0, z = H } },
        workingWidth = d.workingWidth, headerWidth = d.workingWidth, nVehicles = tonumber(n),
        nHeadlands = d.nHeadlands, turningRadius = d.harvesterTurningRadius })
    lu.assertNotNil(courses, err)
    world.courses = courses
end)

Steps:define("^the lands that start at the headland and work toward the middle of the field are (.+)$", function(world, list)
    local courses, m = world.courses, 0
    for _, c in ipairs(courses) do
        for _, r in ipairs(rowOrder(c)) do
            m = math.max(m, r)
        end
    end
    local found = landsWhere(courses, function(c)
        local order = rowOrder(c)
        local step = order[1] == 1 and 1 or order[1] == m and -1 or nil
        if step == nil then
            return false
        end
        for i = 2, #order do
            if order[i] - order[i - 1] ~= step then
                return false
            end
        end
        return true
    end)
    lu.assertEquals(found, parseList(list))
end)

Steps:define("^the lands that open with a cut in their own middle are (.+)$", function(world, list)
    lu.assertEquals(landsWhere(world.courses, function(c) return openingCut(c) ~= nil end), parseList(list))
end)

Steps:define("^every chopper drives its rows in alternating directions$", function(world)
    for v, c in ipairs(world.courses) do
        local from, to, dirs = {}, {}, {}
        for _, wp in ipairs(c.waypoints) do
            if wp.section == "row" then
                from[wp.rowIndex] = from[wp.rowIndex] or wp
                to[wp.rowIndex] = wp
            end
        end
        for _, r in ipairs(rowOrder(c)) do
            table.insert(dirs, { x = to[r].x - from[r].x, z = to[r].z - from[r].z, row = r })
        end
        for i = 2, #dirs do
            local a, b = dirs[i - 1], dirs[i]
            lu.assertTrue(a.x * b.x + a.z * b.z < 0, string.format("chopper %d: rows %d and %d the same way", v, a.row, b.row))
        end
    end
end)

Steps:define("^after its opening cut every row of a middle land lies next to a row it harvested before, each on the other side of the opening cut than the one before$", function(world)
    local middle = 0
    for v, c in ipairs(world.courses) do
        local cut = openingCut(c)
        if cut then
            middle = middle + 1
            local done, side = { [cut] = true }, nil
            local order = rowOrder(c)
            for i = 2, #order do
                local r = order[i]
                lu.assertTrue(done[r - 1] or done[r + 1], string.format("chopper %d: row %d next to no harvested row", v, r))
                local s = r > cut and 1 or -1
                lu.assertNotEquals(s, side, string.format("chopper %d: row %d on the same side as the row before", v, r))
                done[r], side = true, s
            end
        end
    end
    lu.assertTrue(middle > 0, "no middle land")
end)

--- the rows a chopper drove more than a few metres without a free side, except the ones `allowed` (row -> m)
local function rowsWithoutFreeSide(world, allowed)
    local bad = {}
    for v, u in ipairs(world.sim.units) do
        local course = world.sim.courses[v]
        local cut = openingCut(course)
        for row, s in pairs(u.noFreeSide) do
            local limit = 5.0
            if row == cut then
                limit = math.huge
            elseif allowed and allowed[v] and allowed[v][row] then
                limit = allowed[v][row]
            end
            if s > limit then
                table.insert(bad, string.format("chopper %d row %d: %.0f m", v, row, s))
            end
        end
    end
    table.sort(bad)
    return bad
end

Steps:define("^beside every row a chopper drove one side was harvested, except the opening cut of a middle land$", function(world)
    local bad = rowsWithoutFreeSide(world)
    lu.assertEquals(#bad, 0, "no free side: " .. table.concat(bad, ", "))
end)

Steps:define("^beside every row a chopper drove one side was harvested, except the opening cut of a middle land and the first row beside the rest of the innermost round$", function(world)
    -- the chopper that cuts the rest of the innermost round at the very end (headland after its rows): its first row
    -- may lack a free side as far as that rest reaches (plus a working width)
    local allowed, found = {}, false
    for v, c in ipairs(world.sim.courses) do
        local wps, lastRow = c.waypoints, nil
        for i, wp in ipairs(wps) do
            if wp.section == "row" then
                lastRow = i
            end
        end
        local rest = 0
        for i = (lastRow or #wps) + 1, #wps do
            if wps[i].section == "headland" and wps[i - 1].section == "headland" then
                rest = rest + math.sqrt((wps[i].x - wps[i - 1].x) ^ 2 + (wps[i].z - wps[i - 1].z) ^ 2)
            end
        end
        if rest > 0 then
            found = true
            allowed[v] = { [rowOrder(c)[1]] = rest + FieldSim.DEFAULTS.workingWidth }
        end
    end
    lu.assertTrue(found, "no chopper cuts the rest of the innermost round")
    local bad = rowsWithoutFreeSide(world, allowed)
    lu.assertEquals(#bad, 0, "no free side: " .. table.concat(bad, ", "))
end)

Steps:define("^no chopper drove a row next to the opening cut of a middle land while that was being cut$", function(world)
    local courses = world.sim.courses
    for _, e in ipairs(world.sim.neighbours.rows) do
        lu.assertFalse(e.rowA == openingCut(courses[e.a]) or e.rowB == openingCut(courses[e.b]),
                string.format("choppers %d and %d on rows %d and %d for %.1f s", e.a, e.b, e.rowA, e.rowB, e.time))
    end
end)
