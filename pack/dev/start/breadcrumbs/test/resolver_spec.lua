-- Pure resolver tests: hierarchical walk (hits, gaps, boundaries, before
-- first/after last, unsorted siblings) and the flat SymbolInformation shape.

local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local h = dofile(here .. "/helpers.lua")
vim.opt.runtimepath:prepend(vim.fn.fnamemodify(here, ":h"))

local render = require("breadcrumbs.render")
local range = h.range

local function names(path)
    return vim.tbl_map(function(n)
        return n.name
    end, path)
end

local tree = h.fixture_tree()

-- nested hit
h.eq({ "MyClass", "my_method" }, names(render.resolve(tree, 4)), "cursor inside nested method")
-- gap between siblings: only the class
h.eq({ "MyClass" }, names(render.resolve(tree, 9)), "gap between siblings")
-- boundary lines are inclusive (full range, not selectionRange)
h.eq({ "MyClass", "my_method" }, names(render.resolve(tree, 2)), "range.start.line boundary")
h.eq({ "MyClass", "my_method" }, names(render.resolve(tree, 8)), "range.end.line boundary")
h.eq({ "MyClass", "other_method" }, names(render.resolve(tree, 10)), "second sibling start boundary")
-- before first / after last symbol
h.eq({}, names(render.resolve(tree, 21)), "after last symbol")
h.eq({}, names(render.resolve({
    { name = "f", kind = 12, range = range(5, 0, 9, 0) },
}, 4)), "before first symbol")
-- selectionRange must not be used: line 5 is inside my_method's range but
-- far outside its selectionRange (line 2)
h.eq({ "MyClass", "my_method" }, names(render.resolve(tree, 5)), "containment uses full range")
h.step("hierarchical")

-- unsorted siblings (regression: lspsaga's binary search fails here)
local unsorted = {
    {
        name = "Zeta",
        kind = 5,
        range = range(30, 0, 40, 0),
        children = {},
    },
    {
        name = "Alpha",
        kind = 5,
        range = range(0, 0, 20, 0),
        children = {
            { name = "late", kind = 6, range = range(12, 0, 18, 0) },
            { name = "early", kind = 6, range = range(2, 0, 8, 0) },
        },
    },
}
h.eq({ "Alpha", "early" }, names(render.resolve(unsorted, 3)), "unsorted top level + children")
h.eq({ "Alpha", "late" }, names(render.resolve(unsorted, 15)), "unsorted children, later sibling")
h.eq({ "Zeta" }, names(render.resolve(unsorted, 35)), "top-level symbol listed first but later in file")
h.step("unsorted siblings")

-- flat SymbolInformation[]: container + name, innermost wins, no recursion
local flat = {
    {
        name = "Container",
        kind = 5,
        location = { uri = "file:///x", range = range(0, 0, 20, 0) },
    },
    {
        name = "func",
        kind = 12,
        containerName = "Container",
        location = { uri = "file:///x", range = range(2, 0, 5, 0) },
    },
}
h.eq({ "Container", "func" }, names(render.resolve(flat, 3)), "flat: container + symbol")
h.eq(5, render.resolve(flat, 3)[1].kind, "flat: container rendered as Class kind")
h.eq({ "Container" }, names(render.resolve(flat, 10)), "flat: only outer symbol, empty containerName")
h.eq({}, names(render.resolve(flat, 25)), "flat: outside all symbols")
-- flat entries listed out of order still resolve to the innermost
local flat_unsorted = {
    {
        name = "g",
        kind = 12,
        containerName = "C",
        location = { uri = "file:///x", range = range(10, 0, 15, 0) },
    },
    {
        name = "C",
        kind = 5,
        location = { uri = "file:///x", range = range(0, 0, 20, 0) },
    },
}
h.eq({ "C", "g" }, names(render.resolve(flat_unsorted, 12)), "flat: unsorted, innermost wins")
h.step("flat SymbolInformation")

-- degenerate inputs
h.eq({}, names(render.resolve({}, 0)), "empty result")
h.eq({}, names(render.resolve(nil, 0)), "nil result")
h.step("degenerate inputs")

io.write("resolver_spec passed\n")
