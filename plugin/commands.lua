-- Reload the config by restarting in place (:h :restart) while restoring
-- open buffers/windows through a throwaway session. In-session re-sourcing
-- is not reliable: stale lua modules stay cached and autocmds duplicate.
vim.api.nvim_create_user_command("Refresh", function(cmd)
  local session = vim.fn.fnameescape(vim.fn.stdpath("state") .. "/refresh-session.vim")
  vim.cmd("mksession! " .. session)
  local quit = cmd.bang and "+qall! " or ""
  vim.cmd("restart " .. quit .. "source " .. session)
end, { bang = true, desc = "Restart nvim in place, reloading the config (! discards unsaved changes)" })

vim.api.nvim_create_user_command("MdFmtToggle", function()
  vim.b.md_autoformat = vim.b.md_autoformat == false
  local state = vim.b.md_autoformat == false and "disabled" or "enabled"
  vim.notify("markdown autoformat " .. state .. " for this buffer")
end, { desc = "Toggle prettier-on-save for the current markdown buffer" })
