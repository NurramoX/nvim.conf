return {
  cmd = { "lua-language-server" },
  filetypes = { "lua" },
  root_markers = { ".luarc.json", ".luarc.jsonc", ".git" },
  settings = {
    Lua = {
      runtime = { version = "LuaJIT" },
      workspace = {
        checkThirdParty = false,
        -- Full runtimepath: gives completion for both core `vim.*` and plugin APIs.
        library = vim.api.nvim_get_runtime_file("", true),
      },
      completion = { callSnippet = "Replace" },
      telemetry = { enable = false },
    },
  },
}
