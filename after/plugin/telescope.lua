local telescope = require("telescope")
local builtin = require("telescope.builtin")
local themes = require("telescope.themes")

telescope.setup({
  defaults = {
    -- Prompt on top, results flowing down from it
    sorting_strategy = "ascending",
    layout_config = {
      prompt_position = "top",
    },
    mappings = {
      i = {
        -- Free <C-u> to clear the prompt instead of scrolling the preview
        ["<C-u>"] = false,
      },
    },
  },
})

-- Native fzf sorter, compiled by the PackChanged hook in plugin/plugins.lua
if not pcall(telescope.load_extension, "fzf") then
  vim.notify("telescope-fzf-native is not built, using the default sorter", vim.log.levels.WARN)
end

local function git_root()
  return vim.fs.root(vim.uv.cwd() or ".", ".git")
end

vim.keymap.set("n", "<leader>pf", function()
  if git_root() then
    builtin.git_files({ show_untracked = true })
  else
    builtin.find_files()
  end
end, { desc = "[P]ick project [F]iles" })

vim.keymap.set("n", "<leader>ps", function()
  builtin.live_grep({ cwd = git_root() })
end, { desc = "[P]roject [S]earch (grep)" })

vim.keymap.set("n", "<leader>pr", function()
  builtin.oldfiles({ only_cwd = true })
end, { desc = "[P]ick [R]ecent files" })

vim.keymap.set("n", "<leader>/", function()
  builtin.current_buffer_fuzzy_find(themes.get_dropdown({ previewer = false }))
end, { desc = "[/] Fuzzy search current buffer" })

vim.keymap.set("n", "<leader>b", builtin.buffers, { desc = "Pick [B]uffers" })

vim.keymap.set("n", "<leader>sh", function()
  builtin.keymaps({ show_plug = false })
end, { desc = "[S]how [H]elp: keymaps with descriptions" })

vim.keymap.set("n", "<leader>sd", function()
  builtin.diagnostics({ bufnr = 0 })
end, { desc = "[S]how [D]iagnostics list" })
