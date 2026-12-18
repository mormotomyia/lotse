-- One piece of the parallel test run (tools/test-all.ps1): runs a test runner (tests/run.lua or
-- drive-lab/tests/run.lua) with the arguments in the environment variable UNIT_ARGS, one per line.
-- The arguments come this way, not on the command line, because the shell that starts this would read luaunit's
-- patterns itself (cmd.exe takes ^ and % for its own).
--   UNIT_RUNNER=drive-lab/tests/run.lua UNIT_ARGS="-p\n^TestX%.testY$" luajit tools/run-unit.lua
local runner = assert(os.getenv("UNIT_RUNNER"), "UNIT_RUNNER not set")
local args = {}
for line in ((os.getenv("UNIT_ARGS") or "") .. "\n"):gmatch("([^\n]*)\n") do
    line = line:gsub("\r$", "")
    if line ~= "" then
        args[#args + 1] = line
    end
end
-- the runners find the repository from their own path (arg[0])
arg = { [0] = runner }
for i, a in ipairs(args) do
    arg[i] = a
end
local chunk = assert(loadfile(runner))
chunk(unpack(args))
