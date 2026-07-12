-- Engine behavioral tests, in-process: insert mode driven with
-- nvim_feedkeys(termcodes, "x", false). The "x" mode drains typeahead and
-- implies an <Esc> at the end of each call (cursor shifts one left of the
-- insert position); a short vim.wait afterwards lets the scheduled mark
-- checks run. Covers pairing/strict typeover, quote gates, lua treesitter
-- gates, the deletion family, <CR> expansion + un-expand, the lua [[
-- upgrade, disable switches, and the expand_cr=false config edge.
-- Run: nvim --clean -l test/engine_spec.lua

local src = debug.getinfo(1, "S").source:sub(2)
local root = vim.fs.dirname(vim.fs.dirname(assert(vim.uv.fs_realpath(src))))
vim.opt.runtimepath:prepend(root)

-- Failures are recorded (FAIL to stderr immediately) instead of aborting, so
-- one red check cannot hide the rest of the suite; the script still exits
-- nonzero at the end when anything failed. State never leaks between groups:
-- every scenario starts from a fresh buffer.
local failed = 0

local function check(cond, msg)
    if not cond then
        failed = failed + 1
        io.stderr:write("FAIL - " .. msg .. "\n")
        return
    end
    print("ok - " .. msg)
end

local pairs_plugin = require("pairs")
pairs_plugin.setup({})
local marks = require("pairs.marks")
local ns = marks.ns

local function rt(s)
    return vim.api.nvim_replace_termcodes(s, true, false, true)
end

local function feed(keys)
    vim.api.nvim_feedkeys(rt(keys), "x", false)
    vim.wait(50)
end

local ts_lang = { lua = "lua", markdown = "markdown" }

local function new_buf(lines, ft)
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines or { "" })
    if ft then
        vim.bo[buf].filetype = ft
        if ts_lang[ft] then
            vim.treesitter.start(buf, ts_lang[ft])
        end
    end
    return buf
end

local function get_lines(buf)
    return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

local function line1(buf)
    return get_lines(buf)[1]
end

local function valid_marks(buf)
    local out = {}
    local all = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
    for _, m in ipairs(all) do
        if not m[4].invalid then
            table.insert(out, m)
        end
    end
    return out
end

-- A closer mark is a range extmark over the closer text: start at (row0,col),
-- end at (row0, col + len).
local function mark_at(buf, row0, col, len)
    for _, m in ipairs(valid_marks(buf)) do
        if m[2] == row0 and m[3] == col
            and m[4].end_row == row0 and m[4].end_col == col + len then
            return m
        end
    end
    return nil
end

local function cursor()
    return vim.api.nvim_win_get_cursor(0)
end

-- (1) pairing + strict typeover -------------------------------------------

local buf = new_buf()
feed("i(")
check(line1(buf) == "()", "( at EOL auto-closes to (|)")
check(mark_at(buf, 0, 1, 1) ~= nil, "the inserted ) carries a pairs-ns extmark (0,1)..(0,2)")

feed("a)")
check(line1(buf) == "()", ") steps over the marked closer instead of inserting")
check(cursor()[1] == 1 and cursor()[2] == 1, "typeover moved the cursor past the closer")
check(#valid_marks(buf) == 0, "typeover consumed the mark")

feed("a)")
check(line1(buf) == "())", "the same ) typed again (now unmarked) inserts literally")

buf = new_buf()
feed("i())")
check(line1(buf) == "())", "single batch ( ) ): pair, typeover, then literal")

buf = new_buf({ "(foo)" })
vim.api.nvim_win_set_cursor(0, { 1, 4 })
feed("i)")
check(line1(buf) == "(foo))", "paste-strict: ) before an unmarked pasted ) inserts literally")
check(#valid_marks(buf) == 0, "no marks appear on pasted text")

-- (2) quotes in a no-ft buffer (no parser, ts gate skipped) ----------------

buf = new_buf()
feed("i\"")
check(line1(buf) == "\"\"", "\" pairs at EOL in a fresh no-ft buffer")
check(mark_at(buf, 0, 1, 1) ~= nil, "the closing quote is marked")

feed("a\"")
check(line1(buf) == "\"\"", "\" typeover steps over its own marked quote")
check(cursor()[1] == 1 and cursor()[2] == 1, "quote typeover moved the cursor past the closer")
check(#valid_marks(buf) == 0, "quote typeover consumed the mark")

buf = new_buf({ "\"\"" })
vim.api.nvim_win_set_cursor(0, { 1, 1 })
feed("i\"")
check(line1(buf) == "\"\"\"", "closeopen is strict: \" before an unmarked \" inserts literally")
check(#valid_marks(buf) == 0, "the literal quote leaves no mark")

-- (3) gate spot checks through real typing in a lua buffer -----------------

buf = new_buf({ "word" }, "lua")
vim.api.nvim_win_set_cursor(0, { 1, 0 })
feed("i(")
check(line1(buf) == "(word", "whitelist: ( before a word char inserts only (")
check(#valid_marks(buf) == 0, "whitelist block leaves no mark")

buf = new_buf({ ")" }, "lua")
vim.api.nvim_win_set_cursor(0, { 1, 0 })
feed("i(")
check(line1(buf) == "())", "whitelist: ( before ) auto-closes")
check(mark_at(buf, 0, 1, 1) ~= nil, "whitelist pass marks the auto-inserted closer (not the pre-existing one)")
feed("a)")
check(line1(buf) == "())", ") typeover steps over the auto-inserted closer in front of a pre-existing )")

buf = new_buf({ " x" }, "lua")
vim.api.nvim_win_set_cursor(0, { 1, 0 })
feed("i(")
check(line1(buf) == "() x", "whitelist: ( before whitespace auto-closes")

buf = new_buf({ "" }, "lua")
feed("i\\(")
check(line1(buf) == "\\(" and #valid_marks(buf) == 0, "escape guard: \\( inserts literally")

buf = new_buf({ "" }, "lua")
feed("i\\\\(")
check(line1(buf) == "\\\\()", "escape guard counts the whole run: \\\\( pairs")
check(mark_at(buf, 0, 3, 1) ~= nil, "the closer after \\\\( is marked")

buf = new_buf({ "word" }, "lua")
feed("A'")
check(line1(buf) == "word'" and #valid_marks(buf) == 0, "alpha guard: ' right after a word char is literal")

buf = new_buf({ "-- hey " }, "lua")
feed("A\"")
check(line1(buf) == "-- hey \"" and #valid_marks(buf) == 0, "ts gate: \" inside a lua comment is literal")

buf = new_buf({ "s = \"a  b\"" }, "lua")
vim.api.nvim_win_set_cursor(0, { 1, 7 })
feed("i'")
check(line1(buf) == "s = \"a ' b\"" and #valid_marks(buf) == 0, "ts gate: ' inside a lua string is literal")

buf = new_buf({ "local t = {}" }, "lua")
vim.api.nvim_win_set_cursor(0, { 1, 11 })
feed("i'")
check(line1(buf) == "local t = {''}", "quotes pair normally in lua code")
check(mark_at(buf, 0, 12, 1) ~= nil, "the quote closer in code is marked")

-- (4) deletion family -------------------------------------------------------

buf = new_buf()
feed("i(")
feed("a<BS>")
check(line1(buf) == "", "<BS> between a marked pair deletes both halves")
check(#valid_marks(buf) == 0, "pair-delete consumed the mark")

buf = new_buf({ "()" })
vim.api.nvim_win_set_cursor(0, { 1, 1 })
feed("i<BS>")
check(line1(buf) == ")", "<BS> between an unmarked pair deletes only the opener")

buf = new_buf()
feed("i(")
feed("a<C-h>")
check(line1(buf) == "" and #valid_marks(buf) == 0, "<C-h> pair-deletes a marked pair like <BS>")

buf = new_buf({ "()" })
vim.api.nvim_win_set_cursor(0, { 1, 1 })
feed("i<C-h>")
check(line1(buf) == ")", "<C-h> between an unmarked pair deletes only the opener")

buf = new_buf()
feed("i({[<C-w>")
check(line1(buf) == "", "<C-w> at ({[|]}) wipes the opener run and the stacked marked closers")
check(#valid_marks(buf) == 0, "the stacked closer marks are all consumed")

buf = new_buf()
feed("ifoo(<C-w>")
check(line1(buf) == "foo", "<C-w> at foo(|) wipes the ( punct run plus the marked )")

buf = new_buf({ "    " })
feed("Afoo({[<C-u>")
check(line1(buf) == "    ", "<C-u> mid-line wipes back to the indent, stacked closers included")
check(#valid_marks(buf) == 0, "<C-u> leaves no orphan marks")

buf = new_buf({ "foo", "bar" })
vim.api.nvim_win_set_cursor(0, { 2, 0 })
feed("i<C-w>")
check(vim.deep_equal(get_lines(buf), { "foobar" }),
    "<C-w> at BOL computes an empty region and falls through to native (line join)")

-- (5) <CR> expansion and un-expand ------------------------------------------

buf = new_buf()
feed("i{<CR>")
check(vim.deep_equal(get_lines(buf), { "{", "", "}" }), "{<CR> expands to an open block")
check(cursor()[1] == 2, "cursor sits on the empty middle line")
check(mark_at(buf, 2, 0, 1) ~= nil, "the closer mark traveled with } to the last line")

feed("i<BS>")
check(vim.deep_equal(get_lines(buf), { "{}" }), "<BS> on the still-empty middle line collapses the block")
check(mark_at(buf, 0, 1, 1) ~= nil, "un-expand re-marks the closer (pair was marked before <CR>)")
check(#valid_marks(buf) == 1, "un-expand leaves exactly one mark: the re-placed closer")

feed("a}")
check(line1(buf) == "{}", "the re-placed mark still accepts typeover")
check(#valid_marks(buf) == 0, "typeover after un-expand consumes every mark")

buf = new_buf()
feed("i{<CR>x<BS>")
check(vim.deep_equal(get_lines(buf), { "{", "", "}" }),
    "typing a char inside the block first: <BS> deletes the char, no collapse")

buf = new_buf({ "{", "", "}" })
vim.api.nvim_win_set_cursor(0, { 2, 0 })
feed("i<BS>")
check(vim.deep_equal(get_lines(buf), { "{", "}" }),
    "hand-made blank line between braces never collapses (native join)")

buf = new_buf()
feed("i\"<CR>")
check(vim.deep_equal(get_lines(buf), { "\"", "\"" }), "quotes never expand: <CR> is a plain newline")

buf = new_buf({ "" }, "markdown")
feed("i```")
check(line1(buf) == "``````", "markdown: third ` completes the fence on top of the backtick pair")
check(mark_at(buf, 0, 3, 3) ~= nil, "the whole ``` closer is marked as one unit")

feed("a<CR>")
check(vim.deep_equal(get_lines(buf), { "```", "", "```" }), "<CR> inside the fence expands the block")
check(cursor()[1] == 2, "cursor sits on the fence block's middle line")

-- (6) lua [[ upgrade ---------------------------------------------------------

buf = new_buf({ "" }, "lua")
feed("i[")
check(line1(buf) == "[]", "lua: [ pairs to [|]")
check(mark_at(buf, 0, 1, 1) ~= nil, "the ] closer is marked")

feed("a[")
check(line1(buf) == "[[]]", "second [ upgrades in place to [[|]]")
check(mark_at(buf, 0, 2, 2) ~= nil, "the ]] closer is marked as one 2-char unit")
check(#valid_marks(buf) == 1, "the upgrade consumed the old ] mark")

feed("a<BS>")
check(line1(buf) == "", "<BS> inside [[|]] deletes all four chars")
check(#valid_marks(buf) == 0, "multi-char pair-delete consumed the mark")

buf = new_buf({ "" }, "lua")
feed("i[[")
check(line1(buf) == "[[]]" and mark_at(buf, 0, 2, 2) ~= nil, "single-batch [[ builds [[|]] with a marked ]]")

feed("a]")
check(line1(buf) == "[[]]", "] typeover steps over the whole ]] closer atomically")
check(cursor()[1] == 1 and cursor()[2] == 3, "cursor landed after both closer chars")
check(#valid_marks(buf) == 0, "multi-char typeover consumed the mark")

-- (7) disable switches -------------------------------------------------------

buf = new_buf()
vim.b[buf].pairs_disable = true
feed("i(")
check(line1(buf) == "(" and #valid_marks(buf) == 0, "vim.b.pairs_disable makes ( literal")

buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(buf)
vim.bo[buf].buftype = "prompt"
feed("i(")
local plines = get_lines(buf)
check(plines[#plines] == "% (", "buftype=prompt makes ( literal after the prompt")
check(#valid_marks(buf) == 0, "no marks appear in a prompt buffer")

buf = new_buf()
vim.bo[buf].filetype = "TelescopePrompt"
feed("i(")
check(line1(buf) == "(" and #valid_marks(buf) == 0, "TelescopePrompt filetype makes ( literal")

-- (8) config edge: expand_cr = false -----------------------------------------

pairs_plugin.setup({ expand_cr = false })
buf = new_buf()
feed("i{<CR>")
check(vim.deep_equal(get_lines(buf), { "{", "}" }),
    "expand_cr=false: <CR> between a marked pair is a plain newline")
pairs_plugin.setup({})

if failed > 0 then
    io.stderr:write(("engine_spec: %d check(s) failed\n"):format(failed))
    os.exit(1)
end
print("engine_spec: all ok")
