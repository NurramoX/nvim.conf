-- End-to-end over RPC: a real `nvim --headless --clean --listen` child driven
-- with nvim_input, so the expr maps, operatorfunc + g@ dummy motion,
-- getcharstr identifier reads, vim.fn.input() prompts, dot-repeat cache replay
-- and macros run exactly as they do interactively. The `ys`/`yss`/`S`/`ds`/`cs`
-- binds are wired in the child (the plugin ships only <Plug> maps).
-- Run: nvim --clean -l test/rpc_spec.lua

local src = debug.getinfo(1, "S").source:sub(2)
local root = vim.fs.dirname(vim.fs.dirname(assert(vim.uv.fs_realpath(src))))

local jobs = {}

local function fail(msg)
    io.stderr:write("FAIL - " .. msg .. "\n")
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

local function spawn()
    local addr = ("%s/surround.sock"):format(tmp)
    local cmd = {
        "nvim", "--headless", "--clean",
        "--listen", addr,
        "--cmd", "set runtimepath^=" .. root,
        "--cmd", "set noswapfile",
    }
    local job = vim.fn.jobstart(cmd)
    table.insert(jobs, job)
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
    return chan
end

local chan = spawn()

local function child_lua(code, ...)
    return vim.rpcrequest(chan, "nvim_exec_lua", code, { ... })
end

local function child_input(keys)
    vim.rpcrequest(chan, "nvim_input", keys)
end

local function child_state()
    local ok, info = pcall(child_lua, [[
        return vim.inspect({
            mode = vim.api.nvim_get_mode().mode,
            lines = vim.api.nvim_buf_get_lines(0, 0, -1, false),
            cursor = vim.api.nvim_win_get_cursor(0),
            errmsg = vim.v.errmsg,
        })
    ]])
    return ok and info or "<child state unavailable>"
end

local function wait_true(desc, code)
    local ok = vim.wait(3000, function()
        return child_lua(code) == true
    end, 10)
    if not ok then
        io.stderr:write("child state: " .. child_state() .. "\n")
        fail(desc)
    end
    print("ok - " .. desc)
end

wait_true("entry file auto-sourced in the child", "return vim.g.loaded_surround == true")

child_lua([[
    vim.o.timeoutlen = 80
    vim.keymap.set("n", "ys", "<Plug>(surround-add)")
    vim.keymap.set("n", "yss", "<Plug>(surround-add-line)")
    vim.keymap.set("x", "S", "<Plug>(surround-visual)")
    vim.keymap.set("n", "ds", "<Plug>(surround-delete)")
    vim.keymap.set("n", "cs", "<Plug>(surround-change)")
    _G.T = {}
    function T.reset(lines, row, col)
        vim.cmd("enew!")
        vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
        vim.api.nvim_win_set_cursor(0, { row, col })
        vim.b.surround_disable = nil
    end
    function T.line() return vim.api.nvim_get_current_line() end
    function T.lines() return vim.api.nvim_buf_get_lines(0, 0, -1, false) end
    function T.nflash()
        local ns = vim.api.nvim_get_namespaces()["surround.flash"]
        if ns == nil then return 0 end
        return #vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, {})
    end
]])

local function reset(lines, row, col)
    child_lua("T.reset(...)", lines, row, col)
end

-- Feed keys, then wait until the current line equals `want`.
local function scenario(lines, row, col, keys, want, msg)
    reset(lines, row, col)
    child_input(keys)
    wait_true(msg, ("return T.line() == %q"):format(want))
end

-- add ----------------------------------------------------------------------

scenario({ "word" }, 1, 0, "ysiw)", "(word)", "ysiw) -> (word) tight")
scenario({ "word" }, 1, 0, "ysiw(", "( word )", "ysiw( -> ( word ) padded")
scenario({ "word" }, 1, 0, "ysiw]", "[word]", "ysiw] -> [word]")
scenario({ "word" }, 1, 0, 'ysiw"', '"word"', 'ysiw" -> "word"')
scenario({ "  hello there" }, 1, 4, "yss)", "  (hello there)", "yss wraps the line sans indent")
scenario({ "word" }, 1, 0, "viwS)", "(word)", "visual S) -> (word)")
scenario({ "word" }, 1, 0, "2ysiw)", "((word))", "2ysiw) -> ((word)) count reps parts")

-- delete -------------------------------------------------------------------

