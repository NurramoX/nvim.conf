vim.keymap.set("n", "<Esc>", "<cmd>nohlsearch<CR>")

vim.keymap.set("n", "<leader>q", vim.diagnostic.setloclist, { desc = "Open diagnostic [Q]uickfix list" })

vim.keymap.set("n", "gp", function() require("peek").definition() end, { desc = "[P]eek definition" })
vim.keymap.set("n", "gP", function() require("peek").type_definition() end, { desc = "[P]eek type definition" })
vim.keymap.set("n", "<leader>zen", function() require("zen").toggle() end, { desc = "Toggle [Zen] reading float" })

vim.keymap.set({ "n", "x" }, "<leader>ca", vim.lsp.buf.code_action, { desc = "Show [C]ode [A]ctions" })

vim.keymap.set("i", "<C-l>", "<Plug>(pairs-fastwarp)", { desc = "Pairs: drag closer over next unit" })
vim.keymap.set("i", "<C-S-l>", "<Plug>(pairs-fastwarp-back)", { desc = "Pairs: drag closer back" })
vim.keymap.set("i", "<C-j>", "<Plug>(pairs-jump-out)", { desc = "Pairs: jump past nearest closer" })
vim.keymap.set("i", "<C-s>", "<Plug>(pairs-fastwrap)", { desc = "Pairs: place closer at hinted site" })

vim.keymap.set({ "n", "x" }, "<C-Space>", "<Plug>(ExtectExpand)", { desc = "Extend selection" })

vim.keymap.set("n", "ys", "<Plug>(surround-add)", { desc = "Surround: add around a motion" })
vim.keymap.set("n", "yss", "<Plug>(surround-add-line)", { desc = "Surround: add around the line" })
vim.keymap.set("x", "S", "<Plug>(surround-visual)", { desc = "Surround: add around the selection" })
vim.keymap.set("n", "S", "<Nop>", { desc = "Disabled" })
vim.keymap.set("n", "ds", "<Plug>(surround-delete)", { desc = "Surround: delete" })
vim.keymap.set("n", "cs", "<Plug>(surround-change)", { desc = "Surround: change" })

vim.keymap.set("n", "<left>", '<cmd>echo "Use h to move!!"<CR>')
vim.keymap.set("n", "<right>", '<cmd>echo "Use l to move!!"<CR>')
vim.keymap.set("n", "<up>", '<cmd>echo "Use k to move!!"<CR>')
vim.keymap.set("n", "<down>", '<cmd>echo "Use j to move!!"<CR>')

