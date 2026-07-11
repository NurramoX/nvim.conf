-- Escaping (incl. the live %{...} injection negative), file segments,
-- winbar string shape, and width-budget truncation with a narrow window.

local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local h = dofile(here .. "/helpers.lua")
vim.opt.runtimepath:prepend(vim.fn.fnamemodify(here, ":h"))

local render = require("breadcrumbs.render")
local win = vim.api.nvim_get_current_win()

-- escaping: '%' doubled, control chars mapped to spaces, input not mutated
h.eq("a%%b", render.escape("a%b"), "percent doubled")
h.eq("a b c ", render.escape("a\nb\tc\r"), "control chars become spaces")
local node = { name = "a%b", kind = 12 }
render.build(render.symbol_segments({ node }, require("breadcrumbs.kinds").defaults), { separator = " › " })
h.eq("a%b", node.name, "render never mutates the input node")
h.step("escape pure")

-- literal rendering: a%b displays as a%b
local segs = { { text = "a%b", hl = "BreadcrumbsFile" } }
local str = render.build(segs, { separator = " › ", max_width = 100 })
h.contains(str, "a%%b", "option string carries doubled percent")
h.eq("a%b", vim.api.nvim_eval_statusline(str, { winid = win, use_winbar = true }).str,
    "displays literally")
h.step("literal % render")

-- injection: positive control first (prove the probe detects execution) ...
vim.api.nvim_set_option_value("winbar", "%{execute('let g:breadcrumbs_probe=1')}",
    { scope = "local", win = win })
vim.cmd.redrawstatus()
h.eq(1, vim.g.breadcrumbs_probe, "positive control: raw %{...} executes on redraw")
vim.g.breadcrumbs_probe = nil
-- ... then the negative: an escaped malicious symbol name must not execute
local malicious = "%{execute('let g:breadcrumbs_probe=1')}"
local built = render.build({ { text = malicious, hl = "BreadcrumbsFunction" } },
    { separator = " › ", max_width = 200 })
vim.api.nvim_set_option_value("winbar", built, { scope = "local", win = win })
vim.cmd.redrawstatus()
vim.api.nvim_eval_statusline(built, { winid = win, use_winbar = true })
h.eq(nil, vim.g.breadcrumbs_probe, "escaped %{execute(...)} name does NOT execute")
vim.api.nvim_set_option_value("winbar", "", { scope = "local", win = win })
h.step("injection negative")

-- file segments: folder_level parents + filename
local fs = render.file_segments("/a/b/c/file.lua", 1)
h.eq({ { text = "c", hl = "BreadcrumbsFolder" }, { text = "file.lua", hl = "BreadcrumbsFile" } },
    fs, "folder_level=1")
h.eq({ { text = "file.lua", hl = "BreadcrumbsFile" } },
    render.file_segments("/a/b/c/file.lua", 0), "folder_level=0")
h.eq(4, #render.file_segments("/a/b/c/file.lua", 99), "folder_level larger than depth")
h.eq(0, #render.file_segments("", 1), "empty path")
-- '%' in path components renders literally too
local pstr = render.build(render.file_segments("/tmp/100%/file%.lua", 1), { separator = " › " })
h.eq("100% › file%.lua", vim.api.nvim_eval_statusline(pstr, { winid = win, use_winbar = true }).str,
    "percent in path displays literally")
h.step("file segments")

-- winbar string shape: %#Group#text%* chunks joined by the separator chunk
local kinds = require("breadcrumbs.kinds")
local shape = render.build(vim.list_extend(
    render.file_segments("/p/dir/f.lua", 1),
    render.symbol_segments({ { name = "K", kind = 5 }, { name = "m", kind = 6 } }, kinds.defaults)
), { separator = " › ", max_width = 200 })
h.ok(shape:find("^%%#BreadcrumbsFolder#dir%%%*") ~= nil, "starts with folder chunk: " .. shape)
h.contains(shape, "%#BreadcrumbsFile#f.lua%*", "file chunk")
h.contains(shape, "%#BreadcrumbsKindClass#" .. kinds.defaults[5].icon .. "K%*", "class chunk with icon")
h.contains(shape, "%#BreadcrumbsKindMethod#" .. kinds.defaults[6].icon .. "m%*", "method chunk with icon")
h.contains(shape, "%#BreadcrumbsSep# › %*", "separator chunk")
local _, chunks = shape:gsub("%%%*", "")
h.eq(7, chunks, "each of 4 segments + 3 separators is reset with %*")
-- unknown kind falls back without crashing
local fb = render.symbol_segments({ { name = "x", kind = 999 } }, kinds.defaults)
h.eq("WinBar", fb[1].hl, "unknown kind falls back to WinBar group")
h.step("string shape")

-- truncation: narrow window via nvim_win_set_width, budget = width * ratio
local buf = vim.api.nvim_get_current_buf()
local win2 = vim.api.nvim_open_win(buf, true, { split = "right", win = win })
vim.api.nvim_win_set_width(win2, 30)
h.eq(30, vim.api.nvim_win_get_width(win2), "narrow window width")
local budget = math.floor(vim.api.nvim_win_get_width(win2) * 0.9)
local long = {
    { text = "very_long_directory_name", hl = "BreadcrumbsFolder" },
    { text = "quite_long_file_name.lua", hl = "BreadcrumbsFile" },
    { text = "SomeLongClassName", hl = "BreadcrumbsClass" },
    { text = "even_longer_method_name", hl = "BreadcrumbsMethod" },
}
local tstr = render.build(long, { separator = " › ", max_width = budget })
local ev = vim.api.nvim_eval_statusline(tstr, { winid = win2, use_winbar = true })
h.ok(ev.width <= budget, ("display width %d within budget %d"):format(ev.width, budget))
h.ok(vim.startswith(ev.str, "…"), "head-truncated with ellipsis: " .. ev.str)
h.contains(ev.str, "even_longer_method_name", "tail segment survives")
h.not_contains(ev.str, "very_long_directory_name", "head segment dropped")
-- under budget: untouched, no ellipsis
local ustr = render.build(long, { separator = " › ", max_width = 1000 })
h.not_contains(vim.api.nvim_eval_statusline(ustr, { winid = win2, use_winbar = true }).str,
    "…", "no ellipsis under budget")
-- a single over-budget segment is kept, never an empty bar
local sstr = render.build({ { text = ("x"):rep(80), hl = "BreadcrumbsFile" } },
    { separator = " › ", max_width = budget })
h.contains(sstr, ("x"):rep(80), "single over-budget segment kept")
-- a '#' in a symbol name must not corrupt the width math (lspsaga bug)
local hstr = render.build({
    { text = ("y"):rep(30), hl = "BreadcrumbsFile" },
    { text = "name#with#hashes", hl = "BreadcrumbsMethod" },
}, { separator = " › ", max_width = budget })
local hev = vim.api.nvim_eval_statusline(hstr, { winid = win2, use_winbar = true })
h.ok(hev.width <= budget, "width math survives '#' in names")
h.contains(hev.str, "name#with#hashes", "'#' name renders intact")
vim.api.nvim_win_close(win2, true)
h.step("truncation")

io.write("render_spec passed\n")
