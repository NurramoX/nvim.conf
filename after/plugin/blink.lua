require("blink.cmp").setup({
  keymap = { preset = "super-tab" },
  snippets = { preset = "luasnip" },
  sources = {
    default = { "lsp", "snippets", "path" },
  },
  fuzzy = { implementation = "lua" },
  signature = { enabled = true },
  completion = {
    documentation = { auto_show = true, auto_show_delay_ms = 200 },
    ghost_text = { enabled = false },
  },
})
