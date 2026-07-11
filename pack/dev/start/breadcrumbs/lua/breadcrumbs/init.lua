local kinds = require("breadcrumbs.kinds")
local render = require("breadcrumbs.render")

local M = {}

local AUGROUP = "Breadcrumbs"
local METHOD = vim.lsp.protocol.Methods.textDocument_documentSymbol

local defaults = {
    separator = " › ",
    show_file = true,
    folder_level = 1, -- parent dirs before the filename; 0 = filename only
    request_debounce = 500, -- ms, didChange -> re-request
    max_width_ratio = 0.9, -- of window width, then head-truncate with "…"
    ignore_ft = {},
    kinds = nil, -- optional per-kind { icon, hl } override table
}

local config = vim.deepcopy(defaults)
local kind_table = kinds.defaults
local configured = false
local enabled = false

-- cache[bufnr] = { client_id, symbols = <raw result> | nil, timer = uv_timer | nil }
local cache = {}

local function buf_group(buf)
    return AUGROUP .. buf
end

local function buf_applicable(buf)
    return vim.api.nvim_buf_is_loaded(buf)
        and vim.bo[buf].buftype == ""
        and not vim.tbl_contains(config.ignore_ft, vim.bo[buf].filetype)
end

local function is_float(win)
    return vim.api.nvim_win_get_config(win).relative ~= ""
end

local function get_local_winbar(win)
    local ok, value = pcall(vim.api.nvim_get_option_value, "winbar", { win = win, scope = "local" })
    return ok and value or ""
end

-- A window carries our bar if we marked it, or if it inherited a string we
-- built (:split copies the window-local winbar but nvim_open_win copies no
-- window vars, so the marker alone is not enough).
local function is_ours(win)
    return vim.w[win].breadcrumbs_set == true
        or get_local_winbar(win):find("%#Breadcrumbs", 1, true) ~= nil
end

-- winbar is a global-local window option: scope = "local" is mandatory or
-- the global value gets set too (a winbar in every window). pcall guards
-- degenerate layouts (e.g. height-1 windows).
local function set_winbar(win, str)
    pcall(vim.api.nvim_set_option_value, "winbar", str, { scope = "local", win = win })
    vim.w[win].breadcrumbs_set = true
end

local function clear_winbar(win)
    pcall(vim.api.nvim_set_option_value, "winbar", "", { scope = "local", win = win })
    vim.w[win].breadcrumbs_set = nil
end

local function render_window(win)
    if not enabled or not vim.api.nvim_win_is_valid(win) or is_float(win) then
        return
    end
    local buf = vim.api.nvim_win_get_buf(win)
    local entry = cache[buf]
    if entry == nil or not buf_applicable(buf) then
        return
    end
    local line0 = vim.api.nvim_win_get_cursor(win)[1] - 1
    local path = render.resolve(entry.symbols or {}, line0)
    local segments = {}
    if config.show_file then
        local name = vim.api.nvim_buf_get_name(buf)
        if name ~= "" then
            vim.list_extend(segments, render.file_segments(vim.fs.normalize(name), config.folder_level))
        end
    end
    vim.list_extend(segments, render.symbol_segments(path, kind_table))
    local str = render.build(segments, {
        separator = config.separator,
        max_width = math.floor(vim.api.nvim_win_get_width(win) * config.max_width_ratio),
    })
    set_winbar(win, str)
end

local function render_current(buf)
    local win = vim.api.nvim_get_current_win()
    if vim.api.nvim_win_get_buf(win) == buf then
        render_window(win)
    end
end

local function request(buf)
    local entry = cache[buf]
    if not enabled or entry == nil then
        return
    end
    local client = vim.lsp.get_client_by_id(entry.client_id)
    if client == nil or client:is_stopped() then
        return
    end
    client:request(METHOD, { textDocument = vim.lsp.util.make_text_document_params(buf) },
        function(err, result, ctx)
            -- Stale-while-revalidate applies to errors only; a successful
            -- null result is the LSP shape for "no symbols" and must clear
            -- the cached tree, or deleted symbols linger forever.
            if err ~= nil then
                return
            end
            if not enabled or not vim.api.nvim_buf_is_loaded(ctx.bufnr) then
                return
            end
            local e = cache[ctx.bufnr]
            if e == nil then
                return
            end
            if result == nil or result == vim.NIL then
                result = {}
            end
            e.symbols = result
            render_current(ctx.bufnr)
        end, buf)
end

local function stop_timer(entry)
    local t = entry.timer
    entry.timer = nil
    if t ~= nil and not t:is_closing() then
        t:stop()
        t:close()
    end
end

-- One-shot debounce per buffer. No pending flag: a new didChange replaces
-- the timer, and an in-flight request never blocks future refreshes.
local function schedule_refresh(buf)
    local entry = cache[buf]
    if entry == nil then
        return
    end
    stop_timer(entry)
    local t = vim.uv.new_timer()
    entry.timer = t
    t:start(config.request_debounce, 0, function()
        vim.schedule(function()
            local e = cache[buf]
            if e == nil or e.timer ~= t then
                -- superseded or cleaned up; cleanup already closed the timer
                if not t:is_closing() then
                    t:stop()
                    t:close()
                end
                return
            end
            stop_timer(e)
            if vim.api.nvim_buf_is_loaded(buf) then
                request(buf)
            end
        end)
    end)
