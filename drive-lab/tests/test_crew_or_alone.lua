--[[
Lesson 5: an unloader belongs to a crew, or it is on its way alone (features/crew_or_alone.feature): team.Alone. Whole
fields in the lab, and what the crews decide meanwhile (who joins, who looks for another place) noted down as it happens.
]]
local lu = require("luaunit")
local F = dofile(LAB .. "/tests/fixture_field.lua")
local Alone, RowTeam = require("team.Alone"), require("team.RowTeam")

local runs = {}
--- a run of F.severalChoppers, and its events: { what = "joins" / "looks" (for another place, from where it stands on the
--- field) / "turns" (its crew is in the turn after row `row`, `late`: still on its way to join it in there) }
local function watched(name, ...)
    if runs[name] then return runs[name].r, runs[name].events end
    local events = {}
    local joins, send, update = RowTeam.joins, Alone.send, RowTeam.update
    function RowTeam:joins(k, i, cut)
        local lead, row = self.lead, self.rows.rows[i]
        local e = { what = "joins", crew = self, k = k, row = i, t = self.time, lead = lead, turning = self.turning,
                    cut = cut, length = row.length, along = self:alongRow(k, i), onLane = self:onLane(k, row),
                    chopperStands = math.abs(self.chopper.speed) < 0.1 }
        if lead then e.behind = self:alongRow(lead, i) - e.along end
        joins(self, k, i, cut)
        -- (the turn after this row: who goes round in it together)
        e.together, e.last = {}, self.rows.rows[i + 1] == nil
        for _, w in ipairs(row.after or {}) do e.together[w] = true end
        e.isLead, e.isSecond = self.lead == k, self.second == k
        events[#events + 1] = e
    end
    function Alone.send(crew, k, i, cut)
        local stands, c, v = crew.rows.units[k].stands, crew.called, crew.rigs[k]
        local ok, why = send(crew, k, i, cut)
        if stands and c then
            events[#events + 1] = { what = "looks", crew = crew, k = k, t = crew.time, row = i, was = c.row, found = ok == true,
                                    now = ok == true and crew.called.row or nil, speed = math.abs(v.speed),
                                    bent = math.abs(math.sin(v.yaw - v.trailerYaw)),
                                    inTheWay = crew.ends and crew.ends:isInside(v) or false }
        end
        return ok, why
    end
    function RowTeam:update(fills, dt)
        local row = self.row
        local a, b = update(self, fills, dt)
        local c = self.called
        if self.row > row and c and c.row <= row then
            local inOrder = false
            for _, w in ipairs(self.order[row] and self.order[row].who or {}) do if w == c.k then inOrder = true end end
            events[#events + 1] = { what = "turns", crew = self, k = c.k, t = self.time, row = row, inOrder = inOrder }
        end
        return a, b
    end
    local ok, r = pcall(F.severalChoppers, ...)
    RowTeam.joins, Alone.send, RowTeam.update = joins, send, update
    if not ok then error(r, 0) end
    runs[name] = { r = r, events = events }
    return r, events
end

local function near() return watched("near", 2, 120, 200, "near", 5) end
--- long unloading: again and again a chopper stands without a wagon; one of them where the next one's way would have ended
--- before its place at the pipe (field 13 of tools/sweep_several.lua: both waited for each other for ever)
local function far() return watched("far", 2, 120, 200, "far", 5, { unload = 90, expected = 10 / 0.92 }, 3000) end

local function those(events, what)
    local out = {}
    for _, e in ipairs(events) do if e.what == what then out[#out + 1] = e end end
    return out
end

TestCrewOrAlone = {}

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
