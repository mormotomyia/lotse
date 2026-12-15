--[[
FS25_Lotse - Link
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Where the order and the driving meet: Lotse.crews, one table of calls. What each call has to do is written down where it
is used, in drive-lab/lua/order/Desk.lua ("CREWS"). This is only a stand-in: it starts nothing and says so. The driving
part puts its own table in its place, from a file that modDesc.xml names after this one:

  Lotse.crews = { start = function(order) ... return true end, stop = ..., pause = ..., replace = ..., goOn = ...,
                  add = ..., stateOf = ..., reaches = ..., isDone = ... }

What it needs of the game:
  order.rigs[n].id                 Lotse.Rigs.vehicle(id) gives the vehicle
  order:roleOf(id)                 "harvest", "haul", "transfer", "edge" or nil
  order.field                      { id, x, z, points = { {x, z} ... } }: its border; g_fieldManager:getFieldById(id)
  order.silo.placeable             the game's object; order.fill: the name of the fill type that is hauled
  order:isPaused(id), order:isReplaced(id)
The desk calls order:update itself and tells the crews through replace(order, id).
]]

Lotse.crews = {
    start = function() return false, "notLinked" end,
    stop = function() end,
    pause = function() return false, "notLinked" end,
    replace = function() end,
    goOn = function() end,
    add = function() return false, "notLinked" end,
    stateOf = function() return nil end,
    reaches = function() return nil end,
    isDone = function() return false end,
}
