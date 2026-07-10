if vim.g.loaded_breadcrumbs then
    return
end
vim.g.loaded_breadcrumbs = true

local breadcrumbs = require("breadcrumbs")

-- Config plugin/ files source before package plugin files: never clobber
-- an earlier user setup() call.
if not breadcrumbs.did_setup() then
    breadcrumbs.setup()
end

local subcommands = { "toggle", "enable", "disable" }

vim.api.nvim_create_user_command("Breadcrumbs", function(cmd)
    local action = cmd.fargs[1] or "toggle"
    if vim.tbl_contains(subcommands, action) then
        breadcrumbs[action]()
    else
        vim.notify("Breadcrumbs: unknown subcommand: " .. action, vim.log.levels.ERROR)
    end
end, {
    nargs = "?",
    desc = "Toggle/enable/disable winbar breadcrumbs",
    complete = function(arg_lead)
        return vim.tbl_filter(function(s)
            return s:find(arg_lead, 1, true) == 1
        end, subcommands)
    end,
})
