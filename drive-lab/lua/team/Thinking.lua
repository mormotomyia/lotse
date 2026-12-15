--[[
drive-lab - team.Thinking (the mod side: the decisions)
Copyright (C) 2026 fs25-ai-perf contributors
License: GNU General Public License v3.0 or later, see LICENSE.

What takes long to work out, a little each frame (features/no_stutter.feature): a row with its turn, a way back to the
crew. The vehicles drive on meanwhile by what is known; what has been worked out counts from when it is done.

One queue for all crews on a field, one job after the other, the most urgent one first (3: a chopper stands and waits for
it, 2: a row, 1: everything else).

Thinking.new(opts) -> thinking
thinking:start(work, urgent) -> job     work(): whatever takes long; calls Thinking.spend as it goes. job.done, then
                                        job.result (what it returned, as a list)
thinking:drop(job)                      nobody needs it any more
thinking:run(dt)                        each frame: works on them for that frame's share
Thinking.spend(units)                   inside a job: so much work was done (a unit: about 5 us without a compiler); it may
                                        wait here for the next frame. Outside of any: nothing happens, it all runs in one go
Thinking.share()                        inside a job: units until it has to wait again; outside: no limit
Thinking.SLICED                         drive.Course.new's options: a course made inside a job spends as it goes
]]
local Thinking = {}
Thinking.__index = Thinking
Thinking.DEFAULTS = {
    perSecond = 12000,          -- units: 1 ms a frame at 60 frames a second
    most = 600,                 -- units a frame, however long the frame before took
}

local current                   -- the job that is being worked on

-- (3 steps of drive.Course a point, 8 steps a unit: as team.RowTeam reckons)
Thinking.SLICED = { yield = function(steps) Thinking.spend(steps / 8) end, yieldEvery = 400 }

function Thinking.new(opts)
    return setmetatable({ D = setmetatable(opts or {}, { __index = Thinking.DEFAULTS }), jobs = {}, spent = 0 }, Thinking)
end

function Thinking:start(work, urgent)
    local job = { urgent = urgent or 1, done = false, left = 0, units = 0 }
    job.co = coroutine.create(function() job.result = { work() } end)
    self.jobs[#self.jobs + 1] = job
    return job
end

local function remove(list, job)
    for n, j in ipairs(list) do if j == job then table.remove(list, n); return end end
end

function Thinking:drop(job)
    if job.done then return end
    job.done, job.co = true, nil
    remove(self.jobs, job)
end

function Thinking:run(dt)
    local budget = math.min(self.D.most, self.D.perSecond * dt)
    self.spent = 0
    while budget > self.spent and #self.jobs > 0 do
        local job = self.jobs[1]
        for _, j in ipairs(self.jobs) do if j.urgent > job.urgent then job = j end end
        job.left = budget - self.spent
        local before = job.units
        current = job
        local ok, why = coroutine.resume(job.co)
        current = nil
        if not ok then error(why, 0) end
        -- (nothing comes for free: else many small ones would all run in the same frame)
        self.spent = self.spent + math.max(1, job.units - before)
        if coroutine.status(job.co) == "dead" then
            job.done, job.co = true, nil
            remove(self.jobs, job)
        end
    end
end

function Thinking.spend(units)
    local job = current
    if not job then return end
    job.units, job.left = job.units + units, job.left - units
    if job.left <= 0 then coroutine.yield() end
end

function Thinking.share()
    return current and math.max(1, current.left) or nil
end

return Thinking
