-- Pure logic: response normalization across all LSP shapes, deterministic
-- multi-client pick, character->byte conversion per encoding, and the
-- cursor-relative geometry clamp/flip.
local script = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(script, ":p:h:h")
vim.opt.runtimepath:prepend(root)
local h = dofile(root .. "/test/helpers.lua")

local peek = require("peek")

-- normalize
local range = { start = { line = 3, character = 2 }, ["end"] = { line = 3, character = 7 } }
local body = { start = { line = 3, character = 0 }, ["end"] = { line = 9, character = 0 } }
h.eq(nil, peek.normalize(nil), "nil result")
h.eq(nil, peek.normalize(vim.NIL), "vim.NIL result")
h.eq(nil, peek.normalize({}), "empty list")
h.eq(nil, peek.normalize("bogus"), "non-table result")
h.eq({ uri = "file:///a", range = range },
    peek.normalize({ uri = "file:///a", range = range }), "bare Location dict")
h.eq({ uri = "file:///a", range = range },
    peek.normalize({ { uri = "file:///a", range = range }, { uri = "file:///b", range = range } }),
    "Location[]: first only")
h.eq({ uri = "file:///c", range = range },
    peek.normalize({ { targetUri = "file:///c", targetRange = body, targetSelectionRange = range } }),
    "LocationLink[]: targetSelectionRange preferred over targetRange")
h.eq({ uri = "file:///d", range = body },
    peek.normalize({ { targetUri = "file:///d", targetRange = body } }),
    "LocationLink without selection falls back to targetRange")
h.eq(nil, peek.normalize({ { uri = "file:///x" } }), "location without range")
print("ok - normalize")

-- pick: sorted client ids, err entries skipped but remembered
local loc = { uri = "file:///z", range = range }
local picked, id = peek.pick({
    [7] = { result = { { uri = "file:///seven", range = range } } },
    [3] = { result = { { uri = "file:///z", range = range } } },
})
h.eq("file:///z", picked.uri, "lowest client id wins deterministically")
h.eq(3, id, "winning client id returned")
local none, _, err = peek.pick({
    [1] = { err = { code = 1, message = "boom" } },
    [2] = { result = {} },
})
h.eq(nil, none, "no location when all empty or errored")
h.eq("boom", err.message, "first error surfaced")
h.eq(nil, select(3, peek.pick({ [1] = { result = {} } })), "no err when merely empty")
local via_err, _, err2 = peek.pick({
    [1] = { err = { code = 1, message = "bad" } },
    [2] = { result = { loc } },
})
h.eq("file:///z", via_err.uri, "later client's result wins over earlier error")
h.eq(nil, err2, "err not reported when a result was found")
print("ok - pick")

-- byte_col: multibyte 'héllo' — é is 2 bytes in utf-8, 1 unit in utf-16
local line = "h\195\169llo"
h.eq(0, peek.byte_col(line, "utf-8", 0), "char 0 -> byte 0")
h.eq(4, peek.byte_col(line, "utf-16", 3), "utf-16 unit 3 -> byte 4")
h.eq(4, peek.byte_col(line, "utf-8", 4), "utf-8 unit 4 -> byte 4")
h.eq(0, peek.byte_col(line, "utf-16", nil), "nil character -> 0")
h.ok(peek.byte_col(line, "utf-16", 99) <= #line, "out-of-range character clamps")
print("ok - byte_col")

-- float_geometry: N/S flip and clamping
local geo = peek.float_geometry({ win_width = 100, win_height = 40, winline = 5, width_frac = 0.6, height_frac = 0.5 })
h.eq("NW", geo.anchor, "plenty below: opens downward")
h.eq(20, geo.height, "requested height fits below")
h.eq(60, geo.width, "width is the window fraction")
geo = peek.float_geometry({ win_width = 100, win_height = 40, winline = 38, width_frac = 0.6, height_frac = 0.5 })
h.eq("SW", geo.anchor, "cursor near the bottom: flips upward")
h.eq(20, geo.height, "requested height fits above")
geo = peek.float_geometry({ win_width = 100, win_height = 10, winline = 8, width_frac = 0.6, height_frac = 0.9 })
h.eq("SW", geo.anchor, "small window, cursor low: flips upward")
h.eq(7, geo.height, "height clamped to the rows above")
geo = peek.float_geometry({ win_width = 100, win_height = 3, winline = 2, width_frac = 0.6, height_frac = 0.5 })
h.ok(geo.height >= 1, "degenerate window still yields a positive height")
print("ok - float_geometry")

h.finish()
