-- The ladder end-to-end on the bundled lua parser: drive expand()
-- repeatedly from normal mode and assert the selections it produces.
-- Run: nvim --clean -l test/ladder_spec.lua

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
extect.setup({ providers = { lsp = false } })

assert(vim.treesitter.language.add("lua"), "bundled lua parser missing")

local code = {
    "-- greeting helper",
    "local function greet(name)",
    "    local msg = (\"hi %s\"):format(name)",
    "    return msg",
    "end",
}

local buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(buf, 0, -1, true, code)
vim.api.nvim_set_current_buf(buf)
vim.bo[buf].filetype = "lua"

local function seltext()
    local region = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = "v" })
    return table.concat(region, "\n")
end

-- collect the whole ladder until expansion stops growing
local col = code[3]:find("hi") - 1
vim.api.nvim_win_set_cursor(0, { 3, col })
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

check(steps[1] == "hi", "first press selects the word")
check(steps[2] == "hi %s", "then string content without quotes")
check(steps[3] == "\"hi %s\"", "then the string with quotes")

local function index_of(text)
    for i, s in ipairs(steps) do
        if s == text then
            return i
        end
    end
end

check(index_of("(\"hi %s\")") ~= nil, "parenthesized expression appears")
check(index_of("(\"hi %s\"):format(name)") ~= nil, "the full call appears")
check(index_of("local msg = (\"hi %s\"):format(name)") ~= nil, "the statement appears")

for i = 2, #steps do
    check(#steps[i] > #steps[i - 1], ("step %d strictly grows"):format(i))
end

local whole = table.concat(code, "\n")
check(steps[#steps] == whole, "ladder ends at the whole file")
check(vim.api.nvim_get_mode().mode == "v", "still in charwise visual at the top")

-- linewise visual: V on the return line expands to the enclosing block
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
vim.api.nvim_win_set_cursor(0, { 4, 4 })
vim.api.nvim_feedkeys("V", "nx", false)
extect.expand()
check(seltext():find("local msg", 1, true) ~= nil and seltext():find("return msg", 1, true) ~= nil,
    "V-line expands to the enclosing statement block")

print("ladder_spec: all passed")
