--[[
game/build - puts the mod together: game/FS25_Lotse as it is, and the modules of drive-lab/lua it runs, each wrapped for
the mod's loader (scripts/Loader.lua), their functions that wait for the next frame converted into ones that do so
without coroutines (convert/convert.lua). Nothing of drive-lab/lua is copied or changed by hand. What cannot be
converted stops the build with the module and the line.

  luajit game/build.lua <repository> <output folder> [--untagged]      (the output folder must exist and be empty)
The zip, the icon and the checks with the game's own code: tools/build-lotse.ps1.
drive-lab/tests/test_game_loader.lua describes it.

The version (features/versions.feature, decided by the user 2026-12-18): a version is a git tag on main, lotse-v<number>.
game/FS25_Lotse/modDesc.xml says 0.0.0.0; the build writes the number of the tag on the commit it builds into the modDesc.xml
it builds. No such tag, or what the mod is built from changed since: the build stops; --untagged builds anyway, as 0.0.0.0,
never to be installed. drive-lab/tests/test_game_version.lua.
  Build.version(root, git) -> number, or nil, why        git(args) -> output, ok (nil: the real git, in root)
  Build.stamped(modDesc text, number) -> the text with that version
  Build.main(root, out, { untagged, git }) -> files written, number; or nil, why
]]

local Build = {}

--- the folders of drive-lab/lua that are the simulation; the modules of all others decide: the mod runs them. What else
--- these require comes along (sim.Vehicles: the vehicle as the planner imagines it; world.Obstacles). Lab, Json and the
--- maize stay in the lab.
Build.SIMULATION = { sim = true, world = true }

--- what a module may require without a file: the loader has it
Build.PROVIDED = { ["table.new"] = true }

local HERE = (debug.getinfo(1, "S").source:match("^@(.*)[/\\]") or "."):gsub("\\", "/")
local isWindows = package.config:sub(1, 1) == "\\"

function Build.read(path)
    local f = assert(io.open(path, "rb"))
    local text = f:read("*a")
    f:close()
    return text
end

