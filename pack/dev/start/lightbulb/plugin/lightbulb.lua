if vim.g.loaded_lightbulb then
    return
end
vim.g.loaded_lightbulb = true

local lightbulb = require("lightbulb")
if not lightbulb.is_configured() then
    lightbulb.setup()
end
