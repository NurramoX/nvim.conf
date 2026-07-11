-- Per-SymbolKind icon and highlight-link table (LSP SymbolKind 1..26).
-- Nerd-font glyphs, no devicons dependency. Highlight groups:
--   BreadcrumbsKind<Name>  (e.g. BreadcrumbsKindClass, BreadcrumbsKindMethod)
--   BreadcrumbsFile, BreadcrumbsFolder, BreadcrumbsSep
-- Kind groups carry the "Kind" infix because SymbolKind 1 is named "File",
-- which would otherwise collide with the filename-segment group
-- BreadcrumbsFile and make the two unstylable independently.

local M = {}

M.defaults = {
    [1] = { icon = "󰈔 ", hl = "Tag" }, -- File
    [2] = { icon = "󰆧 ", hl = "Exception" }, -- Module
    [3] = { icon = "󰌗 ", hl = "Include" }, -- Namespace
    [4] = { icon = "󰏖 ", hl = "Label" }, -- Package
    [5] = { icon = "󰠱 ", hl = "Include" }, -- Class
    [6] = { icon = "󰆧 ", hl = "Function" }, -- Method
    [7] = { icon = "󰜢 ", hl = "@property" }, -- Property
    [8] = { icon = "󰇽 ", hl = "@field" }, -- Field
    [9] = { icon = "󰒓 ", hl = "@constructor" }, -- Constructor
    [10] = { icon = "󰕘 ", hl = "@number" }, -- Enum
    [11] = { icon = "󰜰 ", hl = "Type" }, -- Interface
    [12] = { icon = "󰊕 ", hl = "Function" }, -- Function
    [13] = { icon = "󰀫 ", hl = "@variable" }, -- Variable
    [14] = { icon = "󰏿 ", hl = "Constant" }, -- Constant
    [15] = { icon = "󰀬 ", hl = "String" }, -- String
    [16] = { icon = "󰎠 ", hl = "Number" }, -- Number
    [17] = { icon = "󰨙 ", hl = "Boolean" }, -- Boolean
    [18] = { icon = "󰅪 ", hl = "Type" }, -- Array
    [19] = { icon = "󰅩 ", hl = "Type" }, -- Object
    [20] = { icon = "󰌋 ", hl = "Constant" }, -- Key
    [21] = { icon = "󰟢 ", hl = "Constant" }, -- Null
    [22] = { icon = "󰕘 ", hl = "Number" }, -- EnumMember
    [23] = { icon = "󰌗 ", hl = "Type" }, -- Struct
    [24] = { icon = "󰉁 ", hl = "Constant" }, -- Event
    [25] = { icon = "󰆕 ", hl = "Operator" }, -- Operator
    [26] = { icon = "󰊄 ", hl = "Type" }, -- TypeParameter
}

-- Merge a user override table into the defaults. Keys may be SymbolKind
-- numbers or names ("Method"); values are partial { icon?, hl? } tables.
function M.merge(user)
    local out = vim.deepcopy(M.defaults)
    for key, val in pairs(user or {}) do
        local num = key
        if type(key) == "string" then
            num = vim.lsp.protocol.SymbolKind[key]
        end
        if type(num) == "number" and out[num] and type(val) == "table" then
            out[num] = vim.tbl_extend("force", out[num], val)
        end
    end
    return out
end

-- Groups are default = true links so colorschemes can override — except
-- kinds whose hl the user set explicitly in setup(): the entry file has
-- already defined those groups as defaults by then, and a default link
-- never overrides an existing group, so explicit overrides are forced.
function M.apply_highlights(kind_table, user_overrides)
    local forced = {}
    for key, val in pairs(user_overrides or {}) do
        local num = type(key) == "string" and vim.lsp.protocol.SymbolKind[key] or key
        if type(num) == "number" and type(val) == "table" and val.hl ~= nil then
            forced[num] = true
        end
    end
    for num, def in pairs(kind_table) do
        local name = vim.lsp.protocol.SymbolKind[num]
        if type(name) == "string" then
            vim.api.nvim_set_hl(0, "BreadcrumbsKind" .. name,
                { link = def.hl, default = not forced[num] })
        end
    end
    vim.api.nvim_set_hl(0, "BreadcrumbsSep", { link = "Comment", default = true })
    vim.api.nvim_set_hl(0, "BreadcrumbsFile", { link = "Title", default = true })
    vim.api.nvim_set_hl(0, "BreadcrumbsFolder", { link = "Comment", default = true })
end

return M
