--[[
The load fixture of tests/test_traffic.lua (TestTrafficLoad: rule A, no touching) and tests/bench_traffic.lua (the
mod's time per frame for it), shared so both always use the same 50 vehicles.
Usage: local loadChallenge = dofile(LAB .. "/tests/fixture_traffic_load.lua")
]]

--- 40 vehicles on a loop road (radius 200 m, every 5th a chopper, speeds 3 to 6 m/s: they catch up), 10 on two
--- straight ways crossing it and each other
local function loadChallenge()
    local R, n = 200, 40
    local vehicles = {}
    for i = 0, n - 1 do
        local a0 = 2 * math.pi * i / n
        local pts = {}
        for k = 0, 400 do
            local a = a0 + k / R                -- 1 m steps, anticlockwise seen from above (facing +z the left is +x)
            table.insert(pts, { x = R * math.cos(a), z = R * math.sin(a) })
        end
        local chopper = i % 5 == 0
        table.insert(vehicles, { name = "loop" .. i, vehicle = chopper and "chopper" or "rig",
                                 tractor = (not chopper and i % 2 == 1) and "fendt1050" or nil,
                                 trailer = (not chopper and i % 2 == 1) and "cargos750" or nil,
                                 sections = { { points = pts } }, speed = 3 + (i * 7) % 4 })
    end
    for i = 0, 4 do
        local d = 260 + 45 * i
        table.insert(vehicles, { name = "east" .. i, vehicle = "rig", sections = { { points = {
            { x = -d, z = 5 }, { x = 400, z = 5 } } } }, speed = 5 })
        table.insert(vehicles, { name = "north" .. i, vehicle = "rig", sections = { { points = {
            { x = 5, z = -d }, { x = 5, z = 400 } } } }, speed = 5 })
    end
    return { vehicles = vehicles, maxTime = 40 }
end

return loadChallenge
