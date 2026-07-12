local config = require("surround.config")
local actions = require("surround.actions")

local M = {}

local configured = false

local function map_plug()
    vim.keymap.set("n", "<Plug>(surround-add)", function()
        return actions.operator("add", true)
    end, { expr = true, replace_keycodes = true, desc = "Surround: add around a motion" })

    vim.keymap.set("n", "<Plug>(surround-add-line)", function()
        return actions.operator("add_line", false)
    end, { expr = true, replace_keycodes = true, desc = "Surround: add around the line" })

    vim.keymap.set("x", "<Plug>(surround-visual)",
        ":<C-u>lua require('surround.actions').add('visual')<CR>",
        { silent = true, desc = "Surround: add around the selection" })

    vim.keymap.set("n", "<Plug>(surround-delete)", function()
        return actions.operator("delete", false)
    end, { expr = true, replace_keycodes = true, desc = "Surround: delete" })

    vim.keymap.set("n", "<Plug>(surround-change)", function()
        return actions.operator("replace", false)
    end, { expr = true, replace_keycodes = true, desc = "Surround: change" })
end

function M.setup(opts)
    config.set(opts)
    M.config = config.options

    vim.api.nvim_set_hl(0, "SurroundFlash", { link = "IncSearch", default = true })

    map_plug()

    local group = vim.api.nvim_create_augroup("surround", { clear = true })
    vim.api.nvim_create_autocmd("VimLeavePre", {
        group = group,
        callback = function()
            actions.clear_flash()
        end,
    })
    vim.api.nvim_create_autocmd("BufWipeout", {
        group = group,
        callback = function(args)
            actions.on_bufwipeout(args.buf)
        end,
    })

    configured = true
end

function M.is_configured()
    return configured
end

return M
