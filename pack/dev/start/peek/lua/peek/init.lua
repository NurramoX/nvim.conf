local api = vim.api

local M = {}

local AUGROUP = "peek"

local defaults = {
    width = 0.6, -- fraction of the current window
    height = 0.5,
    border = "rounded",
    title = true,
    keys = {
        quit = "q",
        edit = "<C-o>",
        vsplit = "<C-v>",
        split = "<C-x>",
        tabe = "<C-t>",
    },
}

local config = vim.deepcopy(defaults)
local configured = false

-- The single active peek; a second invocation focuses it instead of
-- stacking. { float, buf, origin, uri, enc, keys = { { lhs, snap } },
-- autocmds = { id } }
local active = nil
-- Monotonic token: bumping it orphans any in-flight response, so a hung
-- server can never wedge future peeks.
local generation = 0
local inflight = nil

function M.is_configured()
    return configured
end

function M.get_config()
    return config
end

--- Normalize an LSP definition response: bare Location, Location[] or
--- LocationLink[] -> { uri, range } from the FIRST location, preferring
--- targetSelectionRange (the name token) over targetRange. nil when empty.
function M.normalize(result)
    if result == nil or result == vim.NIL then
        return nil
    end
    local loc = result
    if vim.islist(result) then
        -- vim.islist({}) == true: emptiness first
        if result[1] == nil then
            return nil
        end
        loc = result[1]
    end
    if type(loc) ~= "table" then
        return nil
    end
    local uri = loc.targetUri or loc.uri
    local range = loc.targetSelectionRange or loc.targetRange or loc.range
    if uri == nil or range == nil then
        return nil
    end
    return { uri = uri, range = range }
end

--- Pick the first non-empty normalized result from a buf_request_all
--- results map, iterating client ids in sorted order so the choice is
--- deterministic. Returns (location?, client_id?, first_err?).
function M.pick(results)
    local ids = vim.tbl_keys(results or {})
    table.sort(ids)
    local first_err
    for _, id in ipairs(ids) do
        local res = results[id]
        if res.err ~= nil then
            first_err = first_err or res.err
        else
            local loc = M.normalize(res.result)
            if loc ~= nil then
                return loc, id, nil
            end
        end
    end
    return nil, nil, first_err
end

