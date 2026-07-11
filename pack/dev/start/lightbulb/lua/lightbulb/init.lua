local M = {}

local api = vim.api

local AUGROUP = "lightbulb"
local METHOD = "textDocument/codeAction"

M.ns = api.nvim_create_namespace("lightbulb")

local defaults = {
    icon = "💡",
    hl = "LightBulbSign",
    sign = true,
    virtual_text = false,
    priority = 40,
    debounce = 100,
    ignore = { clients = {}, ft = {} },
}

local config = vim.deepcopy(defaults)
local configured = false
local enabled = false
local timer = nil
-- bufnr -> { gen = integer, cancel = fun()? }; gen invalidates in-flight
-- responses that cancel_request alone cannot suppress. Tokens come from a
-- module-global monotonic counter: a per-buffer counter would restart at 0
-- when a buffer is re-armed (setup()/disable()+enable()), letting a reply
-- from a torn-down incarnation collide with a fresh generation.
local buffers = {}
local generation = 0

local function next_gen()
    generation = generation + 1
    return generation
end

function M.is_configured()
    return configured
end

function M.get_config()
    return config
end

function M.group_name(buf)
    return AUGROUP .. "." .. buf
end

--- Validate a sign icon: extmark sign_text allows at most 2 display cells.
function M.validate_icon(icon)
    if type(icon) ~= "string" or icon == "" then
        error("lightbulb: icon must be a non-empty string", 0)
    end
    local width = vim.fn.strdisplaywidth(icon)
    if width > 2 then
        error(("lightbulb: icon %q is %d display cells wide, sign_text allows at most 2"):format(icon, width), 0)
    end
    return icon
end

--- Reduce a vim.lsp.buf_request_all results map: bulb iff any client
--- returned a non-empty result. Entries carrying an error count as none.
function M.has_actions(results)
    for _, res in pairs(results or {}) do
        if res.err == nil and type(res.result) == "table" and #res.result > 0 then
            return true
        end
    end
    return false
end

--- Per-client codeAction params: positions in the client's own encoding,
--- context diagnostics for the given 0-based row.
function M.make_params(client, bufnr, row)
    local params = vim.lsp.util.make_range_params(0, client.offset_encoding)
    params.context = {
        diagnostics = vim.lsp.diagnostic.from(vim.diagnostic.get(bufnr, { lnum = row })),
        triggerKind = vim.lsp.protocol.CodeActionTriggerKind.Automatic,
    }
    return params
end

function M.clear(buf)
    if api.nvim_buf_is_valid(buf) then
        api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
    end
    local st = buffers[buf]
    if st then
        st.row = nil
    end
end

--- Render the bulb at a 0-based row. Clamped and pcall'd: the buffer can
--- shrink while a request is in flight.
function M.render(buf, row)
    if not api.nvim_buf_is_valid(buf) then
        return
    end
    M.clear(buf)
    if row < 0 or row >= api.nvim_buf_line_count(buf) then
        return
    end
    if not (config.sign or config.virtual_text) then
        return
    end
    local mark = { priority = config.priority }
    if config.sign then
        mark.sign_text = config.icon
        mark.sign_hl_group = config.hl
    end
    if config.virtual_text then
        mark.virt_text = { { config.icon, config.hl } }
        mark.virt_text_pos = "eol"
    end
    local ok = pcall(api.nvim_buf_set_extmark, buf, M.ns, row, 0, mark)
    local st = buffers[buf]
    if ok and st then
        st.row = row
    end
end

local function ensure_timer()
    if not timer then
        timer = assert(vim.uv.new_timer())
    end
    return timer
end

local function stop_timer()
    if timer then
        timer:stop()
    end
end

local function close_timer()
    if timer then
        timer:stop()
        timer:close()
        timer = nil
    end
end

local function buf_is_current(buf)
    return api.nvim_buf_is_valid(buf) and api.nvim_get_current_buf() == buf
end

local function client_ignored(client)
    return vim.tbl_contains(config.ignore.clients, client.name)
end

local function ft_ignored(buf)
    return vim.tbl_contains(config.ignore.ft, vim.bo[buf].filetype)
end

