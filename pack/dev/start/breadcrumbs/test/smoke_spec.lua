-- Load smoke test: module + setup succeed headless, entry file sources
-- cleanly, is guarded, defines the command, and never clobbers an earlier
-- user setup() call.

local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local h = dofile(here .. "/helpers.lua")
local root = vim.fn.fnamemodify(here, ":h")
vim.opt.runtimepath:prepend(root)

-- user setup() before the entry file sources (config plugin/ runs first)
local breadcrumbs = require("breadcrumbs")
breadcrumbs.setup({ separator = " | ", folder_level = 2 })
h.eq(" | ", breadcrumbs._debug().config.separator, "setup applies user opts")
h.step("setup before entry")

dofile(root .. "/plugin/breadcrumbs.lua")
h.eq(true, vim.g.loaded_breadcrumbs, "load guard set")
h.eq(" | ", breadcrumbs._debug().config.separator, "entry must not clobber earlier setup()")
h.ok(vim.api.nvim_get_commands({})["Breadcrumbs"] ~= nil, "user command defined")
h.step("entry file")

-- re-sourcing is a no-op
dofile(root .. "/plugin/breadcrumbs.lua")
h.step("entry re-source guarded")

-- setup is re-callable and normalizes kinds overrides (name or number keys)
breadcrumbs.setup({ kinds = { Method = { icon = "M " }, [12] = { hl = "Special" } } })
local dbg = breadcrumbs._debug()
h.eq("M ", dbg.kinds[6].icon, "named kind override applied")
h.eq("Function", dbg.kinds[6].hl, "unset kind fields keep defaults")
h.eq("Special", dbg.kinds[12].hl, "numbered kind override applied")
h.eq(" › ", dbg.config.separator, "re-setup resets unspecified opts to defaults")
h.eq(true, dbg.enabled, "setup enables the plugin")
h.step("re-setup")

-- every SymbolKind 1..26 has a non-empty icon and highlight link,
-- and all groups exist after setup
local kinds = require("breadcrumbs.kinds")
for num = 1, 26 do
    local def = kinds.defaults[num]
    h.ok(type(def) == "table", "kind " .. num .. " defined")
    h.ok(type(def.icon) == "string" and vim.api.nvim_strwidth(def.icon) > 0, "kind " .. num .. " icon")
    h.ok(type(def.hl) == "string" and def.hl ~= "", "kind " .. num .. " hl link")
    local name = vim.lsp.protocol.SymbolKind[num]
    h.ok(vim.fn.hlexists("BreadcrumbsKind" .. name) == 1, "group BreadcrumbsKind" .. name)
end
for _, group in ipairs({ "BreadcrumbsSep", "BreadcrumbsFile", "BreadcrumbsFolder" }) do
    h.ok(vim.fn.hlexists(group) == 1, "group " .. group)
end
h.step("kind table + highlight groups")

io.write("smoke_spec passed\n")
