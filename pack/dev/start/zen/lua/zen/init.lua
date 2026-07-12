local M = {}

-- session counts close events: a teardown scheduled by WinClosed only runs
-- if no newer close/open happened in between (guards same-tick :q + reopen)
local state = { win = nil, backdrop = nil, augroup = nil, origin = nil, session = 0 }

local function is_open()
    return state.win ~= nil and vim.api.nvim_win_is_valid(state.win)
end

local function win_layout()
    local width = math.max(1, math.min(80, vim.o.columns - 4))
    return {
        relative = "editor",
        width = width,
        height = math.max(1, vim.o.lines - vim.o.cmdheight - 3),
        col = math.floor((vim.o.columns - width) / 2),
        row = 1,
        style = "minimal",
        border = "none",
        zindex = 40,
    }
end

local function backdrop_layout()
    return {
        relative = "editor",
        width = vim.o.columns,
        height = vim.o.lines,
        col = 0,
        row = 0,
        style = "minimal",
        border = "none",
        focusable = false,
        zindex = 39,
    }
end

-- Carry the reading position in the float back to the window zen was opened
-- from, so closing zen resumes where the user left off
local function sync_origin_cursor()
    if not (is_open() and state.origin and vim.api.nvim_win_is_valid(state.origin)) then
        return
    end
    if vim.api.nvim_win_get_buf(state.origin) ~= vim.api.nvim_win_get_buf(state.win) then
        return
    end
    pcall(vim.api.nvim_win_set_cursor, state.origin, vim.api.nvim_win_get_cursor(state.win))
end

function M.close()
    state.session = state.session + 1
    if state.augroup then
        pcall(vim.api.nvim_del_augroup_by_id, state.augroup)
        state.augroup = nil
    end
    sync_origin_cursor()
    for _, key in ipairs({ "win", "backdrop" }) do
        if state[key] and vim.api.nvim_win_is_valid(state[key]) then
            vim.api.nvim_win_close(state[key], true)
        end
        state[key] = nil
    end
    state.origin = nil
end

function M.open()
    if is_open() then
        return
    end
    if vim.fn.getcmdwintype() ~= "" then
        return
    end
    if vim.api.nvim_win_get_config(0).relative ~= "" then
        vim.notify("zen: cannot open from a floating window", vim.log.levels.WARN)
        return
    end
    -- Reclaim leftovers from a session whose zen window died without cleanup
    -- (is_open() is false but a backdrop may still be on screen)
    M.close()

    state.origin = vim.api.nvim_get_current_win()

    -- Backdrop: an empty float under the zen window whose space-filled cells
    -- hide the regular windows, so only the zen float is visible
    local backdrop_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[backdrop_buf].bufhidden = "wipe"
    state.backdrop = vim.api.nvim_open_win(backdrop_buf, false, backdrop_layout())
    vim.wo[state.backdrop].winhighlight = "NormalFloat:Normal"

    state.win = vim.api.nvim_open_win(vim.api.nvim_get_current_buf(), true, win_layout())
    local wo = vim.wo[state.win][0]
    wo.wrap = true
    wo.linebreak = true
    wo.breakindent = true
    wo.winhighlight = "NormalFloat:Normal"

    local session = state.session
    state.augroup = vim.api.nvim_create_augroup("zen", { clear = true })
    vim.api.nvim_create_autocmd("WinClosed", {
        desc = "Tear down the backdrop when the zen window closes externally (:q, :close)",
        group = state.augroup,
        pattern = tostring(state.win),
        callback = function()
            sync_origin_cursor()
            state.win = nil
            -- Deferred: closing other windows is not allowed while one is
            -- closing. Skipped if a newer session opened in the meantime.
            vim.schedule(function()
                if state.session == session then
                    M.close()
                end
            end)
        end,
    })
    vim.api.nvim_create_autocmd("WinEnter", {
        desc = "Close zen when focus moves to another window (<C-w>w, tab switch, pickers)",
        group = state.augroup,
        callback = function()
            if vim.fn.getcmdwintype() ~= "" then
                return
            end
            if vim.api.nvim_get_current_win() ~= state.win then
                M.close()
            end
        end,
    })
    vim.api.nvim_create_autocmd("VimResized", {
        desc = "Re-center the zen window when the terminal resizes",
        group = state.augroup,
        callback = function()
            if is_open() then
                vim.api.nvim_win_set_config(state.win, win_layout())
            end
            if state.backdrop and vim.api.nvim_win_is_valid(state.backdrop) then
                vim.api.nvim_win_set_config(state.backdrop, backdrop_layout())
            end
        end,
    })
end

function M.toggle()
    if is_open() then
        M.close()
    else
        M.open()
    end
end

return M