end

local function cleanup_buffer(buf, clear_windows)
    local entry = cache[buf]
    if entry == nil then
        return
    end
    stop_timer(entry)
    cache[buf] = nil
    pcall(vim.api.nvim_del_augroup_by_name, buf_group(buf))
    if clear_windows then
        for _, win in ipairs(vim.api.nvim_list_wins()) do
            if vim.api.nvim_win_get_buf(win) == buf and is_ours(win) then
                clear_winbar(win)
            end
        end
    end
end

local function attach_buffer(buf, client)
    if cache[buf] ~= nil or not buf_applicable(buf) then
        return
    end
    cache[buf] = { client_id = client.id }
    local group = vim.api.nvim_create_augroup(buf_group(buf), { clear = true })
    vim.api.nvim_create_autocmd("CursorMoved", {
        group = group,
        buffer = buf,
        desc = "Breadcrumbs: re-resolve path from cache",
        callback = function()
            render_current(buf)
        end,
    })
    -- LspNotify fires for every notification from every client; the
    -- method + client_id filter is mandatory.
    vim.api.nvim_create_autocmd("LspNotify", {
        group = group,
        buffer = buf,
        desc = "Breadcrumbs: debounced documentSymbol refresh",
        callback = function(args)
            local entry = cache[buf]
            if entry ~= nil
                and args.data.method == "textDocument/didChange"
                and args.data.client_id == entry.client_id then
                schedule_refresh(buf)
            end
        end,
    })
    request(buf)
end

-- Window hygiene on WinNew/WinEnter/BufWinEnter: floats never keep a bar
-- (they inherit the window-local winbar from the window they were opened
-- from — WinNew is required for enter=false floats, which fire neither
-- WinEnter nor BufWinEnter), windows showing unattached buffers get
-- inherited bars cleared, and the current window showing an attached
-- buffer is (re-)rendered.
local function on_win_event()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
        if is_float(win) then
            if is_ours(win) then
                clear_winbar(win)
            end
        elseif cache[vim.api.nvim_win_get_buf(win)] == nil and is_ours(win) then
            clear_winbar(win)
        end
    end
    render_window(vim.api.nvim_get_current_win())
end

function M.enable()
    if enabled then
        return
    end
    enabled = true
    local group = vim.api.nvim_create_augroup(AUGROUP, { clear = true })
    vim.api.nvim_create_autocmd("LspAttach", {
        group = group,
        desc = "Breadcrumbs: adopt first documentSymbol-capable client",
        callback = function(args)
            if cache[args.buf] ~= nil then
                return
            end
            local client = vim.lsp.get_clients({ bufnr = args.buf, method = METHOD })[1]
            if client ~= nil then
                attach_buffer(args.buf, client)
            end
        end,
    })
    vim.api.nvim_create_autocmd("LspDetach", {
        group = group,
        desc = "Breadcrumbs: drop cache and clear winbars",
        callback = function(args)
            local entry = cache[args.buf]
            if entry ~= nil and entry.client_id == args.data.client_id then
                cleanup_buffer(args.buf, true)
            end
        end,
    })
    vim.api.nvim_create_autocmd({ "WinNew", "WinEnter", "BufWinEnter" }, {
        group = group,
        desc = "Breadcrumbs: window hygiene",
        callback = on_win_event,
    })
    vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
        group = group,
        desc = "Breadcrumbs: drop per-buffer state",
        callback = function(args)
            cleanup_buffer(args.buf, false)
        end,
    })
    -- Adopt buffers whose client attached while we were disabled.
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buf) and cache[buf] == nil then
            local client = vim.lsp.get_clients({ bufnr = buf, method = METHOD })[1]
            if client ~= nil then
                attach_buffer(buf, client)
            end
        end
    end
    render_window(vim.api.nvim_get_current_win())
end

function M.disable()
    if not enabled then
        return
    end
    enabled = false
    for _, win in ipairs(vim.api.nvim_list_wins()) do
        if is_ours(win) then
            clear_winbar(win)
        end
    end
    for buf, entry in pairs(cache) do
        stop_timer(entry)
        pcall(vim.api.nvim_del_augroup_by_name, buf_group(buf))
    end
    cache = {}
    pcall(vim.api.nvim_del_augroup_by_name, AUGROUP)
end

function M.toggle()
    if enabled then
        M.disable()
    else
        M.enable()
    end
end

function M.setup(opts)
    configured = true
    config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
    kind_table = kinds.merge(config.kinds)
    kinds.apply_highlights(kind_table, config.kinds)
    M.enable()
end

function M.did_setup()
    return configured
end

-- Internal state accessor for the test suite; not part of the public API.
function M._debug()
    return { config = config, cache = cache, enabled = enabled, kinds = kind_table }
end

return M
