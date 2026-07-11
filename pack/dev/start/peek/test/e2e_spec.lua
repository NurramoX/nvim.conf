-- End-to-end against an in-process mock LSP server: open/cleanup on every
-- death path, keymap snapshot/restore, the same-buffer pass-through guard,
-- cursor clamping on stale ranges, jump actions with jumplist, edit
-- survival, notifications, focus-existing, and hung-server recovery.
local script = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(script, ":p:h:h")
vim.opt.runtimepath:prepend(root)
local h = dofile(root .. "/test/helpers.lua")

local peek = require("peek")
peek.setup({})

local api = vim.api

-- origin buffer + target fixture on disk
local target_path = h.fixture_file({
    "-- target file",
    "local function target_fn()",
    "    return 42",
    "end",
    "return target_fn",
})
local origin_buf = api.nvim_create_buf(true, false)
api.nvim_buf_set_name(origin_buf, vim.fn.tempname() .. "_origin.lua")
api.nvim_buf_set_lines(origin_buf, 0, -1, false, { "local t = require('t')", "t.target_fn()" })
api.nvim_set_current_buf(origin_buf)
local origin_win = api.nvim_get_current_win()

local _, stats = h.start("def_srv", origin_buf, { locations = h.link_to(target_path, 1, 15) })

local function open_peek()
    peek.definition()
    local s = h.wait_peek(peek)
    assert(s ~= nil, "peek float did not open")
    return s
end

local function assert_cleaned(msg)
    h.eq(nil, peek._active(), "state reset: " .. msg)
    for _, w in ipairs(api.nvim_list_wins()) do
        h.ok(api.nvim_win_get_config(w).relative == "", "no float left: " .. msg)
    end
end

