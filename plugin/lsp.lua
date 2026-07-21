-- LSP orchestrator.
--
-- Per-server configs live in `lsp/<server>.lua` and are auto-loaded by
-- Neovim 0.11+ when the corresponding name is passed to `vim.lsp.enable`.
-- The `LspAttach` autocmd below adds inlay hints, a manual format keymap,
-- and a Go-only save-time hook for `source.organizeImports` + format.

vim.lsp.enable({ "gopls", "lua_ls", "marksman" })

vim.api.nvim_create_autocmd("LspAttach", {
  group = vim.api.nvim_create_augroup("lsp-attach", { clear = true }),
  callback = function(args)
    local bufnr = args.buf
    local client = vim.lsp.get_client_by_id(args.data.client_id)
    if not client then return end

    if client:supports_method("textDocument/inlayHint") then
      vim.keymap.set("n", "<leader>th", function()
        local enabled = vim.lsp.inlay_hint.is_enabled({ bufnr = bufnr })
        vim.lsp.inlay_hint.enable(not enabled, { bufnr = bufnr })
      end, { buffer = bufnr, desc = "Toggle inlay hints" })
    end

    if client:supports_method("textDocument/formatting") then
      vim.keymap.set("n", "<leader>f", function() vim.lsp.buf.format() end,
        { buffer = bufnr, desc = "Format buffer" })
    end

    if client:supports_method("textDocument/rename") then
      vim.keymap.set("n", "<leader>rn", vim.lsp.buf.rename,
        { buffer = bufnr, desc = "[R]e[n]ame symbol" })
    end

    if client:supports_method("textDocument/definition") then
      vim.keymap.set("n", "gd", vim.lsp.buf.definition,
        { buffer = bufnr, desc = "Go to definition" })
    end

    if vim.bo[bufnr].filetype == "go" then
      vim.api.nvim_create_autocmd("BufWritePre", {
        buffer = bufnr,
        callback = function()
          local params = vim.lsp.util.make_range_params(0, client.offset_encoding)
          params.context = { only = { "source.organizeImports" }, diagnostics = {} }
          local result = client:request_sync("textDocument/codeAction", params, 1000, bufnr)
          for _, action in ipairs((result or {}).result or {}) do
            if action.edit then
              vim.lsp.util.apply_workspace_edit(action.edit, client.offset_encoding)
            end
            if action.command then
              client:exec_cmd(type(action.command) == "table" and action.command or action)
            end
          end
          vim.lsp.buf.format({ bufnr = bufnr, async = false, id = client.id })
        end,
      })
    end
  end,
})
