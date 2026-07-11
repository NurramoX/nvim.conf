-- End-to-end against an in-process mock LSP server: attach, cursor-driven
-- path updates, window scoping (global untouched, splits, floats,
-- unattached buffers), debounced re-requests, and LspDetach cleanup.

local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local h = dofile(here .. "/helpers.lua")
vim.opt.runtimepath:prepend(vim.fn.fnamemodify(here, ":h"))

local breadcrumbs = require("breadcrumbs")
breadcrumbs.setup({ request_debounce = 300, ignore_ft = { "markdown" } })

local buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(buf, "/tmp/bcfix/e2e_fixture.lua")
local lines = {}
for i = 1, 30 do
    lines[i] = "line " .. i
end
vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
local win1 = vim.api.nvim_get_current_win()
vim.api.nvim_win_set_buf(win1, buf)

local cmd, counts, state = h.mock_server(h.fixture_tree())
local client_id = vim.lsp.start({ name = "breadcrumbs-mock", cmd = cmd }, { bufnr = buf })
h.ok(client_id ~= nil, "mock client started")

h.ok(vim.wait(3000, function()
    local entry = breadcrumbs._debug().cache[buf]
    return entry ~= nil and entry.symbols ~= nil
end, 10), "attached and initial documentSymbol cached")
h.eq(client_id, breadcrumbs._debug().cache[buf].client_id, "cached client_id")
h.eq(1, counts.documentSymbol, "exactly one initial request")
h.step("attach")

