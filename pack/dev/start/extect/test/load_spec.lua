-- Load smoke: module loads, defaults merge, <Plug> mappings exist,
-- ensure_defaults never clobbers an earlier setup().
-- Run: nvim --clean -l test/load_spec.lua

local src = debug.getinfo(1, "S").source:sub(2)
local root = vim.fs.dirname(vim.fs.dirname(assert(vim.uv.fs_realpath(src))))
vim.opt.runtimepath:prepend(root)

local function check(cond, msg)
    if not cond then
        io.stderr:write("FAIL - " .. msg .. "\n")
        os.exit(1)
    end
    print("ok - " .. msg)
end

local extect = require("extect")

-- lsp = false: house rule, specs never talk to real servers
extect.setup({ providers = { lsp = false } })
check(extect.is_configured(), "setup() marks the module configured")
check(extect.config.lsp.timeout_ms == 150, "defaults ship")
check(extect.config.providers.treesitter == true and extect.config.providers.lsp == false,
    "user opts deep-merge over defaults without clobbering siblings")

extect.ensure_defaults()
check(extect.config.providers.lsp == false, "ensure_defaults respects an earlier setup()")

for _, mode in ipairs({ "n", "x" }) do
    local map = vim.fn.maparg("<Plug>(ExtectExpand)", mode, false, true)
    check(map.callback ~= nil, ("<Plug>(ExtectExpand) mapped in %s"):format(mode))
end

-- expand() in an empty scratch buffer is a silent no-op
vim.api.nvim_set_current_buf(vim.api.nvim_create_buf(false, true))
extect.expand()
check(vim.api.nvim_get_mode().mode == "n", "empty buffer expand is a no-op")

print("load_spec: all passed")
