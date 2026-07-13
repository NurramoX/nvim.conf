local M = {}

function M.check()
    local health = vim.health
    health.start("extect")

    for _, lang in ipairs({ "go", "yaml" }) do
        if vim.treesitter.language.add(lang) then
            health.ok(("parser installed: %s"):format(lang))
        else
            health.warn(("parser missing: %s (generic ladder only)"):format(lang))
        end
    end

    local served = 0
    for _, client in ipairs(vim.lsp.get_clients()) do
        if client:supports_method("textDocument/selectionRange") then
            health.ok(("selectionRange served by: %s"):format(client.name))
            served = served + 1
        end
    end
    if served == 0 then
        health.info("no attached client serves textDocument/selectionRange right now")
    end
end

return M
