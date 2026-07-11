-- Shared test helpers. Loaded via dofile() from each *_spec.lua after the
-- spec has prepended the plugin root to runtimepath.
local M = {}

M.count = 0
M.failures = 0

function M.ok(cond, msg)
    M.count = M.count + 1
    if cond then
        print(("ok %d - %s"):format(M.count, msg))
    else
        M.failures = M.failures + 1
        print(("not ok %d - %s"):format(M.count, msg))
        print(debug.traceback("", 2))
    end
end

function M.eq(expected, actual, msg)
    M.ok(
        vim.deep_equal(expected, actual),
        ("%s [expected %s, got %s]"):format(msg, vim.inspect(expected), vim.inspect(actual))
    )
end

function M.finish()
    if M.failures > 0 then
        print(("FAILED: %d of %d assertions"):format(M.failures, M.count))
        os.exit(1)
    end
    print(("PASSED: %d assertions"):format(M.count))
    os.exit(0)
end

--- Buffer with the given lines, made current.
function M.make_buf(lines)
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_set_current_buf(buf)
    return buf
end

--- In-process mock LSP server (vim.lsp.start with cmd = function(dispatchers)).
--- opts.actions: list | fun(params) -> list, result for textDocument/codeAction
--- opts.delay: ms to defer the codeAction response
--- opts.position_encoding: server-announced positionEncoding capability
--- Returns cmd function and a stats table (request count, last params seen).
function M.server(opts)
    opts = opts or {}
    local stats = { codeaction_requests = 0, last_params = nil }
    local cmd = function(dispatchers)
        local closing = false
        local next_id = 0
        local srv = {}
        function srv.request(method, params, callback, notify_reply_callback)
            next_id = next_id + 1
            local id = next_id
            if notify_reply_callback then
                notify_reply_callback(id)
            end
            if method == "initialize" then
                callback(nil, {
                    capabilities = {
                        codeActionProvider = true,
                        positionEncoding = opts.position_encoding,
                    },
                })
            elseif method == "shutdown" then
                callback(nil, nil)
            elseif method == "textDocument/codeAction" then
                stats.codeaction_requests = stats.codeaction_requests + 1
                stats.last_params = params
                local result = opts.actions or {}
                if type(result) == "function" then
                    result = result(params)
                end
                local function reply()
                    callback(nil, result)
                end
                if opts.delay and opts.delay > 0 then
                    vim.defer_fn(reply, opts.delay)
                else
                    reply()
                end
            else
                callback(nil, nil)
            end
            return true, id
        end
        function srv.notify(method, _)
            if method == "exit" then
                closing = true
                dispatchers.on_exit(0, 15)
            end
            return true
        end
        function srv.is_closing()
            return closing
        end
        function srv.terminate()
            closing = true
            dispatchers.on_exit(0, 15)
        end
        return srv
    end
    return cmd, stats
end

--- Start a mock server attached to buf; wait for it to initialize.
function M.start(name, buf, opts)
    local cmd, stats = M.server(opts)
    local id = vim.lsp.start({ name = name, cmd = cmd }, { bufnr = buf })
    assert(id, "vim.lsp.start failed for " .. name)
    local initialized = vim.wait(2000, function()
        local client = vim.lsp.get_client_by_id(id)
        return client ~= nil and client.initialized == true and vim.lsp.buf_is_attached(buf, id)
    end, 10)
    assert(initialized, "mock server " .. name .. " did not initialize")
    return id, stats
end

--- Move cursor (1-based row) and fire the buffer-local CursorMoved autocmd,
--- which headless -l scripts do not fire on their own.
function M.move(buf, row, col)
    vim.api.nvim_win_set_cursor(0, { row, col or 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
end

function M.marks(buf, ns)
    return vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
end

--- Wait until the namespace holds exactly n extmarks; return them.
function M.wait_marks(buf, ns, n, timeout)
    vim.wait(timeout or 1000, function()
        return #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}) == n
    end, 10)
    return M.marks(buf, ns)
end

function M.group_exists(name)
    return (pcall(vim.api.nvim_get_autocmds, { group = name }))
end

return M
