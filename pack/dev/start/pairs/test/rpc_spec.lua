-- Pairs e2e over RPC: a real `nvim --headless --clean --listen` child is
-- driven through its input loop with nvim_input, so expr mappings, the
-- InsertCharPre/TextChangedI expectation timing, macro replay, dot-repeat,
-- count-inserts and getcharstr-based gestures run exactly as they do
-- interactively (feedkeys/-l contexts cannot reproduce this).
-- Run: nvim --clean -l test/rpc_spec.lua

local src = debug.getinfo(1, "S").source:sub(2)
local root = vim.fs.dirname(vim.fs.dirname(assert(vim.uv.fs_realpath(src))))

local jobs = {}

local function fail(msg)
    io.stderr:write("FAIL - " .. msg .. "\n")
    -- os.exit skips the jobstop at the end of the script; without this the
    -- headless --listen children outlive every failing run
    for _, job in ipairs(jobs) do
        if job > 0 then
            vim.fn.jobstop(job)
        end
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

local function lua_on(chan, code, ...)
    return vim.rpcrequest(chan, "nvim_exec_lua", code, { ... })
end

local function spawn(extra_cmds)
    local addr = ("%s/pairs%d.sock"):format(tmp, #jobs + 1)
    local cmd = {
        "nvim", "--headless", "--clean",
        "--listen", addr,
        "--cmd", "set runtimepath^=" .. root,
        "--cmd", "set noswapfile",
    }
    for _, c in ipairs(extra_cmds or {}) do
        table.insert(cmd, "--cmd")
        table.insert(cmd, c)
    end
    local job = vim.fn.jobstart(cmd)
    table.insert(jobs, job)
    check(job > 0, "child nvim spawned (" .. addr .. ")")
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
    check(chan ~= nil, "connected to the child over RPC (" .. addr .. ")")
    return chan
end

local chan = spawn()

local function child_lua(code, ...)
    return lua_on(chan, code, ...)
end

local function child_input(keys)
    vim.rpcrequest(chan, "nvim_input", keys)
end

local function child_state()
    local ok, info = pcall(child_lua, [[
        return vim.inspect({
            mode = vim.api.nvim_get_mode().mode,
            line = vim.api.nvim_get_current_line(),
            cursor = vim.api.nvim_win_get_cursor(0),
            errmsg = vim.v.errmsg,
        })
    ]])
    return ok and info or "<child state unavailable>"
end

local function wait_child(desc, code, timeout)
    local ok = vim.wait(timeout or 3000, function()
        return child_lua(code) == true
    end, 10)
    if not ok then
        io.stderr:write("child state: " .. child_state() .. "\n")
        fail(desc)
    end
    print("ok - " .. desc)
end

wait_child("entry file auto-sourced in the child", "return vim.g.loaded_pairs == true")

-- Child-side introspection helpers; every poll below reads through these.
child_lua([[
    _G.T = {}
    local ns = vim.api.nvim_create_namespace("pairs")
    local wrap_ns = vim.api.nvim_create_namespace("pairs.fastwrap")
    function T.cur()
        return vim.api.nvim_get_current_line()
    end
    function T.line(n)
        return vim.api.nvim_buf_get_lines(0, n - 1, n, false)[1]
    end
    function T.col()
        return vim.api.nvim_win_get_cursor(0)[2]
    end
    function T.mode()
        return vim.api.nvim_get_mode().mode
    end
    function T.marks()
        return vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, {})
    end
    function T.nmarks()
        return #T.marks()
    end
    function T.mark_at(row0, col)
        for _, m in ipairs(T.marks()) do
            if m[2] == row0 and m[3] == col then
                return true
            end
        end
        return false
    end
    function T.nwrap()
        return #vim.api.nvim_buf_get_extmarks(0, wrap_ns, 0, -1, {})
    end
    function T.fresh(lines)
        local buf = vim.api.nvim_create_buf(true, false)
        vim.api.nvim_set_current_buf(buf)
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
    end
]])

-- Fresh scratch buffer in normal mode; per-buffer mark state starts clean.
local function fresh(lines)
    child_input("<Esc>")
    local ok = vim.wait(3000, function()
        return child_lua("return T.mode():sub(1, 1) == 'n'") == true
    end, 10)
    if not ok then
        io.stderr:write("child state: " .. child_state() .. "\n")
        fail("child returned to normal mode for a fresh buffer")
    end
    child_lua("T.fresh(...)", lines)
