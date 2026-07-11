-- Entry-file smoke: sourcing plugin/lightbulb.lua applies defaults,
-- sets the load guard, and enable/disable round-trips.
local script = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(script, ":p:h:h")
vim.opt.runtimepath:prepend(root)
local h = dofile(root .. "/test/helpers.lua")

dofile(root .. "/plugin/lightbulb.lua")

h.eq(true, vim.g.loaded_lightbulb, "load guard set")
local lb = require("lightbulb")
h.ok(lb.is_configured(), "entry applied default setup")
h.eq(100, lb.get_config().debounce, "default debounce is 100ms")
h.eq("💡", lb.get_config().icon, "default icon")
h.eq(true, lb.get_config().sign, "sign on by default")
h.eq(false, lb.get_config().virtual_text, "virtual_text off by default")
h.ok(h.group_exists("lightbulb"), "main augroup exists")

local hl = vim.api.nvim_get_hl(0, { name = "LightBulbSign", link = true })
h.eq("DiagnosticSignHint", hl.link, "LightBulbSign default link defined")

h.ok((pcall(dofile, root .. "/plugin/lightbulb.lua")), "re-sourcing the entry is a no-op")
h.eq(100, lb.get_config().debounce, "re-source keeps config")

lb.disable()
h.ok(not h.group_exists("lightbulb"), "disable removes the main augroup")
lb.enable()
h.ok(h.group_exists("lightbulb"), "enable recreates the main augroup")

h.finish()
