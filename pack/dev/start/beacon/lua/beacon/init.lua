local api = vim.api

local M = {}

local defaults = {
    min_jump = 10,
    frequency = 7,
    interval = 60,
}

M.config = vim.deepcopy(defaults)

local configured = false

-- The single active flash; a new flash cancels this one first.
local active = { win = nil, timer = nil }

-- Per-window last-position cache: cache[winid] = { line = n, buf = b }.
local cache = {}

function M.is_configured()
    return configured
end

-- Display-cell width of the flash: display cells (not bytes), clamped to
-- max_width, floor of 1 (width = 0 is a hard error in nvim_open_win and we
-- still flash on empty lines).
function M.compute_width(line, max_width)
    local width = vim.fn.strdisplaywidth(line)
    if max_width then
        width = math.min(width, max_width)
    end
    return math.max(width, 1)
end

-- Number of ticks until winblend reaches 100 from start_blend, ramping by
-- frequency per tick.
function M.ticks_to_close(frequency, start_blend)
    return math.ceil((100 - start_blend) / frequency)
end

-- entry is the cached { line, buf } for the window (nil on the first event,
-- which only seeds the cache); a buffer change resets without flashing.
function M.is_big_jump(entry, buf, line, min_jump)
    if entry == nil then
        return false
    end
    if entry.buf ~= buf then
        return false
    end
    return math.abs(line - entry.line) > min_jump
end

local function stop_timer(timer)
    if timer and not timer:is_closing() then
        timer:stop()
        timer:close()
    end
end

local function finish(win, timer)
    stop_timer(timer)
    if win and api.nvim_win_is_valid(win) then
        api.nvim_win_close(win, true)
    end
    if active.timer == timer then
        active.win = nil
        active.timer = nil
    end
end

function M.flash(win)
    win = (win == nil or win == 0) and api.nvim_get_current_win() or win
    if not api.nvim_win_is_valid(win) then
        return
    end
    finish(active.win, active.timer)

    local row = api.nvim_win_get_cursor(win)[1]
    local buf = api.nvim_win_get_buf(win)
    local line = api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ""
    -- strdisplaywidth resolves tabs against the current buffer's 'tabstop';
    -- for the manual flash(win) path that buffer is not necessarily the
    -- target's, so measure inside the target window's context
    local width = api.nvim_win_call(win, function()
        return M.compute_width(line, api.nvim_win_get_width(win))
    end)

    local fbuf = api.nvim_create_buf(false, true)
    -- scratch buffers default to bufhidden = "hide": without "wipe" every
    -- flash leaks a hidden buffer
    vim.bo[fbuf].bufhidden = "wipe"
    local float = api.nvim_open_win(fbuf, false, {
        relative = "win",
        win = win,
        bufpos = { row - 1, 0 },
        -- omitted row/col default to row = 1: the flash would land one line
        -- below the text
        row = 0,
        col = 0,
        height = 1,
        width = width,
        anchor = "NW",
        focusable = false,
        noautocmd = true,
        border = "none",
        style = "minimal",
    })
    vim.bo[fbuf].filetype = "beacon"
    vim.wo[float].winhighlight = "NormalFloat:BeaconFlash"
    -- floats inherit 'winblend' from the current window; a user value would
    -- shorten or kill the fade
    vim.wo[float].winblend = 0

    local timer = assert(vim.uv.new_timer())
    active.win = float
    active.timer = timer
    -- schedule_wrap is mandatory: nvim_win_close and option access raise
    -- E5560 in fast event context
    timer:start(0, M.config.interval, vim.schedule_wrap(function()
        if not api.nvim_win_is_valid(float) then
            -- float closed externally: stop and close the timer too (lspsaga
            -- only returns here, leaving the timer firing forever)
            finish(float, timer)
            return
        end
        local blend = math.min(vim.wo[float].winblend + M.config.frequency, 100)
        vim.wo[float].winblend = blend
        if blend >= 100 then
            finish(float, timer)
        end
    end))
end

local function on_cursor_moved()
    local win = api.nvim_get_current_win()
    local buf = api.nvim_get_current_buf()
    local line = api.nvim_win_get_cursor(win)[1]
    if M.is_big_jump(cache[win], buf, line, M.config.min_jump) then
        M.flash(win)
    end
    cache[win] = { line = line, buf = buf }
end

local function define_highlight()
    api.nvim_set_hl(0, "BeaconFlash", { bg = "#c43963", default = true })
end

local function is_integer(v)
    return type(v) == "number" and v % 1 == 0
end

-- Degenerate fade values would leak the float and timer: frequency <= 0
-- never reaches the blend >= 100 close branch, and interval 0 makes
-- timer:start() a one-shot in libuv, stalling the fade mid-ramp. Reject
-- them before touching any state, so a failed setup leaves the module
-- unconfigured and the entry file still applies working defaults.
local function validate(opts)
    vim.validate("opts", opts, "table")
    vim.validate("opts.min_jump", opts.min_jump, function(v)
        return is_integer(v) and v >= 0
    end, true, "non-negative integer")
    vim.validate("opts.frequency", opts.frequency, function(v)
        return is_integer(v) and v >= 1
    end, true, "positive integer")
    vim.validate("opts.interval", opts.interval, function(v)
        return is_integer(v) and v >= 1
    end, true, "positive integer")
end

function M.setup(opts)
    opts = opts or {}
    validate(opts)
    configured = true
    M.config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts)

    define_highlight()

    local group = api.nvim_create_augroup("beacon", { clear = true })
    api.nvim_create_autocmd("CursorMoved", {
        group = group,
        desc = "Flash the landing line after a big jump",
        callback = on_cursor_moved,
    })
    api.nvim_create_autocmd("WinClosed", {
        group = group,
        desc = "Drop the closed window's last-position cache entry",
        callback = function(ev)
            cache[tonumber(ev.match)] = nil
            -- WinClosed does not fire for windows closed inside another
            -- non-nested autocmd; sweep dead entries so the cache stays
            -- bounded over long sessions
            for w in pairs(cache) do
                if not api.nvim_win_is_valid(w) then
                    cache[w] = nil
                end
            end
        end,
    })
    api.nvim_create_autocmd("ColorScheme", {
        group = group,
        desc = "Re-apply the default BeaconFlash highlight",
        callback = define_highlight,
    })
end

-- Test introspection.
function M._active()
    return active.win, active.timer
end

function M._cache()
    return cache
end

return M
