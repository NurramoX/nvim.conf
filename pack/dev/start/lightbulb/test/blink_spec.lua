-- Regression: column motion inside the rendered row must not blink the
-- bulb — the instant pre-debounce clear applies only when the row changes.
local script = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(script, ":p:h:h")
vim.opt.runtimepath:prepend(root)
local h = dofile(root .. "/test/helpers.lua")

local lb = require("lightbulb")
lb.setup({ debounce = 30 })

local buf = h.make_buf({ "one actionable line with text", "quiet line" })
local _, stats = h.start("blink_srv", buf, {
    actions = function(params)
        if params.range.start.line == 0 then
            return { { title = "fix" } }
        end
        return {}
    end,
})

h.move(buf, 1, 0)
h.eq(1, #h.wait_marks(buf, lb.ns, 1, 2000), "bulb renders on the actionable line")

-- moving along the same line: the mark must survive every step, checked
-- synchronously right after CursorMoved (where the old code cleared)
for col = 1, 5 do
    h.move(buf, 1, col)
    h.eq(1, #h.marks(buf, lb.ns), "bulb persists at col " .. col .. " (no blink)")
end
vim.wait(400)
h.eq(1, #h.marks(buf, lb.ns), "bulb still present after the debounce settles")
h.ok(stats.codeaction_requests >= 1, "same-row moves still refresh via requests")

-- a row change clears synchronously, and the quiet row stays clear
h.move(buf, 2, 0)
h.eq(0, #h.marks(buf, lb.ns), "row change clears the bulb synchronously")
vim.wait(400)
h.eq(0, #h.marks(buf, lb.ns), "no bulb on the quiet row")

-- and coming back re-renders
h.move(buf, 1, 3)
h.eq(1, #h.wait_marks(buf, lb.ns, 1, 2000), "returning to the actionable row re-renders")

lb.disable()
h.finish()
