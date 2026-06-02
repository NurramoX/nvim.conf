return {
  cmd = { "gopls" },
  filetypes = { "go", "gomod", "gowork", "gotmpl" },
  root_markers = { "go.work", "go.mod", ".git" },
  settings = {
    gopls = {
      gofumpt = true,                  -- stricter gofmt; pairs with format-on-save
      staticcheck = true,              -- ~100 extra analyzers beyond `go vet`
      usePlaceholders = true,          -- complete func(a, b) with jumpable param holes
      completeUnimported = true,       -- suggest unimported pkgs and auto-add the import
      analyses = {
        unusedparams = true,
        unusedwrite = true,
        shadow = true,
        nilness = true,
        useany = true,                 -- prefer `any` over `interface{}`
      },
      hints = {                        -- inline hints; toggled per-buffer via <leader>th
        assignVariableTypes = true,
        compositeLiteralFields = true,
        constantValues = true,
        functionTypeParameters = true,
        parameterNames = true,
        rangeVariableTypes = true,
      },
    },
  },
}
