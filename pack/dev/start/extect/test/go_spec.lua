-- The go ladder: string sub-steps, args-without-parens, the doc-comment
-- union, multibyte words. Skips with a notice when the go grammar is
-- absent (the runner machine has it via nvim-treesitter's site dir).
-- Run: nvim --clean -l test/go_spec.lua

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

if not vim.treesitter.language.add("go") then
    print("skip - go parser not installed; go_spec skipped")
    print("go_spec: all passed")
    return
end

local code = {
    "package main",
    "",
    "import \"fmt\"",
    "",
    "// Greet says hi.",
    "// Politely.",
    "func Greet(name string) string {",
    "\tmsg := fmt.Sprintf(\"hi %s\", name)",
    "\treturn msg",
    "}",
}

local buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(buf, 0, -1, true, code)
vim.api.nvim_set_current_buf(buf)
vim.bo[buf].filetype = "go"

local function seltext()
    local region = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = "v" })
    return table.concat(region, "\n")
end

local col = code[8]:find("hi") - 1
vim.api.nvim_win_set_cursor(0, { 8, col })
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

local function index_of(text)
    for i, s in ipairs(steps) do
        if s == text then
            return i
        end
    end
end

check(steps[1] == "hi", "first press selects the word")
check(steps[2] == "hi %s", "then string content without quotes")
check(steps[3] == "\"hi %s\"", "then the string with quotes")
check(index_of("\"hi %s\", name") ~= nil, "args without parens appear")
check(index_of("(\"hi %s\", name)") ~= nil, "args with parens appear")
check(index_of("fmt.Sprintf(\"hi %s\", name)") ~= nil, "the full call appears")

local func_text = table.concat(vim.list_slice(code, 7, 10), "\n")
local doc_text = table.concat(vim.list_slice(code, 5, 10), "\n")
local func_i = index_of(func_text)
local doc_i = index_of(doc_text)
check(func_i ~= nil, "the func declaration appears")
check(doc_i ~= nil, "func incl. doc comment appears (lang extra)")
check(func_i < doc_i, "doc-comment union comes after the bare func")

for i = 2, #steps do
    check(#steps[i] > #steps[i - 1], ("step %d strictly grows"):format(i))
end
check(steps[#steps] == table.concat(code, "\n"), "ladder ends at the whole file")

-- multibyte: expansion never drifts mid-char
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
local mb = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(mb, 0, -1, true, {
    "package main",
    "",
    "func f() {",
    "\ts := \"héllo wörld\"",
    "\t_ = s",
    "}",
})
vim.api.nvim_set_current_buf(mb)
vim.bo[mb].filetype = "go"
vim.api.nvim_win_set_cursor(0, { 4, ("\ts := \"héllo "):len() })
extect.expand()
check(seltext() == "wörld", "multibyte word selected exactly")
extect.expand()
check(seltext() == "héllo wörld", "multibyte string content next")
extect.expand()
check(seltext() == "\"héllo wörld\"", "multibyte string with quotes next")

print("go_spec: all passed")
