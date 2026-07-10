-- Per-SymbolKind icon and highlight-link table (LSP SymbolKind 1..26).
-- Nerd-font glyphs, no devicons dependency. Highlight groups:
--   Breadcrumbs<KindName>  (e.g. BreadcrumbsClass, BreadcrumbsMethod)
--   BreadcrumbsFile, BreadcrumbsFolder, BreadcrumbsSep
-- All defined with default = true so colorschemes can override.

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

function M.apply_highlights(kind_table)
    for num, def in pairs(kind_table) do
        local name = vim.lsp.protocol.SymbolKind[num]
        if type(name) == "string" then
            vim.api.nvim_set_hl(0, "Breadcrumbs" .. name, { link = def.hl, default = true })
        end
    end
    vim.api.nvim_set_hl(0, "BreadcrumbsSep", { link = "Comment", default = true })
    vim.api.nvim_set_hl(0, "BreadcrumbsFile", { link = "Title", default = true })
    vim.api.nvim_set_hl(0, "BreadcrumbsFolder", { link = "Comment", default = true })
end

return M
