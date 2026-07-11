-- :Breadcrumbs toggle/enable/disable lifecycle: disable clears winbars,
-- autocmds and caches; a later edit must NOT resurrect the bar (lspsaga
-- regression); enable re-adopts already-attached buffers.

local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local h = dofile(here .. "/helpers.lua")
local root = vim.fn.fnamemodify(here, ":h")
vim.opt.runtimepath:prepend(root)

local breadcrumbs = require("breadcrumbs")
breadcrumbs.setup({ request_debounce = 200 })
dofile(root .. "/plugin/breadcrumbs.lua")

local buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(buf, "/tmp/bcfix/command_fixture.lua")
local lines = {}
for i = 1, 30 do
    lines[i] = "line " .. i
end
vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
local win = vim.api.nvim_get_current_win()
vim.api.nvim_win_set_buf(win, buf)

local cmd, counts = h.mock_server(h.fixture_tree())
local client_id = vim.lsp.start({ name = "breadcrumbs-mock", cmd = cmd }, { bufnr = buf })
h.ok(client_id ~= nil, "mock client started")
h.ok(vim.wait(3000, function()
    local entry = breadcrumbs._debug().cache[buf]
    return entry ~= nil and entry.symbols ~= nil
end, 10), "attached")
vim.api.nvim_win_set_cursor(win, { 5, 0 })
vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
h.contains(h.display(win), "MyClass", "bar rendered while enabled")
h.step("enabled baseline")

vim.api.nvim_cmd({ cmd = "Breadcrumbs", args = { "disable" } }, {})
h.eq("", h.local_winbar(win), "disable clears the winbar")
h.eq(nil, vim.w[win].breadcrumbs_set, "disable removes the marker")
h.eq(0, vim.tbl_count(breadcrumbs._debug().cache), "disable drops caches")
h.eq(false, breadcrumbs._debug().enabled, "disabled state")
h.eq(false, (pcall(vim.api.nvim_get_autocmds, { group = "Breadcrumbs" })),
    "global augroup deleted")
h.eq(false, (pcall(vim.api.nvim_get_autocmds, { group = "Breadcrumbs" .. buf })),
    "per-buffer augroup deleted")
h.step("disable")

-- regression: an edit after disable must not resurrect the winbar
local before = counts.documentSymbol
vim.api.nvim_buf_set_lines(buf, 28, 28, false, { "-- post-disable edit" })
vim.wait(600)
h.eq("", h.local_winbar(win), "edit after disable does not resurrect the bar")
h.eq(before, counts.documentSymbol, "no requests fired while disabled")
h.step("no resurrect")

-- enable re-adopts the still-attached buffer
vim.api.nvim_cmd({ cmd = "Breadcrumbs", args = { "enable" } }, {})
h.ok(vim.wait(3000, function()
    local entry = breadcrumbs._debug().cache[buf]
    return entry ~= nil and entry.symbols ~= nil
end, 10), "enable re-adopts attached buffer")
vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
h.contains(h.display(win), "MyClass", "bar rendered again after enable")
h.step("re-enable")

-- bare :Breadcrumbs toggles
vim.api.nvim_cmd({ cmd = "Breadcrumbs" }, {})
h.eq("", h.local_winbar(win), "toggle off clears")
h.eq(false, breadcrumbs._debug().enabled, "toggle off state")
vim.api.nvim_cmd({ cmd = "Breadcrumbs", args = { "toggle" } }, {})
h.ok(vim.wait(3000, function()
    local entry = breadcrumbs._debug().cache[buf]
    return entry ~= nil and entry.symbols ~= nil
end, 10), "toggle on re-adopts")
h.eq(true, breadcrumbs._debug().enabled, "toggle on state")
h.step("toggle")

h.eq("", h.global_winbar(), "global winbar never touched")
vim.lsp.stop_client(client_id)
io.write("command_spec passed\n")