end

-- (1) + (8) live typing: i(x) pairs, the closer mark exists while still in
-- insert mode, and ) steps over the marked closer exactly once.
fresh({ "" })
child_input("i")
child_input("(")
wait_child("( at EOL auto-closed to () with the cursor inside",
    [[return T.mode() == "i" and T.cur() == "()" and T.col() == 1]])
wait_child("closer extmark exists while still in insert mode",
    [[return T.mode() == "i" and T.nmarks() == 1 and T.mark_at(0, 1)]])
child_input("x")
wait_child("typed char pushes the marked closer right",
    [[return T.cur() == "(x)" and T.col() == 2 and T.nmarks() == 1 and T.mark_at(0, 2)]])
child_input(")")
wait_child(") stepped over the marked closer and consumed the mark (one closer total)",
    [[return T.cur() == "(x)" and T.col() == 3 and T.nmarks() == 0]])

-- (2) macro replay: expectation timing under batch-processed keys.
fresh({ "", "" })
child_input("qai(x)<Esc>q")
wait_child("recorded qa i(x)<Esc> q: line 1 is exactly (x)",
    [[return T.mode():sub(1, 1) == "n" and T.line(1) == "(x)"
        and vim.fn.reg_recording() == ""]])
check(child_lua([[return vim.fn.getreg("a") == "i(x)" .. string.char(27)]]) == true,
    "register a holds only the typed keys (expr purity, no leaked mapping output)")
child_input("j0@a")
wait_child("@a replay gains exactly (x) again, never (x))",
    [[return T.mode():sub(1, 1) == "n" and T.line(2) == "(x)"]])

-- (3) dot-repeat: cw + typed pair content, then . on another word.
fresh({ "alpha beta" })
child_input("cw(y)<Esc>")
wait_child("cw + typed (y) replaced the first word: (y) beta",
    [[return T.mode():sub(1, 1) == "n" and T.cur() == "(y) beta"]])
child_input("w.")
wait_child(". repeats the change: both sites hold (y) exactly",
    [[return T.mode():sub(1, 1) == "n" and T.cur() == "(y) (y)"]])

