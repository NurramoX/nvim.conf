-- Shared test helpers: plain assertions (os.exit(1) on failure) and an
-- in-process mock LSP server (cmd = function(dispatchers) ...) that serves
-- a fixed documentSymbol result and counts requests. No network, no
-- external binaries.

local M = {}

local function fail(msg)
    io.write("FAIL: " .. msg .. "\n")
    io.write(debug.traceback("", 2) .. "\n")
    os.exit(1)
end

function M.ok(cond, msg)
    if not cond then
        fail(msg or "expected truthy")
    end
end

function M.eq(expected, actual, msg)
    if not vim.deep_equal(expected, actual) then
        fail(("%s\nexpected: %s\nactual:   %s"):format(
            msg or "not equal", vim.inspect(expected), vim.inspect(actual)))
    end
end

function M.contains(haystack, needle, msg)
    if type(haystack) ~= "string" or haystack:find(needle, 1, true) == nil then
        fail(("%s\nneedle: %s\nhaystack: %s"):format(
            msg or "substring not found", vim.inspect(needle), vim.inspect(haystack)))
    end
end

function M.not_contains(haystack, needle, msg)
    if type(haystack) == "string" and haystack:find(needle, 1, true) ~= nil then
        fail(("%s\nneedle: %s\nhaystack: %s"):format(
            msg or "unexpected substring", vim.inspect(needle), vim.inspect(haystack)))
    end
end

function M.step(name)
    io.write("ok: " .. name .. "\n")
end

function M.local_winbar(win)
    return vim.api.nvim_get_option_value("winbar", { win = win, scope = "local" })
end

function M.global_winbar()
    return vim.api.nvim_get_option_value("winbar", { scope = "global" })
end

-- Rendered display text of a window's winbar (markup evaluated).
function M.display(win)
    local str = M.local_winbar(win)
    if str == "" then
        return ""
    end
    return vim.api.nvim_eval_statusline(str, { winid = win, use_winbar = true }).str
end

-- Returns (cmd, counts, state). state.symbols (initially `symbols`) is
-- served for every documentSymbol request — mutate it to change later
-- responses; counts.documentSymbol increments per request.
-- opts.respond: fun(n) -> (err, result) overriding the nth response;
-- opts.delay: ms to defer each documentSymbol reply.
function M.mock_server(symbols, opts)
    opts = opts or {}
    local counts = { documentSymbol = 0 }
    local state = { symbols = symbols }
    local function cmd(dispatchers)
        local closing = false
        local next_id = 0
        local srv = {}
        function srv.request(method, _params, handler)
            next_id = next_id + 1
            if method == "initialize" then
                vim.schedule(function()
                    handler(nil, {
                        capabilities = {
                            textDocumentSync = { openClose = true, change = 1 },
                            documentSymbolProvider = true,
                        },
                    })
                end)
            elseif method == "textDocument/documentSymbol" then
                counts.documentSymbol = counts.documentSymbol + 1
                local n = counts.documentSymbol
                local function reply()
                    if opts.respond then
                        handler(opts.respond(n))
                    else
                        handler(nil, state.symbols)
                    end
                end
                if opts.delay then
                    vim.defer_fn(reply, opts.delay)
                else
                    vim.schedule(reply)
                end
            elseif method == "shutdown" then
                vim.schedule(function()
                    handler(nil, nil)
                end)
            end
            return true, next_id
        end
        function srv.notify(method)
            if method == "exit" then
                closing = true
                if dispatchers.on_exit then
                    dispatchers.on_exit(0, 15)
                end
            end
            return true
        end
        function srv.is_closing()
            return closing
        end
        function srv.terminate()
            closing = true
            if dispatchers.on_exit then
                dispatchers.on_exit(0, 15)
            end
        end
        return srv
    end
    return cmd, counts, state
end

local function range(sl, sc, el, ec)
    return { start = { line = sl, character = sc }, ["end"] = { line = el, character = ec } }
end

M.range = range

-- Hierarchical DocumentSymbol[] fixture:
--   MyClass (5)          lines 0..20
--     my_method (6)      lines  2..8
--     other_method (6)   lines 10..15
function M.fixture_tree()
    return {
        {
            name = "MyClass",
            kind = 5,
            range = range(0, 0, 20, 3),
            selectionRange = range(0, 6, 0, 13),
            children = {
                {
                    name = "my_method",
                    kind = 6,
                    range = range(2, 4, 8, 7),
                    selectionRange = range(2, 8, 2, 17),
                },
                {
                    name = "other_method",
                    kind = 6,
                    range = range(10, 4, 15, 7),
                    selectionRange = range(10, 8, 10, 20),
                },
            },
        },
    }
end

return M
