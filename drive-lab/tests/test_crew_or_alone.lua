--[[
Lesson 5: an unloader belongs to a crew, or it is on its way alone (features/crew_or_alone.feature): team.Alone. Whole
fields in the lab, and what the crews decide meanwhile (who joins, who looks for another place) noted down as it happens.
]]
local lu = require("luaunit")
local F = dofile(LAB .. "/tests/fixture_field.lua")
local Alone, RowTeam = require("team.Alone"), require("team.RowTeam")

local runs = {}
--- a run (run(...): one of F's), and its events: { what = "joins" (it has come up) / "counts" (it stands there waiting as
--- the crew comes into its row) / "looks" (for another place, from where it stands on the field) / "turns" (its crew is in
--- the turn after row `row`, it is still on its way to join it in there) / "empty" (a chopper's pipe has nobody under it) }
local function watched(name, run, ...)
    if runs[name] then return runs[name].r, runs[name].events end
    local events = {}
    local joins, send, update, counts, take = RowTeam.joins, Alone.send, RowTeam.update, RowTeam.countsOn, RowTeam.take
    function RowTeam:countsOn(k, i)
        local v, row = self.rigs[k], self.rows.rows[i]
        events[#events + 1] = { what = "counts", crew = self, k = k, row = i, t = self.time, lead = self.lead, length = row.length,
                                speed = math.abs(v.speed), x = v.x, z = v.z }
        return counts(self, k, i)
    end
    function RowTeam:joins(k, i, cut)
        local lead, row = self.lead, self.rows.rows[i]
        local e = { what = "joins", crew = self, k = k, row = i, t = self.time, lead = lead, turning = self.turning,
                    cut = cut, length = row.length, along = self:alongRow(k, i), onLane = self:onLane(k, row),
                    chopperStands = math.abs(self.chopper.speed) < 0.1 }
        if lead then e.behind = self:alongRow(lead, i) - e.along end
        joins(self, k, i, cut)
        e.together, e.last = {}, self.rows.rows[i + 1] == nil
        e.isLead, e.isSecond = self.lead == k, self.second == k
        events[#events + 1] = e
    end
    -- (worked out a little each frame: from when it holds. The turn after this row: who goes round in it together)
    function RowTeam:take(d, i)
        local ok = take(self, d, i)
        for _, e in ipairs(events) do
            if ok and e.what == "joins" and e.crew == self and e.row == i then
                for _, w in ipairs(self.rows.rows[i].after or {}) do e.together[w] = true end
            end
        end
        return ok
    end
    function Alone.send(crew, k)
        local stands, c, v, i = crew.rows.units[k].stands, crew.called, crew.rigs[k], crew.row
        local ok, why = send(crew, k)
        if stands and c and ok ~= "outdated" then
            events[#events + 1] = { what = "looks", crew = crew, k = k, t = crew.time, row = i, was = c.row, found = ok == true,
                                    now = ok == true and crew.called.row or nil, speed = math.abs(v.speed),
                                    bent = math.abs(math.sin(v.yaw - v.trailerYaw)),
                                    inTheWay = crew.ends and crew.ends:isInside(v) or false }
        end
        return ok, why
    end
    function RowTeam:update(fills, dt)
        local row, lead = self.row, self.lead
        local a, b = update(self, fills, dt)
        local c = self.called
        if lead and not self.lead and not self.over then events[#events + 1] = { what = "empty", crew = self, t = self.time, row = row } end
        if self.row > row and c and c.row <= row then
            local inOrder = false
            for _, w in ipairs(self.order[row] and self.order[row].who or {}) do if w == c.k then inOrder = true end end
            events[#events + 1] = { what = "turns", crew = self, k = c.k, t = self.time, row = row, inOrder = inOrder }
        end
        return a, b
    end
    local ok, r = pcall(run, ...)
    RowTeam.joins, Alone.send, RowTeam.update, RowTeam.countsOn, RowTeam.take = joins, send, update, counts, take
    if not ok then error(r, 0) end
    runs[name] = { r = r, events = events }
    return r, events
end

local function near() return watched("near", F.severalChoppers, 2, 120, 200, "near", 5) end
--- long unloading: again and again a chopper stands without a wagon; one of them where the next one's way would have ended
--- before its place at the pipe (field 13 of tools/sweep_several.lua: both waited for each other for ever)
local function far() return watched("far", F.severalChoppers, 2, 120, 200, "far", 5, { unload = 90, expected = 10 / 0.92 }, 3000) end

--- one chopper alone, the rows from 130 m down to 40 m
local function spiral() return watched("spiral", F.drive, "spiral", 120, 130, "near", nil, 2500) end

local function those(events, what)
    local out = {}
    for _, e in ipairs(events) do if e.what == what then out[#out + 1] = e end end
    return out
end

TestCrewOrAlone = {}

function TestCrewOrAlone:testInAWideBedItIsNotThereBeforeThem()
    F.assertAllInTheWagons(F.drive("bed", 120, 200, "near", { rows = 8, unloaders = 3 }, 1500))
end

function TestCrewOrAlone:testItDoesNotTurnWithAFullWagon()
    -- one unloader only, full within the first metres of the third row
    local r, events = watched("full in the turn", F.drive, "bed", 45, 296, "near", { rows = 4, unloaders = 1 }, 1500)
    F.assertAllInTheWagons(r)
    local rows = {}
    for _, e in ipairs(events) do if e.what == "empty" then rows[#rows + 1] = e.row end end
    lu.assertEquals(rows[1], 2)
end

function TestCrewOrAlone:testItJoinsInARow()
    local n = 0
    for name, run in pairs({ near = near, far = far }) do
        local _, events = run()
        for _, e in ipairs(those(events, "joins")) do
            local what = string.format("%s, unloader %d at %.0f s", name, e.k, e.t)
            lu.assertFalse(e.turning or false, what)
            lu.assertTrue(e.onLane, what)
            lu.assertTrue(e.cut < e.length, what)
            if e.lead then
                n = n + 1
                lu.assertTrue(e.behind > 0, what)
                lu.assertTrue(e.isSecond, what)
                -- the turn after this row is worked out with it (unless the full one leaves by then: with it at the pipe)
                if not e.last then lu.assertTrue(e.together[e.k], what) end
            end
        end
    end
    lu.assertTrue(n >= 2, "only " .. n .. " came up behind one at the pipe")
end

function TestCrewOrAlone:testInShortRowsItIsThereInTime()
    local r, events = spiral()
    F.assertAllInTheWagons(r, "spiral")
    local n = 0
    for _, e in ipairs(those(events, "counts")) do
        n = n + 1
        local what = string.format("unloader %d at %.0f s", e.k, e.t)
        lu.assertNotNil(e.lead, what)
        lu.assertTrue(e.speed < 0.05, what)
        -- it stays there until the one at the pipe has gone by
        local own, lead = r.vehicles[1 + e.k].samples, r.vehicles[1 + e.lead].samples
        local yaw, by = nil, false
        for i, s in ipairs(own) do
            if s.t >= e.t then
                yaw = yaw or s.yaw
                by = by or (lead[i].x - s.x) * math.sin(yaw) + (lead[i].z - s.z) * math.cos(yaw) > 5
                if by then break end
                lu.assertTrue((s.x - e.x) ^ 2 + (s.z - e.z) ^ 2 < 0.5 ^ 2, what .. string.format(": it moves at %.0f s", s.t))
            end
        end
        lu.assertTrue(by, what .. ": they never came by")
    end
    lu.assertTrue(n >= 1, "nobody stood there waiting")
    -- it hardly ever stands without a wagon (right inside, the rows shorter than 70 m, there is no room to wait)
    local none = 0
    for _, e in ipairs(those(events, "empty")) do
        for _, f in ipairs(events) do if f.what == "joins" and f.t >= e.t then none = none + f.t - e.t; break end end
    end
    lu.assertTrue(none < 15, string.format("nobody at the pipe for %.0f s", none))
end

function TestCrewOrAlone:testItSetsOffBeforeTheChopperStands()
    for name, q in pairs({ ["bed near"] = { 45, 260, "near", {} }, ["bed far"] = { 45, 260, "far", {} },
                           ["long unloading"] = { 90, 300, "near", { unload = 120 } } }) do
        local r, events = watched(name, F.drive, "bed", q[1], q[2], q[3], q[4], 4000)
        F.assertAllInTheWagons(r, name)
        for _, e in ipairs(those(events, "empty")) do
            for n = 2, #r.vehicles do
                local idle, stands = 0, false
                for _, s in ipairs(r.vehicles[n].samples) do
                    if s.t <= e.t then
                        stands = s.pipe.job == "yard" and s.pipe.fill == 0
                        idle = stands and (idle == 0 and s.t or idle) or 0
                    end
                end
                -- (at the very start they stand there too: not counted, two of them set off with the chopper)
                lu.assertFalse(stands and e.t - idle > 30, string.format("%s: at %.0f s the chopper has no wagon, %s stands empty in the yard since %.0f s",
                        name, e.t, r.vehicles[n].name, idle))
            end
        end
    end
end

function TestCrewOrAlone:testNobodyFollowsRoundTheCorner()
    local n = 0
    for name, run in pairs({ near = near, far = far }) do
        local _, events = run()
        for _, e in ipairs(those(events, "turns")) do
            n = n + 1
            local what = string.format("%s, unloader %d at %.0f s", name, e.k, e.t)
            lu.assertFalse(e.inOrder, what)
            -- what it does next: it looks for another place, or is sent home; it does not join in the row that is over
            for _, f in ipairs(events) do
                if f.k == e.k and f.t > e.t then
                    lu.assertFalse(f.what == "joins" and f.crew == e.crew and f.row <= e.row, what)
                    break
                end
            end
        end
    end
    lu.assertTrue(n >= 1, "nobody was too late")
end

function TestCrewOrAlone:testItLooksForAnotherPlace()
    local n = 0
    for name, run in pairs({ near = near, far = far }) do
        local r, events = run()
        for _, e in ipairs(those(events, "looks")) do
            n = n + 1
            local what = string.format("%s, unloader %d at %.0f s", name, e.k, e.t)
            lu.assertTrue(e.speed < 0.05, what)
            lu.assertTrue(e.bent < math.sin(math.rad(7)), what)
            lu.assertFalse(e.inTheWay, what)
            if e.found then lu.assertTrue(e.now >= e.row, what) end
        end
        -- none of them stays there
        F.assertAllInTheWagons(r, name)
    end
    lu.assertTrue(n >= 1, "nobody had to look for another place")
    -- (its way had ended just behind the bend onto the lane: it stood there at an angle for ever)
    F.assertAllInTheWagons((watched("in a bend", F.drive, "spiral", 120, 130, "near", { unload = 200 }, 2500)), "in a bend")
    F.assertAllInTheWagons((watched("bed left", F.drive, "bed", 45, 260, "left", nil, 2500)), "bed left")
end

function TestCrewOrAlone:testTheNextOneTakesThePipe()
    local n = 0
    for name, run in pairs({ near = near, far = far }) do
        local r, events = run()
        for _, e in ipairs(those(events, "joins")) do
            if not e.lead then
                n = n + 1
                local what = string.format("%s, unloader %d at %.0f s", name, e.k, e.t)
                lu.assertTrue(e.chopperStands, what)
                lu.assertTrue(e.isLead, what)
            end
        end
        F.assertAllInTheWagons(r, name)
    end
    lu.assertTrue(n >= 2, "only " .. n .. " came to a chopper without a wagon")
end
