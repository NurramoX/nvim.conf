vim.keymap.set("n", "<Esc>", "<cmd>nohlsearch<CR>")

vim.keymap.set("n", "<leader>q", vim.diagnostic.setloclist, { desc = "Open diagnostic [Q]uickfix list" })

vim.keymap.set("n", "gp", function() require("peek").definition() end, { desc = "[P]eek definition" })
vim.keymap.set("n", "gP", function() require("peek").type_definition() end, { desc = "[P]eek type definition" })

vim.keymap.set({ "n", "x" }, "<leader>sa", vim.lsp.buf.code_action, { desc = "[S]how code [A]ctions" })

vim.keymap.set("n", "<left>", '<cmd>echo "Use h to move!!"<CR>')
vim.keymap.set("n", "<right>", '<cmd>echo "Use l to move!!"<CR>')
vim.keymap.set("n", "<up>", '<cmd>echo "Use k to move!!"<CR>')
vim.keymap.set("n", "<down>", '<cmd>echo "Use j to move!!"<CR>')

