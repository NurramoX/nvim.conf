-- Rapid cursor movement issues at most one request per pause.
local script = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(script, ":p:h:h")
vim.opt.runtimepath:prepend(root)
local h = dofile(root .. "/test/helpers.lua")

local lb = require("lightbulb")
lb.setup({ debounce = 60 })

local lines = {}
for i = 1, 20 do
    lines[i] = "line " .. i
end
local buf = h.make_buf(lines)
local _, stats = h.start("srv_count", buf, { actions = { { title = "x" } } })

for i = 1, 10 do
    h.move(buf, i, 0)
end
h.eq(0, stats.codeaction_requests, "no request before the debounce elapses")

vim.wait(2000, function()
    return stats.codeaction_requests >= 1
end, 10)
vim.wait(250) -- would catch any stray extra requests
h.eq(1, stats.codeaction_requests, "ten rapid moves collapse into one request")

local marks = h.marks(buf, lb.ns)
h.eq(1, #marks, "bulb rendered once the debounced request resolved")
h.eq(9, marks[1][2], "bulb on the final cursor row")

-- a second pause issues exactly one more request
h.move(buf, 3, 0)
h.move(buf, 4, 0)
vim.wait(2000, function()
    return stats.codeaction_requests >= 2
end, 10)
vim.wait(250)
h.eq(2, stats.codeaction_requests, "next pause issues exactly one more request")

lb.disable()
h.finish()