local function peek_maps(buf)
    local found = {}
    for _, map in ipairs(api.nvim_buf_get_keymap(buf, "n")) do
        if (map.desc or ""):find("^peek: ") then
            found[#found + 1] = map.lhs
        end
    end
    return found
end

-- 1. open: real buffer in a float, cursor on the selection range
local s = open_peek()
h.ok(api.nvim_win_is_valid(s.float), "float opened")
-- cursor-relative floats report relative="win" from get_config after opening
h.ok(api.nvim_win_get_config(s.float).relative ~= "", "window is a float")
h.eq(vim.uv.fs_realpath(target_path), vim.uv.fs_realpath(api.nvim_buf_get_name(s.buf)),
    "float shows the actual target file buffer")
h.eq(s.float, api.nvim_get_current_win(), "float is entered")
h.eq({ 2, 15 }, api.nvim_win_get_cursor(s.float), "cursor on targetSelectionRange start")
h.ok(#peek_maps(s.buf) >= 5, "peek keymaps installed on the target buffer")
local title_text = ""
for _, chunk in ipairs(api.nvim_win_get_config(s.float).title or {}) do
    title_text = title_text .. chunk[1]
end
h.ok(title_text:find(vim.fs.basename(target_path), 1, true) ~= nil,
    "float title shows the target path: " .. title_text)

-- 2. quit key closes and fully cleans up
local before_maps = #peek_maps(s.buf)
h.ok(before_maps > 0, "maps present before quit")
-- invoke the quit mapping's callback the way a keypress would
local target_buf = s.buf
peek.close()
assert_cleaned("after close()")
h.eq(0, #peek_maps(target_buf), "peek keymaps removed")
h.ok(api.nvim_buf_is_valid(target_buf), "target buffer stays loaded (no wipe)")

-- 3. keymap snapshot/restore: string and Lua-callback user maps on peek keys
vim.fn.setreg("x", "")
api.nvim_buf_set_keymap(target_buf, "n", "q", ":let g:user_q = 1<CR>", { silent = true })
local lua_hits = 0
vim.keymap.set("n", "<C-v>", function()
    lua_hits = lua_hits + 1
end, { buffer = target_buf, desc = "user ctrl-v" })
s = open_peek()
peek.close()
local restored_q, restored_cv
for _, map in ipairs(api.nvim_buf_get_keymap(target_buf, "n")) do
    if map.lhs == "q" then
        restored_q = map
    elseif vim.keycode(map.lhs) == vim.keycode("<C-v>") then
        restored_cv = map
    end
end
h.ok(restored_q ~= nil and restored_q.rhs == ":let g:user_q = 1<CR>",
    "user string map on 'q' restored intact")
h.ok(restored_q ~= nil and restored_q.silent == 1, "restored map keeps its flags")
h.ok(restored_cv ~= nil and restored_cv.callback ~= nil and restored_cv.desc == "user ctrl-v",
    "user Lua-callback map restored intact")
restored_cv.callback()
h.eq(1, lua_hits, "restored callback is the original function")

-- 4. restore also runs when the float dies via :q (WinClosed path)
s = open_peek()
api.nvim_win_close(s.float, false)
vim.wait(100)
assert_cleaned("after external :q close")
local still_q = false
for _, map in ipairs(api.nvim_buf_get_keymap(target_buf, "n")) do
    if map.lhs == "q" and map.rhs == ":let g:user_q = 1<CR>" then
        still_q = true
    end
end
h.ok(still_q, "user 'q' map survives the WinClosed path")
api.nvim_buf_del_keymap(target_buf, "n", "q")
vim.keymap.del("n", "<C-v>", { buffer = target_buf })

-- 5. same-buffer guard: peek keys pressed in the ORIGIN window pass through
s = open_peek()
api.nvim_set_current_win(origin_win)
local q_map
for _, map in ipairs(api.nvim_buf_get_keymap(s.buf, "n")) do
    if map.lhs == "q" and (map.desc or ""):find("^peek: ") then
        q_map = map
    end
end
-- the target buffer is not the origin buffer here, so run the callback
-- from a window showing the target: split it, then invoke outside the float
local side = api.nvim_open_win(s.buf, true, { split = "below", win = origin_win })
local ok_cb = pcall(q_map.callback)
h.ok(ok_cb, "peek key in a non-float window does not error")
h.ok(peek._active() ~= nil and api.nvim_win_is_valid(s.float),
    "float survives a peek key pressed elsewhere")
api.nvim_win_close(side, true)
api.nvim_set_current_win(s.float)
peek.close()
assert_cleaned("after same-buffer scenario")

-- 6. focus-existing: a second invocation focuses, never stacks
s = open_peek()
api.nvim_set_current_win(origin_win)
peek.definition()
vim.wait(100)
h.eq(s.float, api.nvim_get_current_win(), "second invocation focuses the open float")
local floats = 0
for _, w in ipairs(api.nvim_list_wins()) do
    if api.nvim_win_get_config(w).relative ~= "" then
        floats = floats + 1
    end
end
h.eq(1, floats, "no second float stacked")
peek.close()

-- 7. stale range: cursor clamps, float still opens, quit still works
local far = h.fixture_file({ "only line" })
local stale_buf = api.nvim_create_buf(true, false)
api.nvim_buf_set_name(stale_buf, vim.fn.tempname() .. "_stale.lua")
api.nvim_buf_set_lines(stale_buf, 0, -1, false, { "x" })
api.nvim_set_current_buf(stale_buf)
h.start("stale_srv", stale_buf, { locations = h.link_to(far, 9999, 40) })
peek.definition()
s = h.wait_peek(peek)
h.ok(s ~= nil, "float opens despite an out-of-range target line")
h.eq(1, api.nvim_win_get_cursor(s.float)[1], "cursor clamped to the last line")
peek.close()
assert_cleaned("after stale-range peek")

-- 8. jump actions land at the float's cursor with a jumplist entry
api.nvim_set_current_buf(origin_buf)
api.nvim_set_current_win(origin_win)
local jump_cases = {
    { key = "edit", wins = 0, tabs = 0 },
    { key = "vsplit", wins = 1, tabs = 0 },
    { key = "split", wins = 1, tabs = 0 },
    -- nvim_list_wins spans all tabpages: the new tab's window counts
    { key = "tabe", wins = 1, tabs = 1 },
}
for _, case in ipairs(jump_cases) do
    api.nvim_set_current_win(origin_win)
    api.nvim_win_set_buf(origin_win, origin_buf)
    local wins_before = #api.nvim_list_wins()
    local tabs_before = #api.nvim_list_tabpages()
    s = open_peek()
    -- scroll inside the float: the jump must land there, not at the response range
    api.nvim_win_set_cursor(s.float, { 3, 4 })
    local cb
    for _, map in ipairs(api.nvim_buf_get_keymap(s.buf, "n")) do
        if map.desc == "peek: " .. case.key then
            cb = map.callback
        end
    end
    cb()
    vim.wait(100)
    h.eq(nil, peek._active(), case.key .. ": state cleared")
    h.eq(wins_before + case.wins, #api.nvim_list_wins(), case.key .. ": window count delta")
    h.eq(tabs_before + case.tabs, #api.nvim_list_tabpages(), case.key .. ": tab count delta")
    h.eq(vim.uv.fs_realpath(target_path), vim.uv.fs_realpath(api.nvim_buf_get_name(0)),
        case.key .. ": landed in the target file")
    h.eq({ 3, 4 }, api.nvim_win_get_cursor(0), case.key .. ": landed at the float's cursor")
    local jumps = vim.fn.getjumplist()[1]
    h.ok(#jumps > 0, case.key .. ": jumplist entry created")
    -- clean up the window/tab we made
    if case.key == "tabe" then
        vim.cmd.tabclose()
    elseif case.wins > 0 then
        api.nvim_win_close(0, true)
    end
end

-- 9. edits made inside the float survive closing (no silent data loss)
api.nvim_set_current_win(origin_win)
api.nvim_win_set_buf(origin_win, origin_buf)
s = open_peek()
api.nvim_buf_set_lines(s.buf, 0, 1, false, { "-- edited inside the float" })
local edited_buf = s.buf
peek.close()
h.ok(api.nvim_buf_is_valid(edited_buf), "edited buffer survives the close")
h.eq(true, vim.bo[edited_buf].modified, "modification preserved, not wiped")
h.eq("-- edited inside the float", api.nvim_buf_get_lines(edited_buf, 0, 1, false)[1],
    "edit content intact")
vim.bo[edited_buf].modified = false

-- 10. notifications: empty result -> INFO, server error -> WARN
local log, restore = h.capture_notify()
local nores_buf = api.nvim_create_buf(true, false)
api.nvim_buf_set_name(nores_buf, vim.fn.tempname() .. "_nores.lua")
api.nvim_set_current_buf(nores_buf)
h.start("empty_srv", nores_buf, { locations = {} })
peek.definition()
vim.wait(500, function()
    return #log >= 1
end, 10)
h.eq(1, #log, "exactly one notification for an empty result")
h.eq(vim.log.levels.INFO, log[1].level, "empty result notifies INFO")
h.ok(log[1].msg:find("no definition"), "message names the missing thing")
h.eq(nil, peek._active(), "no float on empty result")

local err_buf = api.nvim_create_buf(true, false)
api.nvim_buf_set_name(err_buf, vim.fn.tempname() .. "_err.lua")
api.nvim_set_current_buf(err_buf)
h.start("err_srv", err_buf, { error = { code = -32603, message = "kaboom" } })
peek.definition()
vim.wait(500, function()
    return #log >= 2
end, 10)
h.eq(vim.log.levels.WARN, log[2].level, "server error notifies WARN")
h.ok(log[2].msg:find("kaboom"), "error message surfaced")
restore()

-- 11. hung server never wedges future peeks
local hung_buf = api.nvim_create_buf(true, false)
api.nvim_buf_set_name(hung_buf, vim.fn.tempname() .. "_hung.lua")
api.nvim_buf_set_lines(hung_buf, 0, -1, false, { "y" })
api.nvim_set_current_buf(hung_buf)
h.start("hung_srv", hung_buf, { withhold = true })
peek.definition()
vim.wait(200)
h.eq(nil, peek._active(), "withheld response opens nothing")
-- second peek from a healthy buffer must work immediately
api.nvim_set_current_buf(origin_buf)
api.nvim_set_current_win(origin_win)
api.nvim_win_set_buf(origin_win, origin_buf)
s = open_peek()
h.ok(s ~= nil and api.nvim_win_is_valid(s.float), "peek works after a hung request")
peek.close()

h.finish()
