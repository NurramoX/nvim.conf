-- Pure LSP conversion: SelectionRange chain → byte ranges under UTF-16,
-- clamping, and cycle protection. No server involved.
-- Run: nvim --clean -l test/lsp_spec.lua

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

local lsp = require("extect.lsp")

local lines = { "local s = \"héllo\"", "second" }
local function get_line(row)
    return lines[row + 1] or ""
end

-- é is one UTF-16 unit but two bytes: chars 11..16 are bytes 11..17
local chain = {
    range = { start = { line = 0, character = 11 }, ["end"] = { line = 0, character = 16 } },
    parent = {
        range = { start = { line = 0, character = 10 }, ["end"] = { line = 0, character = 17 } },
        parent = {
            range = { start = { line = 0, character = 0 }, ["end"] = { line = 1, character = 6 } },
        },
    },
}

local out = lsp.chain_to_ranges(chain, get_line, "utf-16")
check(#out == 3, "three links converted")
check(out[1][1] == 0 and out[1][2] == 11 and out[1][3] == 0 and out[1][4] == 17,
    "string content: utf-16 end lands past the multibyte char")
check(out[2][2] == 10 and out[2][4] == 18, "string with quotes converts")
check(out[3][3] == 1 and out[3][4] == 6, "multi-line outer converts")
check(out[1].src == "lsp", "ranges tagged lsp")

check(lsp.to_byte(get_line(0), 999, "utf-16") == #lines[1], "past-EOL character clamps to line length")
check(lsp.to_byte(get_line(5), 3, "utf-16") == 0, "past-EOF line clamps to 0")
check(lsp.to_byte(get_line(0), -1, "utf-16") == 0, "negative character clamps to 0")

local cycle = { range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 1 } } }
cycle.parent = cycle
check(#lsp.chain_to_ranges(cycle, get_line, "utf-8") == 64, "self-referential chain stops at the cap")

print("lsp_spec: all passed")
