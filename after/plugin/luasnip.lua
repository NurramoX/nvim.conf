local ls = require("luasnip")

ls.setup({
  -- Replaces deprecated `history`; link_roots/exit_roots tuned so <Tab> won't re-enter finished snippets.
  keep_roots = true,
  link_roots = false,
  link_children = true,
  exit_roots = true,
  update_events = "TextChanged,TextChangedI",
  region_check_events = "CursorMoved",
})

-- Auto-discover per-filetype snippets from `lua/snippets/<filetype>.lua`.
-- Drop a new file in that directory and it's registered on next startup.
local snippets_dir = vim.fn.stdpath("config") .. "/lua/snippets"
for _, file in ipairs(vim.fn.readdir(snippets_dir)) do
  local ft = file:match("^(.+)%.lua$")
  if ft then
    ls.add_snippets(ft, require("snippets." .. ft))
  end
end
