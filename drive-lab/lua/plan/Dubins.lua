--[[
* Copyright (c) 2008-2018, Andrew Walker
*
* Permission is hereby granted, free of charge, to any person obtaining a copy
* of this software and associated documentation files (the "Software"), to deal
* in the Software without restriction, including without limitation the rights
* to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
* copies of the Software, and to permit persons to whom the Software is
* furnished to do so, subject to the following conditions:
*
* The above copyright notice and this permission notice shall be included in
* all copies or substantial portions of the Software.
*
* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
* AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
* OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
* THE SOFTWARE.
*/

This is the lua port of the original C implementation by Peter Vaiko for Courseplay:

@Misc{DubinsCurves,
  author = {Andrew Walker},
  title  = {Dubins-Curves: an open implementation of shortest paths for the forward only car},
  year   = {2008--},
  url    = "https://github.com/AndrewWalker/Dubins-Curves"
}

Modified for FS25_Lotse and taken into drive-lab (2026, fs25-ai-perf contributors, GPL-3.0-or-later with the
rest of the mod; the notice above stays): taken from Courseplay scripts/pathfinder/Dubins.lua.
  * no Courseplay classes (CpObject, State3D, AnalyticSolver), everything lives in the global table Dubins
  * Dubins.sampleMany always ends exactly at the goal and keeps samples at most stepSize apart
  * samples carry the curvature of their segment (+1/rho left, -1/rho right, 0 straight)
  * Dubins.shortest: the shortest path as numbers, nothing made (a search asks for thousands; plan.Planner)
The path word functions are unchanged. Tests: tests/test_drive_dubins.lua.
Frame: x, y, heading t counter-clockwise from +x, "L" = turning left.
]]

local Dubins = {}

local sin, cos, acos, atan2, abs, sqrt, floor = math.sin, math.cos, math.acos, math.atan2, math.abs, math.sqrt, math.floor

local twoPi = 2 * math.pi

local function mod2pi(theta)
    return theta - twoPi * floor(theta / twoPi)
end

local function intermediateResults(q0, q1, rho, ir)
    ir = ir or {}
    if rho <= 0.0 then
        return
    end
    local dx = q1.x - q0.x
    local dy = q1.y - q0.y
    local D = sqrt(dx * dx + dy * dy)
    local d = D / rho
    local theta = 0

    -- test required to prevent domain errors if dx=0 and dy=0
    if d > 0 then
        theta = mod2pi(atan2(dy, dx))
    end
    local alpha = mod2pi(q0.t - theta)
    local beta = mod2pi(q1.t - theta)

    ir.alpha = alpha
    ir.beta = beta
    ir.d = d
    ir.sa = sin(alpha)
    ir.sb = sin(beta)
    ir.ca = cos(alpha)
    ir.cb = cos(beta)
    ir.c_ab = cos(alpha - beta)
    ir.two_c_ab = 2 * ir.c_ab
    ir.d_sq = d * d
    return ir
end

local function dubins_LSL(ir)
    local tmp0 = ir.d + ir.sa - ir.sb
    local p_sq = 2 + ir.d_sq - (ir.two_c_ab) + (2 * ir.d * (ir.sa - ir.sb))
    if p_sq >= 0 then
        local tmp1 = atan2((ir.cb - ir.ca), tmp0)
        return mod2pi(tmp1 - ir.alpha), sqrt(p_sq), mod2pi(ir.beta - tmp1), "LSL"
    end
end

local function dubins_RSR(ir)
    local tmp0 = ir.d - ir.sa + ir.sb
    local p_sq = 2 + ir.d_sq - (ir.two_c_ab) + (2 * ir.d * (ir.sb - ir.sa))
    if p_sq >= 0 then
        local tmp1 = atan2((ir.ca - ir.cb), tmp0)
        return mod2pi(ir.alpha - tmp1), sqrt(p_sq), mod2pi(tmp1 - ir.beta), "RSR"
    end
end

local function dubins_LSR(ir)
    local p_sq = -2 + (ir.d_sq) + (ir.two_c_ab) + (2 * ir.d * (ir.sa + ir.sb))
    if p_sq >= 0 then
        local p = sqrt(p_sq)
        local tmp0 = atan2((-ir.ca - ir.cb), (ir.d + ir.sa + ir.sb)) - atan2(-2.0, p)
        return mod2pi(tmp0 - ir.alpha), p, mod2pi(tmp0 - mod2pi(ir.beta)), "LSR"
    end
end

local function dubins_RSL(ir)
    local p_sq = -2 + ir.d_sq + (ir.two_c_ab) - (2 * ir.d * (ir.sa + ir.sb))
    if p_sq >= 0 then
        local p = sqrt(p_sq)
        local tmp0 = atan2((ir.ca + ir.cb), (ir.d - ir.sa - ir.sb)) - atan2(2.0, p)
        return mod2pi(ir.alpha - tmp0), p, mod2pi(ir.beta - tmp0), "RSL"
    end
end

local function dubins_RLR(ir)
    local tmp0 = (6. - ir.d_sq + ir.two_c_ab + 2 * ir.d * (ir.sa - ir.sb)) / 8.
    local phi = atan2(ir.ca - ir.cb, ir.d - ir.sa + ir.sb)
    if abs(tmp0) <= 1 then
        local p = mod2pi(twoPi - acos(tmp0))
        local t = mod2pi(ir.alpha - phi + mod2pi(p / 2.))
        return t, p, mod2pi(ir.alpha - ir.beta - t + mod2pi(p)), "RLR"
    end
