-- Pure range algebra: containment, normalization, picking.
-- Run: nvim --clean -l test/range_spec.lua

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

local range = require("extect.range")

local function eq4(r, sr, sc, er, ec)
    return r ~= nil and r[1] == sr and r[2] == sc and r[3] == er and r[4] == ec
end

-- contains / strictly_contains ------------------------------------------------

check(range.contains({ 0, 0, 2, 5 }, { 1, 0, 1, 3 }), "outer contains inner line")
check(range.contains({ 0, 4, 0, 9 }, { 0, 4, 0, 9 }), "contains is reflexive")
check(not range.strictly_contains({ 0, 4, 0, 9 }, { 0, 4, 0, 9 }), "strict excludes equal")
check(range.strictly_contains({ 0, 4, 0, 9 }, { 0, 4, 0, 8 }), "shared start still strict")
check(range.strictly_contains({ 0, 4, 0, 9 }, { 0, 6, 0, 6 }), "zero-width inner")
check(not range.contains({ 0, 4, 0, 9 }, { 0, 3, 0, 9 }), "start before outer")
check(not range.contains({ 0, 4, 0, 9 }, { 0, 4, 1, 0 }), "end past outer")

-- normalize --------------------------------------------------------------------

local lens = { [0] = 3, [1] = 0, [2] = 5 }
local nlines = 3
local function linelen(row)
    return lens[row]
end

check(eq4(range.normalize({ 0, 1, 0, 2 }, nlines, linelen), 0, 1, 0, 2), "in-range untouched")
check(eq4(range.normalize({ 0, 0, 1, 0 }, nlines, linelen), 0, 0, 0, 3), "(er, 0) folds to prev line end")
check(eq4(range.normalize({ 0, 0, 9, 0 }, nlines, linelen), 0, 0, 2, 5), "end clamped past EOF")
check(eq4(range.normalize({ 0, 9, 0, 9 }, nlines, linelen), 0, 3, 0, 3), "zero-width col clamp")
check(range.normalize({ 5, 0, 6, 0 }, nlines, linelen) == nil, "start past EOF is nil")
check(range.normalize({ 0, 2, 0, 1 }, nlines, linelen) == nil, "inverted is nil")
check(range.normalize({ 1, 0, 1, 0 }, nlines, linelen) ~= nil, "empty line zero-width survives")

-- pick ---------------------------------------------------------------------

local function offset(row, col)
    return row * 100 + col
end

local word = { 0, 4, 0, 9 }
local node = { 0, 2, 0, 12 }
local line = { 0, 0, 0, 20 }
local all = { line, node, word }

check(range.pick(all, { 0, 5, 0, 7 }, offset) == word, "smallest strict container wins")
check(range.pick(all, { 0, 4, 0, 9 }, offset) == node, "equal range skipped, next size up")
check(range.pick(all, { 0, 0, 0, 20 }, offset) == nil, "nothing above the largest")
check(range.pick({}, { 0, 0, 0, 1 }, offset) == nil, "no candidates")

local a = { 0, 0, 0, 10 }
local b = { 0, 5, 0, 30 }
check(range.pick({ b, a }, { 0, 6, 0, 8 }, offset) == a, "incomparable overlap: smaller size wins")

local tie1 = { 0, 0, 0, 10 }
local tie2 = { 0, 2, 0, 12 }
check(range.pick({ tie2, tie1 }, { 0, 4, 0, 6 }, offset) == tie1, "size tie: earlier start wins")

print("range_spec: all passed")
