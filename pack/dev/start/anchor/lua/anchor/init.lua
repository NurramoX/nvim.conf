-- anchor: the YAML/Helm experience — filetype detection, two-world
-- highlighting, readability decorations, inline values hints, yamlls
-- schema commands, live `helm template` preview. See work-items/07-anchor.md.

local M = {}

local defaults = {
    detect = true,
    lsp = true,
    decorations = {
        seams = true,
        footguns = true,
        top_keys = true,
    },
    hints = {
        enabled = true,
        values_file = "values.yaml",
        max_width = 40,
    },
    schema = {
        kubernetes_autodetect = true,
        catalog_ttl_days = 7,
    },
    preview = {
        split = "vsplit",
        debounce_ms = 150,
    },
    bigfile = { lines = 4000, bytes = 512 * 1024 },
}

M.config = vim.deepcopy(defaults)

local configured = false
local wired = false
local parsers_ensured = false

function M.is_configured()
    return configured
end

-- Belt-and-suspenders for injection: the config's FileType auto-installer
-- covers the buffer's own parser, but the yaml parser injected between
-- helm actions only loads if it exists. Fire-and-forget; absent manager
-- or parsers already present, this is a no-op.
local function ensure_parsers()
    if parsers_ensured then
        return
    end
    parsers_ensured = true
    local ok, ts = pcall(require, "nvim-treesitter")
    if not ok then
        return
    end
    local missing = {}
    for _, lang in ipairs({ "yaml", "helm" }) do
        if not vim.treesitter.language.add(lang) then
            missing[#missing + 1] = lang
        end
    end
    if #missing > 0 then
        pcall(ts.install, missing)
    end
end

-- Groups ship as defaults so lua/macchiato/init.lua can restyle them
-- post-merge; @anchor.template is deliberately empty — the tint hook.
local function define_highlights()
    local function hl(name, val)
        val.default = true
        vim.api.nvim_set_hl(0, name, val)
    end
    hl("AnchorDocLine", { link = "WinSeparator" })
    hl("AnchorTopKey", { link = "Title" })
    hl("AnchorFootgun", { link = "DiagnosticUnderlineWarn" })
    hl("AnchorHint", { link = "LspInlayHint" })
    hl("AnchorHintMissing", { link = "DiagnosticVirtualTextWarn" })
    vim.api.nvim_set_hl(0, "@anchor.template", { default = true })
end

local function wire()
    if wired then
        return
    end
    wired = true

    M.augroup = vim.api.nvim_create_augroup("anchor", { clear = true })

    define_highlights()
    vim.api.nvim_create_autocmd("ColorScheme", {
        group = M.augroup,
        callback = define_highlights,
    })

    if M.config.detect then
        require("anchor.detect").wire()
    end

    vim.api.nvim_create_autocmd("FileType", {
        group = M.augroup,
        pattern = { "helm", "yaml", "yaml.helm-values" },
        callback = function(args)
            ensure_parsers()
            require("anchor.decor").attach(args.buf)
        end,
    })

    -- Writing any values file refreshes hints in every open template of
    -- its chart on the next debounced repaint.
    vim.api.nvim_create_autocmd("BufWritePost", {
        group = M.augroup,
        pattern = { "values*.yaml", "values*.yml" },
        callback = function(args)
            local file = vim.uv.fs_realpath(args.match) or vim.fs.normalize(args.match)
            local dir = file:match("^(.*)/[^/]*$")
            if dir then
                require("anchor.values").invalidate(dir)
            end
            local decor = require("anchor.decor")
            for buf in pairs(decor._buffers) do
                if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "helm" then
                    decor.schedule(buf)
                end
            end
        end,
    })

    if M.config.lsp then
        for _, server in ipairs({ "helm_ls", "yamlls" }) do
            local ok, cfg = pcall(function()
                return vim.lsp.config[server]
            end)
            local cmd = ok and cfg and cfg.cmd
            if type(cmd) == "table" and vim.fn.executable(cmd[1]) == 1 then
                vim.lsp.enable(server)
            end
        end
    end

    require("anchor.schema").wire(M.augroup)

    vim.api.nvim_create_user_command("HelmValues", function()
        M.config.hints.enabled = not M.config.hints.enabled
        local decor = require("anchor.decor")
        for buf in pairs(decor._buffers) do
            if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "helm" then
                decor.repaint(buf)
            end
        end
        vim.notify("anchor: values hints " .. (M.config.hints.enabled and "on" or "off"))
    end, { desc = "Toggle inline values hints in helm buffers" })

    vim.api.nvim_create_user_command("HelmPreview", function()
        require("anchor.preview").toggle()
    end, { desc = "Toggle the live helm template preview split" })
end

-- The entry file calls this; it must not clobber an earlier user setup()
-- (config plugin/ files source before package plugin files).
function M.ensure_defaults()
    if configured then
        return
    end
    wire()
end

function M.setup(opts)
    M.config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
    configured = true
    wire()
end

return M
