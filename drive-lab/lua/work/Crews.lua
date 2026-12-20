--[[
drive-lab - work.Crews (the mod side: the decisions)
Copyright (C) 2026 Lotse contributors
License: GNU General Public License v3.0 or later, see LICENSE.

The table of calls the order window has for whoever drives (order.Desk, CREWS; features/crew_in_game.feature): Lotse.crews in
the mod. An order of order.Order (with field, crop, fill, silo as order.Places has them) becomes a work.FieldWork: one chopper,
as many unloaders as are put in; an order to mow a work.Mowing: one mower. Not team.Crews, which is several crews on one field.

Crews.new(game) -> crews        game: what only the game part can do (game/FS25_Lotse/scripts; a test's simulated world)
   game.rig(id, order) -> rig as work.FieldWork takes it ({ id, name, vehicle, make, state, reads, speed }), or nil, why
   game.hire(rig) -> true, or false, why   optional: a helper of the game takes it over (at the start, let go on, put in)
   game.pauses(rig)                optional: its helper goes, the player may drive it (it stays in the order)
   game.field(order, chopper or mower rig) -> map (what work.FieldShape.of takes), or nil, why
   game.network() -> AutoDrive's graph (network.ADNetwork), or nil, why
   game.seenFrom(order, at)        from now on the order's rigs are read in the field's frame
   game.letGo(id)                  optional: the rig is free again (its helper goes)
   game.read(rig, dt), game.apply(rig, dt)   optional: each frame before and after the crews decide (else whoever runs them does)
   game.others(order) -> boxes        optional: each frame, the other vehicles near the order's rigs in the field's frame
                                      (work.FieldWork's others: who is on the way, whether a lane of a bunker silo is free)
crews.update(dt)                 each frame, all orders at work
The calls of order.Desk, each a function of its own (crews.start(order) ...):
   start(order) -> true, or false, why (a key of order.Desk.TEXTS, or words)     also after a savegame is loaded: from where
                                    the rigs stand and what stands on the field then
   stop(order)                      nobody is driven any more, the rigs are let go
   pause(order, id) -> true, or false, why            replace(order, id)            goOn(order, id, how) -> true, or false, why
   add(order, id) -> true, or false, why              a rig put into a running order (the user, 2026-12-15)
   stateOf(order, id) -> "toField", "waits", "works", "toSilo", "unloads", "comesBack", or nil (paused, done, not at work)
   reaches(field, silo) -> false, why: no way known there; nil: not known yet; true: a crew has found its way there
   isDone(order) -> is the field done
   why(order, id) -> words: why the rig, or its crew, stands or cannot do what it is to (its own trouble first; the crew's:
                                    work.FieldWork.why, also why it failed); nil: nothing to say
   workOf(order) -> its work.FieldWork (for the tests and the developer's console)
   wayOf(id, q) -> what is shown of the way of the rig with that id, on the map (work.Way.ahead's pieces; q: metres, step), or
                                    nil: it is in no order at work or not driven now (features/way_shown.feature)
]]
local FieldWork = require("work.FieldWork")
local Mowing = require("work.Mowing")
local Silos = require("work.Silos")

local Crews = {}

--- what work.FieldWork:does says, as order.Desk.STATES has it
local STATE = {
    prepares = "waits", waits = "waits", waiting = "waits", yard = "waits", rejoins = "waits", away = "waits", spare = "waits", parked = "waits",
    toItsPlace = "toField",
    harvests = "works", turns = "works", pipe = "works", behind = "works", toEdge = "works", mows = "works", folds = "works",
    leaving = "toSilo", toSilo = "toSilo", unloads = "unloads",
    road = "comesBack", coming = "comesBack", back = "comesBack",
}

function Crews.new(game)
    local crews, running, found = {}, {}, {}

    local function letGo(entry)
        if entry.free then return end
        entry.free = true
        if game.letGo then for _, r in ipairs(entry.work.rigs) do game.letGo(r.id) end end
    end

    --- an order to mow (features/mowing.feature): one mower, work.Mowing; several of them and the rakes are not driven yet
    local function startMowing(order)
        local mowerId
        for _, rig in ipairs(order.rigs) do
            if order:roleOf(rig.id) == "mow" then
                if mowerId then return false, "only one mower is driven so far" end
                mowerId = rig.id
            end
        end
        if not mowerId then return false, "rakes are not driven yet" end
        local mower, why = game.rig(mowerId, order)
        if not mower then return false, string.format("%s: %s", tostring(mowerId), tostring(why)) end
        local map
        map, why = game.field(order, mower)
        if not map then return false, why end
        local work = Mowing.new({ map = map, mower = mower, seenFrom = function(at) game.seenFrom(order, at) end })
        local entry = { work = work, order = order }
        if game.hire then
            local ok, because = game.hire(mower)
            if not ok then
                work:stop()
                letGo(entry)
                return false, string.format("%s: %s", tostring(mower.name or mower.id), tostring(because))
            end
        end
        running[order] = entry
        return true
    end

    function crews.start(order)
        if running[order] and not running[order].free then return true end
        if order.work == "mow" then return startMowing(order) end
        local chopperId, unloaderIds = nil, {}
        for _, rig in ipairs(order.rigs) do
            local role = order:roleOf(rig.id)
            if role == "harvest" then
                if rig.kind ~= "chopper" then return false, "only forage harvesters are driven so far" end
                chopperId = chopperId or rig.id
            elseif role == "haul" then
                unloaderIds[#unloaderIds + 1] = rig.id
            end
        end
        if not chopperId then return false, "noHarvesterChop" end
        if #unloaderIds == 0 then return false, "noUnloader" end
        local network, silo, why
        if order.silo then
            silo, why = Silos.place(nil, order.silo)
            if not silo and why ~= "no AutoDrive network" then return false, why end
            network, why = game.network()
            if not network then return false, why or "no AutoDrive network" end
            silo, why = Silos.place(network, order.silo)
            if not silo then return false, why end
        end
        local function rigOf(id)
            local r, because = game.rig(id, order)
            if not r then return nil, string.format("%s: %s", tostring(id), tostring(because)) end
            return r
        end
        local chopper, unloaders = nil, {}
        chopper, why = rigOf(chopperId)
        if not chopper then return false, why end
        for k, id in ipairs(unloaderIds) do
            unloaders[k], why = rigOf(id)
            if not unloaders[k] then return false, why end
        end
        local map
        map, why = game.field(order, chopper)
        if not map then return false, why end
        local work = FieldWork.new({ map = map, chopper = chopper, unloaders = unloaders, network = network, silo = silo and silo.node,
                                     bunker = silo and silo.bunker,
                                     seenFrom = function(at) game.seenFrom(order, at) end })
        local entry = { work = work, order = order, silo = order.silo }
        if game.hire then
            for _, r in ipairs(work.rigs) do
                local ok, because = game.hire(r)
                if not ok then
                    work:stop()
                    letGo(entry)
                    return false, string.format("%s: %s", tostring(r.name or r.id), tostring(because))
                end
            end
        end
        running[order] = entry
        return true
    end

    function crews.update(dt)
        for _, entry in pairs(running) do
            if not entry.free then
                local work = entry.work
                if game.read then for _, r in ipairs(work.rigs) do game.read(r, dt) end end
                if game.others then work.others = game.others(entry.order) end
                work:update(dt)
                if game.apply then for _, r in ipairs(work.rigs) do game.apply(r, dt) end end
                if work.trips and not work.trips.why and entry.silo then found[entry.silo.id] = true end
                if work.phase == "done" then
                    -- (a field with corners missing: on to its next part)
                    local after = work.nextPart and work:nextPart()
                    if after then entry.work = after else letGo(entry) end
                end
            end
        end
    end

    function crews.stop(order)
        local entry = running[order]
        if not entry then return end
        entry.work:stop()
        letGo(entry)
        running[order] = nil
    end

    local function workOf(order)
        local entry = running[order]
        return entry and not entry.free and entry.work or nil
    end
    crews.workOf = function(order) return running[order] and running[order].work end

    function crews.pause(order, id)
        local work = workOf(order)
        if not work then return false, "notRunning" end
        local ok, why = work:pause(id)
        if ok and game.pauses then game.pauses(work:rig(id)) end
        return ok, why
    end

    function crews.replace(order, id)
        local work = workOf(order)
        if not work then return false, "notRunning" end
        return work:replace(id)
    end

    function crews.goOn(order, id, how)
        local work = workOf(order)
        if not work then return false, "notRunning" end
        local ok, why = work:goOn(id, how)
        if ok and game.hire then ok, why = game.hire(work:rig(id)) end
        return ok, why
    end

    function crews.add(order, id)
        local work = workOf(order)
        if not work then return false, "notRunning" end
        if order:roleOf(id) ~= "haul" then return false, "only unloaders can join a crew at work so far" end
        if work:rig(id) then return true end
        local rig, why = game.rig(id, order)
        if not rig then return false, string.format("%s: %s", tostring(id), tostring(why)) end
        local ok
        ok, why = work:add(rig)
        if ok and game.hire then ok, why = game.hire(rig) end
        return ok, why
    end

    function crews.stateOf(order, id)
        local work = workOf(order)
        if not work then return nil end
        local does = work:does(id)
        return does and STATE[does] or nil
    end

    function crews.reaches(_, silo)
        local _, why = Silos.place(nil, silo)
        if why ~= "no AutoDrive network" then return false, why end
        local network, because = game.network()
        if not network then return false, because or "no AutoDrive network" end
        local at
        at, why = Silos.place(network, silo)
        if not at then return false, why end
        if found[silo.id] then return true end
        return nil
    end

    function crews.why(order, id)
        local work = workOf(order)
        if not work then return nil end
        local rig = work:rig(id)
        return rig and rig.trouble or work.why
    end

    function crews.wayOf(id, q)
        for _, entry in pairs(running) do
            if not entry.free and entry.work:rig(id) then return entry.work:wayOf(id, q) end
        end
        return nil
    end

    function crews.isDone(order)
        local entry = running[order]
        return entry ~= nil and entry.work.phase == "done"
    end

    return crews
end

return Crews
