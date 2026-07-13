-- Pure virtual steps: word-under-col and trimmed-line extraction.
-- Run: nvim --clean -l test/virtual_spec.lua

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

local virtual = require("extect.virtual")

local line = "    msg := fmt.Sprintf(x)"
local s, e = virtual.word_at(line, line:find("Sprintf") - 1 + 3)
check(s == line:find("Sprintf") - 1 and e == s + #("Sprintf"), "mid-word hit returns the full run")

s, e = virtual.word_at(line, line:find("msg") - 1)
check(s == 4 and e == 7, "hit on the first char of a word")

check(virtual.word_at(line, 0) == nil, "leading whitespace is not a word")
check(virtual.word_at(line, line:find(":=") - 1) == nil, "punctuation is not a word")
check(virtual.word_at("", 0) == nil, "empty line has no word")

local mb = "x := \"héllo wörld\""
local ws = mb:find("wörld", 1, true) - 1
s, e = virtual.word_at(mb, ws)
check(s == ws and e == ws + #("wörld"), "multibyte word spans its full bytes")

s, e = virtual.trimmed_line("    return msg  ")
check(s == 4 and e == 14, "trimmed line drops indent and trailing spaces")
check(virtual.trimmed_line("   ") == nil, "blank line has no trimmed span")
check(select(2, virtual.trimmed_line("x")) == 1, "single char line")

print("virtual_spec: all passed")
