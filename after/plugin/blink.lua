require("blink.cmp").setup({
  keymap = {
    preset = "super-tab",
    ["<CR>"] = { "accept", "fallback" },
  },
  snippets = { preset = "luasnip" },
  sources = {
    default = { "lsp", "snippets", "path" },
  },
  fuzzy = { implementation = "lua" },
  signature = {
    enabled = true,
    window = { border = "rounded" },
  },
  completion = {
    menu = { border = "rounded" },
    documentation = {
      auto_show = true,
      auto_show_delay_ms = 200,
      window = { border = "rounded" },
    },
    ghost_text = { enabled = false },
  },
})
