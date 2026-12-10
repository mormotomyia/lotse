-- drive-lab command line: luajit drive-lab/edit.lua <AutoDrive_config.xml> <request.json> [<out.xml>]
-- The network editor (network.ADEdit): the network of the XML (only read) with the request's operations replayed on
-- it. request: { ops = [ {op = "road" | "move" | ...} ], check = true (the network check of the result), info = true
-- (the base network's typical lane spacing) }.
--   without out.xml: JSON { mapName, nodes = [ {id, x, z, flags} ], edges = [ {a, b, kind} ] (a dual pair once),
--     markers = [ {id, name, group, x, z} ], junctions = [ {node, kind, x, z} ], bounds, results = [ per operation:
--     {created, warnings = [ {kind, text, x, z, value} ], error} ], check = { findings, summary } (if asked),
--     spacing (if asked), nextId, seconds }
--   with out.xml: the edited network written there (the original file with the edited waypoints and markers, ids
--     renumbered densely as AutoDrive needs them); JSON { saved = true, nodes, markers, results }
-- on an error { "error": "..." }.
local script = (arg and arg[0] or "drive-lab/edit.lua"):gsub("\\", "/")
local labDir = script:match("^(.*)/[^/]*$") or "."
package.path = labDir .. "/lua/?.lua;" .. package.path

local Json = require("Json")
local AD = require("network.ADNetwork")
local ADCheck = require("network.ADCheck")
local ADEdit = require("network.ADEdit")

local function readFile(path)
    local f = assert(io.open(path, "rb"))
    local s = f:read("*a")
    f:close()
    return s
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
    for i, j in ipairs(AD.junctions(g)) do
        junctions[i] = { node = j.node, kind = j.kind, x = r2(j.x), z = r2(j.z) }
    end
    if #g.nodes == 0 then minX, maxX, minZ, maxZ = 0, 0, 0, 0 end
    return { mapName = g.mapName or "", nodes = nodes, edges = edges, markers = markers, junctions = junctions,
             bounds = { minX = r2(minX), maxX = r2(maxX), minZ = r2(minZ), maxZ = r2(maxZ) } }
end

local ok, result = pcall(function()
    local t0 = os.clock()
    local xml = readFile(arg[1])
    local req = Json.decode(readFile(arg[2]))
    local base = AD.parse(xml)
    local g = ADEdit.copy(base)
    local results = ADEdit.replay(g, req.ops or {})
    if arg[3] then
        local out = ADEdit.saveInto(xml, g)
        local f = assert(io.open(arg[3], "wb"))
        f:write(out)
        f:close()
        return { saved = true, nodes = #g.nodes, markers = #g.markers, results = results }
    end
    local page = toPage(g)
    page.results = results
    page.nextId = g.nextId
    if req.info then page.spacing = ADEdit.typicalSpacing(base) end
    if req.check then
        local r = ADCheck.check(g, { xml = xml })
        page.check = { findings = r.findings, summary = r.summary }
    end
    page.seconds = os.clock() - t0
    return page
end)
io.write(Json.encode(ok and result or { error = tostring(result) }))
