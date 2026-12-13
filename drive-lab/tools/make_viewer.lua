--[[
drive-lab - make_viewer
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

One HTML file with the page and the finished runs of some challenges, to watch without the local server (the user
opens it as it is). The page's requests are answered from the file; only these challenges can be played.

  cd drive-lab && luajit tools/make_viewer.lua <out.html> <prefix of the challenges' names> [more prefixes]
]]
local script = (arg and arg[0] or "tools/make_viewer.lua"):gsub("\\", "/")
local LAB = (script:match("^(.*)/[^/]*$") or "."):gsub("/?tools$", "")
if LAB == "" then LAB = "." end
package.path = LAB .. "/lua/?.lua;" .. package.path
local Json = require("Json")
local Lab = require("Lab")

local function read(path)
    local f = assert(io.open(path, "rb"))
    local s = f:read("*a")
    f:close()
    return s
end

local out, prefix = assert(arg[1], "the file to write"), assert(arg[2], "the challenges' prefix, e.g. l5-")
local names = {}
for i = 2, #arg do
    prefix = arg[i]
    local cmd = package.config:sub(1, 1) == "\\" and ('dir /b "' .. LAB:gsub("/", "\\") .. '\\challenges\\' .. prefix .. '*.json" 2>nul')
            or ('ls "' .. LAB .. '/challenges"')
    local pipe = io.popen(cmd)
    for line in pipe:lines() do
        local name = line:match("^([%w_%-]+)%.json%s*$")
        if name and name:sub(1, #prefix) == prefix then names[#names + 1] = name end
    end
    pipe:close()
end
table.sort(names)
assert(#names > 0, "no challenges " .. prefix)

local challenges, runs = {}, {}
for _, name in ipairs(names) do
    local c = Json.decode(read(LAB .. "/challenges/" .. name .. ".json"))
    local r = Lab.runMany(c, { compact = true })
    for _, v in ipairs(r.vehicles) do
        for _, sec in ipairs(v.course.sections) do
            local pts = {}
            for i, p in ipairs(sec.points) do pts[i] = { x = p.x, z = p.z } end
            sec.points = pts
        end
    end
    challenges[name], runs[name] = c, r
end
local shim = "<script>\n(() => {\nconst names = " .. Json.encode(names) .. ", challenges = " .. Json.encode(challenges)
        .. ", runs = " .. Json.encode(runs) .. ";\n" .. [[
let now = names[0];
const json = v => ({ ok: true, json: async () => JSON.parse(JSON.stringify(v)), text: async () => JSON.stringify(v) });
window.fetch = async url => {
  const m = String(url).match(/^\/challenges\/(.+)$/);
  if (m) { now = decodeURIComponent(m[1]); return json(challenges[now]); }
  if (url === '/challenges') return json(names);
  if (url === '/run') return json(runs[now]);
  return json([]);
};
window.addEventListener('load', () => setTimeout(() => openScenario(names[0]), 300));
})();
</script>
]]
shim = shim:gsub("</(%a)", "<\\/%1"):gsub("<\\/script>\n$", "</script>\n")
local html = read(LAB .. "/web/index.html")
local i = assert(html:find("<script", 1, true))
local f = assert(io.open(out, "wb"))
f:write(html:sub(1, i - 1), shim, html:sub(i))
f:close()
print("wrote " .. out .. " (" .. #names .. " challenges)")
