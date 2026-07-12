if vim.g.loaded_pairs then
    return
end
vim.g.loaded_pairs = true

local p = require("pairs")
-- Config plugin/ files source before package plugin files: do not clobber an
-- earlier user setup() call.
if not p.is_configured() then
    p.setup()
end
