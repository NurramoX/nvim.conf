-- Plain yaml only: helm templates and values files belong to helm_ls,
-- which drives its own yamlls internally — attaching this one there too
-- would double diagnostics on unrendered templates.
return {
    cmd = { "yaml-language-server", "--stdio" },
    filetypes = { "yaml" },
    root_markers = { ".git" },
    settings = {
        redhat = { telemetry = { enabled = false } },
        yaml = {
            schemaStore = { enable = true },
        },
    },
}
