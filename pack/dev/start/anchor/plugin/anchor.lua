if vim.g.loaded_anchor then
    return
end
vim.g.loaded_anchor = true

require("anchor").ensure_defaults()
