-- Load smoke + end-to-end filetype detection through vim.filetype.match
-- against a real fixture chart on disk.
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

local anchor = require("anchor")

anchor.setup({})
check(anchor.is_configured(), "setup() marks the module configured")
check(anchor.config.hints.max_width == 40, "defaults ship")
check(anchor.config.bigfile.lines == 4000, "default bigfile valve")

anchor.setup({ hints = { max_width = 20 } })
check(anchor.config.hints.max_width == 20 and anchor.config.hints.enabled == true,
    "user opts deep-merge over defaults without clobbering siblings")

-- fixture chart on real disk -------------------------------------------------

local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp .. "/chart/templates/nested", "p")
vim.fn.mkdir(tmp .. "/plain/templates", "p")
local function touch(p)
    local f = assert(io.open(p, "w"))
    f:write("x: 1\n")
    f:close()
end
touch(tmp .. "/chart/Chart.yaml")
touch(tmp .. "/chart/values.yaml")
touch(tmp .. "/chart/templates/deployment.yaml")
touch(tmp .. "/chart/templates/_helpers.tpl")
touch(tmp .. "/chart/templates/NOTES.txt")
touch(tmp .. "/chart/templates/nested/svc.yml")
touch(tmp .. "/plain/templates/ci.yaml")

local function ft(p)
    return vim.filetype.match({ filename = p })
end

check(ft(tmp .. "/chart/templates/deployment.yaml") == "helm",
    "chart template yaml matches helm")
check(ft(tmp .. "/chart/templates/nested/svc.yml") == "helm",
    "nested template yml matches helm")
check(ft(tmp .. "/chart/templates/_helpers.tpl") == "helm",
    "_helpers.tpl matches helm")
check(ft(tmp .. "/chart/templates/NOTES.txt") == "helm",
    "NOTES.txt matches helm")
check(ft(tmp .. "/chart/values.yaml") == "yaml.helm-values",
    "chart values.yaml matches yaml.helm-values")
check(ft(tmp .. "/chart/Chart.yaml") == "yaml",
    "Chart.yaml stays plain yaml")
check(ft(tmp .. "/plain/templates/ci.yaml") == "yaml",
    "non-chart templates yaml falls through to yaml")

-- treesitter language plumbing ------------------------------------------------

check(vim.treesitter.language.get_lang("yaml.helm-values") == "yaml",
    "compound ft registered to the yaml parser")
check(vim.treesitter.language.get_lang("helm") == "helm",
    "helm ft resolves to the helm language")

vim.fn.delete(tmp, "rf")
print("load_spec: all passed")
