-- Headless e2e for the flash itself: float geometry, fade lifecycle, the
-- external-close timer-leak regression (lspsaga bug), overlap cancellation,
-- empty/multibyte lines, anchor-close survival, and the autocmd cache.
-- Run: nvim --clean -l test/flash_spec.lua

local src = debug.getinfo(1, "S").source:sub(2)
local root = vim.fs.dirname(vim.fs.dirname(assert(vim.uv.fs_realpath(src))))
vim.opt.runtimepath:prepend(root)

local api = vim.api

local function check(cond, msg)
    if not cond then
        io.stderr:write("FAIL - " .. msg .. "\n")
        os.exit(1)
    end
    print("ok - " .. msg)
end

local beacon = require("beacon")
beacon.setup({})

local function beacon_floats()
    local found = {}
    for _, w in ipairs(api.nvim_list_wins()) do
        if api.nvim_win_get_config(w).relative ~= "" then
            local b = api.nvim_win_get_buf(w)
            if vim.bo[b].filetype == "beacon" then
                found[#found + 1] = w
            end
        end
    end
    return found
end

local function settle()
    local done = vim.wait(3000, function()
        return select(1, beacon._active()) == nil
    end, 10)
    check(done, "active flash settles")
end

-- fixture buffer
local lines = {}
for i = 1, 20 do
    lines[i] = ("line %02d"):format(i)
end
lines[10] = ""
lines[12] = "ééé漢字xyz"
lines[14] = string.rep("x", 300)
api.nvim_buf_set_lines(0, 0, -1, false, lines)

-- 1. flash opens a correctly-placed float and closes itself (~840ms at defaults)
api.nvim_win_set_cursor(0, { 5, 0 })
beacon.flash()
local win, timer = beacon._active()
check(win ~= nil and api.nvim_win_is_valid(win), "flash() opens a float")
local cfg = api.nvim_win_get_config(win)
check(cfg.relative == "win", "float is window-relative")
check(cfg.height == 1, "float is one line high")
check(cfg.focusable == false, "float is not focusable")
check(cfg.width == vim.fn.strdisplaywidth(lines[5]), "float width matches the line's display width")
local pos = api.nvim_win_get_position(win)
check(pos[1] == 4 and pos[2] == 0, "float sits on the landing line (explicit row=0, col=0)")
check(vim.wo[win].winhighlight == "NormalFloat:BeaconFlash", "float uses the BeaconFlash highlight")
local fbuf = api.nvim_win_get_buf(win)
check(vim.bo[fbuf].bufhidden == "wipe", "float buffer is wiped on close")
local t0 = vim.uv.hrtime()
local closed = vim.wait(3000, function()
    return not api.nvim_win_is_valid(win)
end, 10)
local elapsed = (vim.uv.hrtime() - t0) / 1e6
check(closed, "fade completes and the float closes itself")
check(elapsed > 400 and elapsed < 2500, ("fade duration ~840ms at defaults (got %dms)"):format(elapsed))
check(timer:is_closing(), "timer stopped and closed after the fade")
check(not api.nvim_buf_is_valid(fbuf), "float buffer gone after close (no buffer leak)")
local aw, at = beacon._active()
check(aw == nil and at == nil, "active state cleared after self-close")

-- 2. winblend actually ramps mid-fade
api.nvim_win_set_cursor(0, { 3, 0 })
beacon.flash()
local win2 = select(1, beacon._active())
vim.wait(220)
check(api.nvim_win_is_valid(win2), "float still alive mid-fade")
local blend = vim.wo[win2].winblend
check(blend > 0 and blend < 100, ("winblend ramps during the fade (got %d)"):format(blend))
settle()

-- 2b. floats inherit 'winblend' from the current window at open time; the
-- flash must force it back to 0 or a user winblend (e.g. 50 for blended
-- popups) starts the fade half-finished — and >= 93 makes it invisible.
-- No vim.wait between flash() and the read: the first (schedule_wrapped)
-- tick cannot have run yet, so this samples the true starting blend.
local anchor = api.nvim_get_current_win()
vim.wo[anchor].winblend = 50
api.nvim_win_set_cursor(anchor, { 7, 0 })
beacon.flash()
local wb = select(1, beacon._active())
check(vim.wo[wb].winblend == 0,
    ("float winblend forced to 0, not inherited from the window's 50 (got %d)"):format(vim.wo[wb].winblend))
settle()
vim.wo[anchor].winblend = 0

-- 3. regression: float closed externally mid-fade must stop AND close the
-- timer (lspsaga leaves it firing forever)
beacon.flash()
local win3, timer3 = beacon._active()
vim.wait(130)
check(api.nvim_win_is_valid(win3), "float alive before external close")
api.nvim_win_close(win3, true)
local stopped = vim.wait(1000, function()
    return timer3:is_closing()
end, 10)
check(stopped, "timer stops and closes when the float is closed externally (leak regression)")
local aw3, at3 = beacon._active()
check(aw3 == nil and at3 == nil, "active state cleared after external close")

-- 4. two rapid flashes: exactly one active float, first timer closed
beacon.flash()
local w1, t1 = beacon._active()
beacon.flash()
local w2, t2 = beacon._active()
check(w2 ~= w1, "second flash opens a new float")
check(not api.nvim_win_is_valid(w1), "first float closed by the second flash")
check(t1:is_closing(), "first timer stopped and closed by the second flash")
check(#beacon_floats() == 1, "exactly one beacon float active")
check(api.nvim_win_is_valid(w2) and not t2:is_closing(), "second flash keeps fading")
settle()

-- 5. empty line: no error, width 1
api.nvim_win_set_cursor(0, { 10, 0 })
local ok, err = pcall(beacon.flash)
check(ok, "flash on an empty line does not error: " .. tostring(err))
local we = select(1, beacon._active())
check(we ~= nil and api.nvim_win_get_config(we).width == 1, "empty line flashes with width 1")
settle()

-- 6. multibyte line: width in display cells, no byte overhang
api.nvim_win_set_cursor(0, { 12, 0 })
beacon.flash()
local wm = select(1, beacon._active())
check(api.nvim_win_get_config(wm).width == 10,
    "multibyte flash width is 10 display cells, not " .. #lines[12] .. " bytes")
settle()

-- 7. long line: width clamped to the window
api.nvim_win_set_cursor(0, { 14, 0 })
beacon.flash()
local wl = select(1, beacon._active())
check(api.nvim_win_get_config(wl).width == api.nvim_win_get_width(0),
    "over-long line clamps to the window width")
settle()

-- 8. anchor window closing mid-fade: float survives, fade completes, timer closed
local main = api.nvim_get_current_win()
local split = api.nvim_open_win(api.nvim_get_current_buf(), true, { split = "right", win = main })
api.nvim_win_set_cursor(split, { 8, 0 })
beacon.flash(split)
local wf, tf = beacon._active()
vim.wait(130)
api.nvim_win_close(split, true)
check(api.nvim_win_is_valid(wf), "float outlives its anchor window")
local done = vim.wait(3000, function()
    return tf:is_closing()
end, 10)
check(done, "fade completes after anchor close and the timer is closed")
check(not api.nvim_win_is_valid(wf), "float closed after anchor-less fade")

-- 9. trigger wiring via nvim_exec_autocmds + the per-window cache
beacon._cache()[main] = nil
api.nvim_win_set_cursor(main, { 1, 0 })
api.nvim_exec_autocmds("CursorMoved", {})
local entry = beacon._cache()[main]
check(entry ~= nil and entry.line == 1, "first CursorMoved seeds the cache")
check(select(1, beacon._active()) == nil, "seeding does not flash")

api.nvim_win_set_cursor(main, { 3, 0 })
api.nvim_exec_autocmds("CursorMoved", {})
check(select(1, beacon._active()) == nil, "small move (delta 2) does not flash")

api.nvim_win_set_cursor(main, { 15, 0 })
api.nvim_exec_autocmds("CursorMoved", {})
check(select(1, beacon._active()) ~= nil, "big jump via CursorMoved flashes")
settle()

-- buffer change in the window resets the cache without flashing
local other = api.nvim_create_buf(false, true)
local other_lines = {}
for i = 1, 100 do
    other_lines[i] = ("other %03d"):format(i)
end
api.nvim_buf_set_lines(other, 0, -1, false, other_lines)
api.nvim_win_set_buf(main, other)
api.nvim_win_set_cursor(main, { 90, 0 })
api.nvim_exec_autocmds("CursorMoved", {})
check(select(1, beacon._active()) == nil, "buffer change resets the cache without flashing")
local entry2 = beacon._cache()[main]
check(entry2.buf == other and entry2.line == 90, "cache tracks the new buffer and line")

api.nvim_win_set_cursor(main, { 2, 0 })
api.nvim_exec_autocmds("CursorMoved", {})
check(select(1, beacon._active()) ~= nil, "jump after the reset flashes in the new buffer")
settle()

-- WinClosed drops the cache entry
local wsplit = api.nvim_open_win(other, true, { split = "below", win = main })
api.nvim_exec_autocmds("CursorMoved", {})
check(beacon._cache()[wsplit] ~= nil, "cache seeded for the split window")
api.nvim_win_close(wsplit, true)
check(beacon._cache()[wsplit] == nil, "WinClosed evicts the window's cache entry")

-- entries for windows that died without a WinClosed event (closed from a
-- non-nested autocmd) are swept on the next WinClosed
beacon._cache()[99999] = { line = 1, buf = 1 }
local wtmp = api.nvim_open_win(other, false, { split = "below", win = main })
api.nvim_win_close(wtmp, true)
check(beacon._cache()[99999] == nil, "WinClosed sweeps dead cache entries")

-- 10. manual flash(win) measures width in the TARGET window's context:
-- 'tabstop' is buffer-local and tabs render per that buffer, not per the
-- buffer the caller happens to be in
local tabbuf = api.nvim_create_buf(false, true)
api.nvim_buf_set_lines(tabbuf, 0, -1, false, { "\tabc" })
vim.bo[tabbuf].tabstop = 4
vim.bo[other].tabstop = 8
local tabwin = api.nvim_open_win(tabbuf, false, { split = "below", win = main })
api.nvim_win_set_cursor(tabwin, { 1, 0 })
beacon.flash(tabwin)
local wt = select(1, beacon._active())
check(api.nvim_win_get_config(wt).width == 7,
    "width uses the target buffer's tabstop (tab=4 -> 7 cells, not 11)")
settle()
api.nvim_win_close(tabwin, true)

-- 11. :colorscheme wipes user highlight groups; the ColorScheme autocmd
-- re-applies the default so later flashes stay visible
vim.cmd.colorscheme("blue")
local hl = api.nvim_get_hl(0, { name = "BeaconFlash" })
check(hl.bg == 0xc43963, "ColorScheme re-applies the default BeaconFlash bg")

print("flash_spec: all ok")
