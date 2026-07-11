-- Highlight-group wiring: kind groups are BreadcrumbsKind<Name> so SymbolKind
-- 1 ("File") cannot collide with the filename-segment group BreadcrumbsFile,
-- default = true keeps colorscheme/user definitions winning, and an explicit
-- hl override passed to setup() takes effect even though the plugin entry
-- already defined the groups as defaults earlier.

local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local h = dofile(here .. "/helpers.lua")
vim.opt.runtimepath:prepend(vim.fn.fnamemodify(here, ":h"))

local kinds = require("breadcrumbs.kinds")

local function link_of(group)
    return vim.api.nvim_get_hl(0, { name = group, link = true }).link
end

-- simulate a colorscheme/user definition existing before the plugin loads
vim.api.nvim_set_hl(0, "BreadcrumbsKindClass", { link = "ErrorMsg" })

-- the plugin entry's automatic setup() applies the defaults
kinds.apply_highlights(kinds.defaults)

h.eq("Tag", link_of("BreadcrumbsKindFile"), "File KIND group links its kind hl")
h.eq("Title", link_of("BreadcrumbsFile"), "file SEGMENT group independent of the File kind")
h.eq("ErrorMsg", link_of("BreadcrumbsKindClass"), "pre-existing definition wins over default")
h.eq("Function", link_of("BreadcrumbsKindMethod"), "untouched kind gets its default")
h.step("defaults + collision split")

-- a later explicit setup() override must beat the earlier default definition
require("breadcrumbs").setup({ kinds = { Method = { hl = "WarningMsg" } } })
h.eq("WarningMsg", link_of("BreadcrumbsKindMethod"), "explicit setup() hl override applied")
h.eq("Function", link_of("BreadcrumbsKindFunction"), "non-overridden kind stays default")
h.eq("Title", link_of("BreadcrumbsFile"), "segment group unaffected by kind override")
require("breadcrumbs").disable()
h.step("setup override wins")

io.write("hl_spec passed\n")
