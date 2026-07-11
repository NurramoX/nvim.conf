-- InsertEnter/BufLeave clear; detach keeps working until the LAST supporting
-- client leaves (regression: lspsaga tears down on the first detach and
-- leaves the bulb rendered); buffer shrink mid-flight never raises;
-- BufWipeout tears down.
local script = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(script, ":p:h:h")
vim.opt.runtimepath:prepend(root)
local h = dofile(root .. "/test/helpers.lua")

local lb = require("lightbulb")
lb.setup({ debounce = 20 })

local buf = h.make_buf({ "line 1", "line 2", "line 3" })
local id1 = h.start("srv_a", buf, { actions = { { title = "a" } } })
local id2 = h.start("srv_b", buf, { actions = { { title = "b" } } })

local function trigger_bulb(row)
    h.move(buf, row, 0)
    local marks = h.wait_marks(buf, lb.ns, 1, 2000)
    h.eq(1, #marks, "bulb rendered on row " .. row)
end

-- InsertEnter clears
trigger_bulb(1)
vim.api.nvim_exec_autocmds("InsertEnter", { buffer = buf })
h.eq(0, #h.marks(buf, lb.ns), "InsertEnter clears the bulb")

-- BufLeave clears
trigger_bulb(2)
vim.api.nvim_exec_autocmds("BufLeave", { buffer = buf })
h.eq(0, #h.marks(buf, lb.ns), "BufLeave clears the bulb")

-- InsertEnter also kills an in-flight request, not just the rendered bulb
local pbuf = h.make_buf({ "pending" })
local _, pstats = h.start("srv_pending", pbuf, { delay = 150, actions = { { title = "p" } } })
h.move(pbuf, 1, 0)
vim.wait(2000, function()
    return pstats.codeaction_requests >= 1
end, 10)
vim.api.nvim_exec_autocmds("InsertEnter", { buffer = pbuf })
vim.wait(400)
h.eq(0, #h.marks(pbuf, lb.ns), "in-flight result never renders after InsertEnter")
vim.api.nvim_set_current_buf(buf)

-- detach one of two supporting clients: still armed, still works
vim.lsp.get_client_by_id(id2):stop()
vim.wait(2000, function()
    return #vim.lsp.get_clients({ bufnr = buf }) == 1
end, 10)
h.ok(h.group_exists(lb.group_name(buf)), "per-buffer autocmds survive the first detach")
trigger_bulb(3)

-- detach the last client: everything cleared and torn down
vim.lsp.get_client_by_id(id1):stop()
vim.wait(2000, function()
    return #vim.lsp.get_clients({ bufnr = buf }) == 0
end, 10)
vim.wait(200, function()
    return not h.group_exists(lb.group_name(buf))
end, 10)
h.ok(not h.group_exists(lb.group_name(buf)), "last detach removes per-buffer autocmds")
h.eq(0, #h.marks(buf, lb.ns), "last detach clears the rendered bulb")

-- buffer shrinking during an in-flight request never raises
local big = {}
for i = 1, 10 do
    big[i] = "row " .. i
end
local sbuf = h.make_buf(big)
local _, sstats = h.start("srv_shrink", sbuf, { delay = 150, actions = { { title = "s" } } })
vim.v.errmsg = ""
h.move(sbuf, 9, 0)
vim.wait(2000, function()
    return sstats.codeaction_requests >= 1
end, 10)
vim.api.nvim_buf_set_lines(sbuf, 1, -1, false, {}) -- shrink to 1 line mid-flight
vim.wait(400)
h.eq("", vim.v.errmsg, "no error surfaced while the buffer shrank mid-flight")
h.eq(0, #h.marks(sbuf, lb.ns), "no out-of-range bulb after the shrink")
h.eq(1, vim.api.nvim_buf_line_count(sbuf), "buffer really shrank")

-- BufWipeout tears down per-buffer state
local wbuf = h.make_buf({ "wipe me" })
h.start("srv_wipe", wbuf, { actions = {} })
h.ok(h.group_exists(lb.group_name(wbuf)), "wipe test buffer armed")
vim.api.nvim_set_current_buf(buf)
vim.api.nvim_buf_delete(wbuf, { force = true })
vim.wait(200, function()
    return not h.group_exists(lb.group_name(wbuf))
end, 10)
h.ok(not h.group_exists(lb.group_name(wbuf)), "BufWipeout removes per-buffer autocmds")

lb.disable()
h.finish()
