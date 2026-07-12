local config = require("pairs.config")
local engine = require("pairs.engine")
local gestures = require("pairs.gestures")
local marks = require("pairs.marks")

local M = {}

local configured = false
local owned = {}

local function user_mapped(lhs)
    local dict = vim.fn.maparg(lhs, "i", false, true)
    if next(dict) == nil then
        return false
    end
    -- Nvim ships default insert-mode maps for <C-w>/<C-u> (:h i_CTRL-W-default);
    -- those are fair game, only real user mappings are.
    return not (dict.desc or ""):match("^:help i_CTRL%-.%-default$")
end

local function map_once(lhs, fn, desc)
    if owned[lhs] then
        return
    end
    -- Mechanism keys never clobber a pre-existing user mapping.
    if user_mapped(lhs) then
        return
    end
    vim.keymap.set("i", lhs, fn, { expr = true, replace_keycodes = false, desc = desc })
    owned[lhs] = true
end

local function install()
    vim.api.nvim_set_hl(0, "PairsFastwrapHint", { link = "IncSearch", default = true })
    vim.api.nvim_set_hl(0, "PairsFastwrapShadow", { link = "Comment", default = true })

    local opts = config.options
    for key in pairs(config.index.triggers) do
        map_once(key, function()
            return engine.on_key(key)
        end, ("Pairs action for %q"):format(key))
    end
    if opts.deletion or opts.expand_cr then
        map_once("<BS>", engine.bs, "Pairs-aware backspace")
    end
    if opts.deletion then
        map_once("<C-h>", engine.bs, "Pairs-aware backspace")
        map_once("<C-w>", engine.cw, "Pairs-aware word wipe")
        map_once("<C-u>", engine.cu, "Pairs-aware line wipe")
    end
    if opts.expand_cr then
        map_once("<CR>", engine.cr, "Pairs block expansion")
    end

    vim.keymap.set("i", "<Plug>(pairs-fastwarp)", gestures.fastwarp,
        { desc = "Pairs: drag closer over the next unit" })
    vim.keymap.set("i", "<Plug>(pairs-fastwarp-back)", gestures.fastwarp_back,
        { desc = "Pairs: drag closer back over the previous unit" })
    vim.keymap.set("i", "<Plug>(pairs-jump-out)", gestures.jump_out,
        { desc = "Pairs: jump past the nearest closer" })
    vim.keymap.set("i", "<Plug>(pairs-fastwrap)", gestures.fastwrap,
        { desc = "Pairs: place the closer at a hinted site" })

    local group = vim.api.nvim_create_augroup("pairs", { clear = true })
    vim.api.nvim_create_autocmd({ "InsertCharPre", "TextChangedI", "InsertLeavePre" }, {
        group = group,
        callback = function(args)
            marks.check(args.buf)
        end,
    })
    vim.api.nvim_create_autocmd("InsertLeave", {
        group = group,
        callback = function(args)
            marks.drop_pending(args.buf)
        end,
    })
    vim.api.nvim_create_autocmd("BufWipeout", {
        group = group,
        callback = function(args)
            marks.wipe(args.buf)
        end,
    })
    if opts.adopt_blink then
        vim.api.nvim_create_autocmd("User", {
            group = group,
            pattern = "BlinkCmpAccept",
            callback = function(args)
                marks.adopt(args.buf)
            end,
        })
    end
end

function M.setup(opts)
    config.set(opts)
    M.config = config.options
    configured = true
    install()
end

function M.is_configured()
    return configured
end

return M
