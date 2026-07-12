if vim.g.loaded_surround then
    return
end
vim.g.loaded_surround = true

local surround = require("surround")
-- Config plugin/ files source before package plugin files: do not clobber an
-- earlier user setup() call.
if not surround.is_configured() then
    surround.setup()
end
