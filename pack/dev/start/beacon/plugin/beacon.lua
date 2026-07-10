if vim.g.loaded_beacon then
    return
end
vim.g.loaded_beacon = true

local beacon = require("beacon")
-- Config plugin/ files source before package plugin files: do not clobber an
-- earlier user setup() call.
if not beacon.is_configured() then
    beacon.setup()
end
