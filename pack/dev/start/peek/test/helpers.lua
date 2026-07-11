-- Shared test helpers: plain assertions (nonzero exit on failure) and an
-- in-process mock LSP server (cmd = function(dispatchers)) answering
-- textDocument/definition. No network, no external binaries.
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

--- In-process mock LSP server.
--- opts.locations: definition result (list/table/nil) | fun(params) -> result
--- opts.error: respond with this error object instead
--- opts.withhold: never answer definition requests (hung-server simulation)
--- Returns (cmd, stats) where stats counts definition requests.
function M.server(opts)
    opts = opts or {}
    local stats = { definition_requests = 0, last_params = nil }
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
                callback(nil, { capabilities = { definitionProvider = true } })
            elseif method == "shutdown" then
                callback(nil, nil)
            elseif method == "textDocument/definition" then
                stats.definition_requests = stats.definition_requests + 1
                stats.last_params = params
                if opts.withhold then
                    return true, id
                end
                if opts.error then
                    callback(opts.error, nil)
                    return true, id
                end
                local result = opts.locations
                if type(result) == "function" then
                    result = result(params)
                end
                callback(nil, result)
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

--- Start a mock server attached to buf; wait until initialized.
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

--- Write a definition-target fixture file and return its path.
function M.fixture_file(lines)
    local path = vim.fn.tempname() .. "_target.lua"
    vim.fn.writefile(lines, path)
    return path
end

--- LocationLink[] into `path` with the given selection start.
function M.link_to(path, line0, char0)
    return {
        {
            targetUri = vim.uri_from_fname(path),
            targetRange = {
                start = { line = line0, character = 0 },
                ["end"] = { line = line0 + 2, character = 0 },
            },
            targetSelectionRange = {
                start = { line = line0, character = char0 },
                ["end"] = { line = line0, character = char0 + 5 },
            },
        },
    }
end

--- Wait for the active peek float; returns the state table or nil.
function M.wait_peek(peek, timeout)
    vim.wait(timeout or 2000, function()
        return peek._active() ~= nil
    end, 10)
    return peek._active()
end

--- Collect vim.notify calls; returns the log and a restore function.
function M.capture_notify()
    local log = {}
    local orig = vim.notify
    vim.notify = function(msg, level)
        log[#log + 1] = { msg = msg, level = level }
    end
    return log, function()
        vim.notify = orig
    end
end

return M
