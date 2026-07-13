if vim.g.loaded_extect then
    return
end
vim.g.loaded_extect = true

require("extect").ensure_defaults()
