local ls = require("luasnip")
local s = ls.snippet
local i = ls.insert_node
local fmt = require("luasnip.extras.fmt").fmt

return {
  s("req", fmt([[local {} = require("{}")]], { i(1, "name"), i(2, "module") })),

  s("lfn", fmt([[
local function {}({})
  {}
end]], { i(1, "name"), i(2), i(0) })),

  s("fn", fmt([[
function({})
  {}
end]], { i(1), i(0) })),

  s("keymap", fmt([[vim.keymap.set("{}", "{}", {}, {{ desc = "{}" }})]],
    { i(1, "n"), i(2, "<leader>"), i(3, "function() end"), i(4, "desc") })),

  s("autocmd", fmt([[
vim.api.nvim_create_autocmd("{}", {{
  callback = function({})
    {}
  end,
}})]], { i(1, "BufWritePre"), i(2, "args"), i(0) })),
}
