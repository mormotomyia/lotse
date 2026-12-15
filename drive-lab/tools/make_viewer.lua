--[[
drive-lab - make_viewer
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

One HTML file with the page and the finished runs of some challenges, to watch without the local server (the user
opens it as it is). The page's requests are answered from the file; only these challenges can be played.
A run longer than LONG s keeps a sample every STEP s (the page works out what lies between two), and all samples are
packed (a list per value instead of one per sample, what stays the same counted): 4 choppers with 16 unloaders for 50
minutes are 57 MB as they come.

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

local LONG, STEP = 1200, 1

--- every STEP s of them, and the last one
local function thin(samples)
    local out, due = {}, samples[1] and samples[1].t
    for i, s in ipairs(samples) do
        if s.t >= due - 1e-6 or i == #samples then
            out[#out + 1] = s
            due = due + STEP
        end
    end
    return out
end

--- samples -> { n, lists = { [key] = values } } (a pipe's: "pipe.<key>"); "" where a sample has none; a list with long
--- stretches of the same value: { runs = { value, how many, value, how many, ... } }
local function pack(samples)
    local n, lists = #samples, {}
    local function put(key, i, v)
        local l = lists[key]
        if not l then
            l = {}
            for k = 1, n do l[k] = "" end
            lists[key] = l
        end
        l[i] = v
    end
    for i, s in ipairs(samples) do
        for k, v in pairs(s) do
            if k == "pipe" then
                for pk, pv in pairs(v) do put("pipe." .. pk, i, pv) end
            else
                put(k, i, v)
            end
        end
    end
    for key, l in pairs(lists) do
        local runs = {}
        for i = 1, n do
            if i > 1 and l[i] == l[i - 1] then
                runs[#runs] = runs[#runs] + 1
            else
                runs[#runs + 1], runs[#runs + 2] = l[i], 1
            end
        end
        if #runs < n then lists[key] = { runs = runs } end
    end
    return { n = n, lists = lists }
end

local challenges, runs = {}, {}
for _, name in ipairs(names) do
    local c = Json.decode(read(LAB .. "/challenges/" .. name .. ".json"))
    local r = Lab.runMany(c, { compact = true })
    if r.bunker then
        -- (a bunker silo's walls drawn as the challenge's obstacles: the page draws those; the drops are left out, too many)
        local list = {}
        for _, p in ipairs(c.obstacles or {}) do list[#list + 1] = p end
        for _, w in ipairs(r.bunker.walls) do list[#list + 1] = w end
        c.obstacles = list
        r.bunker.drops = nil
    end
    for _, v in ipairs(r.vehicles) do
        for _, sec in ipairs(v.course.sections) do
            local pts = {}
            for i, p in ipairs(sec.points) do pts[i] = { x = p.x, z = p.z } end
            sec.points = pts
        end
        v.samples = pack(r.time > LONG and thin(v.samples) or v.samples)
    end
    challenges[name], runs[name] = c, r
end
local shim = "<script>\n(() => {\nconst names = " .. Json.encode(names) .. ", challenges = " .. Json.encode(challenges)
        .. ", runs = " .. Json.encode(runs) .. ";\n" .. [[
let now = names[0];
// (the samples as the page knows them again; see pack above)
const unpack = p => {
  const out = Array.from({ length: p.n }, () => ({}));
  const put = (key, i, v) => {
    if (v === '') return;
    if (!key.startsWith('pipe.')) { out[i][key] = v; return; }
    (out[i].pipe = out[i].pipe || {})[key.slice(5)] = v;
  };
  for (const [key, l] of Object.entries(p.lists)) {
    if (!l.runs) { l.forEach((v, i) => put(key, i, v)); continue; }
    for (let k = 0, i = 0; k < l.runs.length; k += 2) for (let m = 0; m < l.runs[k + 1]; m++) put(key, i++, l.runs[k]);
  }
  return out;
};
const unpacked = r => ({ ...r, vehicles: r.vehicles.map(v => ({ ...v, samples: unpack(v.samples) })) });
const json = v => ({ ok: true, json: async () => JSON.parse(JSON.stringify(v)), text: async () => JSON.stringify(v) });
window.fetch = async url => {
  const m = String(url).match(/^\/challenges\/(.+)$/);
  if (m) { now = decodeURIComponent(m[1]); return json(challenges[now]); }
  if (url === '/challenges') return json(names);
  if (url === '/run') return { ok: true, json: async () => unpacked(runs[now]) };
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
