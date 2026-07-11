if vim.g.loaded_peek then
    return
end
vim.g.loaded_peek = true

local peek = require("peek")
if not peek.is_configured() then
    peek.setup({})
end

vim.api.nvim_create_user_command("Peek", function(cmd)
    if cmd.fargs[1] == "type" then
        require("peek").type_definition()
    else
        require("peek").definition()
    end
end, {
    nargs = "?",
    complete = function()
        return { "definition", "type" }
    end,
    desc = "Peek the definition (or type definition) in a floating window",
})