--- the .lua files of a folder (or those with another ending), without the ending, sorted
function Build.list(dir, ending)
    ending = ending or "lua"
    local cmd = isWindows and ('dir /b "' .. dir:gsub("/", "\\") .. '\\*.' .. ending .. '" 2>nul') or ('ls "' .. dir .. '"')
    local names = {}
    local pipe = io.popen(cmd)
    for line in pipe:lines() do
        local name = line:match("^([%w_]+)%." .. ending .. "%s*$")
        if name then names[#names + 1] = name end
    end
    pipe:close()
    table.sort(names)
    return names
end

--- the folders of drive-lab/lua with modules that decide, sorted
function Build.folders(lua)
    local names = {}
    local pipe = io.popen(isWindows and ('dir /b /ad "' .. lua:gsub("/", "\\") .. '"') or ('ls "' .. lua .. '"'))
    for line in pipe:lines() do
        local name = line:match("^([%w_]+)%s*$")
        if name and not Build.SIMULATION[name] then names[#names + 1] = name end
    end
    pipe:close()
    table.sort(names)
    return names
end

--- the modules a source requires
function Build.required(source)
    local names = {}
    for name in source:gmatch("require%s*[%(,]%s*[\"']([%w_%.]+)[\"']") do names[#names + 1] = name end
    return names
end

--- the modules of the mod: { { name, path, source } ... }, sorted by name. lua: drive-lab/lua
function Build.modules(lua)
    local found, todo = {}, {}
    for _, folder in ipairs(Build.folders(lua)) do
        for _, file in ipairs(Build.list(lua .. "/" .. folder)) do todo[#todo + 1] = folder .. "." .. file end
    end
    while #todo > 0 do
        local name = table.remove(todo)
        if not found[name] and not Build.PROVIDED[name] then
            local path = lua .. "/" .. name:gsub("%.", "/") .. ".lua"
            local source = Build.read(path):gsub("\r\n", "\n")
            found[name] = { name = name, path = path, source = source }
            -- (a comment may show how a module is required: that names itself, or one that is there anyway)
            for _, other in ipairs(Build.required(source)) do todo[#todo + 1] = other end
        end
    end
    local out = {}
    for _, m in pairs(found) do out[#out + 1] = m end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

--- the module as the mod's loader takes it; line n of it is line n of the file
function Build.wrap(name, source)
    return string.format("Lotse.module(%q, function(require, coroutine, S_) ", name) .. source .. "\nend)\n"
end

--- the sources with what waits for the next frame made to do so without coroutines (game/convert/convert.lua); an
--- error names module and line. modules: as Build.modules gives them -> the same, source converted; a report
function Build.converted(modules)
    local Convert = dofile(HERE .. "/convert/convert.lua")
    local sources, out = {}, {}
    for _, m in ipairs(modules) do sources[m.name] = m.source end
    local converted, report = Convert.modules(sources)
    for n, m in ipairs(modules) do out[n] = { name = m.name, path = m.path, source = converted[m.name] } end
    return out, report
end

--- the file of a module in the mod
function Build.fileOf(name)
    return "modules/" .. name:gsub("%.", "_") .. ".lua"
end

--- every file the build writes: { [path in the mod] = text }
function Build.generated(lua)
    local files, list = {}, { "-- Generated by game/build.lua: the modules of drive-lab/lua.", "Lotse.moduleFiles = {" }
    for _, m in ipairs((Build.converted(Build.modules(lua)))) do
        local file = Build.fileOf(m.name)
        files[file] = Build.wrap(m.name, m.source)
        -- (converted code needs a few more variables: none over Lua's limits)
        assert(loadstring(files[file], "=" .. m.name))
        list[#list + 1] = string.format("    %q,", file)
    end
    list[#list + 1] = "}\n"
    files["modules/list.lua"] = table.concat(list, "\n")
    return files
end

local function write(path, text)
    local f = assert(io.open(path, "wb"))
    f:write(text)
    f:close()
end

local function makeDir(path)
    os.execute(isWindows and ('mkdir "' .. path:gsub("/", "\\") .. '" 2>nul') or ('mkdir -p "' .. path .. '"'))
end

--- the whole mod but its icon: { [path in the mod] = text }; version: what its modDesc.xml says (nil: as it is, 0.0.0.0)
function Build.files(root, version)
    local mod = root .. "/game/FS25_Lotse"
    local files = Build.generated(root .. "/drive-lab/lua")
    files["modDesc.xml"] = Build.read(mod .. "/modDesc.xml")
    if version then files["modDesc.xml"] = Build.stamped(files["modDesc.xml"], version) end
    for _, name in ipairs(Build.list(mod .. "/scripts")) do
        files["scripts/" .. name .. ".lua"] = Build.read(mod .. "/scripts/" .. name .. ".lua")
    end
    for _, name in ipairs(Build.list(mod .. "/gui", "xml")) do
        files["gui/" .. name .. ".xml"] = Build.read(mod .. "/gui/" .. name .. ".xml")
    end
    return files
end

---------------------------------------------------------------------------------------------------------------------
-- the version: the tag
---------------------------------------------------------------------------------------------------------------------

Build.UNTAGGED = "0.0.0.0"
Build.TAG = "lotse-v"
--- what the mod is built from: a change there since the tag and the zip is not what the tag says
Build.SOURCES = { "game/FS25_Lotse", "drive-lab/lua", "game/build.lua", "game/convert" }

--- the real git, in the repository: -> its output, did it succeed
local function realGit(root)
    return function(args)
        local cmd = string.format('git -C "%s" %s 2>%s && echo __ok__', root, args, isWindows and "nul" or "/dev/null")
        local pipe = io.popen(cmd)
        local text = pipe:read("*a")
        pipe:close()
        local ok = text:find("__ok__%s*$") ~= nil
        return (text:gsub("__ok__%s*$", "")), ok
    end
end

function Build.version(root, git)
    git = git or realGit(root)
    local tag, ok = git('describe --tags --exact-match --match "' .. Build.TAG .. '*" HEAD')
    tag = tag and tag:match("^%s*(%S+)")
    if not ok or not tag then
        return nil, "the commit it is built from has no tag " .. Build.TAG .. "...: a version is a tag on main"
    end
    local number = tag:sub(#Build.TAG + 1)
    if not number:match("^%d+%.%d+%.%d+%.%d+$") then
        return nil, "the tag " .. tag .. " is no version as the game has them (four numbers: " .. Build.TAG .. "0.1.1.0)"
    end
    local changed = git("status --porcelain -- " .. table.concat(Build.SOURCES, " "))
    local files = {}
    for line in (changed or ""):gmatch("[^\r\n]+") do files[#files + 1] = line:sub(4) end
    if #files > 0 then
        return nil, "changed since the tag " .. tag .. ", not committed: " .. table.concat(files, ", ")
    end
    return number
end

function Build.stamped(text, version)
    return (text:gsub("(<version>)[^<]*(</version>)", "%1" .. version .. "%2", 1))
end

function Build.run(root, out, version)
    makeDir(out .. "/scripts")
    makeDir(out .. "/modules")
    makeDir(out .. "/gui")
    local n = 0
    for path, text in pairs(Build.files(root, version)) do
        write(out .. "/" .. path, text)
        n = n + 1
    end
    return n
end

function Build.main(root, out, q)
    q = q or {}
    local version, why = Build.version(root, q.git)
    if not version then
        if not q.untagged then return nil, why .. "; tag it on main first (git tag -a " .. Build.TAG .. "<number>), or --untagged" end
        version = Build.UNTAGGED
    end
    makeDir(out)
    return Build.run(root, out, version), version
end

if arg and arg[0] and arg[0]:gsub("\\", "/"):match("game/build%.lua$") then
    local root, out = arg[1], arg[2]
    assert(root and out, "usage: luajit game/build.lua <repository> <output folder> [--untagged]")
    local n, version = Build.main((root:gsub("\\", "/")), (out:gsub("\\", "/")), { untagged = arg[3] == "--untagged" })
    if not n then
        io.stderr:write("game/build.lua: " .. version .. "\n")
        os.exit(1)
    end
    print(string.format("  %d files, version %s", n, version))
end

return Build