-- (4) count-insert: 2i(<Esc> must not error and must stay balanced.
fresh({ "" })
child_lua([[vim.v.errmsg = ""]])
child_input("2i(")
wait_child("2i( opened the pair during the first insert pass",
    [[return T.mode() == "i" and T.cur() == "()"]])
child_input("<Esc>")
wait_child("count insert returned to normal mode",
    [[return T.mode():sub(1, 1) == "n"]])
local count_line = child_lua("return T.cur()")
local opens = select(2, count_line:gsub("%(", ""))
local closes = select(2, count_line:gsub("%)", ""))
check(count_line:match("^[()]*$") ~= nil and opens == closes and opens >= 1,
    ("2i(<Esc> yields balanced parens (got %q)"):format(count_line))
local errmsg = child_lua("return vim.v.errmsg")
check(not errmsg:match("E5108"),
    ("no Lua error during count insert (v:errmsg=%q)"):format(errmsg))

-- (5) politeness: a pre-set user imap for ( must survive plugin setup.
local chan2 = spawn({ "imap ( X" })
local ok2 = vim.wait(3000, function()
    return lua_on(chan2, "return vim.g.loaded_pairs == true") == true
end, 10)
check(ok2, "entry file auto-sourced in the politeness child")
check(lua_on(chan2, [[return vim.fn.maparg("(", "i") == "X"]]) == true,
    "plugin left the pre-existing imap for ( untouched")
vim.rpcrequest(chan2, "nvim_input", "i(")
local politeness_ok = vim.wait(3000, function()
    return lua_on(chan2, [[return vim.api.nvim_get_current_line() == "X"]]) == true
end, 10)
check(politeness_ok, "typing ( runs the user map: buffer holds exactly X")

-- (6) blink adoption: BlinkCmpAccept marks an unmarked closer at the cursor,
-- after which ) typeover works.
fresh({ "print()" })
child_lua("vim.api.nvim_win_set_cursor(0, { 1, 6 })")
child_input("i")
wait_child("insert mode between the unmarked print() parens",
    [[return T.mode() == "i" and T.col() == 6 and T.nmarks() == 0]])
child_lua([[vim.api.nvim_exec_autocmds("User", { pattern = "BlinkCmpAccept" })]])
wait_child("BlinkCmpAccept adopted the unmarked closer (mark at col 6)",
    [[return T.nmarks() == 1 and T.mark_at(0, 6)]], 2000)
child_input(")")
wait_child(") typeover after adoption: no literal insert, mark consumed",
    [[return T.cur() == "print()" and T.col() == 7 and T.nmarks() == 0]])

-- (7) gestures, wired through temporary imaps in the child.
child_lua([[
    vim.keymap.set("i", "<C-l>", "<Plug>(pairs-fastwarp)", { remap = true })
    vim.keymap.set("i", "<F6>", "<Plug>(pairs-fastwarp-back)", { remap = true })
    vim.keymap.set("i", "<F7>", "<Plug>(pairs-fastwrap)", { remap = true })
    vim.keymap.set("i", "<F8>", "<Plug>(pairs-jump-out)", { remap = true })
]])

-- fastwarp: (|)foo.bar -> (foo|).bar -> (foo.bar|) -> swallow at line end.
fresh({ "()foo.bar" })
child_lua("vim.api.nvim_win_set_cursor(0, { 1, 1 })")
child_input("i")
wait_child("insert mode inside () before foo.bar",
    [[return T.mode() == "i" and T.col() == 1]])
child_input("<C-l>")
wait_child("fastwarp drags ) over the word: (foo).bar",
    [[return T.cur() == "(foo).bar" and T.col() == 4]])
child_input("<C-l>")
wait_child("fastwarp drags ) over the punct-prefixed word: (foo.bar)",
    [[return T.cur() == "(foo.bar)" and T.col() == 8]])
child_input("<C-l>")
vim.wait(200)
check(child_lua([[return T.cur() == "(foo.bar)" and T.col() == 8]]) == true,
    "fastwarp with nothing left to warp swallows the key")
child_input("<F6>")
vim.wait(200)
check(child_lua([[return T.cur() == "(foo.bar)" and T.col() == 8]]) == true,
    "fastwarp-back never crosses the cursor")

-- fastwarp-back proper: (|foo.bar) -> (foo|).bar, then refuses the ( it
-- does not own.
fresh({ "(foo.bar)" })
child_lua("vim.api.nvim_win_set_cursor(0, { 1, 1 })")
child_input("i")
wait_child("insert mode right after ( for back-warp",
    [[return T.mode() == "i" and T.col() == 1]])
child_input("<F6>")
wait_child("fastwarp-back pulls ) back over .bar: (foo).bar",
    [[return T.cur() == "(foo).bar" and T.col() == 4]])
child_input("<F6>")
vim.wait(200)
check(child_lua([[return T.cur() == "(foo).bar" and T.col() == 4]]) == true,
    "fastwarp-back refuses to drag over a bracket it does not own")

-- jump-out: ({[|]}) hops one closer per press.
fresh({ "" })
child_input("i({[")
wait_child("({[ builds the nested marked pairs ({[]})",
    [[return T.cur() == "({[]})" and T.col() == 3 and T.nmarks() == 3]])
child_input("<F8>")
wait_child("jump-out hops past ]", [[return T.col() == 4]])
child_input("<F8>")
wait_child("jump-out hops past }", [[return T.col() == 5]])
child_input("<F8>")
wait_child("jump-out hops past )", [[return T.col() == 6]])

-- fastwrap: whitelist-blocked ( then hint placement; getcharstr reads the
-- hint key from the same typeahead batch.
fresh({ "foo.bar" })
child_input("i(")
wait_child("( before a word inserts literally (whitelist gate), nothing marked",
    [[return T.cur() == "(foo.bar" and T.col() == 1 and T.nmarks() == 0]])
child_input("<F7>q")
wait_child("fastwrap hint q lands the marked closer after foo: (foo).bar",
    [[return T.cur() == "(foo).bar" and T.nmarks() == 1 and T.mark_at(0, 4)]])
check(child_lua("return T.nwrap() == 0") == true,
    "fastwrap cleared its hint namespace after placing")
child_input("<F7><Esc>")
vim.wait(200)
check(child_lua([[return T.cur() == "(foo).bar" and T.mode() == "i"
        and T.nwrap() == 0 and T.nmarks() == 1]]) == true,
    "fastwrap <Esc> aborts clean: no edit, hint namespace cleared")

for _, job in ipairs(jobs) do
    vim.fn.jobstop(job)
end
print("rpc_spec: all ok")