local function move_to(row)
    vim.api.nvim_win_set_cursor(win1, { row, 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
end

-- cursor inside nested method: file › Class › method
move_to(5) -- line0 = 4, inside my_method
local disp = h.display(win1)
h.contains(disp, "e2e_fixture.lua", "file segment")
h.contains(disp, "MyClass", "class segment")
h.contains(disp, "my_method", "method segment")
h.ok(disp:find("e2e_fixture", 1, true) < disp:find("MyClass", 1, true)
    and disp:find("MyClass", 1, true) < disp:find("my_method", 1, true),
    "segments ordered file › class › method: " .. disp)

-- moving between symbols updates the bar
move_to(11) -- line0 = 10, inside other_method
disp = h.display(win1)
h.contains(disp, "other_method", "updates when moving between symbols")
h.not_contains(disp, "my_method", "previous symbol gone")

-- gap between siblings: only the class
move_to(10) -- line0 = 9
disp = h.display(win1)
h.contains(disp, "MyClass", "gap keeps enclosing class")
h.not_contains(disp, "method", "gap drops method")

-- outside all symbols: just the file segment (folder_level=1 dir + file)
move_to(25) -- line0 = 24, beyond MyClass range
h.eq("bcfix › e2e_fixture.lua", h.display(win1), "empty path shows just the file segment")
h.step("cursor -> path")

-- the global winbar option is never touched
h.eq("", h.global_winbar(), "global winbar untouched")

-- a second capable client does not steal the buffer
local cmd2 = h.mock_server(h.fixture_tree())
local client2 = vim.lsp.start({ name = "breadcrumbs-mock-2", cmd = cmd2 }, { bufnr = buf })
h.ok(vim.wait(2000, function()
    return #vim.lsp.get_clients({ bufnr = buf }) == 2
end, 10), "second client attached")
h.eq(client_id, breadcrumbs._debug().cache[buf].client_id, "first documentSymbol client wins")
h.step("first client wins")

-- applicability: ignored filetypes and non-file buftypes never attach
local mdbuf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(mdbuf, "/tmp/bcfix/ignored.md")
vim.bo[mdbuf].filetype = "markdown"
local cmd3 = h.mock_server(h.fixture_tree())
local client3 = vim.lsp.start({ name = "mock-ignored", cmd = cmd3 }, { bufnr = mdbuf })
local nfbuf = vim.api.nvim_create_buf(true, true) -- buftype=nofile
local cmd4 = h.mock_server(h.fixture_tree())
local client4 = vim.lsp.start({ name = "mock-nofile", cmd = cmd4 }, { bufnr = nfbuf })
h.ok(vim.wait(2000, function()
    return #vim.lsp.get_clients({ bufnr = mdbuf }) == 1
        and #vim.lsp.get_clients({ bufnr = nfbuf }) == 1
end, 10), "extra clients attached")
vim.wait(200)
h.eq(nil, breadcrumbs._debug().cache[mdbuf], "ignored filetype never cached")
h.eq(nil, breadcrumbs._debug().cache[nfbuf], "non-empty buftype never cached")
vim.lsp.stop_client(client3)
vim.lsp.stop_client(client4)
h.step("applicability")

-- split: WinEnter re-renders the new window and marks it
move_to(5)
local win2 = vim.api.nvim_open_win(buf, true, { split = "below", win = win1 })
h.contains(h.display(win2), "MyClass", "split window rendered on WinEnter")
h.eq(true, vim.w[win2].breadcrumbs_set, "split window marked")
h.eq("", h.global_winbar(), "global winbar still untouched after split")

-- switching that window to an unattached buffer clears the inherited bar
local scratch = vim.api.nvim_create_buf(false, true)
vim.api.nvim_win_set_buf(win2, scratch)
h.eq("", h.local_winbar(win2), "unattached buffer clears the winbar")
h.eq(nil, vim.w[win2].breadcrumbs_set, "marker removed")
vim.api.nvim_win_close(win2, true)
h.step("split + unattached buffer")

-- floats never get a winbar (they inherit the local option at open)
local fwin = vim.api.nvim_open_win(buf, true, {
    relative = "editor", row = 1, col = 1, width = 40, height = 6,
})
h.eq("", h.local_winbar(fwin), "float winbar cleared on entry")
vim.api.nvim_win_set_cursor(fwin, { 5, 0 })
vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
h.eq("", h.local_winbar(fwin), "render path never writes to a float")
vim.api.nvim_win_close(fwin, true)

-- an enter=false float fires neither WinEnter nor BufWinEnter; only WinNew
-- catches the inherited bar (lspsaga-style preview floats)
move_to(5)
h.contains(h.display(win1), "MyClass", "origin window rendered before float opens")
local nfwin = vim.api.nvim_open_win(buf, false, {
    relative = "editor", row = 2, col = 2, width = 40, height = 6,
})
h.eq("", h.local_winbar(nfwin), "non-entered float winbar cleared via WinNew")
vim.api.nvim_win_close(nfwin, true)
h.step("floats")

-- truncation is wired through render_window: budget = window width * ratio
local nwin = vim.api.nvim_open_win(buf, true, { split = "right", win = win1 })
vim.api.nvim_win_set_width(nwin, 25)
vim.api.nvim_win_set_cursor(nwin, { 5, 0 })
vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
local nbudget = math.floor(vim.api.nvim_win_get_width(nwin) * 0.9)
local nev = vim.api.nvim_eval_statusline(h.local_winbar(nwin),
    { winid = nwin, use_winbar = true })
h.ok(vim.startswith(nev.str, "…"), "live bar head-truncated in a narrow window: " .. nev.str)
h.ok(nev.width <= nbudget, ("live width %d within budget %d"):format(nev.width, nbudget))
h.contains(nev.str, "my_method", "innermost segment survives live truncation")
vim.api.nvim_win_close(nwin, true)
h.step("live truncation")

-- debounce: several rapid edits -> exactly one re-request
local before = counts.documentSymbol
for i = 1, 3 do
    vim.api.nvim_buf_set_lines(buf, 25 + i, 25 + i, false, { "-- edit " .. i })
    vim.wait(80)
end
h.ok(vim.wait(3000, function()
    return counts.documentSymbol == before + 1
end, 10), "one re-request after the debounce")
vim.wait(600)
h.eq(before + 1, counts.documentSymbol, "exactly one re-request, no trailing extras")
h.step("debounce")

-- a successful null response means "no symbols" and clears the cached tree
-- (only errors are stale-while-revalidate)
move_to(5)
h.contains(h.display(win1), "MyClass", "bar shows symbols before null refresh")
state.symbols = nil
local before_null = counts.documentSymbol
vim.api.nvim_buf_set_lines(buf, 29, 29, false, { "-- trigger null refresh" })
h.ok(vim.wait(3000, function()
    return counts.documentSymbol == before_null + 1
end, 10), "null refresh requested")
h.ok(vim.wait(1000, function()
    local e = breadcrumbs._debug().cache[buf]
    return e ~= nil and type(e.symbols) == "table" and next(e.symbols) == nil
end, 10), "null result clears the cached tree")
move_to(5)
h.eq("bcfix › e2e_fixture.lua", h.display(win1), "bar falls back to the file segment")
-- restore the tree (and prove a later refresh recovers from the null state)
state.symbols = h.fixture_tree()
local before_restore = counts.documentSymbol
vim.api.nvim_buf_set_lines(buf, 29, 29, false, { "-- restore symbols" })
h.ok(vim.wait(3000, function()
    local e = breadcrumbs._debug().cache[buf]
    return counts.documentSymbol == before_restore + 1
        and e ~= nil and e.symbols ~= nil and e.symbols[1] ~= nil
end, 10), "refresh after null restores the tree")
h.step("null result")

-- LspDetach: cache dropped, per-buffer autocmds gone, winbar cleared
move_to(5)
h.contains(h.display(win1), "MyClass", "bar present before detach")
vim.lsp.stop_client(client_id)
h.ok(vim.wait(3000, function()
    return breadcrumbs._debug().cache[buf] == nil
end, 10), "cache dropped on detach")
h.eq("", h.local_winbar(win1), "winbar cleared on detach (not left stale)")
h.eq(nil, vim.w[win1].breadcrumbs_set, "marker removed on detach")
h.eq(false, (pcall(vim.api.nvim_get_autocmds, { group = "Breadcrumbs" .. buf })),
    "per-buffer augroup deleted")
-- no zombie render after detach
vim.api.nvim_win_set_cursor(win1, { 5, 0 })
vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
h.eq("", h.local_winbar(win1), "no re-render after detach")
h.eq("", h.global_winbar(), "global winbar untouched to the end")
vim.lsp.stop_client(client2)
h.step("detach cleanup")

io.write("e2e_spec passed\n")