--- LSP character offset -> byte column for nvim_win_set_cursor.
function M.byte_col(line, encoding, character)
    if character == nil or character <= 0 then
        return 0
    end
    local ok, col = pcall(vim.str_byteindex, line, encoding, character, false)
    return ok and col or math.min(#line, character)
end

--- Cursor-relative float geometry: fractions of the origin window, height
--- clamped to the free rows on the chosen side, anchor flipped south when
--- the space below the cursor is the smaller side and cannot fit.
function M.float_geometry(opts)
    local width = math.max(20, math.floor(opts.win_width * opts.width_frac))
    local height = math.max(3, math.floor(opts.win_height * opts.height_frac))
    local above = opts.winline - 1
    local below = opts.win_height - opts.winline
    if below >= height or below >= above then
        return { anchor = "NW", row = 1, width = width, height = math.max(1, math.min(height, below)) }
    end
    return { anchor = "SW", row = 0, width = width, height = math.max(1, math.min(height, above)) }
end

-- Compare via vim.keycode on the printable lhs: get_keymap's lhsraw holds
-- the UNSIMPLIFIED internal encoding for modifier keys (<80><fc>..), which
-- never equals the simplified bytes vim.keycode produces.
local function snapshot_key(buf, lhs)
    local want = vim.keycode(lhs)
    for _, map in ipairs(api.nvim_buf_get_keymap(buf, "n")) do
        if vim.keycode(map.lhs) == want then
            return map
        end
    end
    return nil
end

local function restore_key(buf, snap)
    if snap == nil or not api.nvim_buf_is_valid(buf) then
        return
    end
    -- get_keymap flags come back as 0/1 integers; Lua mappings have
    -- rhs = nil and a callback function reference instead
    pcall(api.nvim_buf_set_keymap, buf, "n", snap.lhs, snap.rhs or "", {
        callback = snap.callback,
        noremap = snap.noremap == 1,
        silent = snap.silent == 1,
        nowait = snap.nowait == 1,
        expr = snap.expr == 1,
        desc = snap.desc,
    })
end

--- Idempotent teardown, reachable from every death path: quit key, jump
--- keys, WinClosed (user :q), BufWipeout, and a re-setup.
function M.close()
    local s = active
    if s == nil then
        return
    end
    active = nil
    for _, id in ipairs(s.autocmds) do
        pcall(api.nvim_del_autocmd, id)
    end
    for _, k in ipairs(s.keys) do
        if api.nvim_buf_is_valid(s.buf) then
            pcall(api.nvim_buf_del_keymap, s.buf, "n", k.lhs)
            restore_key(s.buf, k.snap)
        end
    end
    if api.nvim_win_is_valid(s.float) then
        pcall(api.nvim_win_close, s.float, true)
    end
end

-- Land in the current window at a (1-based row, byte col) position of the
-- target buffer, with jumplist and tagstack entries set NOW — not at
-- response time. Mirrors vim.lsp.util.show_document's focus branch, which
-- is not usable directly: its tagstack read of expand("<cword>") throws
-- E348 when the pre-jump cursor sits on an empty line (e.g. a fresh tab).
local function land(bufnr, row, col)
    api.nvim_cmd({ cmd = "normal", bang = true, args = { "m'" } }, {})
    local from = vim.fn.getpos(".")
    from[1] = api.nvim_get_current_buf()
    local ok_name, tagname = pcall(vim.fn.expand, "<cword>")
    if ok_name and tagname ~= "" then
        pcall(vim.fn.settagstack, api.nvim_get_current_win(),
            { items = { { tagname = tagname, from = from } } }, "t")
    end
    vim.bo[bufnr].buflisted = true
    api.nvim_win_set_buf(0, bufnr)
    pcall(api.nvim_win_set_cursor, 0, { row, col })
    -- open folds at the landing point, like show_document does
    api.nvim_cmd({ cmd = "normal", bang = true, args = { "zv" } }, {})
end

-- Jump out of the peek: land on the float's LIVE cursor (scrolling inside
-- the float moves the jump target). `open` is a split direction
-- (left/right/above/below), "tab", or nil for the origin window itself.
local function jump(open)
    local s = active
    if s == nil then
        return
    end
    local pos = api.nvim_win_get_cursor(s.float)
    local target = s.buf
    local origin = s.origin
    M.close()
    if api.nvim_win_is_valid(origin) then
        api.nvim_set_current_win(origin)
    end
    if open == "tab" then
        -- no Lua API opens a new tabpage
        vim.cmd.tabnew()
    elseif open ~= nil then
        api.nvim_open_win(0, true, { split = open, win = 0 })
    end
    land(target, pos[1], pos[2])
end

local actions = {
    quit = function()
        M.close()
    end,
    edit = function()
        jump(nil)
    end,
    vsplit = function()
        jump(vim.o.splitright and "right" or "left")
    end,
    split = function()
        jump(vim.o.splitbelow and "below" or "above")
    end,
    tabe = function()
        jump("tab")
    end,
}

