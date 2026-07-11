-- Regression: a debounce timer that fired while the main loop was busy
-- leaves its request queued in vim.schedule; an InsertEnter (or a newer
-- cursor move) processed before the queue drains must kill that queued
-- request. The pre-fix code let the closure mint a fresh generation, issue
-- a request after the interrupt, and render a bulb that insert mode never
-- clears. fast_only vim.wait realizes the interleaving deterministically:
-- uv timers are fast events, scheduled callbacks are not.
local script = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(script, ":p:h:h")
vim.opt.runtimepath:prepend(root)
local h = dofile(root .. "/test/helpers.lua")

local lb = require("lightbulb")
lb.setup({ debounce = 30 })

local buf = h.make_buf({ "actionable line", "second line" })
local _, stats = h.start("race_srv", buf, { actions = { { title = "fix" } } })

-- InsertEnter lands between timer expiry and the queued request
h.move(buf, 1, 0)
vim.wait(200, function()
    return false
end, 10, true)
h.eq(0, stats.codeaction_requests, "request still queued after the fast-only wait")
vim.api.nvim_exec_autocmds("InsertEnter", { buffer = buf })
vim.wait(300)
h.eq(0, stats.codeaction_requests, "InsertEnter kills the queued request")
h.eq(0, #h.marks(buf, lb.ns), "no bulb renders after InsertEnter")

-- a second CursorMoved in the same gap: exactly one request per pause
h.move(buf, 1, 0)
vim.wait(200, function()
    return false
end, 10, true)
h.move(buf, 2, 0)
h.eq(1, #h.wait_marks(buf, lb.ns, 1, 2000), "bulb renders for the final position")
h.eq(1, stats.codeaction_requests, "exactly one request despite the superseded closure")
local marks = h.marks(buf, lb.ns)
h.eq(1, marks[1][2], "bulb sits on the final cursor row")

lb.disable()
h.finish()
