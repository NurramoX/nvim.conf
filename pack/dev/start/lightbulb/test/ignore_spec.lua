-- Ignored clients and filetypes never arm autocmds and never receive
-- requests; on mixed buffers an ignored client's results never drive the
-- bulb; enable() re-arm honors the same rules.
local script = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(script, ":p:h:h")
vim.opt.runtimepath:prepend(root)
local h = dofile(root .. "/test/helpers.lua")

local lb = require("lightbulb")
lb.setup({
    debounce = 20,
    ignore = { clients = { "ignored_srv", "noisy_srv", "noisy_empty_srv" }, ft = { "markdown" } },
})

-- ignored client name: no arming, no requests
local buf1 = h.make_buf({ "a", "b" })
local _, s1 = h.start("ignored_srv", buf1, { actions = { { title = "x" } } })
h.ok(not h.group_exists(lb.group_name(buf1)), "ignored client does not arm autocmds")
h.move(buf1, 1, 0)
vim.wait(200)
h.eq(0, s1.codeaction_requests, "ignored client never receives a request")
h.eq(0, #h.marks(buf1, lb.ns), "no bulb from an ignored client")

-- ignored filetype: no arming even for a supporting client
local buf2 = h.make_buf({ "# doc" })
vim.bo[buf2].filetype = "markdown"
local _, s2 = h.start("ok_srv", buf2, { actions = { { title = "x" } } })
h.ok(not h.group_exists(lb.group_name(buf2)), "ignored filetype does not arm autocmds")
h.move(buf2, 1, 0)
vim.wait(200)
h.eq(0, s2.codeaction_requests, "no requests in an ignored filetype")

-- control: a non-ignored client in a non-ignored filetype works
local buf3 = h.make_buf({ "fixable" })
local _, s3 = h.start("ok_srv2", buf3, { actions = { { title = "x" } } })
h.ok(h.group_exists(lb.group_name(buf3)), "non-ignored buffer is armed")
h.move(buf3, 1, 0)
h.eq(1, #h.wait_marks(buf3, lb.ns, 1, 2000), "non-ignored buffer gets a bulb")
h.ok(s3.codeaction_requests >= 1, "non-ignored client received the request")

-- ignored client co-attached with a non-ignored client: the buffer is armed
-- by the non-ignored client, but the ignored client's actions must never
-- render a bulb (its results-map entries are dropped before the reduction)
local buf4 = h.make_buf({ "mixed" })
local _, s4 = h.start("quiet_srv", buf4, { actions = {} })
h.start("noisy_srv", buf4, { actions = { { title = "from ignored" } } })
h.ok(h.group_exists(lb.group_name(buf4)), "non-ignored co-client arms the buffer")
h.move(buf4, 1, 0)
vim.wait(2000, function()
    return s4.codeaction_requests >= 1
end, 10)
vim.wait(300)
h.eq(0, #h.marks(buf4, lb.ns), "ignored client's actions alone never render a bulb")

-- and dropping ignored entries does not eat legitimate results
local buf5 = h.make_buf({ "mixed too" })
h.start("real_srv", buf5, { actions = { { title = "real" } } })
h.start("noisy_empty_srv", buf5, { actions = {} })
h.move(buf5, 1, 0)
h.eq(1, #h.wait_marks(buf5, lb.ns, 1, 2000), "non-ignored client's actions still render")

-- enable() re-arm scan honors the ignore rules for already-attached clients
lb.disable()
lb.enable()
h.ok(not h.group_exists(lb.group_name(buf1)), "re-enable skips ignored client")
h.ok(not h.group_exists(lb.group_name(buf2)), "re-enable skips ignored filetype")
h.ok(h.group_exists(lb.group_name(buf3)), "re-enable re-arms the eligible buffer")

lb.disable()
h.finish()
