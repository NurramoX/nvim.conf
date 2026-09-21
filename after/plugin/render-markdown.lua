require("render-markdown").setup({
    enabled = false,
    completions = { blink = { enabled = true } },
    anti_conceal = { enabled = false },
})

vim.keymap.set("n", "<leader>tm", function()
    require("render-markdown").toggle()
end, { desc = "Toggle markdown rendering" })
