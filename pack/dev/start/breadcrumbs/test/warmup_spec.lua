-- A freshly attached buffer paints the file segment immediately, and
-- bounded warm-up retries fetch the tree from a server that answers with
-- errors/null while still indexing — without requiring an edit.
local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local h = dofile(here .. "/helpers.lua")
vim.opt.runtimepath:prepend(vim.fn.fnamemodify(here, ":h"))

local breadcrumbs = require("breadcrumbs")
breadcrumbs.setup({ request_debounce = 100 })

local buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(buf, "/tmp/bcwarm/warm_fixture.lua")
local lines = {}
for i = 1, 25 do
    lines[i] = "line " .. i
end
vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
local win = vim.api.nvim_get_current_win()
vim.api.nvim_win_set_buf(win, buf)

-- indexing warm-up: an error, then a null, then the real tree
local cmd, counts = h.mock_server(nil, {
    delay = 30,
    respond = function(n)
        if n == 1 then
            return { code = -32801, message = "content modified" }, nil
        elseif n == 2 then
            return nil, nil
        end
        return nil, h.fixture_tree()
    end,
})
local client_id = vim.lsp.start({ name = "warmup-mock", cmd = cmd }, { bufnr = buf })
h.ok(client_id ~= nil, "mock client started")

h.ok(vim.wait(3000, function()
    return breadcrumbs._debug().cache[buf] ~= nil
end, 5), "attached")
-- rendered at attach time, before any response could have landed
h.eq("bcwarm › warm_fixture.lua", h.display(win), "file segment renders immediately at attach")
h.eq(nil, breadcrumbs._debug().cache[buf].symbols, "no symbols cached yet")
h.step("instant file segment")

-- the retries land the tree with zero edits to the buffer
h.ok(vim.wait(5000, function()
    local e = breadcrumbs._debug().cache[buf]
    return e ~= nil and e.symbols ~= nil and e.symbols[1] ~= nil
end, 10), "warm-up retries fetch the tree without any edit")
h.ok(counts.documentSymbol >= 3, "went through the error + null + tree sequence")
vim.api.nvim_win_set_cursor(win, { 5, 0 })
vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
h.contains(h.display(win), "MyClass", "symbol chain appears after warm-up")
h.step("warm-up retry")

-- retries stop after success: no request churn at rest
local settled = counts.documentSymbol
vim.wait(600)
h.eq(settled, counts.documentSymbol, "no retry churn after the first real tree")
h.step("bounded")

vim.lsp.stop_client(client_id)
io.write("warmup_spec passed\n")
