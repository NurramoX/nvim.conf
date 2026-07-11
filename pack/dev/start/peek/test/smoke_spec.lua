-- Load smoke: module + setup headless, entry file sources cleanly, is
-- guarded, defines :Peek, and never clobbers an earlier user setup().
local script = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(script, ":p:h:h")
vim.opt.runtimepath:prepend(root)
local h = dofile(root .. "/test/helpers.lua")

local peek = require("peek")
peek.setup({ width = 0.7, keys = { quit = "<Esc>" } })
h.eq(0.7, peek.get_config().width, "setup applies user opts")
h.eq("<Esc>", peek.get_config().keys.quit, "nested key override applied")
h.eq("<C-o>", peek.get_config().keys.edit, "unset keys keep defaults")

dofile(root .. "/plugin/peek.lua")
h.eq(true, vim.g.loaded_peek, "load guard set")
h.eq(0.7, peek.get_config().width, "entry must not clobber earlier setup()")
h.ok(vim.api.nvim_get_commands({})["Peek"] ~= nil, ":Peek defined")

dofile(root .. "/plugin/peek.lua") -- re-source is a no-op

-- :Peek with no client notifies instead of erroring
local log, restore = h.capture_notify()
vim.cmd.Peek()
h.eq(1, #log, "no-client invocation notifies")
h.eq(vim.log.levels.INFO, log[1].level, "at INFO level")
restore()

-- re-setup closes an active peek and resets config
peek.setup({})
h.eq(0.6, peek.get_config().width, "re-setup restores defaults")
h.eq(nil, peek._active(), "no active peek after setup")

h.finish()
