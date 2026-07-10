-- Runtime contract: a user setup() that ran before the entry file sources
-- must not be clobbered by the entry's default setup.
local script = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(script, ":p:h:h")
vim.opt.runtimepath:prepend(root)
local h = dofile(root .. "/test/helpers.lua")

local lb = require("lightbulb")
lb.setup({ debounce = 55, virtual_text = true, ignore = { ft = { "help" } } })

dofile(root .. "/plugin/lightbulb.lua")

h.eq(true, vim.g.loaded_lightbulb, "load guard set")
h.eq(55, lb.get_config().debounce, "entry did not clobber user debounce")
h.eq(true, lb.get_config().virtual_text, "entry did not clobber user virtual_text")
h.eq({ "help" }, lb.get_config().ignore.ft, "entry did not clobber user ignore list")

h.finish()
