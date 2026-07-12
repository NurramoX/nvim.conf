-- Pure-logic tests: config normalization/validation/indexing, the gate
-- matrix (whitelist, escape runs, alpha guard, treesitter string/comment
-- gate, injection-aware language), the bigfile valve, and marks unit
-- behavior (place/closer_at/consume, invalidation).
-- Run: nvim --clean -l test/pure_spec.lua

local src = debug.getinfo(1, "S").source:sub(2)
local root = vim.fs.dirname(vim.fs.dirname(assert(vim.uv.fs_realpath(src))))
vim.opt.runtimepath:prepend(root)

local function check(cond, msg)
    if not cond then
        io.stderr:write("FAIL - " .. msg .. "\n")
        os.exit(1)
    end
    print("ok - " .. msg)
end

local config = require("pairs.config")
local gates = require("pairs.gates")
local marks = require("pairs.marks")
local pairs_mod = require("pairs")

local function find_pair(open)
    for _, p in ipairs(config.options.pairs) do
        if p.open == open then
            return p
        end
    end
    error("no pair with open " .. open)
end

-- config: defaults ---------------------------------------------------------

pairs_mod.setup()
check(pairs_mod.is_configured(), "setup() marks the module configured")
local o = config.options
check(#o.pairs == 8, "defaults ship eight pairs")
check(o.close_before == "[%s;:,.=)%]}>]", "default close_before whitelist pattern")
check(o.bigfile.lines == 5000 and o.bigfile.bytes == 1024 * 1024, "default bigfile limits")
check(o.adopt_blink == true and o.expand_cr == true and o.deletion == true,
    "feature toggles default on")

-- config: per-pair flags
local dq = find_pair("\"")
check(dq.quote == true and dq.cr == false, "quote = true implies cr = false")
local paren = find_pair("(")
check(paren.quote == false and paren.cr == true, "non-quote pairs default to cr = true")
local fence = find_pair("```")
check(fence.cr == true and fence.quote == false, "fence pair: explicit cr = true, not a quote")
check(fence.ft and fence.ft.markdown == true and fence.ft.lua == nil,
    "ft list normalizes to a set")
config.set({ pairs = { { "'", "'", quote = true, cr = true } } })
check(config.options.pairs[1].quote and config.options.pairs[1].cr == true,
    "explicit cr = true overrides the quote default")
config.set({ pairs = { { "(", ")", nft = { "markdown" } } } })
check(config.options.pairs[1].nft and config.options.pairs[1].nft.markdown == true,
    "nft list normalizes to a set")

-- config: wholesale replacement and false entries
config.set({ pairs = { { "<", ">" } } })
check(#config.options.pairs == 1
    and config.options.pairs[1].open == "<" and config.options.pairs[1].close == ">",
    "a user pairs list replaces the defaults wholesale, never index-merges")
check(config.options.close_before == "[%s;:,.=)%]}>]",
    "non-pairs defaults survive a pairs override")
config.set({ pairs = { { "(", ")" }, false, { "[", "]" } } })
check(#config.options.pairs == 2
    and config.options.pairs[1].open == "(" and config.options.pairs[2].open == "[",
    "false entries are dropped from the pair list")

-- config: validation
config.set()
local ok1, err1 = pcall(config.set, { pairs = { "nope" } })
check(not ok1 and tostring(err1):find("pairs[1] must be a table", 1, true) ~= nil,
    "rejects a non-table pair entry with a pointed message")
local ok2, err2 = pcall(config.set, { pairs = { { 42, ")" } } })
check(not ok2 and tostring(err2):find("(open) must be a non-empty string", 1, true) ~= nil,
    "rejects a non-string open")
local ok3, err3 = pcall(config.set, { pairs = { { "(", "" } } })
check(not ok3 and tostring(err3):find("(close) must be a non-empty string", 1, true) ~= nil,
    "rejects an empty close")
check(#config.options.pairs == 8, "a rejected set leaves the previous config untouched")

-- config: index buckets
local idx = config.index
local ob = idx.by_open_last["["]
check(#ob == 2 and ob[1].open == "[[" and ob[2].open == "[",
    "by_open_last bucket sorted longest open first")
local qb = idx.by_open_last["`"]
check(#qb == 2 and qb[1].open == "```" and qb[2].open == "`",
    "backtick bucket puts the fence before the quote")
local cbk = idx.by_close_first["]"]
check(#cbk == 2 and cbk[1].close == "]]" and cbk[2].close == "]",
    "by_close_first bucket sorted longest close first")
check(idx.triggers["("] and idx.triggers[")"] and idx.triggers["`"] and idx.triggers["]"],
    "triggers cover open-last and close-first chars")
check(idx.needs_lang == true, "needs_lang set when any pair carries ft")
config.set({ pairs = { { "(", ")" } } })
check(config.index.needs_lang == false, "needs_lang false when no pair carries ft/nft")
config.set()

-- gates: scratch-buffer harness --------------------------------------------

-- Insert-mode positions include "after the last char"; onemore lets the
-- normal-mode cursor of this headless instance sit there too.
vim.o.virtualedit = "onemore"

local function make_buf(lines, ft)
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    if ft then
        vim.bo[buf].filetype = ft
    end
    vim.api.nvim_set_current_buf(buf)
    return buf
end

local function at(row, col)
    vim.api.nvim_win_set_cursor(0, { row, col })
    return gates.make_ctx()
end

paren = find_pair("(")
local squote = find_pair("'")

-- gates: next-char whitelist
make_buf({ "foo" })
local c = at(1, 3)
check(c.next_char == "" and gates.allow_open(c, paren), "whitelist: EOL passes")
make_buf({ "foo bar" })
check(gates.allow_open(at(1, 3), paren), "whitelist: passes before whitespace")
make_buf({ "foobar" })
check(not gates.allow_open(at(1, 3), paren), "whitelist: blocked before a word char")
for ch in (";:,.=)]}>"):gmatch(".") do
    make_buf({ "x" .. ch })
    check(gates.allow_open(at(1, 1), paren), "whitelist: passes before " .. ch)
end
make_buf({ "x\"" })
check(not gates.allow_open(at(1, 1), paren), "whitelist: blocked before a quote char")
make_buf({ "x(" })
check(not gates.allow_open(at(1, 1), paren), "whitelist: blocked before an opener")

-- gates: escape guard counts the whole backslash run
make_buf({ "\\" })
check(not gates.allow_open(at(1, 1), paren), "escape: one backslash blocks (\\( is literal)")
make_buf({ "\\\\" })
check(gates.allow_open(at(1, 2), paren), "escape: two backslashes pair (\\\\( pairs)")
make_buf({ "\\\\\\" })
check(not gates.allow_open(at(1, 3), paren), "escape: an odd run of three blocks")

-- gates: alpha guard (quote pairs only), both sides
make_buf({ "foo" })
c = at(1, 3)
check(not gates.allow_open(c, squote), "alpha: word char before the cursor blocks a quote")
check(gates.allow_open(c, paren), "alpha: brackets ignore the word char before")
make_buf({ "_" })
check(not gates.allow_open(at(1, 1), squote), "alpha: underscore counts as a word char")
make_buf({ "= =" })
check(gates.allow_open(at(1, 2), squote), "alpha: non-word neighbors on both sides pair")
-- A word char after the cursor also fails the whitelist; a per-pair
-- close_before that admits letters isolates the alpha guard's next side.
config.set({ pairs = { { "'", "'", quote = true, close_before = "%a" }, { "(", ")", close_before = "%a" } } })
local squote_w = config.options.pairs[1]
local paren_w = config.options.pairs[2]
make_buf({ " word" })
c = at(1, 1)
check(not gates.allow_open(c, squote_w), "alpha: word char after the cursor blocks a quote")
check(gates.allow_open(c, paren_w),
    "close_before override admits a letter; brackets have no alpha guard")
config.set()
paren = find_pair("(")
squote = find_pair("'")

-- gates: treesitter string/comment gate (quotes only, brackets never)
local tsbuf = make_buf({
    "local s = \"a  b\"",
    "local t = { }",
    "-- a  comment",
}, "lua")
vim.treesitter.start(tsbuf, "lua")
c = at(1, 13) -- between the two spaces inside the string literal
check(gates.in_string_or_comment(c), "ts: cursor inside a lua string is in-string")
check(not gates.allow_open(c, squote), "ts: quote pair blocked inside a string")
check(gates.allow_open(c, paren), "ts: bracket pairs are not ts-gated inside a string")
c = at(3, 5) -- between the two spaces inside the comment
check(gates.in_string_or_comment(c), "ts: cursor inside a lua comment is in-comment")
check(not gates.allow_open(c, squote), "ts: quote pair blocked inside a comment")
c = at(2, 12) -- inside the table constructor, before }
check(not gates.in_string_or_comment(c), "ts: code position is not in-string")
check(gates.allow_open(c, squote), "ts: quote pair opens normally in code")
check(gates.allow_open(c, paren), "ts: bracket pair opens normally in code")

-- gates: injection-aware language resolution
local mdbuf = make_buf({
    "# title",
    "",
    "```lua",
    "local x = 1",
    "```",
    "",
}, "markdown")
vim.treesitter.start(mdbuf, "markdown")
-- The plugin's own parse() call never parses injections; live, the ts
-- highlighter does that for visible ranges. Stand in for it here.
vim.treesitter.get_parser(mdbuf):parse(true)
fence = find_pair("```")
local luapair = find_pair("[[")
local ci = at(4, 6) -- inside "local x = 1" in the fence
check(gates.lang(ci) == "lua", "injection: language inside a lua fence is lua")
check(gates.pair_active(ci, luapair), "injection: lua [[ ]] pair active inside the fence")
check(not gates.pair_active(ci, fence), "injection: fence pair inactive inside the fence")
check(gates.pair_active(ci, paren), "injection: ft-less pairs active everywhere")
local ct = at(2, 0) -- empty top-level markdown line
check(gates.lang(ct) == "markdown", "injection: top level resolves to markdown")
check(gates.pair_active(ct, fence), "injection: fence pair active at top level")
check(not gates.pair_active(ct, luapair), "injection: lua pair inactive at top level")
config.set({ pairs = { { "(", ")", nft = { "markdown" } } } })
local nftp = config.options.pairs[1]
check(not gates.pair_active(ct, nftp), "nft denies the pair in the listed language")
check(gates.pair_active(ci, nftp), "nft pair stays active in other languages")
config.set()
squote = find_pair("'")
paren = find_pair("(")

-- bigfile valve -------------------------------------------------------------

local bigbuf = make_buf({
    "local a = \"in  side\"",
    "local b = 2",
    "local c = 3",
    "local d = 4",
}, "lua")
vim.treesitter.start(bigbuf, "lua")
c = at(1, 14) -- between the two spaces inside the string literal
check(not gates.bigfile(c), "control: buffer is small under default limits")
check(gates.in_string_or_comment(c), "control: the spot is in-string without the valve")
pairs_mod.setup({ bigfile = { lines = 2, bytes = 10 } })
c = at(1, 14)
check(gates.bigfile(c), "tiny limits flag the buffer as big")
check(not gates.in_string_or_comment(c), "bigfile valve skips the ts string check")
check(gates.allow_open(c, find_pair("(")), "bigfile: bracket pairing itself stays on")
check(gates.allow_open(c, find_pair("'")), "bigfile: quote pairs open even inside a string")
pairs_mod.setup()

-- marks: unit behavior ------------------------------------------------------

local mkbuf = make_buf({ "()" })
local id = marks.place(mkbuf, 0, 1, ")")
check(type(id) == "number", "place returns a mark id")
local close, handle = marks.closer_at(mkbuf, 0, 1)
check(close == ")" and handle ~= nil and handle.id == id,
    "closer_at finds the marked closer at its exact col")
check(marks.closer_at(mkbuf, 0, 0) == nil, "closer_at nil at the opener col")
check(marks.closer_at(mkbuf, 0, 2) == nil, "closer_at nil one col past the closer")
marks.consume(mkbuf, handle)
check(marks.closer_at(mkbuf, 0, 1) == nil, "consume removes the mark (one typeover only)")
check(next(marks._state().closers[mkbuf]) == nil, "consume clears the closer side table")

-- marks: invalidation when the closer text is deleted
local id2 = marks.place(mkbuf, 0, 1, ")")
vim.api.nvim_buf_set_text(mkbuf, 0, 1, 0, 2, {})
check(vim.api.nvim_buf_get_lines(mkbuf, 0, 1, false)[1] == "(", "fixture: closer char deleted")
check(marks.closer_at(mkbuf, 0, 1) == nil, "deleting the closer text invalidates the mark")
check(marks._state().closers[mkbuf][id2] == nil, "invalid mark pruned from the side table on query")
check(#vim.api.nvim_buf_get_extmarks(mkbuf, marks.ns, 0, -1, {}) == 0,
    "invalid extmark deleted from the buffer on query")

-- marks: a mark over the wrong text is never a closer
local wm = make_buf({ "(x" })
marks.place(wm, 0, 1, ")")
check(marks.closer_at(wm, 0, 1) == nil, "a mark whose text is not the closer is not a closer")

-- marks: multi-char closers roundtrip whole
local mc = make_buf({ "[[]]" })
marks.place(mc, 0, 2, "]]")
check(marks.closer_at(mc, 0, 2) == "]]", "multi-char closer roundtrips through place/closer_at")
check(marks.closer_at(mc, 0, 3) == nil, "closer_at nil mid-closer")

-- marks: pending expectation counts as ours and is eagerly promoted to a
-- real extmark the moment closer_at verifies it
local pb = make_buf({ "()" })
marks.expect_close(pb, 0, 1, ")")
local pc, ph = marks.closer_at(pb, 0, 1)
check(pc == ")" and ph ~= nil and (ph.id ~= nil or ph.pending ~= nil),
    "a pending expectation already counts as our closer")
marks.check(pb)
local pc2, ph2 = marks.closer_at(pb, 0, 1)
check(pc2 == ")" and ph2 ~= nil and ph2.id ~= nil,
    "check() promotes the expectation to a real mark")
check(#(marks._state().pending[pb] or {}) == 0, "the expectation is consumed after promotion")

print("pure_spec: all ok")
