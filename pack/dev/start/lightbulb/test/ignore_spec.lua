-- Ignored clients and filetypes never arm autocmds and never receive
-- requests; enable() re-arm honors the same rules.
local script = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(script, ":p:h:h")
vim.opt.runtimepath:prepend(root)
local h = dofile(root .. "/test/helpers.lua")

local lb = require("lightbulb")
lb.setup({ debounce = 20, ignore = { clients = { "ignored_srv" }, ft = { "markdown" } } })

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

-- enable() re-arm scan honors the ignore rules for already-attached clients
lb.disable()
lb.enable()
h.ok(not h.group_exists(lb.group_name(buf1)), "re-enable skips ignored client")
h.ok(not h.group_exists(lb.group_name(buf2)), "re-enable skips ignored filetype")
h.ok(h.group_exists(lb.group_name(buf3)), "re-enable re-arms the eligible buffer")

lb.disable()
h.finish()
