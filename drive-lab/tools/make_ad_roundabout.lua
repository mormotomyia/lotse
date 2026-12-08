--[[
drive-lab - make_ad_roundabout
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

Writes the roundabout of lesson 2 as an AutoDrive network (network.ADRoundabout) in AutoDrive's own file format
(network.ADNetwork.save): tests/data/roundabout_ad.xml and networks/roundabout.xml.

  cd drive-lab && luajit tools/make_ad_roundabout.lua
]]
local script = (arg and arg[0] or "tools/make_ad_roundabout.lua"):gsub("\\", "/")
local toolsDir = script:match("^(.*)/[^/]*$") or "."
local LAB = toolsDir:gsub("/?tools$", "")
if LAB == "" then LAB = "." end
package.path = LAB .. "/lua/?.lua;" .. package.path

local AD = require("network.ADNetwork")
local ADRoundabout = require("network.ADRoundabout")

local g = ADRoundabout.build()
for _, path in ipairs({ LAB .. "/tests/data/roundabout_ad.xml", LAB .. "/networks/roundabout.xml" }) do
    AD.saveFile(g, path)
    local back = AD.load(path)
    assert(#back.nodes == #g.nodes, path .. ": did not read back")
    print(string.format("wrote %s (%d waypoints, %d markers)", path, #back.nodes, #back.markers))
end