local function apply_keys(s)
    for name, lhs in pairs(config.keys) do
        if actions[name] ~= nil and type(lhs) == "string" and lhs ~= "" then
            s.keys[#s.keys + 1] = { lhs = lhs, snap = snapshot_key(s.buf, lhs) }
            vim.keymap.set("n", lhs, function()
                -- buffer-local maps are live in EVERY window showing the
                -- target buffer (same-buffer peek); outside the float the
                -- key must behave as if unmapped
                if active == nil or api.nvim_get_current_win() ~= s.float then
                    api.nvim_feedkeys(vim.keycode(lhs), "n", false)
                    return
                end
                actions[name]()
            end, { buffer = s.buf, nowait = true, desc = "peek: " .. name })
        end
    end
end

local function open_float(loc, client_id, origin)
    local client = vim.lsp.get_client_by_id(client_id)
    local enc = client and client.offset_encoding or "utf-16"
    local target = vim.uri_to_bufnr(loc.uri)
    if not api.nvim_buf_is_loaded(target) then
        vim.fn.bufload(target)
    end
    -- never bufhidden=wipe: force-closing a wiped modified buffer silently
    -- destroys edits made inside the float

    local geo = M.float_geometry({
        win_width = api.nvim_win_get_width(origin),
        win_height = api.nvim_win_get_height(origin),
        winline = vim.fn.winline(),
        width_frac = config.width,
        height_frac = config.height,
    })
    local title
    if config.title and config.border ~= "none" then
        local name = api.nvim_buf_get_name(target)
        if name ~= "" then
            title = vim.fs.relpath(vim.fn.getcwd(), name) or name
        else
            title = "[No Name]"
        end
    end
    local float = api.nvim_open_win(target, true, {
        relative = "cursor",
        row = geo.row,
        col = 0,
        width = geo.width,
        height = geo.height,
        anchor = geo.anchor,
        border = config.border,
        style = "minimal",
        title = title,
        title_pos = title ~= nil and "center" or nil,
        zindex = 50,
    })
    -- window-local only; the buffer is the user's real file. number opts
    -- mirror the ORIGIN window's local values, not the globals
    api.nvim_set_option_value("number", vim.wo[origin].number, { scope = "local", win = float })
    api.nvim_set_option_value("relativenumber", vim.wo[origin].relativenumber, { scope = "local", win = float })
    api.nvim_set_option_value("cursorline", true, { scope = "local", win = float })

    -- all fallible work happens before the keymaps: a stale server range
    -- must never strand a float without its quit key
    local row = math.min(loc.range.start.line + 1, api.nvim_buf_line_count(target))
    local text = api.nvim_buf_get_lines(target, row - 1, row, false)[1] or ""
    pcall(api.nvim_win_set_cursor, float, { row, M.byte_col(text, enc, loc.range.start.character) })

    local s = { float = float, buf = target, origin = origin, uri = loc.uri, enc = enc, keys = {}, autocmds = {} }
    active = s
    apply_keys(s)
    s.autocmds[#s.autocmds + 1] = api.nvim_create_autocmd("WinClosed", {
        group = AUGROUP,
        pattern = tostring(float),
        once = true,
        desc = "peek: clean up when the float dies by any means",
        callback = M.close,
    })
    s.autocmds[#s.autocmds + 1] = api.nvim_create_autocmd("BufWipeout", {
        group = AUGROUP,
        buffer = target,
        once = true,
        desc = "peek: clean up when the target buffer is wiped",
        callback = M.close,
    })
end

local function peek(method, label)
    if active ~= nil then
        if api.nvim_win_is_valid(active.float) then
            api.nvim_set_current_win(active.float)
            return
        end
        M.close()
    end
    generation = generation + 1
    local gen = generation
    if inflight ~= nil then
        pcall(inflight)
        inflight = nil
    end
    local buf = api.nvim_get_current_buf()
    if #vim.lsp.get_clients({ bufnr = buf, method = method }) == 0 then
        vim.notify(("peek: no attached client supports %s"):format(method), vim.log.levels.INFO)
        return
    end
    local origin = api.nvim_get_current_win()
    inflight = vim.lsp.buf_request_all(buf, method, function(client)
        return vim.lsp.util.make_position_params(0, client.offset_encoding)
    end, function(results)
        if gen ~= generation then
            return
        end
        inflight = nil
        local loc, client_id, err = M.pick(results)
        if loc == nil then
            if err ~= nil then
                vim.notify(("peek: %s"):format(err.message or vim.inspect(err)), vim.log.levels.WARN)
            else
                vim.notify(("peek: no %s found"):format(label), vim.log.levels.INFO)
            end
            return
        end
        -- the user moved on while the server was thinking
        if not api.nvim_win_is_valid(origin) or api.nvim_get_current_win() ~= origin then
            return
        end
        open_float(loc, client_id, origin)
    end)
end

function M.definition()
    peek("textDocument/definition", "definition")
end

function M.type_definition()
    peek("textDocument/typeDefinition", "type definition")
end

function M.setup(opts)
    M.close()
    config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
    configured = true
    api.nvim_create_augroup(AUGROUP, { clear = true })
end

-- Test introspection.
function M._active()
    return active
end

return M