scenario({ "(word)" }, 1, 3, "ds)", "word", "ds) removes the parens")
scenario({ "( word )" }, 1, 4, "ds(", "word", "ds( strips the padding")
scenario({ "( word )" }, 1, 4, "ds)", " word ", "ds) keeps the padding (tight close)")
scenario({ "[word]" }, 1, 3, "dsb", "word", "dsb any-bracket alias")
scenario({ 'say "hi"' }, 1, 6, "dsq", "say hi", "dsq any-quote alias")

-- change -------------------------------------------------------------------

scenario({ "(word)" }, 1, 3, "cs)]", "[word]", "cs)] -> [word]")
scenario({ "(word)" }, 1, 3, "cs){", "{ word }", "cs){ -> { word } padded")
scenario({ "'word'" }, 1, 3, "cs'\"", '"word"', "cs'\" swaps quotes")

-- cover_or_next ------------------------------------------------------------

scenario({ "foo (bar) baz" }, 1, 0, "ds)", "foo bar baz", "ds) reaches forward (cover_or_next)")

-- must NOT reach backward to a pair on the line above (extend-neighborhood
-- coordinate regression: this used to silently mangle the line above)
reset({ "(above)", "here" }, 2, 1)
child_input("ds)")
vim.wait(150)
wait_true("ds) is a no-op when the only pair is above the cursor", [[
    local l = T.lines()
    return l[1] == "(above)" and l[2] == "here"
]])

-- multibyte (marks + region columns are byte-indexed) ----------------------

scenario({ "café ör" }, 1, 0, "yss)", "(café ör)", "yss around a multibyte line (EOL byte col)")
scenario({ "(café ör)" }, 1, 3, "ds)", "café ör", "ds) with multibyte content between the parens")
scenario({ "'café'" }, 1, 3, "cs'*", "*café*", "cs'* over multibyte content")

-- tag / function / interactive (prompted output) ---------------------------

scenario({ "word" }, 1, 0, "ysiwtem<CR>", "<em>word</em>", "ysiwt + em -> <em>word</em>")
scenario({ "<em>word</em>" }, 1, 6, "dst", "word", "dst strips a tag")
scenario({ "word" }, 1, 0, "ysiwfprint<CR>", "print(word)", "ysiwf + print -> print(word)")
scenario({ "print(word)" }, 1, 7, "dsf", "word", "dsf strips a function call")
scenario({ "word" }, 1, 0, "ysiw?AA<CR>BB<CR>", "AAwordBB", "ysiw? + AA/BB arbitrary delimiters")

-- dot-repeat ---------------------------------------------------------------

reset({ "(a) (b)" }, 1, 1)
child_input("ds)")
wait_true("ds) removes the first pair", [[return T.line() == "a (b)"]])
child_input(".")
wait_true("ds) then . removes the second pair", [[return T.line() == "a b"]])

reset({ "(a) (b)" }, 1, 1)
child_input("cs)]")
wait_true("cs)] -> [a] (b)", [[return T.line() == "[a] (b)"]])
child_input("f(")
child_input(".")
wait_true("cs)] then . reuses both ) and ] on the second pair", [[return T.line() == "[a] [b]"]])

-- dot-repeat replays the prompted tag name without re-prompting (a re-prompt
-- would block on getchar and the line would never reach the expected state)
reset({ "one two" }, 1, 0)
child_input("ysiwtb<CR>")
wait_true("ysiwt + b -> <b>one</b>", [[return T.line() == "<b>one</b> two"]])
child_input("$b")
child_input(".")
wait_true("dot-repeat reuses <b> (no re-prompt)", [[return T.line() == "<b>one</b> <b>two</b>"]])

-- disable switch -----------------------------------------------------------

reset({ "(word)" }, 1, 3)
child_lua("vim.b.surround_disable = true")
child_input("ds)")
vim.wait(150)
wait_true("vim.b.surround_disable makes ds) a no-op", [[return T.line() == "(word)"]])

-- flash cleared ------------------------------------------------------------

scenario({ "word" }, 1, 0, "ysiw)", "(word)", "add for flash check")
wait_true("flash extmarks cleared after the duration", "return T.nflash() == 0")

for _, job in ipairs(jobs) do
    if job > 0 then
        vim.fn.jobstop(job)
    end
end
print("surround rpc: all checks passed")
