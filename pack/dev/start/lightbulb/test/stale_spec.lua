-- A slow response for a line the cursor already left never renders
-- (regression: lspsaga checks only the buffer, not the row); a tracked move
-- clears a rendered bulb synchronously, pre-debounce; a reply abandoned by a
-- mid-flight setup() never renders into the re-armed incarnation.
local script = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(script, ":p:h:h")
vim.opt.runtimepath:prepend(root)
local h = dofile(root .. "/test/helpers.lua")

local lb = require("lightbulb")
lb.setup({ debounce = 20 })

local buf = h.make_buf({ "actions here", "2", "3", "4", "5", "6", "7", "8", "9", "10" })
local _, stats = h.start("srv_slow", buf, {
    delay = 150,
    actions = function(params)
        if params.range.start.line == 0 then
            return { { title = "fix" } }
        end
        return {}
    end,
})

-- trigger on row 0, then silently move the cursor while the request is in
-- flight (no CursorMoved fires, so nothing else would hide a stale bulb)
h.move(buf, 1, 0)
vim.wait(2000, function()
    return stats.codeaction_requests >= 1
end, 10)
vim.api.nvim_win_set_cursor(0, { 6, 0 })
vim.wait(400)
h.eq(0, #h.marks(buf, lb.ns), "stale response for the abandoned row never renders")

-- moving with CursorMoved mid-flight: only the new row's result renders
h.move(buf, 1, 0)
vim.wait(2000, function()
    return stats.codeaction_requests >= 2
end, 10)
h.move(buf, 6, 0) -- clears instantly, invalidates the in-flight row-0 request
vim.wait(400)
h.eq(0, #h.marks(buf, lb.ns), "in-flight result discarded after a tracked move")

-- and a legitimate result still renders after the dust settles
h.move(buf, 1, 0)
local marks = h.wait_marks(buf, lb.ns, 1, 2000)
h.eq(1, #marks, "fresh request on the action row still renders")
h.eq(0, marks[1][2], "bulb on the action row only")

-- a tracked move wipes the rendered bulb synchronously, before the debounce
-- elapses or any response lands (nothing else hides it at this point)
h.move(buf, 6, 0)
h.eq(0, #h.marks(buf, lb.ns), "cursor move clears the bulb instantly, pre-debounce")

-- re-running setup() while a reply is in flight: the abandoned request's
-- token can never match the re-armed incarnation (regression: per-buffer
-- generation counters restarted at 0, so old and new tokens collided and a
-- stale reply rendered right after a spec-mandated InsertEnter clear)
local buf2 = h.make_buf({ "collide", "x" })
local _, s2 = h.start("srv_collide", buf2, { delay = 300, actions = { { title = "c" } } })
h.move(buf2, 1, 0)
vim.wait(2000, function()
    return s2.codeaction_requests >= 1
end, 10)
lb.setup({ debounce = 20 })     -- teardown + re-arm, reply still in flight
h.move(buf2, 1, 1)              -- column-only move on the captured row
vim.api.nvim_exec_autocmds("InsertEnter", { buffer = buf2 }) -- kills the debounce
vim.wait(600)
h.eq(1, s2.codeaction_requests, "re-armed incarnation issued no request of its own")
h.eq(0, #h.marks(buf2, lb.ns), "abandoned reply never renders after re-setup + InsertEnter")

lb.disable()
h.finish()
