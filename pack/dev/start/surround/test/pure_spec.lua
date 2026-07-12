-- Pure-logic tests: config normalization/validation, vocabulary resolution,
-- the extraction of left/right from `()` captures, span comparison, and the
-- neighborhood search engine (cover / cover_or_next, count, multiline, tag,
-- function, padding-strip). Search is exercised against a scratch buffer with
-- an explicit reference region, so no window/cursor is involved.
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

local config = require("surround.config")
local spec = require("surround.spec")
local search = require("surround.search")

-- config -------------------------------------------------------------------

config.set()
check(config.options.n_lines == 20, "default n_lines")
check(config.options.search_method == "cover_or_next", "default search_method")
check(config.set({ n_lines = 5 }).n_lines == 5, "n_lines override")
check(config.set({ search_method = "cover" }).search_method == "cover", "valid method kept")
check(config.set({ search_method = "bogus" }).search_method == "cover_or_next", "invalid method falls back")
config.set()

-- vocabulary resolution (non-prompting output/input) -----------------------

local function out(ch)
    return spec.resolve(ch, "output")
end
check(out(")").left == "(" and out(")").right == ")", "close paren tight output")
check(out("(").left == "( " and out("(").right == " )", "open paren padded output")
check(out("]").left == "[" and out(">").right == ">", "bracket outputs")
check(out('"').left == '"', "quote output")
check(out("*").left == "*" and out("*").right == "*", "default char output")
check(out("b").left == "(" and out("q").left == '"', "alias outputs fall back")
-- input specs are pattern tables (no prompt)
check(type(spec.resolve(")", "input")) == "table", "close paren input is a pattern")
check(vim.islist(spec.resolve("b", "input")[1]), "b alias input has alternatives")

-- extraction of left/right from `()` captures ------------------------------

local es = search._internal.extract_surr_spans
local tight = es("(bar)", "^.().*().$")
check(tight.left.from == 1 and tight.left.to == 2, "tight left = char 1")
check(tight.right.from == 5 and tight.right.to == 6, "tight right = last char")
local padded = es("( bar )", "^.%s*().-()%s*.$")
check(padded.left.from == 1 and padded.left.to == 3, "padded left includes the space")
check(padded.right.from == 6 and padded.right.to == 8, "padded right includes the space")

-- span coverage / string_find ----------------------------------------------

local covering = search._internal.is_span_covering
check(covering({ from = 1, to = 6 }, { from = 2, to = 4 }), "span covers inner")
check(not covering({ from = 2, to = 4 }, { from = 1, to = 6 }), "inner does not cover outer")
check(search._internal.string_find("(a)", "^.*$", 4) == nil, "anchored find respects init")

-- search engine ------------------------------------------------------------

local function set_lines(lines)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
end
local function ref(line, col, opts)
    return vim.tbl_extend("force", {
        reference_region = { from = { line = line, col = col } },
        n_lines = 20,
        n_times = 1,
        search_method = "cover_or_next",
    }, opts or {})
end
local function find(ch, r)
    return search.find(spec.resolve(ch, "input"), r)
end

set_lines({ "foo (bar) baz" }) -- ( at 5, ) at 9
local r = find(")", ref(1, 6))
check(r and r.left.from.col == 5 and r.right.from.col == 9, "cover: finds enclosing parens")

r = find(")", ref(1, 1)) -- cursor before the pair
check(r and r.left.from.col == 5, "cover_or_next: reaches forward on the line")
r = find(")", ref(1, 1, { search_method = "cover" }))
check(r == nil, "cover: refuses a non-covering pair")

set_lines({ "(a) (b) (c)" }) -- pairs at 1-3, 5-7, 9-11
r = find(")", ref(1, 1, { n_times = 2 }))
check(r and r.left.from.col == 5, "count: selects the 2nd pair forward")

set_lines({ "foo(", "bar", ")baz" }) -- multiline parens
r = find(")", ref(2, 1))
check(r and r.left.from.line == 1 and r.right.from.line == 3, "multiline: spans lines")

set_lines({ "( bar )" })
r = find("(", ref(1, 4)) -- open input strips padding
check(r and r.left.to.col == 2 and r.right.from.col == 6, "open input covers the padding")
r = find(")", ref(1, 4)) -- close input is tight
check(r and r.left.to.col == 1 and r.right.from.col == 7, "close input stays tight")

set_lines({ "<div>x</div>" }) -- <div> 1-5, x 6, </div> 7-12
r = find("t", ref(1, 6))
check(r and r.left.from.col == 1 and r.left.to.col == 5, "tag: left is the open tag")
check(r and r.right.from.col == 7 and r.right.to.col == 12, "tag: right is the close tag")

set_lines({ "print(x)" }) -- print( 1-6, x 7, ) 8
r = find("f", ref(1, 7))
check(r and r.left.from.col == 1 and r.left.to.col == 6, "function: left is name + (")
check(r and r.right.from.col == 8, "function: right is )")

set_lines({ 'say "hi" now' }) -- quotes 5 and 8
r = find("q", ref(1, 6))
check(r and r.left.from.col == 5 and r.right.from.col == 8, "q alias: finds the quotes")

-- extend-neighborhood boundary: the cursor line has no match, so the search
-- widens to n_lines. The reference must be re-projected into the widened
-- neighborhood's coordinates or direction/covering tests read the wrong
-- position (regression: cover_or_next used to reach backward here).
set_lines({ "(target)", "cursor line" })
check(find(")", ref(2, 3)) == nil, "cover_or_next does not reach the pair ABOVE the cursor")
set_lines({ "(a)", "(b)", "", "(c)", "(d)" })
r = find(")", ref(3, 1))
check(r and r.left.from.line == 4, "cover_or_next picks the next pair forward across a blank line")
r = find(")", ref(3, 1, { search_method = "cover_or_prev" }))
check(r and r.left.from.line == 2, "cover_or_prev picks the previous pair backward")
set_lines({ "x", "(a)", "(b)" })
r = find(")", ref(1, 1, { n_times = 2 }))
check(r and r.left.from.line == 3, "count selects the 2nd forward pair across the extend boundary")

print("surround pure: all checks passed")