local function supporting_clients(buf)
    local clients = {}
    for _, client in ipairs(vim.lsp.get_clients({ bufnr = buf, method = METHOD })) do
        if not client_ignored(client) then
            clients[#clients + 1] = client
        end
    end
    return clients
end

-- Fan the codeAction request out to exactly the given clients and aggregate
-- like vim.lsp.buf_request_all: the handler fires once, with a map of
-- client_id -> { err?, result? }, after every client responded.
-- buf_request_all itself is not usable here: it has no per-client filter,
-- so ignored clients would still receive request traffic. Returns a
-- cancel function for the in-flight requests.
local function request_all(buf, clients, row, handler)
    local results = {}
    local pending = {}
    local remaining = #clients
    local function done(client_id, err, result)
        results[client_id] = { err = err, result = result }
        pending[client_id] = nil
        remaining = remaining - 1
        if remaining == 0 then
            handler(results)
        end
    end
    for _, client in ipairs(clients) do
        local ok, request_id = client:request(METHOD, M.make_params(client, buf, row), function(err, result)
            done(client.id, err, result)
        end, buf)
        if ok then
            pending[client.id] = request_id
        else
            done(client.id, { code = -32803, message = "request could not be sent" }, nil)
        end
    end
    return function()
        for client_id, request_id in pairs(pending) do
            local client = vim.lsp.get_client_by_id(client_id)
            if client then
                client:cancel_request(request_id)
            end
        end
    end
end

local function invalidate(buf)
    local st = buffers[buf]
    if not st then
        return
    end
    st.gen = next_gen()
    if st.cancel then
        pcall(st.cancel)
        st.cancel = nil
    end
end

local function request(buf)
    local st = buffers[buf]
    if not st or not buf_is_current(buf) then
        return
    end
    invalidate(buf)
    local clients = supporting_clients(buf)
    if #clients == 0 then
        return
    end
    local gen = st.gen
    local row = api.nvim_win_get_cursor(0)[1] - 1
    st.cancel = request_all(buf, clients, row, function(results)
        local cur = buffers[buf]
        if not cur or cur.gen ~= gen then
            return
        end
        cur.cancel = nil
        if not buf_is_current(buf) then
            return
        end
        if api.nvim_win_get_cursor(0)[1] - 1 ~= row then
            return
        end
        if M.has_actions(results) then
            M.render(buf, row)
        else
            M.clear(buf)
        end
    end)
end

local function on_cursor_moved(buf)
    local st = buffers[buf]
    if not st then
        return
    end
    -- the instant pre-debounce clear applies only when the ROW changed:
    -- column motion inside the rendered row must not blink the bulb; the
    -- debounced re-request still corrects it if the new column's actions
    -- differ (render replaces the extmark in one step, no flicker)
    if st.row ~= nil and st.row ~= api.nvim_win_get_cursor(0)[1] - 1 then
        M.clear(buf)
    end
    invalidate(buf)
    -- captured so the scheduled closure can tell whether an interrupt or a
    -- newer cursor move invalidated it between timer expiry and its turn on
    -- the main loop; request() minting its own generation cannot detect that
    local scheduled_gen = st.gen
    local t = ensure_timer()
    t:stop()
    t:start(config.debounce, 0, function()
        t:stop()
        vim.schedule(function()
            local cur = buffers[buf]
            if not cur or cur.gen ~= scheduled_gen then
                return
            end
            request(buf)
        end)
    end)
end

local function interrupt(buf)
    M.clear(buf)
    invalidate(buf)
    stop_timer()
end

local function teardown(buf)
    if not buffers[buf] then
        return
    end
    invalidate(buf)
    buffers[buf] = nil
    M.clear(buf)
    pcall(api.nvim_del_augroup_by_name, M.group_name(buf))
end

local function attach_buffer(buf)
    if buffers[buf] then
        return
    end
    buffers[buf] = { gen = next_gen() }
    local group = api.nvim_create_augroup(M.group_name(buf), { clear = true })
    api.nvim_create_autocmd("CursorMoved", {
        group = group,
        buffer = buf,
        desc = "lightbulb: clear, then request after debounce",
        callback = function()
            on_cursor_moved(buf)
        end,
    })
    api.nvim_create_autocmd({ "InsertEnter", "BufLeave" }, {
        group = group,
        buffer = buf,
        desc = "lightbulb: clear bulb and pending request",
        callback = function()
            interrupt(buf)
        end,
    })
    api.nvim_create_autocmd("LspDetach", {
        group = group,
        buffer = buf,
        desc = "lightbulb: tear down after the last supporting client detaches",
        callback = function(args)
            local remaining = 0
            for _, client in ipairs(supporting_clients(buf)) do
                if client.id ~= args.data.client_id then
                    remaining = remaining + 1
                end
            end
            if remaining == 0 then
                teardown(buf)
            end
        end,
    })
    api.nvim_create_autocmd("BufWipeout", {
        group = group,
        buffer = buf,
        desc = "lightbulb: tear down on buffer wipeout",
        callback = function()
            teardown(buf)
        end,
    })
end

local function on_attach(args)
    local client = vim.lsp.get_client_by_id(args.data.client_id)
    if not client or not client:supports_method(METHOD, args.buf) then
        return
    end
    if client_ignored(client) or ft_ignored(args.buf) then
        return
    end
    attach_buffer(args.buf)
end

function M.enable()
    if enabled then
        return
    end
    enabled = true
    local group = api.nvim_create_augroup(AUGROUP, { clear = true })
    api.nvim_create_autocmd("LspAttach", {
        group = group,
        desc = "lightbulb: arm buffers with codeAction-capable clients",
        callback = on_attach,
    })
    for _, buf in ipairs(api.nvim_list_bufs()) do
        if api.nvim_buf_is_loaded(buf) and not ft_ignored(buf) and #supporting_clients(buf) > 0 then
            attach_buffer(buf)
        end
    end
end

function M.disable()
    enabled = false
    pcall(api.nvim_del_augroup_by_name, AUGROUP)
    for _, buf in ipairs(vim.tbl_keys(buffers)) do
        teardown(buf)
    end
    close_timer()
end

function M.setup(opts)
    local new_config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
    M.validate_icon(new_config.icon)
    config = new_config
    configured = true
    api.nvim_set_hl(0, "LightBulbSign", { link = "DiagnosticSignHint", default = true })
    if enabled then
        M.disable()
    end
    M.enable()
end

return M
