local M = {}

M.defaults = {
    n_lines = 20,
    -- cover | cover_or_next | cover_or_prev | cover_or_nearest
    search_method = "cover_or_next",
    highlight = { enable = true, duration = 150 },
    silent = false,
}

M.options = vim.deepcopy(M.defaults)

M.search_methods = {
    cover = true,
    cover_or_next = true,
    cover_or_prev = true,
    cover_or_nearest = true,
}

function M.set(opts)
    local merged = vim.tbl_deep_extend("force", M.defaults, opts or {})
    if not M.search_methods[merged.search_method] then
        vim.notify(
            ("(surround) invalid search_method %q; keeping %q"):format(
                tostring(merged.search_method), M.defaults.search_method),
            vim.log.levels.ERROR
        )
        merged.search_method = M.defaults.search_method
    end
    M.options = merged
    return merged
end

return M
