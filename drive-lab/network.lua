-- drive-lab command line: luajit drive-lab/network.lua [AutoDrive_config.xml]   (or the XML on stdin)
-- Prints an AutoDrive road network (network.ADNetwork) as JSON for the web page:
-- { mapName, nodes = [ {id, x, z, flags} ], edges = [ {a, b, kind} ] (a dual pair once, kind "dual"),
--   markers = [ {id, name, group, x, z} ], junctions = [ {node, kind = "split"|"merge", x, z} ],
--   stopLines = [ {node, branch, x, z, dist} ], bounds = {minX, maxX, minZ, maxZ}, seconds }
-- on an error { "error": "..." }.
local script = (arg and arg[0] or "drive-lab/network.lua"):gsub("\\", "/")
local labDir = script:match("^(.*)/[^/]*$") or "."
package.path = labDir .. "/lua/?.lua;" .. package.path

local Json = require("Json")
local AD = require("network.ADNetwork")

local function readInput()
    if arg[1] then
        local f = assert(io.open(arg[1], "rb"))
        local s = f:read("*a")
        f:close()
        return s
    end
    return io.read("*a")
end

--- a number to 2 decimals (cm), as Json writes it
local function r2(v)
    local r = math.floor(v * 100 + 0.5) / 100
    return r == 0 and 0 or r
end

local function toPage(g)
    local nodes = {}
    local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
    for i, n in ipairs(g.nodes) do
        nodes[i] = { id = n.id, x = r2(n.x), z = r2(n.z), flags = n.flags }
        minX, maxX = math.min(minX, n.x), math.max(maxX, n.x)
        minZ, maxZ = math.min(minZ, n.z), math.max(maxZ, n.z)
    end
    local edges = {}
    for _, e in ipairs(AD.edges(g)) do
        -- a dual pair once: from the smaller id, or from whichever side has it when the other lacks the out
        if e.kind ~= "dual" or e.a < e.b or AD.edgeKind(g, e.b, e.a) == nil then
            edges[#edges + 1] = { a = e.a, b = e.b, kind = e.kind }
        end
    end
    local markers = {}
    for i, m in ipairs(g.markers) do
        local n = g.byId[m.id]
        markers[i] = { id = m.id, name = m.name, group = m.group, x = n and r2(n.x) or 0, z = n and r2(n.z) or 0 }
    end
    local junctions = {}
    for i, j in ipairs(g.junctions) do
        junctions[i] = { node = j.node, kind = j.kind, x = r2(j.x), z = r2(j.z) }
    end
    local stopLines = {}
    for i, s in ipairs(g.stopLines) do
        stopLines[i] = { node = s.node, branch = s.branch, x = r2(s.x), z = r2(s.z), dist = r2(s.dist) }
    end
    if #g.nodes == 0 then minX, maxX, minZ, maxZ = 0, 0, 0, 0 end
    return { mapName = g.mapName or "", nodes = nodes, edges = edges, markers = markers, junctions = junctions,
             stopLines = stopLines, bounds = { minX = r2(minX), maxX = r2(maxX), minZ = r2(minZ), maxZ = r2(maxZ) } }
end

local ok, result = pcall(function()
    local t0 = os.clock()
    local r = toPage(AD.load(readInput()))
    r.seconds = os.clock() - t0
    return r
end)
io.write(Json.encode(ok and result or { error = tostring(result) }))
