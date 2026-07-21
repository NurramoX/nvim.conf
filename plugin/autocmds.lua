vim.api.nvim_create_autocmd("TextYankPost", {
  desc = "Highlight when yanking (copying) text",
  group = vim.api.nvim_create_augroup("highlight-yank", { clear = true }),
  callback = function() vim.hl.on_yank() end,
})

vim.api.nvim_create_autocmd("BufWritePre", {
  desc = "Reflow markdown with prettier (opt out per buffer via :MdFmtToggle)",
  group = vim.api.nvim_create_augroup("markdown-format", { clear = true }),
  pattern = "*.md",
  callback = function(ev)
    if vim.b[ev.buf].md_autoformat == false then return end
    if vim.fn.executable("prettier") ~= 1 then return end
    local lines = vim.api.nvim_buf_get_lines(ev.buf, 0, -1, false)
    local result = vim.system(
      { "prettier", "--parser", "markdown", "--prose-wrap", "always", "--print-width", "64" },
      { stdin = table.concat(lines, "\n") .. "\n" }
    ):wait()
    if result.code ~= 0 then
      vim.notify("prettier failed:\n" .. (result.stderr or ""), vim.log.levels.WARN)
      return
    end
    local formatted = vim.split(result.stdout or "", "\n")
    if formatted[#formatted] == "" then table.remove(formatted) end
    if not vim.deep_equal(lines, formatted) then
      local view = vim.fn.winsaveview()
      vim.api.nvim_buf_set_lines(ev.buf, 0, -1, false, formatted)
      vim.fn.winrestview(view)
    end
  end,
})
