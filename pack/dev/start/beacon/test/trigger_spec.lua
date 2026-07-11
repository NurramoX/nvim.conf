-- Trigger e2e over RPC: a real `nvim --headless --clean --listen` child is
-- driven through its input loop with nvim_input, so CursorMoved fires exactly
-- as it does interactively (feedkeys/-l contexts do not fire it).
-- Run: nvim --clean -l test/trigger_spec.lua

local src = debug.getinfo(1, "S").source:sub(2)
local root = vim.fs.dirname(vim.fs.dirname(assert(vim.uv.fs_realpath(src))))

local job

local function fail(msg)
    io.stderr:write("FAIL - " .. msg .. "\n")
    -- os.exit skips the jobstop at the end of the script; without this the
    -- headless --listen child outlives every failing run
    if job and job > 0 then
        vim.fn.jobstop(job)
    end
    os.exit(1)
end

local function check(cond, msg)
    if not cond then
        fail(msg)
    end
    print("ok - " .. msg)
end

local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp, "p")

local lines1 = {}
for i = 1, 200 do
    lines1[i] = ("one %03d"):format(i)
end
lines1[120] = "NEEDLE one"
lines1[190] = "NEEDLE two"
vim.fn.writefile(lines1, tmp .. "/one.txt")

local lines2 = {}
for i = 1, 200 do
    lines2[i] = ("two %03d"):format(i)
end
vim.fn.writefile(lines2, tmp .. "/two.txt")

local addr = tmp .. "/beacon.sock"
job = vim.fn.jobstart({
    "nvim", "--headless", "--clean",
    "--listen", addr,
    "--cmd", "set runtimepath^=" .. root,
    "--cmd", "set noswapfile noincsearch",
    tmp .. "/one.txt",
})
check(job > 0, "child nvim spawned")

local chan
vim.wait(5000, function()
    if not vim.uv.fs_stat(addr) then
        return false
    end
    local ok, c = pcall(vim.fn.sockconnect, "pipe", addr, { rpc = true })
    if ok and c > 0 then
        chan = c
        return true
    end
    return false
end, 50)
check(chan ~= nil, "connected to the child over RPC")

local function child_lua(code, ...)
    return vim.rpcrequest(chan, "nvim_exec_lua", code, { ... })
end

local function child_input(keys)
    vim.rpcrequest(chan, "nvim_input", keys)
end

local function wait_child(desc, code, timeout)
    local ok = vim.wait(timeout or 3000, function()
        return child_lua(code) == true
    end, 10)
    check(ok, desc)
end

local function flashes()
    return child_lua("return _G.__beacon_flashes")
end

wait_child("entry file auto-sourced in the child", "return vim.g.loaded_beacon == true")

-- Shorten the fade and count flash() calls; the autocmd resolves flash off
-- the module table, so the wrapper sees every trigger.
child_lua([[
    local beacon = require("beacon")
    beacon.setup({ min_jump = 10, frequency = 25, interval = 20 })
    _G.__beacon_flashes = 0
    _G.__beacon_float_seen = false
    local flash = beacon.flash
    beacon.flash = function(...)
        _G.__beacon_flashes = _G.__beacon_flashes + 1
        local r = flash(...)
        local w = select(1, beacon._active())
        if w and vim.api.nvim_win_is_valid(w)
            and vim.api.nvim_win_get_config(w).relative == "win"
            and vim.bo[vim.api.nvim_win_get_buf(w)].filetype == "beacon" then
            _G.__beacon_float_seen = true
        end
        return r
    end
]])

check(child_lua("return vim.tbl_isempty(require('beacon')._cache())"),
    "fresh window: cache empty before the first move")

-- first move in a fresh window only seeds, even when big
child_input("50G")
wait_child("cursor reached line 50", "return vim.api.nvim_win_get_cursor(0)[1] == 50")
vim.wait(150)
check(flashes() == 0, "first move in a fresh window does not flash")

-- small motion
child_input("j")
wait_child("cursor reached line 51", "return vim.api.nvim_win_get_cursor(0)[1] == 51")
vim.wait(150)
check(flashes() == 0, "j (delta 1) does not flash")

-- big jump
child_input("150G")
wait_child("cursor reached line 150", "return vim.api.nvim_win_get_cursor(0)[1] == 150")
wait_child("150G across 99 lines flashes", "return _G.__beacon_flashes == 1")
check(child_lua("return _G.__beacon_float_seen == true"),
    "the flash produced a real window-relative beacon float")

-- jumplist
child_input("<C-o>")
wait_child("<C-o> returned to line 51", "return vim.api.nvim_win_get_cursor(0)[1] == 51")
wait_child("<C-o> flashes", "return _G.__beacon_flashes == 2")

-- search
child_input("/NEEDLE<CR>")
wait_child("search landed on line 120", "return vim.api.nvim_win_get_cursor(0)[1] == 120")
wait_child("/NEEDLE<CR> flashes", "return _G.__beacon_flashes == 3")

child_input("n")
wait_child("n landed on line 190", "return vim.api.nvim_win_get_cursor(0)[1] == 190")
wait_child("n across 70 lines flashes", "return _G.__beacon_flashes == 4")

-- switching buffers resets the cache without flashing
child_input(":edit " .. tmp .. "/two.txt<CR>")
wait_child("child switched to two.txt", "return vim.fn.expand('%:t') == 'two.txt'")
vim.wait(200)
check(flashes() == 4, "switching buffers does not flash (cache reset)")

-- seed/verify the new buffer with a small move (no flash either way)
child_input("j")
wait_child("cursor reached line 2 in two.txt", "return vim.api.nvim_win_get_cursor(0)[1] == 2")
vim.wait(150)
check(flashes() == 4, "small move after a buffer switch does not flash")

-- API-driven jump: nvim_win_set_cursor fires CursorMoved on the next tick,
-- the same path vim.lsp.buf.definition lands through
child_lua("vim.api.nvim_win_set_cursor(0, { 150, 0 })")
wait_child("nvim_win_set_cursor jump flashes", "return _G.__beacon_flashes == 5")

vim.fn.jobstop(job)
print("trigger_spec: all ok")
