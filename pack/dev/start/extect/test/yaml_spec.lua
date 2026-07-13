-- The yaml ladder: scalar → pair → sibling block → parent pair →
-- document, plus the block-scalar interior extra. Skips with a notice
-- when the yaml grammar is absent.
-- Run: nvim --clean -l test/yaml_spec.lua

local src = debug.getinfo(1, "S").source:sub(2)
local root = vim.fs.dirname(vim.fs.dirname(assert(vim.uv.fs_realpath(src))))
vim.opt.runtimepath:prepend(root)
vim.opt.runtimepath:prepend(vim.fn.expand("~/.local/share/nvim/site"))

local function check(cond, msg)
    if not cond then
        io.stderr:write("FAIL - " .. msg .. "\n")
        os.exit(1)
    end
    print("ok - " .. msg)
end

local extect = require("extect")
extect.setup({ providers = { lsp = false } })

if not vim.treesitter.language.add("yaml") then
    print("skip - yaml parser not installed; yaml_spec skipped")
    print("yaml_spec: all passed")
    return
end

local code = {
    "image:",
    "  repository: nginx/nginx",
    "  tag: \"1.25\"",
    "config: |",
    "  first line",
    "  second line",
    "---",
    "name: other",
}

local buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(buf, 0, -1, true, code)
vim.api.nvim_set_current_buf(buf)
vim.bo[buf].filetype = "yaml"

local function seltext()
    local region = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = "v" })
    return table.concat(region, "\n")
end

local function ladder_from(row, col)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
    vim.api.nvim_win_set_cursor(0, { row, col })
    local steps = {}
    local prev = nil
    for _ = 1, 40 do
        extect.expand()
        local cur = seltext()
        if cur == prev then
            break
        end
        steps[#steps + 1] = cur
        prev = cur
    end
    return steps
end

local function index_of(steps, text)
    for i, s in ipairs(steps) do
        if s == text then
            return i
        end
    end
end

-- structural ascent from a nested scalar --------------------------------------

local steps = ladder_from(2, code[2]:find("nginx") - 1)
check(steps[1] == "nginx", "first press selects the word")
check(steps[2] == "nginx/nginx", "then the whole scalar")
check(steps[3] == "repository: nginx/nginx", "then the key: value pair")
check(index_of(steps, "repository: nginx/nginx\n  tag: \"1.25\"") ~= nil, "then the sibling block")
check(index_of(steps, table.concat(vim.list_slice(code, 1, 3), "\n")) ~= nil, "then the parent pair")

local doc1 = table.concat(vim.list_slice(code, 1, 6), "\n")
check(index_of(steps, doc1) ~= nil, "then the document (multi-doc respected)")

for i = 2, #steps do
    check(#steps[i] > #steps[i - 1], ("step %d strictly grows"):format(i))
end
check(steps[#steps] == table.concat(code, "\n"), "ladder ends at the whole file")

-- block scalar interior --------------------------------------------------------

steps = ladder_from(5, code[5]:find("first") - 1)
check(steps[1] == "first", "word inside the block scalar")
check(steps[2] == "first line", "then the trimmed line")
check(steps[3] == "first line\n  second line", "then the scalar content without the indicator (lang extra)")
check(index_of(steps, "|\n  first line\n  second line") ~= nil, "then the whole block scalar")
check(index_of(steps, table.concat(vim.list_slice(code, 4, 6), "\n")) ~= nil, "then the config pair")

print("yaml_spec: all passed")