end

local function dubins_LRL(ir)
    local tmp0 = (6. - ir.d_sq + ir.two_c_ab + 2 * ir.d * (ir.sb - ir.sa)) / 8.
    local phi = atan2(ir.ca - ir.cb, ir.d + ir.sa - ir.sb)
    if abs(tmp0) <= 1 then
        local p = mod2pi(twoPi - acos(tmp0))
        local t = mod2pi(-ir.alpha - phi + p / 2.)
        return t, p, mod2pi(mod2pi(ir.beta) - ir.alpha - t + mod2pi(p)), "LRL"
    end
end

Dubins.PathTypeFunctions = { dubins_LSL, dubins_LSR, dubins_RSL, dubins_RSR, dubins_RLR, dubins_LRL }

-- Dubins words (path types, Left/Straight/Right)
Dubins.PathType = { LSL = 1, LSR = 2, RSL = 3, RSR = 4, RLR = 5, LRL = 6 }

--- shortest Dubins path from q0 to q1
---@param q0 table start {x, y, t}
---@param q1 table goal {x, y, t}
---@param rho number turning radius
---@param enabledPathTypes number[]|nil Dubins.PathType values to restrict the solution to
---@return table|nil path {qi, rho, param[1..3], type, type1..3}
function Dubins.solve(q0, q1, rho, enabledPathTypes)
    local ir = intermediateResults(q0, q1, rho)
    if not ir then
        return nil
    end
    local functions = Dubins.PathTypeFunctions
    if enabledPathTypes then
        functions = {}
        for _, pathType in ipairs(enabledPathTypes) do
            table.insert(functions, Dubins.PathTypeFunctions[pathType])
        end
    end
    local best, bestCost
    for _, f in ipairs(functions) do
        local p1, p2, p3, word = f(ir)
        if p1 then
            local cost = p1 + p2 + p3
            if bestCost == nil or cost < bestCost then
                bestCost = cost
                best = { qi = { x = q0.x, y = q0.y, t = q0.t }, rho = rho, param = { p1, p2, p3 }, type = word,
                         type1 = word:sub(1, 1), type2 = word:sub(2, 2), type3 = word:sub(3, 3) }
            end
        end
    end
    return best
end

local shared = {}           -- (Dubins.shortest's own, filled anew by each call)

--- the shortest path from q0 to q1 (as Dubins.solve finds it) -> its segments' parameters p1, p2, p3 (times rho: m; its
--- length: (p1 + p2 + p3) * rho) and its word ("LSL", ...), or nil
function Dubins.shortest(q0, q1, rho)
    local ir = intermediateResults(q0, q1, rho, shared)
    if not ir then return nil end
    local b1, b2, b3, bestWord, bestCost
    local functions = Dubins.PathTypeFunctions
    for i = 1, #functions do
        local p1, p2, p3, word = functions[i](ir)
        if p1 then
            local cost = p1 + p2 + p3
            if bestCost == nil or cost < bestCost then
                b1, b2, b3, bestWord, bestCost = p1, p2, p3, word, cost
            end
        end
    end
    return b1, b2, b3, bestWord
end

function Dubins.length(path)
    return (path.param[1] + path.param[2] + path.param[3]) * path.rho
end

--- normalised configuration after moving t along one segment of the given type, starting at qi
local function segment(t, qi, segmentType)
    local st = sin(qi.t)
    local ct = cos(qi.t)
    local qt = {}
    if segmentType == "L" then
        qt.x = sin(qi.t + t) - st
        qt.y = -cos(qi.t + t) + ct
        qt.t = t
    elseif segmentType == "R" then
        qt.x = -sin(qi.t - t) + st
        qt.y = cos(qi.t - t) - ct
        qt.t = -t
    else
        qt.x = ct * t
        qt.y = st * t
        qt.t = 0.0
    end
    qt.x = qt.x + qi.x
    qt.y = qt.y + qi.y
    qt.t = qt.t + qi.t
    return qt
end

local CURVATURE_SIGN = { L = 1, R = -1, S = 0 }

--- configuration at distance t (m) along the path, nil outside [0, length]
---@return table|nil {x, y, t, curvature}
function Dubins.sample(path, t)
    if t < 0 or t > Dubins.length(path) then
        return nil
    end
    local tprime = t / path.rho
    local p1, p2 = path.param[1], path.param[2]
    local qi = { x = 0, y = 0, t = path.qi.t }
    local q1 = segment(p1, qi, path.type1)
    local q2 = segment(p2, q1, path.type2)
    local q, segmentType
    if tprime < p1 then
        q, segmentType = segment(tprime, qi, path.type1), path.type1
    elseif tprime < (p1 + p2) then
        q, segmentType = segment(tprime - p1, q1, path.type2), path.type2
    else
        q, segmentType = segment(tprime - p1 - p2, q2, path.type3), path.type3
    end
    -- scale the target configuration, translate back to the original starting point
    return { x = q.x * path.rho + path.qi.x, y = q.y * path.rho + path.qi.y, t = mod2pi(q.t),
             curvature = CURVATURE_SIGN[segmentType] / path.rho }
end

--- samples from start to goal (both included), at most stepSize apart
function Dubins.sampleMany(path, stepSize)
    local length = Dubins.length(path)
    local n = math.max(1, math.ceil(length / stepSize - 1e-9))
    local result = {}
    for i = 0, n do
        table.insert(result, Dubins.sample(path, math.min(length, length * i / n)))
    end
    return result
end
return Dubins
