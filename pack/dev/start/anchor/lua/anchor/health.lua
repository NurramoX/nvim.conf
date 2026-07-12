local M = {}

function M.check()
    vim.health.start("anchor")

    for _, lang in ipairs({ "yaml", "helm" }) do
        if vim.treesitter.language.add(lang) then
            vim.health.ok(("treesitter parser: %s"):format(lang))
        else
            vim.health.warn(("treesitter parser missing: %s"):format(lang),
                "opening a yaml/helm buffer auto-installs it when nvim-treesitter is present")
        end
    end

    local binaries = {
        { "helm_ls", "brew install helm-ls" },
        { "yaml-language-server", "brew install yaml-language-server" },
        { "helm", "brew install helm — needed for :HelmPreview only" },
    }
    for _, bin in ipairs(binaries) do
        if vim.fn.executable(bin[1]) == 1 then
            vim.health.ok(("executable: %s"):format(bin[1]))
        else
            vim.health.warn(("executable missing: %s"):format(bin[1]), bin[2])
        end
    end
end

return M
